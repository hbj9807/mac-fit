import Foundation

enum Level: String, Codable { case ok, warn, bad }

struct Verdict: Codable {
    var key: String
    var title: String
    var level: Level
    var question: String     // 용어를 모르는 사람에게 보여 줄 질문과 답
    var plain: String
    var evidence: String
    var advice: String
}
/// 구매 후보를 비교할 기준. min은 지금처럼 쓸 수 있는 최소, 나머지는 권장값이다.
struct Need: Codable { var ramGB, minRamGB: Int; var better, fan, newer: Bool; var diskGB: Int; var usedGB: Double }
struct Spec: Codable { var label, value, why, now: String }
struct AppRow: Codable {
    var name: String
    var frontHours: Double
    var cpuAvg, cpuPeak, gpuAvg, gpuPeak, memAvgMB, memPeakMB: Double
}
/// 자원이 부족했던 구간. 기록에서 자동으로 찾는다.
struct Episode: Codable {
    var ts: Double                   // 시작 시각
    var firstSample: Double
    var minutes: Double
    var cause: String
    var cpu, gpu, demandGB: Double
    var topApps: [String]
}
struct Bucket: Codable { var label: String; var share: Double }
struct Report: Codable {
    var machine: String
    var from: Double, to: Double
    var activeHours: Double, activeDays: Int
    var confident: Bool
    var headline: String
    var needHours: Double, needDays: Int
    var specs: [Spec]
    var need: Need
    var verdicts: [Verdict]
    var fixes: [String]
    var demandBuckets: [Bucket]
    var demandP95GB: Double
    var views: [PeriodView]          // 시간대, 일, 주, 월
    var apps: [AppRow]
    var episodeCount: Int
    var episodes: [Episode]          // 최근 30건
}

/// 기록을 "다음 맥북은 어떤 사양이면 되는가"로 바꾼다.
enum Advisor {
    static let minHours = 20.0, minDays = 5
    static let ramOptions = [8, 16, 24, 32, 48, 64, 96, 128]
    static let diskOptions = [256, 512, 1000, 2000, 4000, 8000]
    static let cpuFull = 80.0, gpuFull = 85.0, coreFull = 85.0, swapBusy = 2.0   // %, %, MB/s

    static func ready(hours: Double, days: Int) -> Bool { hours >= minHours && days >= minDays }
    static func ramTight(_ s: Sample) -> Bool { s.pressure >= 2 || s.swapMBps >= swapBusy }

    static func causes(_ s: Sample) -> [String] {
        (ramTight(s) ? ["RAM"] : []) + (s.cpu >= cpuFull ? ["CPU"] : [])
            + (s.cpu < cpuFull && s.frontHot >= coreFull ? ["코어 하나"] : [])
            + (s.gpu >= gpuFull ? ["GPU"] : []) + (s.thermal >= 2 ? ["발열"] : [])
    }

    /// 부족 상태가 1분 가까이 이어진 구간만 남긴다. 2분 안에 다시 부족해지면 같은 구간으로 본다.
    static func episodes(_ ss: [Sample], appsAt: [Double: [AppSample]]) -> [Episode] {
        var groups: [[Sample]] = []
        for s in ss where !causes(s).isEmpty {
            if let p = groups.last?.last, s.ts - p.ts <= 120 { groups[groups.count - 1].append(s) }
            else { groups.append([s]) }
        }
        return groups.filter { $0.count >= 2 }.map { g in
            func avg(_ f: (Sample) -> Double) -> Double { g.reduce(0) { $0 + f($1) } / Double(g.count) }
            let hit = Set(g.flatMap(causes))
            // RAM만 부족했다면 RAM 순, 아니면 CPU와 GPU를 많이 쓴 순
            let byRAM = hit == ["RAM"]
            var load: [String: Double] = [:]
            for s in g { for a in appsAt[s.ts] ?? [] { load[a.name, default: 0] += byRAM ? a.memMB : a.cpu + a.gpu } }
            let start = g[0].ts - g[0].dt
            return Episode(ts: start, firstSample: g[0].ts, minutes: (g[g.count - 1].ts - start) / 60,
                           cause: ["RAM", "CPU", "코어 하나", "GPU", "발열"].filter(hit.contains).joined(separator: " + "),
                           cpu: avg(\.cpu), gpu: avg(\.gpu), demandGB: avg(\.memDemandMB) / 1024,
                           topApps: load.sorted { $0.value > $1.value }.prefix(3).map(\.key))
        }
    }

