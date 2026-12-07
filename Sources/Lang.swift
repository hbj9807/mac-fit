import Foundation

/// 화면 언어. 기본은 영어이고, 메뉴나 처음 동의 창에서 한국어를 고르면 그 값을 기억한다.
/// 리포트를 만드는 별도 프로세스도 같은 앱 설정을 읽는다. MACFIT_LANG=ko|en이 있으면 그것이 우선이다.
var isKorean: Bool = {
    if let v = ProcessInfo.processInfo.environment["MACFIT_LANG"] { return v == "ko" }
    return UserDefaults.standard.string(forKey: "lang") == "ko"
}()
func setLanguage(korean: Bool) {
    isKorean = korean
    UserDefaults.standard.set(korean ? "ko" : "en", forKey: "lang")
}

func L(_ ko: String, _ en: String) -> String { isKorean ? ko : en }

/// 기록에는 묶음 이름이 한국어로 저장된다. 화면에 보일 때만 바꾼다.
func appLabel(_ n: String) -> String {
    if isKorean { return n }
    return ["화면 표시(WindowServer)": "Display (WindowServer)", "Spotlight 색인": "Spotlight indexing",
            "macOS 시스템": "macOS system"][n] ?? n
}
