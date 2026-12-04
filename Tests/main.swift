import Foundation

// 가상 데이터로 판정 로직을 확인한다. 인자로 폴더를 주면 예시 리포트도 만든다.
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failed += 1 } }

struct Gen {
    var days = 7, demandGB = 12.0, tight = 0.0, cpu = 0.0, gpu = 0.0, hot = 0.0, disk = 200.0, runaway = false, mark = true
    func make() -> ([Sample], [AppSample], [Double]) {
        var ss: [Sample] = [], aa: [AppSample] = []
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000)).timeIntervalSince1970
        var i = 0
        for d in 0..<days { for k in 0..<(8 * 120) {
            let ts = start + Double(d) * 86400 + 13 * 3600 + Double(k) * 30
            let r = Double(i * 7919 % 10000) / 10000; i += 1
            var s = Sample(); s.ts = ts
            s.cpu = r < cpu ? 93 : 12 + 20 * r
            s.gpu = r < gpu ? 95 : 8 + 15 * r
            s.thermal = r < hot ? 2 : 0
            s.pressure = r < tight ? 2 : 1
            s.memDemandMB = (demandGB + 2 * r - 1) * 1024; s.memUsedMB = min(14, demandGB) * 1024
            s.diskUsedGB = disk; s.front = k % 960 < 600 ? "Google Chrome" : "Figma"
            ss.append(s)
            let heavy = runaway ? "SyncHelper" : s.front
            aa.append(AppSample(ts: ts, name: "Google Chrome", cpu: 4, gpu: 3, memMB: 4200 + 500 * r))
            aa.append(AppSample(ts: ts, name: "Figma", cpu: 3, gpu: 6, memMB: 1800))
            aa.append(AppSample(ts: ts, name: "KakaoTalk", cpu: 0.6, gpu: 0, memMB: 420))
            aa.append(AppSample(ts: ts, name: heavy, cpu: s.cpu - 8, gpu: max(0, s.gpu - 10), memMB: 300))
        } }
        return (ss, aa, mark && days > 3 ? [ss[500].ts, ss[1500].ts, ss[3000].ts] : [])
    }
    func report() -> Report {
        let (s, a, m) = make()
        return Advisor.report(samples: s, apps: a, marks: m, machine: "가상 데이터 · Apple M4 · RAM 16GB",
                              ramGB: 16, cores: 10, diskGB: 494)!
    }
}
func spec(_ r: Report, _ k: String) -> String { r.specs.first { $0[0] == k }![1] }
func level(_ r: Report, _ k: String) -> Level { r.verdicts.first { $0.key == k }!.level }

print("가벼운 사용")
var r = Gen(mark: false).report()
check(spec(r, "RAM") == "16GB" && spec(r, "칩") == "기본 칩" && spec(r, "냉각") == "팬 없어도 됨", "지금 사양 유지")
check(r.headline == "지금 사양으로 충분합니다", "제목")
check(abs(r.activeHours - 56) < 0.1 && r.activeDays == 7, "기록 시간 계산")
check(abs(r.demandBuckets.reduce(0) { $0 + $1.share } - 1) < 1e-6, "RAM 구간 합이 100%")

check(Gen().report().headline.contains("사양이 아닐"), "자원이 남는데 느리면 사양 탓이 아님")
r = Gen(demandGB: 19, mark: false).report()
check(level(r, "ram") == .ok && spec(r, "RAM") == "24GB" && r.headline.hasPrefix("지금도 쓸 만합니다"), "버티지만 여유가 적으면 새로 살 때만 24GB")

print("RAM 부족")
r = Gen(demandGB: 22, tight: 0.12).report()
check(level(r, "ram") == .bad && spec(r, "RAM") == "32GB", "22GB 필요하면 32GB")
check(spec(r, "칩") == "기본 칩", "칩은 올리지 않음")
check(r.marks.count == 3, "느려요 표시 3건")
r = Gen(demandGB: 15, tight: 0.02).report()
check(level(r, "ram") == .warn && spec(r, "RAM") == "24GB", "가끔 빠듯하면 한 단계 위")

print("CPU 포화")
r = Gen(cpu: 0.15).report()
check(level(r, "cpu") == .bad && spec(r, "칩").hasPrefix("상위"), "직접 쓰는 앱이면 상위 칩")
r = Gen(cpu: 0.15, runaway: true).report()
check(spec(r, "칩") == "기본 칩" && r.fixes.contains { $0.hasPrefix("SyncHelper") }, "백그라운드 앱이면 앱부터 점검")
r = Gen(cpu: 0.15, hot: 0.15).report()
check(spec(r, "냉각") == "팬 있는 모델" && spec(r, "칩") == "기본 칩", "발열 동반이면 냉각 우선")

print("GPU, 저장 공간, 기록 부족")
check(level(Gen(gpu: 0.2).report(), "gpu") == .bad, "GPU 포화")
r = Gen(disk: 460).report()
check(level(r, "disk") == .bad && spec(r, "저장 공간") == "1TB 이상", "460GB 사용이면 1TB")
check(!Gen(days: 2).report().confident, "이틀 기록은 임시 결과")
check(Advisor.report(samples: [], apps: [], marks: [], machine: "", ramGB: 16, cores: 10, diskGB: 494) == nil, "빈 기록")

print("수집 도우미")
check(Collector.cpuSeconds("123:45.50") == 7425.5 && Collector.cpuSeconds("1-02:03:04") == 93784, "CPU 시간 해석")
check(Collector.appName(path: "/Applications/Google Chrome.app/Contents/Frameworks/X/Google Chrome Helper.app/Contents/MacOS/H") == "Google Chrome", "보조 프로세스 묶기")
check(Collector.appName(path: "/usr/bin/ssh") == nil, "앱이 아닌 프로그램")

check(Collector.megabytes("888M+") == 888 && Collector.megabytes("2048K") == 2 && Collector.megabytes("PID") == nil, "top 메모리 해석")

print("저장소")
let tmp = NSTemporaryDirectory() + "macfit-\(UUID().uuidString).db"
let st = try Store(path: tmp)
let (s, a, _) = Gen(days: 1).make()
try st.insert([(s[0], a.filter { $0.ts == s[0].ts }), (s[1], [])]); try st.insertMark(s[0].ts)
let back = try st.samples()
check(back.count == 2 && back[0].cpu == s[0].cpu && back[0].front == s[0].front, "쓰고 다시 읽기")
check(try st.apps().count == 4 && st.marks().count == 1, "앱과 표시")
try st.prune(now: s[0].ts + 91 * 86400)
check(try st.samples().isEmpty && st.apps().isEmpty, "90일 지난 기록 삭제")
for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: tmp + e) }

if CommandLine.arguments.count > 1 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let tpl = try String(contentsOf: URL(fileURLWithPath: "Resources/report.html"), encoding: .utf8)
    try ReportPage.html(Gen(demandGB: 22, tight: 0.12, cpu: 0.03).report(), template: tpl)
        .write(to: dir.appendingPathComponent("sample.html"), atomically: true, encoding: .utf8)
}
print(failed == 0 ? "모두 통과" : "\(failed)건 실패"); exit(failed == 0 ? 0 : 1)
