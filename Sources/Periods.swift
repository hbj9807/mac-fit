import Foundation

/// 한 기간의 합계. 모든 값이 (값 × 초)라서 하루를 더하면 주와 월이 된다.
struct Tally: Codable {
    var sec = 0.0, cpu = 0.0, gpu = 0.0, memMB = 0.0, demandMB = 0.0
    var short = 0.0                       // 자원이 부족했던 시간(초)
    var episodes = 0
    var apps: [String: [Double]] = [:]    // 이름: [cpu, gpu, memMB]

    mutating func add(_ o: Tally) {
        sec += o.sec; cpu += o.cpu; gpu += o.gpu; memMB += o.memMB; demandMB += o.demandMB
        short += o.short; episodes += o.episodes
        for (n, v) in o.apps { addApp(n, v) }
    }
    mutating func addApp(_ n: String, _ v: [Double]) {
        var a = apps[n] ?? [0, 0, 0]
        for i in 0..<3 { a[i] += v[i] }
        apps[n] = a
    }
}

struct Column: Codable {
    var label: String      // 축에 쓰는 짧은 이름
    var full: String       // 표와 말풍선에 쓰는 이름
    var hours, cpu, gpu, memMB, demandGB, shortShare: Double
    var episodes: Int
}
struct ViewApp: Codable { var name: String; var cpu, gpu, memMB: [Double] }
struct PeriodView: Codable { var key, title: String; var columns: [Column]; var apps: [ViewApp] }

enum Periods {
    static func tallies<K: Hashable>(_ ss: [Sample], appsAt: [Double: [AppSample]], episodes: [Episode],
                                     key: (Double) -> K) -> [K: Tally] {
        var out: [K: Tally] = [:]
        for s in ss {
            let k = key(s.ts)
            var t = out.removeValue(forKey: k) ?? Tally()
            t.sec += s.dt; t.cpu += s.cpu * s.dt; t.gpu += s.gpu * s.dt
            t.memMB += s.memUsedMB * s.dt; t.demandMB += s.memDemandMB * s.dt
            if !Advisor.causes(s).isEmpty { t.short += s.dt }
            for a in appsAt[s.ts] ?? [] { t.addApp(a.name, [a.cpu * s.dt, a.gpu * s.dt, a.memMB * s.dt]) }
            out[k] = t
        }
        for e in episodes { out[key(e.firstSample)]?.episodes += 1 }
        return out
    }

    /// 하루 시작 시각별 합계. 90일이 지난 상세 기록을 줄일 때도 쓴다.
    static func daily(samples: [Sample], apps: [AppSample], calendar: Calendar) -> [Double: Tally] {
        let ss = samples.filter(\.present)
        let at = Dictionary(grouping: apps, by: \.ts)
        return tallies(ss, appsAt: at, episodes: Advisor.episodes(ss, appsAt: at)) {
            calendar.startOfDay(for: Date(timeIntervalSince1970: $0)).timeIntervalSince1970
        }
    }

    static func views(hourly: [Int: Tally], daily: [Double: Tally], calendar base: Calendar) -> [PeriodView] {
        var cal = base
        cal.firstWeekday = 2; cal.minimumDaysInFirstWeek = 4   // 월요일에 시작하는 주
        var out = [view("hour", L("시간대", "Hour"), (0..<24).map { (L("\($0)시", "\($0)"), L("\($0)시", "\($0):00"), hourly[$0]) })]
        guard let last = daily.keys.max(), let first = daily.keys.min() else { return out }

        // (단위, 최소 칸, 최대 칸). 기록이 적어도 최소 칸은 비워서 보여 준다.
        let units: [(String, String, Calendar.Component, Int, Int)] =
            [("day", L("일", "Day"), .day, 7, 31), ("week", L("주", "Week"), .weekOfYear, 4, 26), ("month", L("월", "Month"), .month, 3, 12)]
        for (key, title, unit, lo, hi) in units {
            func start(_ d: Date) -> Date { cal.dateInterval(of: unit, for: d)!.start }
            var merged: [Date: Tally] = [:]
            for (d, t) in daily { merged[start(Date(timeIntervalSince1970: d)), default: Tally()].add(t) }
            let oldest = start(Date(timeIntervalSince1970: first))
            var cols: [(String, String, Tally?)] = []
            var d = start(Date(timeIntervalSince1970: last))
            while cols.count < lo || (cols.count < hi && d >= oldest) {
                let c = cal.dateComponents([.year, .month, .day, .weekday], from: d)
                let md = "\(c.month!)/\(c.day!)"
                switch unit {
                case .day: cols.append((md, "\(md) (\((isKorean ? ["일", "월", "화", "수", "목", "금", "토"] : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])[c.weekday! - 1]))", merged[d]))
                case .weekOfYear:
                    let e = cal.dateComponents([.month, .day], from: cal.date(byAdding: .day, value: 6, to: d)!)
                    cols.append((md, "\(md)~\(e.month!)/\(e.day!)", merged[d]))
                default:
                    let en = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][c.month! - 1]
                    cols.append((L("\(c.month!)월", en), L("\(c.year!)년 \(c.month!)월", "\(en) \(c.year!)"), merged[d]))
                }
                d = start(cal.date(byAdding: unit, value: -1, to: d)!)
            }
            out.append(view(key, title, cols.reversed()))
        }
        return out
    }

    private static func view(_ key: String, _ title: String, _ cols: [(String, String, Tally?)]) -> PeriodView {
        let ts = cols.map { $0.2 ?? Tally() }
        func per(_ v: Double, _ t: Tally) -> Double { t.sec > 0 ? v / t.sec : 0 }
        var total: [String: [Double]] = [:]
        for t in ts { for (n, v) in t.apps { for i in 0..<3 { total[n, default: [0, 0, 0]][i] += v[i] } } }
        // 세 지표 각각의 상위 12개 앱을 남긴다.
        var keep = Set<String>()
        for i in 0..<3 { keep.formUnion(total.sorted { $0.value[i] > $1.value[i] }.prefix(12).map(\.key)) }
        return PeriodView(key: key, title: title,
            columns: zip(cols, ts).map { c, t in
                Column(label: c.0, full: c.1, hours: t.sec / 3600, cpu: per(t.cpu, t), gpu: per(t.gpu, t),
                       memMB: per(t.memMB, t), demandGB: per(t.demandMB, t) / 1024,
                       shortShare: per(t.short, t), episodes: t.episodes)
            },
            apps: keep.sorted().map { n in
                func s(_ i: Int) -> [Double] { ts.map { per($0.apps[n]?[i] ?? 0, $0) } }
                return ViewApp(name: n, cpu: s(0), gpu: s(1), memMB: s(2))
            })
    }
}