    static func percentile(_ v: [Double], _ p: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s[min(s.count - 1, Int((Double(s.count - 1) * p).rounded()))]
    }
    private static func pct(_ x: Double) -> String {
        x > 0 && x < 0.001 ? "0.1% 미만" : String(format: "%.1f%%", x * 100)
    }
    private static func gb(_ x: Double) -> String { String(format: "%.1fGB", x) }
    private static func grade(_ x: Double, _ warn: Double, _ bad: Double) -> Level {
        x >= bad ? .bad : x >= warn ? .warn : .ok
    }
    /// "하루 8시간 쓴다면 약 N분"
    static func perDay(_ share: Double) -> String {
        let m = share * 480
        return m < 1 ? "하루 8시간 쓴다면 1분도 안 됩니다."
            : m < 60 ? "하루 8시간 쓴다면 약 \(Int(m.rounded()))분입니다."
            : String(format: "하루 8시간 쓴다면 약 %.1f시간입니다.", m / 60)
    }
    /// 날마다 마지막으로 잰 저장 공간 사용량에 직선을 맞춰 하루 증가량(GB)을 낸다.
    /// 5일 이상, 첫날과 마지막 날이 7일 이상 떨어져 있어야 낸다.
    static func diskTrend(_ ss: [Sample], calendar: Calendar) -> (perDay: Double, spanDays: Double)? {
        var byDay: [Double: Double] = [:]
        for s in ss where s.diskUsedGB > 0 {
            byDay[calendar.startOfDay(for: Date(timeIntervalSince1970: s.ts)).timeIntervalSince1970] = s.diskUsedGB
        }
        guard byDay.count >= 5, let lo = byDay.keys.min(), let hi = byDay.keys.max() else { return nil }
        let span = (hi - lo) / 86400
        guard span >= 6.5 else { return nil }
        let pts = byDay.map { (($0.key - lo) / 86400, $0.value) }
        let n = Double(pts.count)
        let mx = pts.reduce(0) { $0 + $1.0 } / n, my = pts.reduce(0) { $0 + $1.1 } / n
        let vx = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        guard vx > 0 else { return nil }
        let slope = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / vx
        return (slope, span.rounded())
    }
    static func diskLabel(_ g: Int) -> String { g >= 1000 ? "\(g / 1000)TB" : "\(g)GB" }

