import Foundation

/// 사람이 읽는 문구. 한국어 문구가 곧 이름표이고, 다른 말은 Words/Localizable.xcstrings에서 찾는다.
/// Text("…")나 Button("…")처럼 SwiftUI가 바로 받는 문구는 스스로 찾으므로 감싸지 않는다. String으로 건네는 문구만 감싼다.
/// 끼워 넣은 수에 자릿점이 붙지 않게 적는 방법을 고정한다(1920 × 1080). 소수는 자리가 늘어나므로 String(format:)으로 먼저 적어 넣는다.
/// 빠진 문구는 Release/words.py가 찾는다.
/// 한국어로는 같은 말이 다른 말에서는 갈릴 때 "굵게‖선"처럼 뒤에 뜻을 적는다. 앱에 넣는 번역 파일을 만들 때 ‖부터 떼므로 화면에는 보이지 않는다.
func L(_ words: String.LocalizationValue) -> String { String(localized: words, locale: plain) }
/// 지금 보여 주는 말이 아닌 다른 말로 찾는다.
func L(_ words: String.LocalizationValue, in tongue: String) -> String {
    String(localized: words, bundle: Bundle.main.path(forResource: tongue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main, locale: plain)
}
private let plain = Locale(identifier: "en_US_POSIX")

extension Locale {
    /// 앱이 지금 보여 주는 말. 문구 사이에 넣는 날짜와 시각을 같은 말로 적는다. Mac의 지역 설정을 쓰면 한국어 문구에 영어 날짜가 섞일 수 있다.
    /// 24시간제로 볼지는 Mac에서 고른 것을 따른다.
    static let words = words(Bundle.main.preferredLocalizations.first ?? "ko", hours: Locale.current.hourCycle)
    static func words(_ tongue: String, hours: HourCycle) -> Locale { var c = Components(identifier: tongue); c.hourCycle = hours; return Locale(components: c) }
}
