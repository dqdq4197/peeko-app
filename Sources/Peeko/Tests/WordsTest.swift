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
        let time = at.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .words))
        check("시각은 앱이 보여 주는 말로", time == "오후 3:04", time)
        check("Peeko에 든 효과음은 적어 둔 이름 대신 지금 말로", Effect(file: "peeko-ding", name: "Ding", at: 1).title == "딩동" && Effect(file: "a.wav", name: "내 소리", at: 1).title == "내 소리", "")
        // 0.30.0까지 완성본과 다시 열 창에 적은 값이다. 바꾸면 예전 파일의 화질을 잊는다.
        let old = ["원본 화질", "작게", "아주 작게"].map { MovieExport.Quality(saved: $0) }
        check("예전 파일의 화질을 읽음", old == [.original, .small, .tiny], "\(old)")
        let now = MovieExport.Quality.allCases
        check("화질은 말과 상관없는 값으로 적음", now.map(\.rawValue) == ["original", "small", "tiny"] && now.allSatisfy { MovieExport.Quality(saved: $0.rawValue) == $0 } && MovieExport.Quality(saved: "x") == nil, "\(now.map(\.rawValue))")
        check("화질의 이름은 그대로", now.map(\.name) == ["원본 화질", "작게", "아주 작게"], "\(now.map(\.name))")
    }
}
