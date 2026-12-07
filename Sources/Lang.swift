import Foundation

/// 화면 언어. 맥의 첫 번째 선호 언어가 한국어면 한국어, 아니면 영어. MACFIT_LANG=ko|en으로 바꿀 수 있다.
var isKorean: Bool = {
    if let v = ProcessInfo.processInfo.environment["MACFIT_LANG"] { return v == "ko" }
    return (Locale.preferredLanguages.first ?? "ko").hasPrefix("ko")
}()

func L(_ ko: String, _ en: String) -> String { isKorean ? ko : en }

/// 기록에는 묶음 이름이 한국어로 저장된다. 화면에 보일 때만 바꾼다.
func appLabel(_ n: String) -> String {
    if isKorean { return n }
    return ["화면 표시(WindowServer)": "Display (WindowServer)", "Spotlight 색인": "Spotlight indexing",
            "macOS 시스템": "macOS system"][n] ?? n
}
