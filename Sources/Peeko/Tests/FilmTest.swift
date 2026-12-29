@testable import PeekoCore
import AppKit
import SwiftUI

/// 저장한 완성본을 열어도 편집이 이어지는지, 원본의 편집과 섞이지 않는지, 원본이 없을 때 어떻게 되는지 본다.
@MainActor
enum FilmTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default, work = dir.appendingPathComponent("film", isDirectory: true), home = work.appendingPathComponent("home", isDirectory: true)
        let was = (Vault.home, Ties.folder, RawStore.folder, MusicStore.folder, Joined.folder), defaults = MovieModel.defaults
        try? fm.removeItem(at: work); try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        Vault.home = home.real; MovieModel.defaults = UserDefaults.box("film-model-\(getpid())"); Listen.silent = true
        Ties.folder = home.appendingPathComponent("notes", isDirectory: true); RawStore.folder = home.appendingPathComponent("originals", isDirectory: true)
        MusicStore.folder = home.appendingPathComponent("music", isDirectory: true); Joined.folder = home.appendingPathComponent("joined", isDirectory: true)
        defer { (Vault.home, Ties.folder, RawStore.folder, MusicStore.folder, Joined.folder) = was; MovieModel.defaults = defaults; Listen.silent = false; Vault.look() }
        do { try await go(image, work, dir, check) } catch { check("완성본 이어서 편집", false, "\(error)") }
    }
    private static func editor(_ u: URL, flat: Bool? = nil) async -> MovieEditor? {
        MovieEditor.open(u, flat: flat)
        await SelfTest.until(SelfTest.patient(8000)) { MovieEditor.open[u].map { flat == nil || ($0.model.film == nil) == flat } == true }
        return MovieEditor.open[u]
    }
    private static func window(_ u: URL) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == u.lastPathComponent } }
    private static func text(_ m: MovieModel) -> String? { m.notes.first?.text }

    private static func go(_ image: CGImage, _ work: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, raw = Vault.inside.appendingPathComponent("녹화.mov")
        try await ZoomTest.movie(raw); Ties.shot(raw)
        guard let m = await MovieModel.load(raw) else { check("원본 열기", false, ""); return }
        check("원본에는 알림이 없음", m.turn == .plain && !m.noticed && m.film == nil, "")
        check("고친 것이 없으면 완성본을 만들지 않음", try await m.export() == raw && Ties.films(of: raw).isEmpty, "")
        m.insertNote(); m.finishWriting(); m.edit { if m.notes.isEmpty { m.notes = [Note(start: 1, end: 3)] }; m.notes[0].text = "처음 글" }; m.setEnd(5); m.quality = .small
        let first = m.now, a = try await m.export()
        check("완성본이 원본과 저장할 때의 편집을 기억함", Ties.origin(a) == .here(URL(fileURLWithPath: raw.real.path)) && MovieNote.work(a, film: true, duration: 8) == first && MovieNote.work(a, duration: 8) == nil, "\(Ties.origin(a))")
        m.edit { m.notes[0].text = "둘째 글" }
        let b = try await m.export()
        m.edit { m.notes[0].text = "저장하지 않은 글" }; m.close()
        check("완성본마다 따로 기억함", MovieNote.work(a, film: true, duration: 8)?.notes?.first?.text == "처음 글" && MovieNote.work(b, film: true, duration: 8)?.notes?.first?.text == "둘째 글"
              && MovieNote.work(raw, duration: 8)?.notes?.first?.text == "저장하지 않은 글", "")
        check("원본의 완성본들을 찾음", Set(Ties.films(of: raw).map(\.lastPathComponent)) == Set([a, b].map(\.lastPathComponent)), "\(Ties.films(of: raw))")

        // 완성본을 연다.
        guard let e = await editor(a) else { check("완성본 열기", false, ""); return }
        defer { for x in MovieEditor.open.keys { window(x)?.close() } }
        check("완성본을 열면 그때의 편집이 나옴", e.model.now == first && e.model.url.real == raw.real && e.model.film == a && e.title == a.lastPathComponent && e.model.quality == .small, "\(e.title)")
        check("이어 간다고 알림", e.model.noticed && e.model.turn == .resumed(touched: false) && e.model.turn.offer == "완성본으로 열기", "\(e.model.turn)")
        check("고치는 동안 원본도 쓰는 것으로 봄", VaultKeeper.busy(raw) && VaultKeeper.busy(a), "")
        check("고치지 않고 저장하면 새로 만들지 않음", try await e.model.export() == a, "")
        window(a)?.setContentSize(CGSize(width: 980, height: 700))
        await Moment.pass(500)
        if let v = window(a)?.contentView { EditorTest.snapshot(v, dir.appendingPathComponent("film-resumed.png")) }
        await Moment.pass(6500)
        check("알림은 잠깐 뒤에 사라짐", !e.model.noticed, "")
        let desk = Desks.of(window(a))
        check("사라진 뒤에는 파일 메뉴에서 바꿈", desk?.can(.turn) == true && desk?.name(.turn) == "완성본으로 열기" && desk?.can(.save) == true, "")

        if let m = await MovieEditor.load(b, flat: false) { check("이어 간다는 알림은 처음 한 번만", m.film == b && !m.noticed, ""); m.close() } else { check("이어 간다는 알림은 처음 한 번만", false, "") }

        // 완성본에서 고친 것은 원본도, 저장할 때의 편집도 건드리지 않는다.
        e.model.edit { e.model.notes[0].text = "완성본에서 고침" }; MovieNote.flush()
        let tie = Ties.find(a)!
        func kept() -> String? { (try? JSONDecoder().decode(MovieNote.Work.self, from: Data(contentsOf: tie.made)))?.notes?.first?.text }
        check("완성본에서 고쳐도 원본의 편집은 그대로", MovieNote.work(raw, duration: 8)?.notes?.first?.text == "저장하지 않은 글" && kept() == "처음 글" && MovieNote.work(a, film: true, duration: 8)?.notes?.first?.text == "완성본에서 고침", "")
        e.model.undo(); MovieNote.flush()
        check("되돌리면 저장할 때 그대로", !fm.fileExists(atPath: tie.next.path) && e.model.now == first, "")
        e.model.redo(); MovieNote.flush()

        // 그 자리에서 합쳐진 영상으로 바꾸고 돌아온다.
        let w = window(a), film = try Data(contentsOf: a)
        await e.turn(flat: true)
        check("그 자리에서 완성본으로 바뀜", window(a) === w && MovieEditor.open[a] === e && e.model.film == nil && e.model.url == a && e.model.notes.isEmpty && e.model.turn == .flat && !e.model.noticed && abs(e.model.duration - 5) < 0.2, "\(e.model.duration)")
        await Moment.pass(400)
        check("메뉴는 이어서 편집으로 바뀜", Desks.of(w)?.name(.turn) == "이어서 편집", "")
        if let v = w?.contentView { EditorTest.snapshot(v, dir.appendingPathComponent("film-flat.png")) }
        MovieEditor.open(a, flat: false); await SelfTest.until(SelfTest.patient(8000)) { e.model.film != nil }
        check("선반의 연필은 합쳐진 영상이 열려 있어도 이어서 편집", e.model.film == a && window(a) === w, "")
        await e.turn(flat: true); await Moment.pass(300)
        Desks.of(w)?.run(.turn); await SelfTest.until(SelfTest.patient(8000)) { e.model.film != nil }
        check("돌아오면 고치던 데서 이어짐", text(e.model) == "완성본에서 고침" && e.model.turn == .resumed(touched: true) && e.model.turn.told == "고치던 편집을 이어 갑니다" && !e.model.noticed, "\(e.model.turn)")
        if let m = await MovieEditor.load(a, flat: false) { check("저장한 뒤 더 고치던 것이 있으면 알림", m.noticed, ""); m.close() } else { check("저장한 뒤 더 고치던 것이 있으면 알림", false, "") }
        // 새 완성본의 편집을 적지 못하면 고치던 것이 하나뿐인 사본이다.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: Ties.folder.path)
        let bare = try? await e.model.export()
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Ties.folder.path)
        check("편집을 적지 못하면 고치던 것을 치우지 않음", bare != nil && bare != a && Ties.origin(bare!) == .none && MovieNote.work(a, film: true, duration: 8)?.notes?.first?.text == "완성본에서 고침", "\(bare?.lastPathComponent ?? "없음")")
        if let bare { try fm.removeItem(at: bare) }
        let c = try await e.model.export()
        let same = try Data(contentsOf: a) == film
        check("고쳐서 저장하면 새 완성본", c != a && Ties.origin(c) == Ties.origin(a) && MovieNote.work(c, film: true, duration: 8)?.notes?.first?.text == "완성본에서 고침" && same, "")
        check("앞의 완성본은 저장할 때의 편집으로 돌아감", MovieNote.work(a, film: true, duration: 8)?.notes?.first?.text == "처음 글", "")
        let pack = work.appendingPathComponent("보낼 것.peeko"); try FilmPack.write(raw, film: b, to: pack)
        let got = try FilmPack.open(pack, into: work.appendingPathComponent("받음", isDirectory: true).also { try fm.createDirectory(at: $0, withIntermediateDirectories: true) })
        check("이어서 편집할 파일에는 이 완성본의 편집이 담김", MovieNote.work(got, duration: 8)?.notes?.first?.text == "둘째 글", "")
        w?.close()
        // 저장한 뒤에 뺀 소리는 정리할 때는 남기지만 보내지는 않는다.
        let song = work.appendingPathComponent("뺀 노래.wav"), bt = Ties.find(b)!, was = try Data(contentsOf: bt.made); try MusicTest.tone(song, 440, 2) { _ in 0.2 }
        var with = MovieNote.written(bt.made)!; with.tunes = [Tune(file: try MusicStore.add(song, keep: false), name: "뺀 노래")]
        try JSONEncoder().encode(with).write(to: bt.made); let has = FilmPack.parts(raw, film: b).contains { $0.name.hasPrefix("music/") }
        with.tunes = nil; try JSONEncoder().encode(with).write(to: bt.next)
        check("편집에서 뺀 소리는 보낼 파일에 담지 않음", has && !FilmPack.parts(raw, film: b).contains { $0.name.hasPrefix("music/") } && MovieNote.songs(bt).count == 1, "\(has)")
        try was.write(to: bt.made); try fm.removeItem(at: bt.next)

        // 복사한 완성본과 이어 붙인 완성본.
        let copy = work.appendingPathComponent("바탕화면.mov"); try fm.copyItem(at: a, to: copy)
        if let m = await MovieEditor.load(copy, flat: false) {
            m.edit { m.notes[0].text = "사본에서 고침" }; m.close()
            check("복사한 완성본도 이어지고 섞이지 않음", m.film == copy && MovieNote.work(a, film: true, duration: 8)?.notes?.first?.text == "처음 글" && MovieNote.work(copy, film: true, duration: 8)?.notes?.first?.text == "사본에서 고침", "")
        } else { check("복사한 완성본도 이어지고 섞이지 않음", false, "") }
        let part = Joined.url(try Joined.add(b))
        check("이어 붙인 완성본은 합쳐진 영상으로 쓰임", Ties.origin(part) == .none && Ties.origin(b) != .none, "\(Ties.origin(part))")

        await marks(raw, a, dir, check)
        try cleaning(image, raw, [a, b, c], check)
        try await lost(raw, a, work, dir, check)
    }

    /// 선반과 기록.
    private static func marks(_ raw: URL, _ a: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let model = HistoryModel(folder: Vault.inside), c = HistoryController(model: model, defaults: UserDefaults.box("film-\(getpid())")), v = c.view
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentViewController = c; w.setContentSize(CGSize(width: 900, height: 420)); w.setFrameOrigin(CGPoint(x: -20000, y: -20000)); w.orderFrontRegardless(); defer { w.close() }
        await SelfTest.until(SelfTest.patient(5000)) { model.roles.count == 4 }
        func role(_ u: URL) -> Role? { model.roles.first { $0.key.lastPathComponent == u.lastPathComponent }?.value }
        check("기록에서 원본과 완성본을 가림", role(raw) == .source && role(a) == .film && model.roles.count == 4, "\(model.roles.count)")
        func titles(_ m: NSMenu) -> [String] { m.items.map(\.title) }
        c.reveal([a]); let film = titles(c.menu(empty: false))
        c.model.kind = .image; let there = c.reveal([raw]); let source = titles(c.menu(empty: false))
        check("완성본의 메뉴", ["이어서 편집", "완성본으로 열기", "원본 보기"].allSatisfy(film.contains) && !film.contains("완성본 보기"), "\(film)")
        check("원본의 메뉴", source.contains("편집") && source.contains("완성본 보기") && !source.contains("완성본으로 열기"), "\(source)")
        check("원본 보기는 거르던 것을 풀고 골라 줌", there && model.kind == .all && c.selected.map(\.lastPathComponent) == [raw.lastPathComponent] && !c.reveal([URL(fileURLWithPath: "/없는 것.mov")]), "\(c.selected)")
        c.menu(empty: false).items.first { $0.title == "완성본 보기" }.map { _ = $0.target?.perform($0.action) }
        check("완성본 보기는 그 원본의 것을 모두 골라 줌", c.selected.count == 3 && !c.selected.contains { $0.lastPathComponent == raw.lastPathComponent }, "\(c.selected.count)")
        await Moment.pass(500)
        for dark in [false, true] { w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); await Moment.pass(300); EditorTest.snapshot(v, dir.appendingPathComponent("film-history-\(dark ? "dark" : "light").png")) }

        let s = Shelf(folder: Vault.inside, area: CGRect(x: -20000, y: -20000, width: 1440, height: 860)); var flat: [URL] = [], shown: [URL] = [], opened: [URL] = []
        s.flat = { flat.append($0) }; s.revealer = { shown += $0 }; s.opener = { opened.append($0) }; s.open(); s.hold(true)
        await SelfTest.until(SelfTest.patient(5000)) { s.cells.values.filter { $0.face.role != nil }.count == 4 }
        await Moment.pass(900)
        EditorTest.snapshot(s.panel.contentView!, dir.appendingPathComponent("film-shelf.png"))
        let u = s.pick.order.first { $0.lastPathComponent == a.lastPathComponent }!; s.set { $0.only(u) }
        for t in ["이어서 편집", "완성본으로 열기", "원본 보기"] { s.menu().items.first { $0.title == t }.map { _ = $0.target?.perform($0.action) } }
        check("선반에도 표시와 메뉴가 같음", opened == [u] && flat == [u] && shown.map(\.lastPathComponent) == [raw.lastPathComponent] && s.cells[u]?.face.chipShown == true
              && s.cells[u]?.face.accessibilityLabel()?.contains("완성본") == true, "\(opened.count) \(flat.count) \(shown)")
        let f = HistoryCellView(); f.role = .film; f.frame = CGRect(x: 0, y: 0, width: 60, height: 120)
        f.show(HistoryItem(url: a, date: Date(), bytes: 1), facts: .unknown); f.layout()
        check("좁은 칸에서는 꼬리표가 옆 칸을 덮지 않음", !f.chipShown && f.toolTip?.contains("이어서 편집") == true, "")
        s.close()
    }

    /// 오래된 것을 치울 때.
    private static func cleaning(_ image: CGImage, _ raw: URL, _ films: [URL], _ check: (String, Bool, String) -> Void) throws {
        let fm = FileManager.default, media = Vault.inside
        func shot(_ n: String, _ side: CGFloat) throws -> URL { let u = media.appendingPathComponent(n); try Library.writePNG(image.cropping(to: CGRect(x: 0, y: 0, width: side, height: side))!, to: u, scale: 1); return u }
        let plain = try shot("찍기만.png", 101), saved = try shot("저장함.png", 102), edited = try shot("고침.png", 103), base = try shot("고침의 원본.png", 104), pointed = try shot("포인터.png", 105)
        Ties.keep(saved)
        let draw = Drawing(marks: [Mark(tool: .rect, start: .zero, end: CGPoint(x: 9, y: 9), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 4)])
        try Project(scale: 1, png: Data(contentsOf: base), drawing: draw).write(to: Ties.make(edited).image); try Ties.link(edited, from: base)
        try Project(scale: 1, png: Data(contentsOf: pointed), drawing: draw, untouched: true).write(to: Ties.make(pointed).image)
        let alone = media.appendingPathComponent("찍기만 한 녹화.mov"), unknown = media.appendingPathComponent("예전 완성본.mov"), gif = media.appendingPathComponent("움짤.gif")
        // 내용이 달라야 다른 파일이다. 뒤에 붙인 것은 동영상으로 읽는 데 영향을 주지 않는다.
        for (i, u) in [alone, unknown].enumerated() { try (Data(contentsOf: raw) + Data(repeating: UInt8(i + 1), count: 64)).write(to: u) }
        Ties.shot(alone); try Data("GIF89a".utf8).write(to: gif)
        let past = Date(timeIntervalSinceNow: -400 * 86_400)
        for u in Vault.items() { try fm.setAttributes([.creationDate: past, .modificationDate: past], ofItemAtPath: u.path) }
        for t in Ties.all() { for f in [t.work, t.image, t.next] where fm.fileExists(atPath: f.path) { try fm.setAttributes([.modificationDate: past], ofItemAtPath: f.path) } }
        let old = Set(Vault.old(30).map(\.lastPathComponent))
        check("찍기만 하고 저장하지 않은 것만 치움", old == Set([plain, pointed, alone].map(\.lastPathComponent)), "\(old.sorted())")
        check("완성본과 그 원본, 저장한 것은 남음", ([raw, saved, edited, base, unknown, gif] + films).allSatisfy { !old.contains($0.lastPathComponent) }, "")
        for u in films { try fm.moveItem(at: u, to: u.appendingPathExtension("away")) }
        // 바탕화면에 복사한 완성본도 아직 있으므로 그것까지 옮긴 뒤에 본다.
        let left = Ties.films(of: raw); for u in left { try fm.moveItem(at: u, to: u.appendingPathExtension("away")) }
        check("완성본이 모두 없어지면 원본도 여느 녹화와 같음", Vault.old(30).contains { $0.lastPathComponent == raw.lastPathComponent }, "\(left.count)")
        for u in films + left { try fm.moveItem(at: u.appendingPathExtension("away"), to: u) }
        for u in [plain, saved, edited, base, pointed, alone, unknown, gif] { try fm.removeItem(at: u) }
    }

    /// 원본을 옮기거나 지웠을 때.
    private static func lost(_ raw: URL, _ a: URL, _ work: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, named = Vault.inside.appendingPathComponent("이름 바꾼 원본.mov")
        try fm.moveItem(at: raw, to: named)
        check("원본의 이름을 바꿔도 따라감", Ties.origin(a) == .here(URL(fileURLWithPath: named.real.path)), "\(Ties.origin(a))")
        // 다른 디스크로 옮긴 것처럼 새로 만든 파일로 두고 앞의 것은 없앤다.
        let far = work.appendingPathComponent("멀리", isDirectory: true); try fm.createDirectory(at: far, withIntermediateDirectories: true)
        let moved = far.appendingPathComponent("옮긴 원본.mov"), other = far.appendingPathComponent("다른 영상.mov")
        try Data(contentsOf: named).write(to: moved); try (Data(contentsOf: named) + Data([1, 2, 3])).write(to: other); try fm.removeItem(at: named)
        for t in Ties.all() where t.card.from == nil { try fm.removeItem(at: t.folder) }
        check("원본이 없음을 앎", Ties.origin(a) == .lost, "\(Ties.origin(a))")
        guard let e = await editor(a) else { check("원본 없이 열기", false, ""); return }
        check("원본이 없으면 합쳐진 영상으로 열고 알림", e.model.film == nil && e.model.turn == .lost && e.model.noticed && e.model.turn.offer == "원본 찾기…" && e.model.notes.isEmpty, "\(e.model.turn)")
        window(a)?.setContentSize(CGSize(width: 980, height: 700)); await Moment.pass(500)
        if let v = window(a)?.contentView { EditorTest.snapshot(v, dir.appendingPathComponent("film-lost.png")) }
        let no = await e.adopt(other, ask: false)
        check("다른 영상은 받지 않음", !no && e.model.turn == .lost, "")
        let same = e.model; await e.turn(flat: false)
        check("원본이 여전히 없으면 하던 편집을 그대로 두고 알림", e.model === same && same.noticed, "")
        let yes = await e.adopt(moved)
        check("옮긴 원본을 고르면 편집이 되살아남", yes && e.model.film == a && text(e.model) == "처음 글" && Ties.origin(a) == .here(URL(fileURLWithPath: moved.real.path)), "\(e.model.turn)")
        window(a)?.close()
        check("창을 닫으면 다 놓음", MovieEditor.open.isEmpty, "\(MovieEditor.open.count)")
    }
}
private extension URL { func also(_ run: (URL) throws -> Void) rethrows -> URL { try run(self); return self } }
