import Foundation

/// 화면 언어. 첫 번째 선호 언어가 한국어이거나 지역이 한국이면 한국어, 아니면 영어.
/// 영어로 쓰지만 지역이 한국인 맥(en-KR)도 한국어로 본다. MACFIT_LANG=ko|en으로 바꿀 수 있다.
var isKorean: Bool = {
    if let v = ProcessInfo.processInfo.environment["MACFIT_LANG"] { return v == "ko" }
    let first = Locale.preferredLanguages.first ?? "ko"
    return first.hasPrefix("ko") || first.hasSuffix("-KR") || Locale.current.region?.identifier == "KR"
}()

func L(_ ko: String, _ en: String) -> String { isKorean ? ko : en }

/// 기록에는 묶음 이름이 한국어로 저장된다. 화면에 보일 때만 바꾼다.
func appLabel(_ n: String) -> String {
    if isKorean { return n }
    return ["화면 표시(WindowServer)": "Display (WindowServer)", "Spotlight 색인": "Spotlight indexing",
            "macOS 시스템": "macOS system"][n] ?? n
}