    static func report(samples all: [Sample], apps allApps: [AppSample], oldDays: [Double: Tally] = [:],
                       machine: String, ramGB: Int, cores: Int, diskGB: Double,
                       calendar: Calendar = .current) -> Report? {
        let ss = all.filter { $0.present }
        guard !ss.isEmpty, let first = ss.first, let last = ss.last else { return nil }
        let total = ss.reduce(0) { $0 + $1.dt }
        func share(_ f: (Sample) -> Bool) -> Double { ss.reduce(0) { $0 + (f($1) ? $1.dt : 0) } / total }
        let days = Set(ss.map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0.ts)) }).count
        let hours = total / 3600
        let confident = ready(hours: hours, days: days)

        let activeTS = Set(ss.map(\.ts))
        let apps = allApps.filter { activeTS.contains($0.ts) }
        let appsAt = Dictionary(grouping: apps, by: \.ts)

        // 백그라운드 앱 하나가 포화의 주범인지 본다. 사양이 아니라 그 앱의 문제일 수 있다.
        func culprit(_ full: [Sample], _ metric: (AppSample) -> Double) -> String? {
            var sum: [String: Double] = [:], bg: [String: Double] = [:], all = 0.0
            for s in full {
                for a in appsAt[s.ts] ?? [] {
                    let v = metric(a) * s.dt
                    all += v; sum[a.name, default: 0] += v
                    if a.name != s.front { bg[a.name, default: 0] += v }
                }
            }
            guard let top = sum.max(by: { $0.value < $1.value }), all > 0,
                  top.value / all >= 0.5, (bg[top.key] ?? 0) / top.value >= 0.7 else { return nil }
            return top.key
        }

        var verdicts: [Verdict] = [], fixes: [String] = []

        // RAM
        let tight = share(ramTight)
        let demand = percentile(ss.map { $0.memDemandMB / 1024 }, 0.95)
        let need = demand * 1.2          // 파일 캐시와 앞으로 늘어날 몫
        let ramLevel = grade(tight, 0.01, 0.05)
        let next = ramOptions.first { $0 > ramGB } ?? ramGB
        let fits = ramOptions.first { Double($0) >= need } ?? ramOptions.last!
        let ram: Int
        switch ramLevel {
        // 압축된 메모리는 대부분 안 쓰는 데이터라서, 실제로 버벅이지 않았다면 조금 넘쳐도 충분하다.
        case .ok: ram = need <= Double(ramGB) * 1.25 ? ramGB : next
        case .warn: ram = next
        case .bad: ram = max(next, fits)
        }
        verdicts.append(Verdict(key: "ram", title: "RAM", level: ramLevel,
            question: "앱을 여러 개 켜도 괜찮나요?",
            plain: ramLevel == .ok ? (ram == ramGB ? "네, 넉넉합니다." : "지금은 괜찮지만 여유가 많지 않습니다.")
                : "\(ramLevel == .warn ? "가끔" : "자주") 버거워합니다. \(perDay(tight))",
            evidence: "메모리가 빠듯했던 시간 \(pct(tight)), 필요량 상위 5% 지점 \(gb(demand))",
            advice: ram == ramGB ? "지금과 같은 \(ramGB)GB로 충분합니다"
                : ramLevel == .ok ? "지금은 버티지만 여유가 적습니다. 새로 산다면 \(ram)GB를 권합니다" : "\(ram)GB를 권합니다"))

        // 발열
        let hot = share { $0.thermal >= 2 }, warm = share { $0.thermal >= 1 }
        let thermalLevel: Level = hot >= 0.03 ? .bad : (hot >= 0.005 || warm >= 0.10) ? .warn : .ok
        let thermal = Verdict(key: "thermal", title: "발열", level: thermalLevel,
            question: "뜨거워져서 느려지나요?",
            plain: thermalLevel == .ok ? "아니요, 열은 문제없습니다."
                : thermalLevel == .warn ? "가끔 뜨거워집니다." : "자주 뜨거워져 속도가 떨어집니다. \(perDay(hot))",
            evidence: "심한 발열 \(pct(hot)), 약한 발열까지 합치면 \(pct(warm))",
            advice: thermalLevel == .ok ? "팬 없는 Air로 충분합니다"
                : thermalLevel == .warn ? "받침대나 통풍으로 먼저 개선해 보세요" : "팬이 있는 모델을 권합니다")

        // CPU
        let cpuFullSamples = ss.filter { $0.cpu >= cpuFull }
        let cpuShare = share { $0.cpu >= cpuFull }
        let cpuLevel = grade(cpuShare, 0.02, 0.08)
        let cpuApp = cpuLevel == .ok ? nil : culprit(cpuFullSamples) { $0.cpu }
        let cpuHot = cpuFullSamples.isEmpty ? 0
            : Double(cpuFullSamples.filter { $0.thermal >= 2 }.count) / Double(cpuFullSamples.count)
        var betterCPU = false
        let cpuAdvice: String
        if cpuLevel == .ok { cpuAdvice = "기본 칩으로 충분합니다" }
        else if let a = cpuApp {
            cpuAdvice = "\(a) 하나가 원인입니다. 칩보다 이 앱부터 점검하세요"
            fixes.append("\(a): 다른 앱을 쓰는 동안 뒤에서 CPU를 많이 씁니다. 업데이트, 설정, 자동 실행 여부를 확인하세요.")
        } else if cpuHot >= 0.5 { cpuAdvice = "발열로 느려진 영향이 큽니다. 냉각이 먼저입니다" }
        else if cpuLevel == .warn { cpuAdvice = "최신 기본 칩으로 바꾸는 정도면 됩니다" }
        else { cpuAdvice = "코어가 더 많은 상위 칩을 권합니다"; betterCPU = true }
        verdicts.append(Verdict(key: "cpu", title: "CPU", level: cpuLevel,
            question: "무거운 작업도 잘 처리하나요?",
            plain: cpuLevel == .ok ? "네, 힘이 남습니다."
                : cpuApp != nil ? "\(cpuApp!) 앱 하나가 힘을 너무 많이 씁니다."
                : "\(cpuLevel == .warn ? "가끔" : "자주") 힘에 부칩니다. \(perDay(cpuShare))",
            evidence: "\(cores)개 코어를 80% 넘게 쓴 시간 \(pct(cpuShare))", advice: cpuAdvice))

        // 코어 하나의 속도. 앞에 띄운 앱만 세므로 기다리는 시간에 가깝다.
        let coreSamples = ss.filter { $0.frontHot >= 0 }
        let coreSec = coreSamples.reduce(0) { $0 + $1.dt }
        var newer = false
        if coreSec >= 3600 {
            let full = coreSamples.filter { $0.cpu < cpuFull && $0.frontHot >= coreFull }
            let sh = full.reduce(0) { $0 + $1.dt } / coreSec
            let lv = grade(sh, 0.03, 0.10)
            newer = lv == .bad
            var by: [String: Double] = [:]
            for s in full { by[s.front, default: 0] += s.dt }
            let top = by.max { $0.value < $1.value }.flatMap { $0.value / (sh * coreSec) >= 0.7 ? $0.key : nil }
            verdicts.append(Verdict(key: "core", title: "코어 하나", level: lv,
                question: "한 가지 일을 빨리 끝내나요?",
                plain: lv == .ok ? "네, 앱 하나를 쓸 때 빠릅니다."
                    : "\(lv == .warn ? "가끔" : "자주") 기다리게 합니다. \(perDay(sh))",
                evidence: "앞에 띄운 앱이 코어 하나를 85% 넘게 쓴 시간 \(pct(sh)), 측정한 시간 "
                    + String(format: "%.1f시간", coreSec / 3600),
                advice: lv == .ok ? "지금 칩의 속도로 충분합니다"
                    : lv == .warn ? "더 최신 세대 칩이면 조금 빨라집니다"
                    : "코어가 많은 칩보다 최신 세대 칩을 권합니다"))
            if lv != .ok, let t = top {
                fixes.append("\(t): 이 앱을 쓸 때 코어 하나가 꽉 차는 일이 많습니다. 업데이트를 확인하고, 무거운 파일이나 탭, 확장 기능을 줄여 보세요.")
            }
        }

        // GPU
        let gpuShare = share { $0.gpu >= gpuFull }
        let gpuLevel = grade(gpuShare, 0.03, 0.10)
        let gpuApp = gpuLevel == .ok ? nil : culprit(ss.filter { $0.gpu >= gpuFull }) { $0.gpu }
        var betterGPU = false
        let gpuAdvice: String
        if gpuLevel == .ok { gpuAdvice = "기본 GPU로 충분합니다" }
        else if let a = gpuApp, a != "화면 표시(WindowServer)" {
            gpuAdvice = "\(a) 하나가 원인입니다. 이 앱부터 점검하세요"
            fixes.append("\(a): 다른 앱을 쓰는 동안 뒤에서 GPU를 많이 씁니다.")
        } else if gpuLevel == .warn { gpuAdvice = "최신 기본 칩으로 바꾸는 정도면 됩니다" }
        else { gpuAdvice = "GPU 코어가 더 많은 상위 칩을 권합니다"; betterGPU = true }
        verdicts.append(Verdict(key: "gpu", title: "GPU", level: gpuLevel,
            question: "영상과 그래픽은 부드러운가요?",
            plain: gpuLevel == .ok ? "네, 여유 있습니다."
                : "\(gpuLevel == .warn ? "가끔" : "자주") 버거워합니다. \(perDay(gpuShare))",
            evidence: "GPU를 85% 넘게 쓴 시간 \(pct(gpuShare))", advice: gpuAdvice))
        verdicts.append(thermal)

        // 저장 공간
        let used = last.diskUsedGB
        let fill = diskGB > 0 ? used / diskGB : 0
        let diskLevel = grade(fill, 0.80, 0.90)
        // 2주 넘게 꾸준히 늘었다면 앞으로 3년 동안 늘어날 양까지 담을 크기를 권한다.
        let trend = diskTrend(ss, calendar: calendar)
        let yearly = max(0, (trend?.perDay ?? 0) * 365)
        let useTrend = (trend?.spanDays ?? 0) >= 14 && yearly >= 1
        let in3 = used + (useTrend ? yearly * 3 : 0)
        let disk = diskOptions.first { Double($0) >= max(used * 1.5, in3 * 1.15) } ?? diskOptions.last!
        let trendText = trend.map { t -> String in
            let y = t.perDay * 365
            let base = y >= 1 ? String(format: "1년에 약 %.0fGB씩 늘고 있습니다", y)
                : y <= -1 ? "기록하는 동안 오히려 줄었습니다" : "거의 늘지 않습니다"
            return base + (t.spanDays < 14 ? " (기록이 2주 미만이라 참고만 하세요)" : "")
        }
        verdicts.append(Verdict(key: "disk", title: "저장 공간", level: diskLevel,
            question: "저장 공간은 넉넉한가요?",
            plain: (diskLevel == .ok ? "네, \(Int((fill * 100).rounded()))%만 찼습니다." : "거의 찼습니다. \(Int((fill * 100).rounded()))%를 쓰고 있습니다.")
                + (trendText.map { " \($0)." } ?? ""),
            evidence: String(format: "%.0fGB 중 %.0fGB 사용", diskGB, used)
                + (useTrend ? String(format: ", 이대로면 3년 뒤 약 %.0fGB", in3) : ""),
            advice: "\(diskLabel(disk)) 이상이면 여유롭습니다"))
        if diskLevel != .ok { fixes.append("저장 공간이 거의 찼습니다. 큰 파일을 정리하거나 외장 SSD로 옮기세요.") }

        let lowPower = share { $0.lowPower }
        if lowPower >= 0.2 {
            fixes.append("저전력 모드가 사용 시간의 \(pct(lowPower)) 동안 켜져 있었습니다. 성능을 낮추는 설정이니 꺼 보세요.")
        }

        // 앱별 집계
        var dtAt: [Double: Double] = [:], front: [String: Double] = [:]
        for s in ss { dtAt[s.ts] = s.dt; front[s.front, default: 0] += s.dt }
        var rows: [AppRow] = [], weight: [String: [Double]] = [:]
        for (name, list) in Dictionary(grouping: apps, by: \.name) {
            var run = 0.0, c = 0.0, g = 0.0, m = 0.0
            for a in list { let dt = dtAt[a.ts]!; run += dt; c += a.cpu * dt; g += a.gpu * dt; m += a.memMB * dt }
            weight[name] = [c, g, m]
            rows.append(AppRow(name: name, frontHours: (front[name] ?? 0) / 3600,
                cpuAvg: c / run, cpuPeak: percentile(list.map(\.cpu), 0.99),
                gpuAvg: g / run, gpuPeak: percentile(list.map(\.gpu), 0.99),
                memAvgMB: m / run, memPeakMB: percentile(list.map(\.memMB), 0.99)))
        }
        // 세 지표 각각의 상위 앱을 모두 남긴다.
        var keep = Set<String>()
        for i in 0..<3 { keep.formUnion(weight.sorted { $0.value[i] > $1.value[i] }.prefix(12).map(\.key)) }
        rows = rows.filter { keep.contains($0.name) }.sorted { $0.memAvgMB > $1.memAvgMB }

        if ramLevel != .ok {
            let heavy = rows.filter { !$0.name.hasPrefix("macOS") && !$0.name.hasPrefix("화면 표시") }.prefix(3)
                .map { "\($0.name) \(gb($0.memAvgMB / 1024))" }
            if !heavy.isEmpty {
                fixes.append("RAM을 많이 쓰는 앱은 \(heavy.joined(separator: ", "))입니다. 안 쓸 때 종료하거나 탭을 줄여 보세요.")
            }
        }

        let found = episodes(ss, appsAt: appsAt)
        let hourly = Periods.tallies(ss, appsAt: appsAt, episodes: found) {
            calendar.component(.hour, from: Date(timeIntervalSince1970: $0))
        }
        var daily = Periods.tallies(ss, appsAt: appsAt, episodes: found) {
            calendar.startOfDay(for: Date(timeIntervalSince1970: $0)).timeIntervalSince1970
        }
        for (d, t) in oldDays { daily[d, default: Tally()].add(t) }
        let views = Periods.views(hourly: hourly, daily: daily, calendar: calendar)

        // RAM 선택지별로 필요량이 몇 %의 시간을 차지했는지
        var buckets: [Bucket] = [], lo = 0.0
        for o in ramOptions.filter({ $0 >= 8 && $0 <= 48 }) {
            let hi = Double(o)
            buckets.append(Bucket(label: "\(Int(lo))~\(o)GB",
                                  share: share { let g = $0.memDemandMB / 1024; return g > lo && g <= hi }))
            lo = hi
        }
        buckets.append(Bucket(label: "48GB 초과", share: share { $0.memDemandMB / 1024 > 48 }))

        let fan = thermalLevel == .bad, better = betterCPU || betterGPU
        let upgrade = ramLevel != .ok || fan || better || newer
        let headline: String
        if !confident {
            headline = "아직 기록이 부족합니다. 아래는 임시 결과입니다"
        } else if upgrade {
            headline = "다음 맥북은 RAM \(ram)GB" + (newer ? ", 최신 세대" + (better ? "의 상위 칩" : " 칩") : better ? ", 상위 칩" : "") + (fan ? ", 팬 있는 모델" : "") + (fan || better || newer ? "을 권합니다" : "를 권합니다")
        } else if fixes.isEmpty && ram > ramGB {
            headline = "지금도 쓸 만합니다. 새로 산다면 RAM \(ram)GB를 권합니다"
        } else if fixes.isEmpty {
            headline = "지금 사양으로 충분합니다"
        } else {
            headline = "새로 사기 전에 아래 항목부터 고쳐 보세요"
        }
        return Report(machine: machine, from: first.ts, to: last.ts, activeHours: hours, activeDays: days,
                      confident: confident, headline: headline,
                      needHours: minHours, needDays: minDays,
                      specs: [Spec(label: "RAM", value: "\(ram)GB", why: "앱을 여러 개 켜 두는 공간",
                                   now: ram > ramGB ? "지금 \(ramGB)GB보다 크게" : "지금과 같음"),
                              Spec(label: "칩", value: (newer ? "최신 세대 " : "") + (better ? "상위 칩(Pro급)" : "기본 칩"), why: "작업을 처리하는 속도",
                                   now: newer ? "지금보다 새로운 세대로" : better ? "지금보다 강하게" : "지금과 같은 등급"),
                              Spec(label: "냉각", value: fan ? "팬 있는 모델" : "팬 없어도 됨", why: "열을 식히는 방식",
                                   now: fan ? "Air보다 Pro" : "Air로 충분"),
                              Spec(label: "저장 공간", value: "\(diskLabel(disk)) 이상", why: "사진과 파일을 담는 공간",
                                   now: String(format: "지금 %.0fGB 사용", used)
                                       + (useTrend ? String(format: ", 1년에 %.0fGB씩 늘어남", yearly) : ""))],
                      need: Need(ramGB: ram, minRamGB: ramLevel == .ok ? min(ramGB, ram) : ram, better: better, fan: fan, newer: newer,
                                 diskGB: disk, usedGB: used),
                      verdicts: verdicts, fixes: fixes, demandBuckets: buckets, demandP95GB: demand,
                      views: views, apps: rows, episodeCount: found.count,
                      episodes: Array(found.suffix(30).reversed()))
    }
}
