import Foundation

// 가상 데이터로 판정 로직을 확인한다. 인자로 폴더를 주면 예시 리포트도 만든다.
isKorean = true   // 판정 문장은 한국어 기준으로 시험한다
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failed += 1 } }

struct Gen {
    var days = 7, demandGB = 12.0, tight = 0.0, cpu = 0.0, gpu = 0.0, hot = 0.0, disk = 200.0, runaway = false, cleanupDay = Int.max, core = -1.0, diskPerDay = 0.0
    func make() -> ([Sample], [AppSample]) {
        var ss: [Sample] = [], aa: [AppSample] = []
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000)).timeIntervalSince1970
        var i = 0
        for d in 0..<days { for k in 0..<(8 * 120) {
            let ts = start + Double(d) * 86400 + 13 * 3600 + Double(k) * 30
            let r = Double(i / 20 * 7919 % 10000) / 10000; i += 1   // 10분씩 같은 상태
            var s = Sample(); s.ts = ts
            s.cpu = r < cpu ? 93 : 12 + 20 * r
            s.gpu = r < gpu ? 95 : 8 + 15 * r
            if core >= 0 { s.frontHot = r < core ? 99 : 20 }
            s.thermal = r < hot ? 2 : 0
            let cleaned = d >= cleanupDay
            s.pressure = r < (cleaned ? tight / 4 : tight) ? 2 : 1
            s.memDemandMB = (demandGB + 2 * r - 1 - (cleaned ? 3 : 0)) * 1024; s.memUsedMB = min(14, demandGB) * 1024
            s.diskUsedGB = disk + diskPerDay * Double(d); s.front = k % 960 < 600 ? "Google Chrome" : "Figma"
            ss.append(s)
            // 실제 수집처럼 앱마다 한 줄만 넣는다.
            var now = [AppSample(ts: ts, name: "Google Chrome", cpu: 4, gpu: 3, memMB: (cleaned ? 1900 : 4200) + 500 * r),
                       AppSample(ts: ts, name: "Figma", cpu: 3, gpu: 6, memMB: 1800),
                       AppSample(ts: ts, name: "KakaoTalk", cpu: 0.6, gpu: 0, memMB: 420)]
            if runaway { now.append(AppSample(ts: ts, name: "SyncHelper", cpu: 0, gpu: 0, memMB: 300)) }
            let h = now.firstIndex { $0.name == (runaway ? "SyncHelper" : s.front) }!
            now[h].cpu += s.cpu - 8; now[h].gpu += max(0, s.gpu - 10)
            aa += now
        } }
        return (ss, aa)
    }
    func report() -> Report {
        let (s, a) = make()
        return Advisor.report(samples: s, apps: a, machine: L("예시 데이터", "Sample data") + " · Apple M4 · RAM 16GB",
                              ramGB: 16, cores: 10, diskGB: 494)!
    }
}
func spec(_ r: Report, _ k: String) -> String { r.specs.first { $0.label == k }!.value }
func level(_ r: Report, _ k: String) -> Level { r.verdicts.first { $0.key == k }!.level }

print("리포트 앱 이름 번역")
do {
    let originalLanguage = isKorean
    defer { isKorean = originalLanguage }

    for (name, english) in [("화면 표시(WindowServer)", "Display (WindowServer)"),
                            ("Spotlight 색인", "Spotlight indexing"),
                            ("macOS 시스템", "macOS system"),
                            ("목록에 없는 앱", "목록에 없는 앱")] {
        isKorean = true
        check(appLabel(name) == name, "한국어 원문 유지: \(name)")
        isKorean = false
        check(appLabel(name) == english, "영어 표시: \(name) → \(english)")
    }
}

print("가벼운 사용")
var r = Gen().report()
check(spec(r, "RAM") == "16GB" && spec(r, "칩") == "기본 칩" && spec(r, "냉각") == "팬 없어도 됨", "지금 사양 유지")
check(r.headline == "지금 사양으로 충분합니다", "제목")
check(abs(r.activeHours - 56) < 0.1 && r.activeDays == 7, "기록 시간 계산")
check(abs(r.demandBuckets.reduce(0) { $0 + $1.share } - 1) < 1e-6, "RAM 구간 합이 100%")

check(r.episodeCount == 0, "부족한 순간 없음")
r = Gen(demandGB: 19).report()
check(level(r, "ram") == .ok && spec(r, "RAM") == "24GB" && r.headline.hasPrefix("지금도 쓸 만합니다"), "버티지만 여유가 적으면 새로 살 때만 24GB")

