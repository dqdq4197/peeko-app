@testable import PeekoCore
import Foundation

/// 문구를 코드에서 떼어 낸 뒤에도 화면에 보이는 글과 파일에 적는 값이 그대로인지 점검한다. 빠진 문구는 빌드할 때 Release/words.py가 찾는다.
@MainActor
enum WordsTest {
    static func run(check: (String, Bool, String) -> Void) {
        let w = 1920, name = "50% 새 창"
        check("끼워 넣은 수에 자릿점이 없음", L("\(w)×\(w * 10) \(name)") == "1920×19200 50% 새 창", L("\(w)×\(w * 10) \(name)"))
        check("초는 딱 떨어지면 소수점 없이", MovieModel.whole(20) == "20초" && MovieModel.whole(13.4) == "13.4초" && MovieModel.whole(65) == "1:05", "\(MovieModel.whole(20)) \(MovieModel.whole(13.4)) \(MovieModel.whole(65))")
        let at = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 15, minute: 4))!
        let time = [("ko", Locale.HourCycle.oneToTwelve), ("ko", .zeroToTwentyThree), ("en", .oneToTwelve), ("en", .zeroToTwentyThree)].map { at.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .words($0.0, hours: $0.1))).replacingOccurrences(of: "\u{202F}", with: " ") }
        check("시각은 앱이 보여 주는 말로, 24시간제는 Mac에서 고른 대로", time == ["오후 3:04", "15:04", "3:04 PM", "15:04"] && Locale.words.language.languageCode == .korean && Locale.words.hourCycle == Locale.current.hourCycle, "\(time)")
        check("Peeko에 든 효과음은 적어 둔 이름 대신 지금 말로", Effect(file: "tone-props-doorbell", name: "Doorbell", at: 1).title == "초인종" && Effect(file: "a.wav", name: "내 소리", at: 1).title == "내 소리", "")
        // 0.30.0까지 완성본과 다시 열 창에 적은 값이다. 바꾸면 예전 파일의 화질을 잊는다.
        let old = ["원본 화질", "작게", "아주 작게"].map { MovieExport.Quality(saved: $0) }
        check("예전 파일의 화질을 읽음", old == [.original, .small, .tiny], "\(old)")
        let now = MovieExport.Quality.allCases
        check("화질은 말과 상관없는 값으로 적음", now.map(\.rawValue) == ["original", "small", "tiny"] && now.allSatisfy { MovieExport.Quality(saved: $0.rawValue) == $0 } && MovieExport.Quality(saved: "x") == nil, "\(now.map(\.rawValue))")
        check("화질의 이름은 그대로", now.map(\.name) == ["원본 화질", "작게", "아주 작게"], "\(now.map(\.name))")

        let ko = Locale(identifier: "ko"), us = Locale(identifier: "en")
        let first = [Dictation.usual(["ko-KR"], shown: ko), Dictation.usual(["fr-CA"], shown: us), Dictation.usual(["it-IT", "ko-KR"], shown: us), Dictation.usual([], shown: ko)]
        check("받아쓰기는 Mac의 말로, 없으면 앱의 말로 시작", first == ["ko-KR", "fr-FR", "en-US", "ko-KR"], "\(first)")

        // 점검은 한국어로 돌지만 영어 번역도 앱에 든 그대로 꺼내 본다. 영어 화면의 폭은 selftest.sh가 막대 점검을 영어로 한 번 더 돌려 잰다.
        guard let en = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) else { check("영어 번역이 앱에 있음", false, ""); return }
        func E(_ w: String.LocalizationValue) -> String { String(localized: w, bundle: en, locale: Locale(identifier: "en_US_POSIX")) }
        check("영어에서 하나와 여럿을 가림", E("\(1)개를 복사했습니다") == "Copied 1 item" && E("\(1200)개를 복사했습니다") == "Copied 1200 items", E("\(1)개를 복사했습니다") + ", " + E("\(1200)개를 복사했습니다"))
        check("영어로 갈리는 말은 뜻에 맞게", E("굵게‖선") == "Thick" && E("굵게") == "Bold" && L("굵게‖선") == "굵게", "\(E("굵게‖선")) \(E("굵게")) \(L("굵게‖선"))")
        check("끼워 넣은 이름의 ‖는 그대로", L("\("가‖나") 창") == "가‖나 창", L("\("가‖나") 창"))
        let all = (en.path(forResource: "Localizable", ofType: "strings").flatMap { NSDictionary(contentsOfFile: $0) as? [String: String] }) ?? [:]
        let hangul = all.filter { $0.value.contains("‖") || $0.value.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }.map(\.value)
        check("영어 문구에 한글이나 뜻풀이가 남지 않음", all.count > 1500 && hangul.allSatisfy { !$0.contains("‖") } && hangul.count <= 3, "\(all.count) \(hangul.prefix(5))")
    }
}
