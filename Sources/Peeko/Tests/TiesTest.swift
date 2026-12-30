import AppKit
@testable import PeekoCore

/// 편집 정보가 파일의 이름과 자리가 바뀌어도 이어지는지, 저장하지 않은 편집이 남는지 본다.
@MainActor
enum TiesTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default, work = dir.appendingPathComponent("ties", isDirectory: true), notes = Ties.folder, drafts = Draft.folder, raws = RawStore.folder
        defer { Ties.folder = notes; Draft.folder = drafts; RawStore.folder = raws }
        try? fm.removeItem(at: work); try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        Ties.folder = work.appendingPathComponent("notes", isDirectory: true); Draft.folder = work.appendingPathComponent("drafts", isDirectory: true); RawStore.folder = work.appendingPathComponent("originals", isDirectory: true)
        func at(_ n: String) -> URL { work.appendingPathComponent(n) }
        func count() -> Int { (try? fm.contentsOfDirectory(atPath: Ties.folder.path).filter { UUID(uuidString: $0) != nil }.count) ?? 0 }
        do { try images(image, at, count, check); try movies(at, count, check); try await gone(at, count, check); try await draft(image, check) } catch { check("편집 정보 잇기", false, "\(error)") }
    }

    private static func mark(_ x: CGFloat) -> Drawing { Drawing(marks: [Mark(tool: .rect, start: CGPoint(x: x, y: 10), end: CGPoint(x: x + 40, y: 50), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 4)]) }

    private static func images(_ image: CGImage, _ at: (String) -> URL, _ count: () -> Int, _ check: (String, Bool, String) -> Void) throws {
        let fm = FileManager.default, a = at("a.png"), b = at("이름 바꿈.png"), png = Project.png(image)!
        try Library.writePNG(image, to: a, scale: 2)
        check("편집한 적 없으면 편집 정보도 없음", Ties.find(a) == nil && count() == 0, "")
        try Project(scale: 2, png: png, drawing: mark(10)).write(to: Ties.make(a).image)
        func marks(_ u: URL) -> CGFloat? { Ties.find(u).flatMap { $0.hasImage ? try? Project.load($0.image).drawing.marks.first?.start.x : nil } }
        try fm.moveItem(at: a, to: b)
        check("이미지 이름을 바꿔도 이어짐", marks(b) == 10 && marks(a) == nil && count() == 1, "")
        // 클라우드를 거치면 이름도 붙여 둔 정보도 없이 내용만 같은 새 파일이 된다.
        let away = at("다른 폴더"); try fm.createDirectory(at: away, withIntermediateDirectories: true)
        let c = away.appendingPathComponent("x.png"); try Data(contentsOf: b).write(to: c); try fm.removeItem(at: b)
        check("내용만 같은 새 파일로 돌아와도 이어짐", marks(c) == 10 && count() == 1, "")
        // 복사한 것은 처음에는 같은 편집을 보여 주고, 고치면 갈라진다.
        let d = at("사본.png"); try fm.copyItem(at: c, to: d)
        let shared = marks(d) == 10 && count() == 1
        try Project(scale: 2, png: png, drawing: mark(70)).write(to: Ties.make(d).image)
        check("사본을 고쳐도 원래 것은 그대로", shared && marks(d) == 70 && marks(c) == 10 && count() == 2, "\(marks(d) ?? -1) \(marks(c) ?? -1)")
        // 다른 앱에서 고친 그림에 예전 표시를 얹으면 그 앱에서 고친 것이 사라진다.
        try Library.writePNG(image.cropping(to: CGRect(x: 0, y: 0, width: image.width / 2, height: image.height / 2))!, to: d, scale: 2)
        check("다른 앱에서 고친 이미지는 고친 대로 엶", marks(d) == nil && marks(c) == 10, "")
        for t in Ties.all() where t.folder != Ties.find(c)?.folder { try fm.removeItem(at: t.folder) }
        let again = Ties.leaving([c])
        check("버릴 때 편집 정보도 함께 버림", again.count == 1 && again[0] == Ties.find(c)?.folder, "\(again)")
        let bin = at("휴지통"); try fm.moveItem(at: again[0], to: bin); let none = Ties.find(c) == nil
        try fm.moveItem(at: bin, to: again[0])
        check("되돌리면 편집 정보도 돌아옴", none && marks(c) == 10, "")
    }

    private static func movies(_ at: (String) -> URL, _ count: () -> Int, _ check: (String, Bool, String) -> Void) throws {
        let fm = FileManager.default, before = count(), old = at("예전 녹화.mov")
        var body = Data(count: 6_000_000); for i in stride(from: 0, to: body.count, by: 997) { body[i] = UInt8(i % 251) }
        try body.write(to: old)
        // 0.22까지는 파일에 붙여 두었다.
        let raw = try RawStore.make(), spots = [ClickSpot(t: 1, x: 0.5, y: 0.5)]
        var w = MovieNote.Work(); w.captions = [Caption(words: [.init("예전 자막", 0.1, 0.5)])]
        for (n, d) in [("clicks", try JSONEncoder().encode(spots)), ("zoom", try JSONEncoder().encode(w)), ("raw", Data(raw.folder.lastPathComponent.utf8))] {
            _ = d.withUnsafeBytes { setxattr(old.path, "io.github.dqdq4197.peeko." + n, $0.baseAddress, d.count, 0, 0) }
        }
        func says(_ u: URL) -> String? { MovieNote.work(u, duration: 5)?.captions?.first?.words.first?.text }
        check("예전 녹화의 편집 정보를 이어받음", says(old) == "예전 자막" && MovieNote.clicks(old) == spots && RawStore.name(old) == raw.folder.lastPathComponent, "\(says(old) ?? "없음")")
        w.captions = [Caption(words: [.init("고친 자막", 0.1, 0.5)])]; MovieNote.setWork(w, old); MovieNote.flush()
        let back = at("클라우드에서 옴.mov"); try Data(contentsOf: old).write(to: back); try fm.removeItem(at: old)
        check("붙인 정보가 떨어져도 편집이 남음", getxattr(back.path, "io.github.dqdq4197.peeko.zoom", nil, 0, 0, 0) < 0 && says(back) != nil, "")
        check("이름이 바뀐 녹화도 고친 것까지 이어짐", says(back) == "고친 자막" && MovieNote.clicks(back) == spots && RawStore.name(back) == raw.folder.lastPathComponent && count() == before + 1, "\(says(back) ?? "없음")")
        w.captions = [Caption(words: [.init("또 고침", 0.1, 0.5)])]; MovieNote.setWork(w, back); MovieNote.flush()
        let whole = try Data(contentsOf: back)
        check("고쳐도 동영상 파일에는 아무것도 붙이지 않음", getxattr(back.path, "io.github.dqdq4197.peeko.zoom", nil, 0, 0, 0) < 0 && whole == body, "")
        let twin = at("쌍둥이.mov"); try fm.copyItem(at: back, to: twin)
        w.captions = [Caption(words: [.init("쌍둥이", 0.1, 0.5)])]; MovieNote.setWork(w, twin); MovieNote.flush()
        let left = Ties.leaving([back]).map(\.lastPathComponent)
        check("사본이 쓰는 원본은 함께 버리지 않음", says(back) == "또 고침" && says(twin) == "쌍둥이" && !left.contains(raw.folder.lastPathComponent) && Ties.leaving([back, twin]).map(\.lastPathComponent).contains(raw.folder.lastPathComponent), "\(left.count)")
    }

    private static func gone(_ at: (String) -> URL, _ count: () -> Int, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, media = at("보관함"), other = at("빠진 디스크"); for f in [media, other] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        func add(_ u: URL, _ n: UInt8) throws -> URL { try Data(repeating: n, count: 5000).write(to: u); return try Ties.make(u).folder }
        let moved = media.appendingPathComponent("옮김.mov"), dead = media.appendingPathComponent("지움.mov"), off = other.appendingPathComponent("디스크.mov")
        let a = try add(moved, 1), b = try add(dead, 2), c = try add(off, 3), to = at("옮긴 자리.mov"), now = Date(), day: TimeInterval = 86_400
        try fm.moveItem(at: moved, to: to); try fm.removeItem(at: dead); try fm.removeItem(at: other)
        Ties.tidy(media, now: now); Ties.tidy(media, now: now.addingTimeInterval(6 * day))
        let early = fm.fileExists(atPath: b.path)
        Ties.tidy(media, now: now.addingTimeInterval(8 * day))
        check("지운 지 이레가 지난 편집 정보만 정리", early && !fm.fileExists(atPath: b.path), "\(early)")
        check("옮긴 파일은 따라가고, 빠진 디스크의 것은 남김", Ties.all().first { $0.folder == a }?.card.path == to.real.path && fm.fileExists(atPath: c.path), "")
    }

    private static func draft(_ image: CGImage, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, e = Editor(image: image, scale: 2, defaults: nil); var saved = Drawing()
        let d = Draft(e, title: "그림.png") { $0 == saved }
        func parts() -> [String] { Draft.flush(); return ((try? fm.contentsOfDirectory(atPath: d.place.path)) ?? []).sorted() }
        d.keep(); let none = parts()
        e.drawing = mark(30); try? await Moment.wait(Draft.pause + 0.3)
        let kept = parts()
        check("고치면 저장하지 않아도 남음", none.isEmpty && kept == ["base.png", "draft.json", "drawing.plist"], "\(none) \(kept)")
        let base = try fm.attributesOfItem(atPath: d.place.appendingPathComponent("base.png").path)[.modificationDate] as? Date
        e.drawing = mark(80); d.keep(); _ = parts()
        let after = try fm.attributesOfItem(atPath: d.place.appendingPathComponent("base.png").path)[.modificationDate] as? Date
        let busy = Draft.left { _ in true }, found = Draft.left { _ in false }, p = try found.first.map { try Draft.load($0.place) }
        check("꺼진 뒤 하던 데서 이어 감", found.count == 1 && found[0].title == "그림.png" && p?.drawing.marks.map(\.rect) == e.drawing.marks.map(\.rect) && p?.image.width == image.width && p?.scale == 2, "\(found.count)")
        check("원본 그림은 한 번만 적고, 다른 Peeko가 편집하는 것은 건드리지 않음", base == after && busy.isEmpty, "")
        let twice = Draft.left { _ in false }.count, third = Draft.left { _ in false }.count
        check("열다가 두 번 꺼진 것은 더 열지 않음", twice == 1 && third == 0 && !fm.fileExists(atPath: d.place.path), "\(twice) \(third)")
        d.clear(); e.drawing = mark(90); d.keep(); let again = parts(); saved = e.drawing; d.clear(); let done = parts()
        e.drawing = mark(95); d.keep(); e.drawing = saved; d.keep(); let undone = parts()
        check("저장하거나 처음으로 되돌리면 치움", again.count == 3 && done.isEmpty && undone.isEmpty, "\(again) \(done) \(undone)")
        // 앱을 끄면 macOS가 창을 모두 닫는다. 그때 닫힌 것은 남겨야 다시 켤 때 이어진다.
        let q = Draft(e, title: "끄기.png") { $0 == saved }; e.drawing = mark(77); q.leave(); Draft.leaving = true; q.end(); Draft.leaving = false; Draft.flush()
        check("끄면서 닫힌 창의 편집은 남음", fm.fileExists(atPath: q.place.appendingPathComponent("drawing.plist").path) && fm.fileExists(atPath: q.place.appendingPathComponent("base.png").path), ""); try? fm.removeItem(at: q.place)
        e.drawing = mark(99); d.end(); try? await Moment.wait(Draft.pause + 0.3)
        check("창을 닫으면 남기지 않음", parts().isEmpty, "")
    }
}
