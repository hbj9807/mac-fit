import AppKit
import Darwin
import IOKit

struct Machine {
    var model = Machine.sysctlString("hw.model")
    var chip = Machine.sysctlString("machdep.cpu.brand_string")
    var ramGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
    var cores = ProcessInfo.processInfo.processorCount
    var diskGB = Collector.disk().total
    var os = ProcessInfo.processInfo.operatingSystemVersion

    static func sysctlString(_ key: String) -> String {
        var n = 0
        guard sysctlbyname(key, nil, &n, nil, 0) == 0, n > 0 else { return L("알 수 없음", "Unknown") }
        var buf = [CChar](repeating: 0, count: n)
        sysctlbyname(key, &buf, &n, nil, 0)
        return String(cString: buf)
    }
}

/// 앱 이름과 수치만 읽는다. 창 제목, 주소, 명령 인자, 파일 경로는 저장하지 않는다.
final class Collector {
    static let interval = 30.0
    private static let gpuEvery = 5.0

    private let queue = DispatchQueue(label: "macfit.collector", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private let onSample: (Sample, [AppSample]) -> Void

    private var ticks = 0
    private var gpuReadings: [Double] = []
    private var lastDate: Date?
    private var lastCPU: (busy: Double, total: Double)?
    private var lastSwapBytes: Double?
    private var lastProc: [Int32: Double] = [:]
    private var lastGPU: [UInt64: Double] = [:]
    private var lastThreads: [Int32: [UInt64: Double]] = [:]   // 바쁜 프로세스의 스레드별 누적 CPU 시간

    init(onSample: @escaping (Sample, [AppSample]) -> Void) { self.onSample = onSample }

    func start() {
        queue.sync {
            guard timer == nil else { return }
            // App Nap으로 수집 간격이 늘어지지 않게 한다. 시스템 잠자기는 막지 않는다.
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "사용량 기록")
            reset()
            measure()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + Self.gpuEvery, repeating: Self.gpuEvery, leeway: .milliseconds(500))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }
    func stop() {
        queue.sync {
            timer?.cancel(); timer = nil
            if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        }
    }
    private func reset() {
        lastDate = nil; lastCPU = nil; lastSwapBytes = nil; lastProc = [:]; lastGPU = [:]; lastThreads = [:]
        gpuReadings = []; ticks = 0
    }
    private func tick() {
        ticks += 1
        if let g = Self.gpuUtilization() { gpuReadings.append(g) }
        if ticks % Int(Self.interval / Self.gpuEvery) == 0 { measure() }
    }

    private func measure() {
        let now = Date()
        let dt = lastDate.map { now.timeIntervalSince($0) } ?? -1
        lastDate = now

        let cpuNow = Self.cpuTicks()
        let vm = Self.memory()
        let procs = Self.processes()
        let gpuNow = Self.gpuClients()
        defer {
            lastCPU = cpuNow; lastSwapBytes = vm.swapIO; gpuReadings = []
            lastProc = Dictionary(procs.map { ($0.pid, $0.cpuSec) }, uniquingKeysWith: { a, _ in a })
            lastGPU = Dictionary(gpuNow.map { ($0.id, $0.sec) }, uniquingKeysWith: { a, _ in a })
        }
        // 첫 측정이거나 잠자기에서 깨어난 직후면 기준값만 새로 잡는다.
        guard dt > 10, dt < 90, let c0 = lastCPU, let sw0 = lastSwapBytes else { return }

        var s = Sample()
        s.ts = now.timeIntervalSince1970
        s.dt = dt
        s.cpu = cpuNow.total > c0.total ? 100 * (cpuNow.busy - c0.busy) / (cpuNow.total - c0.total) : 0
        s.gpu = gpuReadings.isEmpty ? 0 : gpuReadings.reduce(0, +) / Double(gpuReadings.count)
        s.memUsedMB = vm.used; s.memDemandMB = vm.demand; s.swapUsedMB = vm.swapUsed
        s.swapMBps = max(0, vm.swapIO - sw0) / 1_048_576 / dt
        s.pressure = vm.pressure
        s.thermal = ProcessInfo.processInfo.thermalState.rawValue
        s.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                           eventType: CGEventType(rawValue: ~0)!)
        // 영상 시청처럼 입력이 없는 사용도 있으므로 화면이 켜져 있으면 20분까지 사용 중으로 본다.
        s.present = idle < 1200 && CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let disk = Self.disk()
        s.diskUsedGB = disk.total - disk.free
        if let f = NSWorkspace.shared.frontmostApplication {
            s.front = Self.appName(path: f.executableURL?.path ?? f.bundleURL?.path ?? "") ?? ""
        }

