import Foundation

/// GitHub에 최신 릴리스 번호만 물어본다. 기록이나 맥 정보는 보내지 않는다.
enum Updater {
    static let latestURL = URL(string: "https://api.github.com/repos/hbj9807/mac-fit/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/hbj9807/mac-fit/releases/latest")!

    /// 이 앱의 번호. "1.0.0"
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    struct Release { let version: String; let page: URL }

    /// "v1.2.10"과 "1.2.9"처럼 자리마다 숫자로 비교한다. 빈 자리는 0으로 본다.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// GitHub 응답에서 번호와 페이지를 꺼낸다. 초안·미리보기 릴리스는 무시한다.
    static func parse(_ data: Data) -> Release? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = o["tag_name"] as? String, !tag.isEmpty,
              (o["draft"] as? Bool) != true, (o["prerelease"] as? Bool) != true else { return nil }
        let page = (o["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
        guard page.host == "github.com" else { return nil }
        return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), page: page)
    }

    static func fetch(_ done: @escaping (Result<Release, Error>) -> Void) {
        var r = URLRequest(url: latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("MacFit/\(current)", forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.ephemeral          // 쿠키·캐시를 남기지 않는다
        URLSession(configuration: cfg).dataTask(with: r) { data, resp, err in
            if let err { return done(.failure(err)) }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200, let data, let rel = parse(data) else {
                return done(.failure(NSError(domain: "MacFit", code: code,
                                             userInfo: [NSLocalizedDescriptionKey: "GitHub HTTP \(code)"])))
            }
            done(.success(rel))
        }.resume()
    }
}
