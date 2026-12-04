import Foundation
import SQLite3

/// 30초마다 한 줄씩 쌓이는 시스템 전체 상태. 비율은 모두 0~100.
struct Sample {
    var ts: Double = 0            // 유닉스 시각(초)
    var dt: Double = 30           // 이 샘플이 대표하는 시간(초)
    var cpu: Double = 0           // 전체 코어 대비 사용률
    var gpu: Double = 0
    var memUsedMB: Double = 0     // 활성 상태 보기의 "사용된 메모리"와 같은 계산
    var memDemandMB: Double = 0   // 압축과 스왑을 풀었을 때 필요한 RAM
    var swapUsedMB: Double = 0
    var swapMBps: Double = 0      // 스왑 입출력 속도
    var pressure: Int = 1         // 1 정상, 2 경고, 4 위험
    var thermal: Int = 0          // 0 정상, 1 약간, 2 심각, 3 위험
    var lowPower: Bool = false
    var present: Bool = true      // 사용자가 쓰는 중이었는지
    var diskUsedGB: Double = 0
    var front: String = ""
    var frontHot: Double = -1     // 앞에 띄운 앱에서 가장 바쁜 작업이 코어 하나를 쓴 비율. -1은 재지 않은 기록
}

struct AppSample {
    var ts: Double
    var name: String
    var cpu: Double   // 전체 코어 대비 %
    var gpu: Double   // GPU 시간 점유 %
    var memMB: Double
}