        var group: [String: AppSample] = [:]
        var names: [Int32: String] = [:]
        func add(_ name: String, cpu: Double = 0, gpu: Double = 0, mem: Double = 0) {
            var a = group[name] ?? AppSample(ts: s.ts, name: name, cpu: 0, gpu: 0, memMB: 0)
            a.cpu += cpu; a.gpu += gpu; a.memMB += mem
            group[name] = a
        }
        let cores = Double(ProcessInfo.processInfo.processorCount)
        var threadsNow: [Int32: [UInt64: Double]] = [:]
        s.frontHot = 0
        for p in procs {
            let name = Self.owner(pid: p.pid, path: p.path)
            names[p.pid] = name
            let prev = lastProc[p.pid] ?? 0
            // 누적값이 줄었다면 pid가 재사용된 것이다.
            let used = p.cpuSec >= prev ? p.cpuSec - prev : p.cpuSec
            add(name, cpu: min(100, 100 * used / (dt * cores)), mem: p.memMB)
            // 코어 하나의 30%도 안 쓴 프로세스는 볼 필요가 없다.
            if used / dt >= 0.3, let t = Self.threadSeconds(p.pid) {
                threadsNow[p.pid] = t
                if name == s.front, let before = lastThreads[p.pid] {
                    let top = t.map { $0.value - (before[$0.key] ?? 0) }.max() ?? 0
                    s.frontHot = max(s.frontHot, min(100, 100 * top / dt))
                }
            }
        }
        lastThreads = threadsNow
        for g in gpuNow {
            guard let name = names[g.pid] else { continue }
            let prev = lastGPU[g.id] ?? 0
            let used = g.sec >= prev ? g.sec - prev : g.sec
            if used > 0 { add(name, gpu: 100 * used / dt) }
        }
        let keep = group.values
            .map { a -> AppSample in var b = a; b.gpu = min(100, a.gpu); return b }
            .filter { $0.cpu >= 0.5 || $0.gpu >= 1 || $0.memMB >= 150 || $0.name == s.front }
        onSample(s, keep)
    }

    // MARK: - 시스템 전체

    private static func cpuTicks() -> (busy: Double, total: Double) {
        var info = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &n)
            }
        }
        guard rc == KERN_SUCCESS else { return (0, 0) }
        let t = info.cpu_ticks
        let busy = Double(t.0) + Double(t.1) + Double(t.3)
        return (busy, busy + Double(t.2))
    }
    private static let hostPort = mach_host_self()

    private static func memory() -> (used: Double, demand: Double, swapUsed: Double, swapIO: Double, pressure: Int) {
        var v = vm_statistics64()
        // 새 SDK의 구조체는 지금 macOS가 아는 것보다 크다. 쓰는 마지막 항목까지만 요청한다.
        let end = MemoryLayout<vm_statistics64>.offset(of: \.total_uncompressed_pages_in_compressor)! + 8
        var n = mach_msg_type_number_t(end / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &v) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &n)
            }
        }
        let page = Double(sysconf(_SC_PAGESIZE)), mb = 1_048_576.0
        let app = max(0, Double(v.internal_page_count) - Double(v.purgeable_count)) + Double(v.wire_count)
        var sw = xsw_usage(); var len = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &sw, &len, nil, 0)
        var p: Int32 = 1; len = 4
        sysctlbyname("kern.memorystatus_vm_pressure_level", &p, &len, nil, 0)
        return ((app + Double(v.compressor_page_count)) * page / mb,
                (app + Double(v.total_uncompressed_pages_in_compressor)) * page / mb,
                Double(sw.xsu_used) / mb, (Double(v.swapins) + Double(v.swapouts)) * page, Int(p))
    }

    static func disk() -> (total: Double, free: Double) {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let r = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) else { return (0, 0) }
        return (Double(r.volumeTotalCapacity ?? 0) / 1e9,
                Double(r.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9)
    }

    // MARK: - GPU

    private static func eachAccelerator(_ body: (io_registry_entry_t) -> Void) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(it) }
        while case let e = IOIteratorNext(it), e != 0 { body(e); IOObjectRelease(e) }
    }
    private static func property(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    private static func gpuUtilization() -> Double? {
        var best: Double?
        eachAccelerator {
            if let p = property($0, "PerformanceStatistics") as? [String: Any],
               let u = (p["Device Utilization %"] as? NSNumber)?.doubleValue { best = max(best ?? 0, u) }
        }
        return best
    }
    private static func gpuClients() -> [(id: UInt64, pid: Int32, sec: Double)] {
        var out: [(id: UInt64, pid: Int32, sec: Double)] = []
        eachAccelerator { acc in
            var it: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(acc, kIOServicePlane, &it) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(it) }
            while case let c = IOIteratorNext(it), c != 0 {
                defer { IOObjectRelease(c) }
                guard let who = property(c, "IOUserClientCreator") as? String, who.hasPrefix("pid "),
                      let pid = Int32(who.dropFirst(4).prefix { $0.isNumber }),
                      let use = property(c, "AppUsage") as? [[String: Any]] else { continue }
                let ns = use.reduce(0.0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) }
                var id: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(c, &id)
                out.append((id, pid, ns / 1e9))
            }
        }
        return out
    }

    // MARK: - 프로세스

    private struct Proc { var pid: Int32; var cpuSec: Double; var memMB: Double; var path: String }

    /// ps는 다른 사용자 소유 프로세스의 CPU 시간까지 읽을 수 있어 관리자 권한이 필요 없다.
    private static func processes() -> [Proc] {
        // 다른 사용자 소유 프로세스의 RAM은 top만 정확히 알려 준다. ps의 rss는 공유 메모리를 중복해서 센다.
        var topMem: [Int32: Double] = [:]
        for line in output("/usr/bin/top", ["-l", "1", "-stats", "pid,mem"]).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            if f.count == 2, let pid = Int32(f[0]), let mb = megabytes(String(f[1])) { topMem[pid] = mb }
        }
        return output("/bin/ps", ["-Axo", "pid=,time=,rss=,comm="]).split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = Int32(f[0]), let rss = Double(f[2]) else { return nil }
            return Proc(pid: pid, cpuSec: cpuSeconds(String(f[1])),
                        memMB: footprint(pid) ?? topMem[pid] ?? rss / 1024,
                        path: String(f[3]).trimmingCharacters(in: .whitespaces))
        }
    }
    private static func output(_ tool: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.environment = ["LC_ALL": "C"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
    /// "888M", "1888K", "2G" 형식. 뒤에 증감 표시(+, -)가 붙기도 한다.
    static func megabytes(_ t: String) -> Double? {
        let v = t.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard let unit = v.last, let n = Double(v.dropLast()),
              let k = ["B": 1 / 1_048_576.0, "K": 1 / 1024.0, "M": 1, "G": 1024][String(unit)] else { return nil }
        return n * k
    }
    /// "1-02:03:04.50", "123:45.67" 형식
    static func cpuSeconds(_ t: String) -> Double {
        let d = t.split(separator: "-")
        let days = d.count == 2 ? Double(d[0]) ?? 0 : 0
        return days * 86400 + (d.last ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }
    /// 활성 상태 보기의 "메모리" 열과 같은 값. 본인 소유 프로세스만 읽힌다.
    private static func footprint(_ pid: Int32) -> Double? {
        var r = rusage_info_v2()
        let rc = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return rc == 0 ? Double(r.ri_phys_footprint) / 1_048_576 : nil
    }

    /// 스레드별 누적 CPU 시간(초). 본인 소유 프로세스만 읽힌다.
    static func threadSeconds(_ pid: Int32) -> [UInt64: Double]? {
        var ids = [UInt64](repeating: 0, count: 4096)
        let n = proc_pidinfo(pid, PROC_PIDLISTTHREADS, 0, &ids, Int32(ids.count * 8))
        guard n > 0 else { return nil }
        var out: [UInt64: Double] = [:]
        let size = Int32(MemoryLayout<proc_threadinfo>.size)
        for id in ids.prefix(Int(n) / 8) {
            var t = proc_threadinfo()
            if proc_pidinfo(pid, PROC_PIDTHREADINFO, id, &t, size) == size {
                out[id] = Double(t.pth_user_time + t.pth_system_time) / 1e9
            }
        }
        return out
    }

    // Safari 탭처럼 시스템 프로세스로 뜨는 것을 원래 앱에 묶는다. 없으면 건너뛴다.
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsible: ResponsibleFn? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: ResponsibleFn.self) }

    private static func owner(pid: Int32, path: String) -> String {
        if let n = appName(path: path) { return n }
        if let r = responsible?(pid), r > 0, r != pid {
            var buf = [CChar](repeating: 0, count: 4096)
            if proc_pidpath(r, &buf, 4096) > 0, let n = appName(path: String(cString: buf)) { return n }
        }
        let base = (path as NSString).lastPathComponent
        if base == "WindowServer" { return "화면 표시(WindowServer)" }
        if ["mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport"].contains(base) { return "Spotlight 색인" }
        if base == "backupd" { return "Time Machine" }
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) {
            return "macOS 시스템"
        }
        return base.hasPrefix("-") ? String(base.dropFirst()) : base
    }
    /// 경로에서 가장 바깥쪽 .app 이름만 꺼낸다.
    static func appName(path: String) -> String? {
        guard let c = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) else { return nil }
        // /System/Library 안의 보조 앱은 따로 보여 줄 이유가 없다.
        if path.hasPrefix("/System/Library/"), c != "Finder.app" { return "macOS 시스템" }
        return String(c.dropLast(4))
    }
}
