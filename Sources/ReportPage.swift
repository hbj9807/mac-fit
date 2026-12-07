import Foundation
import WebKit

enum ReportPage {
    /// links는 Resources/links.json 그대로. 읽을 수 없으면 바깥 링크 없이 만든다.
    static func html(_ r: Report?, template: String, version: String = "시험", links: Data? = nil) throws -> String {
        let e = JSONEncoder()
        // JSONEncoder는 "/"를 "\/"로 쓰므로 앱 이름에 </script>가 있어도 안전하다.
        let json = try r.map { String(decoding: try e.encode($0), as: UTF8.self) } ?? "null"
        return template.replacingOccurrences(of: "{{VERSION}}", with: version)
            .replacingOccurrences(of: "/*DATA*/null", with: json)
            .replacingOccurrences(of: "/*LINKS*/null", with: safeLinks(links))
            .replacingOccurrences(of: "/*LANG*/\"ko\"", with: isKorean ? "\"ko\"" : "\"en\"")
    }
    /// JSON으로 다시 써서 스크립트 안에 넣어도 안전하게 만든다.
    static func safeLinks(_ d: Data?) -> String {
        guard let d, let o = try? JSONSerialization.jsonObject(with: d),
              let out = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return "null" }
        return String(decoding: out, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
    }
}

/// 리포트를 모두 펼친 한 장짜리 PDF로 바꾼다. 휴대폰 미리보기는 HTML의 스크립트를 실행하지 않기 때문이다.
final class PDFMaker: NSObject, WKNavigationDelegate {
    private var web: WKWebView!
    private var out: URL!
    private var done: ((Error?) -> Void)!
    private var keep: PDFMaker?          // 끝날 때까지 자신을 붙잡아 둔다

    func make(from html: URL, to pdf: URL, done: @escaping (Error?) -> Void) {
        out = pdf; self.done = done; keep = self
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 1200), configuration: c)
        web.appearance = NSAppearance(named: .aqua)
        web.navigationDelegate = self
        web.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
    }
    private func finish(_ e: Error?) { web.navigationDelegate = nil; done(e); keep = nil }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        let js = "document.body.classList.add('pdf');document.querySelectorAll('details').forEach(d=>d.open=true);Math.ceil(document.documentElement.scrollHeight)"
        w.evaluateJavaScript(js) { h, e in
            guard let h = h as? Double, h > 0 else { return self.finish(e ?? Store.error("리포트 높이를 알 수 없음")) }
            w.frame.size.height = min(h, 14000)      // PDF 한 장의 최대 높이
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                w.createPDF { r in
                    do { try r.get().write(to: self.out); self.finish(nil) } catch { self.finish(error) }
                }
            }
        }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { finish(e) }
}