final class Store {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Store.error("DB를 열 수 없음: \(path)") }
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA synchronous=NORMAL")
        try exec("""
        CREATE TABLE IF NOT EXISTS sample(ts REAL PRIMARY KEY, dt REAL, cpu REAL, gpu REAL, mem_used REAL,
          mem_demand REAL, swap_used REAL, swap_mbps REAL, pressure INT, thermal INT, low_power INT,
          present INT, disk_used REAL, front TEXT, front_hot REAL);
        CREATE TABLE IF NOT EXISTS app(ts REAL, name TEXT, cpu REAL, gpu REAL, mem REAL);
        CREATE TABLE IF NOT EXISTS day(day REAL PRIMARY KEY, json TEXT);
        CREATE INDEX IF NOT EXISTS app_ts ON app(ts);
        """)
        // 1.3 이하에서 만든 기록에는 front_hot 열이 없다.
        var has = false
        try query("SELECT COUNT(*) FROM pragma_table_info('sample') WHERE name='front_hot'") { has = sqlite3_column_int($0, 0) > 0 }
        if !has { try exec("ALTER TABLE sample ADD COLUMN front_hot REAL") }
    }
    deinit { sqlite3_close(db) }

    static func error(_ m: String) -> NSError {
        NSError(domain: "MacFit", code: 1, userInfo: [NSLocalizedDescriptionKey: m])
    }
    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw Store.error(String(cString: sqlite3_errmsg(db)))
        }
    }
    private func run(_ sql: String, _ args: [Any]) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            throw Store.error(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let d as Double: sqlite3_bind_double(st, n, d)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let s as String: sqlite3_bind_text(st, n, s, -1, Store.transient)
            default: throw Store.error("지원하지 않는 값")
            }
        }
        guard sqlite3_step(st) == SQLITE_DONE else { throw Store.error(String(cString: sqlite3_errmsg(db))) }
    }
    private func query(_ sql: String, _ row: (OpaquePointer) -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let s = st else {
            throw Store.error(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(s) }
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { return }
            guard rc == SQLITE_ROW else { throw Store.error(String(cString: sqlite3_errmsg(db))) }
            row(s)
        }
    }

    func insert(_ batch: [(Sample, [AppSample])]) throws {
        try exec("BEGIN")
        do {
            for (s, apps) in batch {
                try run("INSERT OR REPLACE INTO sample VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                        [s.ts, s.dt, s.cpu, s.gpu, s.memUsedMB, s.memDemandMB, s.swapUsedMB, s.swapMBps,
                         s.pressure, s.thermal, s.lowPower ? 1 : 0, s.present ? 1 : 0, s.diskUsedGB, s.front, s.frontHot])
                for a in apps {
                    try run("INSERT INTO app VALUES(?,?,?,?,?)", [a.ts, a.name, a.cpu, a.gpu, a.memMB])
                }
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
    /// 90일이 지난 상세 기록은 하루치 합계로 줄인다. 날짜 중간에서 자르지 않는다.
    func compact(now: Double, calendar: Calendar = .current) throws {
        let cut = calendar.startOfDay(for: Date(timeIntervalSince1970: now - 90 * 86400)).timeIntervalSince1970
        let old = try samples(before: cut)
        guard !old.isEmpty else { return }
        let days = Periods.daily(samples: old, apps: try apps(before: cut), calendar: calendar)
        try exec("BEGIN")
        do {
            for (d, t) in days {
                try run("INSERT OR REPLACE INTO day VALUES(?,?)",
                        [d, String(decoding: try JSONEncoder().encode(t), as: UTF8.self)])
            }
            for t in ["sample", "app"] { try run("DELETE FROM \(t) WHERE ts < ?", [cut]) }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
    }
    func oldDays() throws -> [Double: Tally] {
        var out: [Double: Tally] = [:]
        try query("SELECT day,json FROM day") { s in
            guard let c = sqlite3_column_text(s, 1),
                  let t = try? JSONDecoder().decode(Tally.self, from: Data(String(cString: c).utf8)) else { return }
            out[sqlite3_column_double(s, 0)] = t
        }
        return out
    }
    /// 실제로 쓴 시간과 날짜 수. 결과 준비 여부를 가볍게 확인할 때 쓴다.
    func progress() throws -> (hours: Double, days: Int) {
        var r = (hours: 0.0, days: 0)
        try query("""
        SELECT COALESCE(SUM(dt),0)/3600, COUNT(DISTINCT date(ts,'unixepoch','localtime')) FROM sample WHERE present=1
        """) { r = (sqlite3_column_double($0, 0), Int(sqlite3_column_int64($0, 1))) }
        return r
    }
    func wipe() throws {
        for t in ["sample", "app", "day"] { try run("DELETE FROM \(t)", []) }
        try exec("VACUUM")
        try flushLog()
    }
    func flushLog() throws { try exec("PRAGMA wal_checkpoint(TRUNCATE)") }

    func samples(before: Double = 1e12) throws -> [Sample] {
        var out: [Sample] = []
        try query("SELECT * FROM sample WHERE ts < \(before) ORDER BY ts") { s in
            func d(_ i: Int32) -> Double { sqlite3_column_double(s, i) }
            func n(_ i: Int32) -> Int { Int(sqlite3_column_int64(s, i)) }
            out.append(Sample(ts: d(0), dt: d(1), cpu: d(2), gpu: d(3), memUsedMB: d(4), memDemandMB: d(5),
                              swapUsedMB: d(6), swapMBps: d(7), pressure: n(8), thermal: n(9),
                              lowPower: n(10) == 1, present: n(11) == 1, diskUsedGB: d(12),
                              front: sqlite3_column_text(s, 13).map { String(cString: $0) } ?? "",
                              frontHot: sqlite3_column_type(s, 14) == SQLITE_NULL ? -1 : d(14)))
        }
        return out
    }
    func apps(before: Double = 1e12) throws -> [AppSample] {
        var out: [AppSample] = []
        try query("SELECT ts,name,cpu,gpu,mem FROM app WHERE ts < \(before) ORDER BY ts") { s in
            out.append(AppSample(ts: sqlite3_column_double(s, 0),
                                 name: sqlite3_column_text(s, 1).map { String(cString: $0) } ?? "",
                                 cpu: sqlite3_column_double(s, 2), gpu: sqlite3_column_double(s, 3),
                                 memMB: sqlite3_column_double(s, 4)))
        }
        return out
    }
}
