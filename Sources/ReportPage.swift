import Foundation

enum ReportPage {
    static func html(_ r: Report?, template: String, version: String = "시험") throws -> String {
        let e = JSONEncoder()
        // JSONEncoder는 "/"를 "\/"로 쓰므로 앱 이름에 </script>가 있어도 안전하다.
        let json = try r.map { String(decoding: try e.encode($0), as: UTF8.self) } ?? "null"
        return template.replacingOccurrences(of: "{{VERSION}}", with: version)
            .replacingOccurrences(of: "/*DATA*/null", with: json)
    }
}