print("저장 공간 추세")
r = Gen(days: 21, disk: 200, diskPerDay: 0.2).report()
check(spec(r, "저장 공간") == "512GB 이상", "하루 0.2GB면 3년 뒤 약 420GB라 512GB")
r = Gen(days: 21, disk: 200, diskPerDay: 0.6).report()
check(spec(r, "저장 공간") == "1TB 이상", "하루 0.6GB면 3년 뒤 약 860GB라 1TB")
check(r.verdicts.first { $0.key == "disk" }!.plain.contains("1년에 약 219GB"), "증가량 문장")
r = Gen(days: 10, disk: 200, diskPerDay: 0.6).report()
check(spec(r, "저장 공간") == "512GB 이상" && r.verdicts.first { $0.key == "disk" }!.plain.contains("참고만"), "2주 미만이면 추천에 반영 안 함")
r = Gen(days: 21, disk: 200, diskPerDay: -1).report()
check(spec(r, "저장 공간") == "512GB 이상" && r.verdicts.first { $0.key == "disk" }!.plain.contains("줄었습니다"), "줄어들면 무시")
check(Gen(days: 4, diskPerDay: 1).report().verdicts.first { $0.key == "disk" }!.plain.contains("1년") == false, "기록 4일이면 추세 없음")

print("바깥 링크")
let lk = Data(#"{"donate":{"url":"https://example.com/x</script>","label":"응원"},"shop":{"air":"https://link.coupang.com/a/x"}}"#.utf8)
let page = try ReportPage.html(Gen().report(), template: "<script>const L=/*LINKS*/null;</script>", links: lk)
check(!page.contains("x</script>") && page.contains("https://link.coupang.com/a/x"), "링크를 안전하게 넣음")
check(try ReportPage.html(nil, template: "/*LINKS*/null", links: Data("깨진".utf8)) == "null", "깨진 links.json은 무시")

print("영어")
isKorean = false
r = Gen(days: 21, demandGB: 22, tight: 0.12, diskPerDay: 0.6).report()
let enText = ([r.headline] + r.specs.flatMap { [$0.label, $0.value, $0.why, $0.now] }
    + r.verdicts.flatMap { [$0.title, $0.question, $0.plain, $0.evidence, $0.advice] } + r.fixes
    + r.views.flatMap { [$0.title] + $0.columns.flatMap { [$0.label, $0.full] } }).joined(separator: " ")
check(!enText.contains { ("가"..."힣").contains($0) }, "영어 리포트에 한국어 없음")
check(r.headline == "Your next MacBook: 32GB RAM", "영어 제목: \(r.headline)")
isKorean = true

print("업데이트 확인")
check(Updater.isNewer("1.0.1", than: "1.0.0") && Updater.isNewer("v1.10.0", than: "1.9.9") && Updater.isNewer("2", than: "1.99.99"), "더 높은 번호를 새 버전으로 본다")
check(!Updater.isNewer("1.0.0", than: "1.0.0") && !Updater.isNewer("v1.0", than: "1.0.0") && !Updater.isNewer("1.0.0", than: "1.0.1"), "같거나 낮은 번호는 무시한다")
check(Updater.parse(Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/hbj9807/mac-fit/releases/tag/v1.2.0"}"#.utf8))?.version == "1.2.0", "GitHub 응답에서 번호를 꺼낸다")
check(Updater.parse(Data(#"{"tag_name":"v9.0.0","prerelease":true}"#.utf8)) == nil, "미리보기 릴리스는 알리지 않는다")
check(Updater.parse(Data(#"{"tag_name":"v9.0.0","html_url":"https://evil.example/x"}"#.utf8)) == nil, "GitHub 바깥 주소는 열지 않는다")
check(Updater.parse(Data("not json".utf8)) == nil, "깨진 응답은 무시한다")

print("RAM 부족")
r = Gen(demandGB: 22, tight: 0.12).report()
check(level(r, "ram") == .bad && spec(r, "RAM") == "32GB", "22GB 필요하면 32GB")
check(spec(r, "칩") == "기본 칩", "칩은 올리지 않음")
r = Gen(demandGB: 15, tight: 0.02).report()
check(level(r, "ram") == .warn && spec(r, "RAM") == "24GB", "가끔 빠듯하면 한 단계 위")

print("CPU 포화")
r = Gen(cpu: 0.15).report()
check(level(r, "cpu") == .bad && spec(r, "칩").hasPrefix("상위"), "직접 쓰는 앱이면 상위 칩")
r = Gen(cpu: 0.15, runaway: true).report()
check(spec(r, "칩") == "기본 칩" && r.fixes.contains { $0.hasPrefix("SyncHelper") }, "백그라운드 앱이면 앱부터 점검")
r = Gen(cpu: 0.15, hot: 0.15).report()
check(spec(r, "냉각") == "팬 있는 모델" && spec(r, "칩") == "기본 칩", "발열 동반이면 냉각 우선")

print("코어 하나")
r = Gen(core: 0.15).report()
check(level(r, "core") == .bad && r.need.newer && !r.need.better, "자주 꽉 차면 최신 세대, 상위 칩은 아님")
check(r.headline == "다음 맥북은 RAM 16GB, 최신 세대 칩을 권합니다" && spec(r, "칩") == "최신 세대 기본 칩", "제목과 권장 칩")
check(r.episodes.first?.cause == "코어 하나", "느려진 순간에도 표시")
r = Gen(core: 0.05).report()
check(level(r, "core") == .warn && !r.need.newer, "가끔이면 권장 사양은 그대로")
check(level(Gen(core: 0).report(), "core") == .ok && !Gen().report().verdicts.contains { $0.key == "core" }, "괜찮은 경우와 재지 않은 옛 기록")
r = Gen(cpu: 0.15, core: 0.15).report()
check(level(r, "core") == .ok && r.need.better && !r.need.newer, "모든 코어가 바쁘면 코어 수 문제")
do {
    let y = Process(); y.executableURL = URL(fileURLWithPath: "/usr/bin/yes"); y.standardOutput = FileHandle.nullDevice
    try y.run(); sleep(1)
    let a = Collector.threadSeconds(y.processIdentifier)!, t0 = Date(); sleep(2)
    let b = Collector.threadSeconds(y.processIdentifier)!, dt = Date().timeIntervalSince(t0); y.terminate()
    let top = b.map { $0.value - (a[$0.key] ?? 0) }.max()! / dt
    check(top > 0.8 && top < 1.1, String(format: "실제 측정: 코어 하나를 꽉 채운 프로그램 %.0f%%", top * 100))
}

print("쉬운 설명")
check(Advisor.perDay(0.12) == "하루 8시간 쓴다면 약 58분입니다." && Advisor.perDay(0.25).contains("2.0시간") && Advisor.perDay(0.001).contains("1분도"), "비율을 하루 시간으로")
r = Gen(demandGB: 22, tight: 0.12).report()
check(r.verdicts[0].plain.hasPrefix("자주 버거워합니다. 하루 8시간 쓴다면 약 5") && r.specs[0].now == "지금 16GB보다 크게", "RAM 부족 문장")
check(Gen(demandGB: 19).report().verdicts[0].plain.contains("여유가 많지 않"), "버티지만 여유 적은 문장")
check(Gen(cpu: 0.15, runaway: true).report().verdicts.first { $0.key == "cpu" }!.plain.hasPrefix("SyncHelper"), "앱 하나가 원인인 문장")

print("느려진 순간 자동 감지")
func seq(_ bad: Set<Int>, _ set: (inout Sample) -> Void) -> [Episode] {
    let ss = (0..<60).map { i -> Sample in
        var s = Sample(); s.ts = 1_790_000_000 + Double(i) * 30; s.cpu = 20; if bad.contains(i) { set(&s) }; return s
    }
    let apps = ss.flatMap { [AppSample(ts: $0.ts, name: "Chrome", cpu: 1, gpu: 0, memMB: 5000),
                             AppSample(ts: $0.ts, name: "Export", cpu: 60, gpu: 0, memMB: 300)] }
    return Advisor.episodes(ss, appsAt: Dictionary(grouping: apps, by: \.ts))
}
check(seq([5]) { $0.cpu = 95 }.isEmpty, "30초짜리 순간 부하는 무시")
var e = seq([5, 6, 7, 9, 40, 41]) { $0.cpu = 95 }
check(e.count == 2 && e[0].minutes == 2.5 && e[0].cause == "CPU" && e[0].topApps.first == "Export", "가까운 구간은 합치고 먼 구간은 나눔")
e = seq([5, 6]) { $0.pressure = 2 }
check(e.count == 1 && e[0].cause == "RAM" && e[0].topApps.first == "Chrome", "RAM 부족은 RAM 많이 쓰는 앱을 표시")
e = seq([5, 6]) { $0.cpu = 95; $0.thermal = 2 }
check(e.first?.cause == "CPU + 발열", "원인이 겹치면 함께 표시")

print("GPU, 저장 공간, 기록 부족")
check(level(Gen(gpu: 0.2).report(), "gpu") == .bad, "GPU 포화")
r = Gen(disk: 460).report()
check(level(r, "disk") == .bad && spec(r, "저장 공간") == "1TB 이상", "460GB 사용이면 1TB")
check(!Gen(days: 2).report().confident, "이틀 기록은 임시 결과")
check(Advisor.report(samples: [], apps: [], machine: "", ramGB: 16, cores: 10, diskGB: 494) == nil, "빈 기록")

print("수집 도우미")
check(Collector.cpuSeconds("123:45.50") == 7425.5 && Collector.cpuSeconds("1-02:03:04") == 93784, "CPU 시간 해석")
check(Collector.appName(path: "/Applications/Google Chrome.app/Contents/Frameworks/X/Google Chrome Helper.app/Contents/MacOS/H") == "Google Chrome", "보조 프로세스 묶기")
check(Collector.appName(path: "/usr/bin/ssh") == nil, "앱이 아닌 프로그램")

check(Collector.megabytes("888M+") == 888 && Collector.megabytes("2048K") == 2 && Collector.megabytes("PID") == nil, "top 메모리 해석")

print("일, 주, 월")
do {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
    func day(_ y: Int, _ m: Int, _ d: Int) -> Double { cal.date(from: DateComponents(year: y, month: m, day: d))!.timeIntervalSince1970 }
    func t(_ h: Double, _ cpu: Double) -> Tally {
        var x = Tally(); x.sec = h * 3600; x.cpu = cpu * x.sec; x.episodes = 1; x.apps = ["A": [cpu * x.sec, 0, 100 * x.sec]]; return x
    }
    // 2026-11-29는 일요일, 11-30은 월요일
    let v = Periods.views(hourly: [:], daily: [day(2026, 11, 29): t(1, 10), day(2026, 11, 30): t(1, 20), day(2026, 12, 1): t(3, 40)], calendar: cal)
    check(v.map(\.key) == ["hour", "day", "week", "month"] && v.map(\.columns.count) == [24, 7, 4, 3], "보기 4종과 최소 칸 수")
    let w = v[2].columns, mo = v[3].columns
    check(w[3].full == "11/30~12/6" && w[3].hours == 4 && w[3].cpu == 35 && w[2].hours == 1, "월요일 시작, 사용 시간으로 가중 평균")
    check(mo.map(\.label) == ["10월", "11월", "12월"] && mo[1].hours == 2 && mo[1].cpu == 15 && mo[1].episodes == 2 && mo[0].hours == 0, "월 합계와 빈 달")
    check(v[3].apps[0].cpu == [0, 15, 40], "앱별 값도 같은 방식")
    var many: [Double: Tally] = [:]
    for i in 0..<400 { many[cal.date(byAdding: .day, value: i, to: Date(timeIntervalSince1970: day(2025, 11, 1)))!.timeIntervalSince1970] = t(1, 10) }
    check(Periods.views(hourly: [:], daily: many, calendar: cal).map(\.columns.count) == [24, 31, 26, 12], "최대 칸 수")
    let g = Gen(demandGB: 22, tight: 0.12).report()
    check(g.views.allSatisfy { abs($0.columns.reduce(0) { $0 + $1.hours } - 56) < 0.1 && $0.columns.reduce(0) { $0 + $1.episodes } == g.episodeCount }, "네 보기의 사용 시간과 횟수가 일치")
}

print("구매 기준")
r = Gen(demandGB: 19).report()
check(r.need.ramGB == 24 && r.need.minRamGB == 16, "버티는 경우 최소 16GB, 권장 24GB")
r = Gen(demandGB: 22, tight: 0.12).report()
check(r.need.ramGB == 32 && r.need.minRamGB == 32, "부족한 경우 최소도 권장값")
check(!Advisor.ready(hours: 19.9, days: 9) && !Advisor.ready(hours: 50, days: 4) && Advisor.ready(hours: 20, days: 5), "결과 준비 조건")

print("저장소")
let tmp = NSTemporaryDirectory() + "macfit-\(UUID().uuidString).db"
let st = try Store(path: tmp)
let (s, a) = Gen(days: 1).make()
try st.insert([(s[0], a.filter { $0.ts == s[0].ts }), (s[1], [])])
let back = try st.samples()
check(back.count == 2 && back[0].cpu == s[0].cpu && back[0].front == s[0].front, "쓰고 다시 읽기")
check(try st.apps().count == 3, "앱 기록")
do {    // 1.3에서 만든 기록 파일
    let p = NSTemporaryDirectory() + "macfit-old.db"; try? FileManager.default.removeItem(atPath: p)
    let q = Process(); q.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    q.arguments = [p, "CREATE TABLE sample(ts REAL PRIMARY KEY, dt REAL, cpu REAL, gpu REAL, mem_used REAL, mem_demand REAL, swap_used REAL, swap_mbps REAL, pressure INT, thermal INT, low_power INT, present INT, disk_used REAL, front TEXT); INSERT INTO sample VALUES(1,30,5,0,0,0,0,0,1,0,0,1,1,'A');"]
    try q.run(); q.waitUntilExit()
    let o = try Store(path: p); var n = s[0]; n.frontHot = 42; try o.insert([(n, [])])
    let x = try Store(path: p).samples()
    check(x.count == 2 && x[0].frontHot == -1 && x[0].front == "A" && x[1].frontHot == 42, "옛 기록을 이어서 씀")
    for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: p + e) }
}
let pg = try st.progress()
check(abs(pg.hours - 60.0 / 3600) < 1e-9 && pg.days == 1, "기록 진행 계산")
let dayStart = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: s[0].ts)).timeIntervalSince1970
try st.compact(now: s[0].ts + 89 * 86400)
check(try st.samples().count == 2 && st.oldDays().isEmpty, "90일 안의 기록은 그대로")
try st.compact(now: s[0].ts + 92 * 86400)
let od = try st.oldDays()
check(try st.samples().isEmpty && st.apps().isEmpty && od.count == 1, "90일 지난 기록은 하루 합계로 줄임")
check(abs((od[dayStart]?.sec ?? 0) - 60) < 1e-6 && od[dayStart]?.apps["Figma"] != nil, "줄인 뒤에도 시간과 앱이 남음")
try st.compact(now: s[0].ts + 93 * 86400)
check(try st.oldDays().count == 1, "다시 줄여도 유지")
try st.wipe()
check(try st.oldDays().isEmpty, "모두 지우기")
for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: tmp + e) }

if CommandLine.arguments.contains("perf") {
    // 하루 8시간씩 90일, 앱 12개를 채워 파일 크기와 리포트 시간을 잰다.
    let p = NSTemporaryDirectory() + "macfit-perf.db"; let ps = try Store(path: p)
    for d in 0..<90 {
        try ps.insert((0..<960).map { k in
            var x = s[k]; x.ts += Double(d) * 86400
            return (x, (0..<12).map { AppSample(ts: x.ts, name: "Application \($0)", cpu: 1.234, gpu: 0.5, memMB: 300.25) })
        })
    }
    try ps.flushLog()
    print("90일 파일 \((try FileManager.default.attributesOfItem(atPath: p)[.size] as! Int) / 1_000_000)MB")
    let t0 = Date()
    _ = Advisor.report(samples: try ps.samples(), apps: try ps.apps(), machine: "", ramGB: 16, cores: 10, diskGB: 494)
    print(String(format: "리포트 %.1f초", Date().timeIntervalSince(t0)))
    for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: p + e) }
    exit(0)
}
if CommandLine.arguments.count > 1 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let tpl = try String(contentsOf: URL(fileURLWithPath: "Resources/report.html"), encoding: .utf8)
    let demo = Data(#"{"donate":{"url":"https://example.com/donate","label":"커피 한 잔으로 응원하기","labelEn":"Buy me a coffee"},"shop":{"air":{"13인치":"https://example.com/air13","15인치":"https://example.com/air15"},"pro":{"14인치":"https://example.com/pro14","16인치":"https://example.com/pro16"},"button":"쿠팡에서 보기","disclosure":"이 게시물은 쿠팡 파트너스 활동의 일환으로, 이에 따른 일정액의 수수료를 제공받습니다."}}"#.utf8)
    for (ko, name) in [(true, "sample.html"), (false, "sample_en.html")] {
        isKorean = ko
        try ReportPage.html(Gen(days: 80, demandGB: 22, tight: 0.12, cpu: 0.03, cleanupDay: 74, core: 0.06, diskPerDay: 0.4).report(), template: tpl, version: "1.0.0", links: demo)
            .write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
print(failed == 0 ? "모두 통과" : "\(failed)건 실패"); exit(failed == 0 ? 0 : 1)
