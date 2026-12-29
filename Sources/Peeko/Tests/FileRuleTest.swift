@testable import PeekoCore
import AppKit

@MainActor
enum FileRuleTest {
    static func run(image: CGImage, check: (String, Bool, String) -> Void) {
        var c = DateComponents(); (c.year, c.month, c.day, c.hour, c.minute, c.second) = (2026, 12, 23, 14, 5, 9)
        let day = Calendar(identifier: .gregorian).date(from: c)!
        func name(_ r: FileRule, _ app: String? = "Google Chrome", _ n: Int = 7) -> String { r.name(app: app, date: day, number: n) }
        let got = [name(FileRule()), name(FileRule(app: true)), name(FileRule(prefix: "회의 자료", app: true, stamp: .compact)), name(FileRule(prefix: "", stamp: .number)), name(FileRule(prefix: "화면", app: true, stamp: .number), nil, 1234)]
        check("파일 이름 규칙", got == ["Peeko 2026-12-23 14.05.09", "Peeko Google Chrome 2026-12-23 14.05.09", "회의_자료_Google_Chrome_20261223_140509", "007", "화면 1234"], "\(got)")
        let odd = [name(FileRule(prefix: "../a:b\\c\n")), name(FileRule(prefix: "  ...  "))], long = name(FileRule(prefix: String(repeating: "각", count: 300), app: true), String(repeating: "👨‍👩‍👧‍👦", count: 90))
        check("쓸 수 없는 글자와 긴 이름", odd == ["-a-b-c- 2026-12-23 14.05.09", "2026-12-23 14.05.09"] && long.decomposedStringWithCanonicalMapping.utf8.count < 240, "\(odd), \(long.decomposedStringWithCanonicalMapping.utf8.count)바이트")
        let suite = "peeko-test-name-\(getpid())".box, d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let first = FileRule.load(d) == FileRule(), n = [FileRule.take(d), FileRule.take(d), FileRule.peek(d)]
        d.set("업무", forKey: Pref.namePrefix); d.set("number", forKey: Pref.nameStamp)
        check("이름 설정 저장과 번호", first && n == [1, 2, 3] && FileRule.load(d) == FileRule(prefix: "업무", stamp: .number), "\(n)")
        let u = URL(fileURLWithPath: "/tmp/peeko-none/001.png")
        check("지운 이미지의 편집 정보와 섞이지 않음", Library.unique(u) { $0.lastPathComponent == "001.png" }.lastPathComponent == "001 (2).png", "")

        let small = CaptureSize.fit(image, scale: 2, single: true), same = CaptureSize.fit(image, scale: 2, single: false), one = CaptureSize.fit(image, scale: 1, single: true)
        check("1배로 줄이기", small.image.width == image.width / 2 && small.image.height == image.height / 2 && small.scale == 1 && same.image === image && same.scale == 2 && one.image === image, "\(small.image.width) × \(small.image.height)")
    }
}
