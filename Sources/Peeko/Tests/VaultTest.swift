import AppKit
import SwiftUI
@testable import PeekoCore

/// 고른 폴더에 바로 생기는지, 남의 파일은 건드리지 않는지, 디스크가 빠져도 잃는 것이 없는지 본다.
@MainActor
enum VaultTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default, was = (Vault.home, Ties.folder, RawStore.folder), work = dir.appendingPathComponent("vault", isDirectory: true)
        try? fm.removeItem(at: work); let home = work.appendingPathComponent("home", isDirectory: true)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        Vault.home = home.real; Ties.folder = home.appendingPathComponent("notes", isDirectory: true); RawStore.folder = home.appendingPathComponent("originals", isDirectory: true)
        defer { (Vault.home, Ties.folder, RawStore.folder) = was; Vault.look() }
        do { try await choosing(image, work, check); try await disk(image, dir, check); try cleaning(image, work, check) } catch { check("보관함", false, "\(error)") }
        do { try await saving(image, work, check) } catch { check("편집 창에서 저장", false, "\(error)") }
        try? Vault.choose(nil, bringing: false)
        await look(image, work, dir, check)
    }
    private static func shot(_ image: CGImage) throws -> URL { let u = Library.newURL("png"); try Library.writePNG(image, to: u, scale: 1); return u }
    private static func names(_ d: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
    private static func note(_ u: URL) throws { try Project(scale: 1, png: Data(contentsOf: u), drawing: Drawing(marks: [Mark(tool: .rect, start: .zero, end: CGPoint(x: 9, y: 9), color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 4)])).write(to: Ties.make(u).image) }
    private static func noted(_ u: URL) -> Bool { Ties.find(u)?.hasImage == true }

    /// 고치지 않고 저장한 것도 저장한 것이다.
    private static func saving(_ image: CGImage, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, mine = work.appendingPathComponent("저장할 폴더", isDirectory: true), store = Editor.store; try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        Editor.store = UserDefaults.box("vault-image-\(getpid())"); defer { Editor.store = store }
        try Vault.choose(mine, bringing: false)
        let png = work.appendingPathComponent("받은 것.png"), file = work.appendingPathComponent("받은 것.peeko"); try Library.writePNG(image, to: png, scale: 1)
        try Project(scale: 1, png: Data(contentsOf: png), drawing: Drawing()).write(to: file)
        AnnotateWindow.open(file)
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == file.lastPathComponent }) else { check("받은 파일 열기", false, ""); return }
        await SelfTest.until(SelfTest.patient(5000)) { Desks.of(w) != nil }
        Desks.of(w)?.run(.save); w.close()
        let made = names(mine).map(mine.appendingPathComponent), past = Date(timeIntervalSinceNow: -400 * 86_400)
        for u in made { try fm.setAttributes([.creationDate: past, .modificationDate: past], ofItemAtPath: u.path) }
        check("고치지 않고 저장해도 자동으로 치우지 않음", made.count == 1 && made.first.flatMap(Ties.find)?.card.kept == true && Vault.old(30).isEmpty, "\(made) \(Vault.old(30))")
        for u in made { try fm.removeItem(at: u) }
    }

    private static func choosing(_ image: CGImage, _ work: URL, _ check: (String, Bool, String) -> Void) async throws {
        let fm = FileManager.default, mine = work.appendingPathComponent("디자인/Peeko 캡처", isDirectory: true); try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        let first = try shot(image); try note(first)
        check("폴더를 고르지 않으면 Peeko 안에 둠", !Vault.isSet && first.deletingLastPathComponent().path == Vault.inside.path && Vault.items().map(\.lastPathComponent) == [first.lastPathComponent], first.path)
        let theirs = mine.appendingPathComponent("휴가 사진.png"); try Library.writePNG(image, to: theirs, scale: 1)
        try Vault.choose(mine, bringing: false)
        let a = try shot(image)
        check("고른 폴더에 바로 생김", a.deletingLastPathComponent().path == mine.real.path && names(mine).count == 2, a.path)
        check("원래 있던 파일은 캡처 기록에 섞이지 않음", Set(HistoryModel(folder: Library.folder).items.map(\.url.lastPathComponent)) == Set([a, first].map(\.lastPathComponent)) && !Vault.owns(theirs) && Vault.owns(a), "")
        let kept = try Library.keep(a)
        check("저장해도 한 벌만 있음", kept == a && names(mine).count == 2 && Library.shelfName == "보관함", "\(names(mine))")
        _ = Vault.items(); let b = mine.appendingPathComponent("로그인 화면.png"); try fm.moveItem(at: a, to: b)
        check("Finder에서 이름을 바꿔도 알아봄", Vault.owns(b) && Vault.items().contains { $0.lastPathComponent == b.lastPathComponent }, "")
        let odd = try Library.writeOdd(image, mine)
        check("폴더에 남의 파일이 새로 와도 섞이지 않음", !Vault.owns(odd), "")
        // 이제 앞의 것까지 옮긴다.
        let next = work.appendingPathComponent("다음 폴더", isDirectory: true); try fm.createDirectory(at: next, withIntermediateDirectories: true)
        try Vault.choose(next, bringing: true)
        let busy = await Vault.settle(busy: { $0.lastPathComponent == b.lastPathComponent })
        check("쓰고 있는 것은 남기고 옮김", busy.done == 1 && busy.busy == 1 && names(next) == [first.lastPathComponent] && fm.fileExists(atPath: b.path) && Vault.waiting.count == 1, "\(busy) \(names(next))")
        let rest = await Vault.settle()
        check("남은 것은 다음에 이어서 옮김", rest.done == 1 && Vault.waiting.isEmpty && names(next).count == 2 && names(mine) == [odd, theirs].map(\.lastPathComponent).sorted(), "\(names(mine))")
        check("옮겨도 편집이 이어짐", noted(next.appendingPathComponent(first.lastPathComponent)) && Ties.all().count == 1, "")
        // 폴더 이름을 바꾸면 따라간다.
        let moved = work.appendingPathComponent("이름 바꾼 폴더", isDirectory: true); try fm.moveItem(at: next, to: moved); Vault.look()
        let c = try shot(image)
        check("폴더 이름을 바꿔도 따라감", c.deletingLastPathComponent().path == moved.real.path && Vault.items().count == 3, c.path)
        var no: [Bool] = []
        for u in [Vault.home, Vault.home.appendingPathComponent("notes"), work.appendingPathComponent("없는 폴더")] { do { try Vault.choose(u, bringing: false); no.append(false) } catch { no.append(true) } }
        check("쓸 수 없는 폴더는 고르지 못함", no == [true, true, true] && Vault.folder.path == moved.real.path, "\(no)")
        try Vault.choose(nil, bringing: true); let home = await Vault.settle()
        check("Peeko 안으로 되돌리기", home.done == 3 && !Vault.isSet && names(moved).isEmpty && names(Vault.inside).count == 3, "\(home) \(names(moved))")
        for u in Vault.items() { try fm.removeItem(at: u) }
    }

    /// 진짜로 붙였다 떼는 작은 디스크로 본다.
    private static func disk(_ image: CGImage, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let dmg = dir.appendingPathComponent("disk-\(getpid()).dmg"), at = dir.appendingPathComponent("disk-\(getpid())", isDirectory: true), fm = FileManager.default
        func tool(_ a: [String]) async -> Bool {
            await Task.detached { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = Pipe(); p.standardError = Pipe(); guard (try? p.run()) != nil else { return false }; p.waitUntilExit(); return p.terminationStatus == 0 }.value
        }
        func attach() async -> Bool { await tool(["attach", dmg.path, "-mountpoint", at.path, "-nobrowse", "-noautoopen"]) }
        try? fm.removeItem(at: dmg)
        guard await tool(["create", "-size", "12m", "-fs", "HFS+", "-volname", "PeekoTest\(getpid())", dmg.path]), await attach() else { check("점검용 디스크", false, ""); return }
        let place = at.appendingPathComponent("캡처", isDirectory: true); try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let old = try shot(image); try note(old); let born = try old.resourceValues(forKeys: [.creationDateKey]).creationDate!
        try Vault.choose(place, bringing: true); let r = await Vault.settle()
        let there = place.appendingPathComponent(old.lastPathComponent), same = (try? there.resourceValues(forKeys: [.creationDateKey]).creationDate).map { abs($0.timeIntervalSince(born)) < 1.1 } ?? false
        check("다른 디스크로 옮겨도 편집과 찍은 때가 그대로", r.done == 1 && !fm.fileExists(atPath: old.path) && noted(there) && same && Vault.owns(there), "\(r)")
        // 지문은 네 곳만 보므로 그 사이에서 달라진 것을 모른다. 지우기 전에는 끝까지 본다.
        let whole = dir.appendingPathComponent("whole-\(getpid()).bin"), bad = place.appendingPathComponent("bad.bin")
        defer { try? fm.removeItem(at: whole) }
        var bytes = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }); try bytes.write(to: whole); try bytes.write(to: bad)
        let equal = Vault.same(whole, bad)
        bytes[1_000_000] ^= 1; try bytes.write(to: bad)
        let blind = Ties.print(whole) == Ties.print(bad), found = !Vault.same(whole, bad)
        try bytes.prefix(5_000_000).write(to: bad); let short = !Vault.same(whole, bad); try fm.removeItem(at: bad)
        check("옮긴 파일이 한 글자라도 다르면 지우지 않음", equal && blind && found && short, "\(equal) \(blind) \(found) \(short)")
        // 자리가 모자라면 원래 것을 그대로 둔다.
        let big = Vault.inside.appendingPathComponent("큰 녹화.mov"); try Data(count: 30_000_000).write(to: big)
        try Vault.choose(nil, bringing: false); try Vault.choose(place, bringing: true)
        let full = await Vault.settle()
        check("공간이 모자라면 원래 자리에 그대로", full.failed != nil && fm.fileExists(atPath: big.path) && names(place) == [there.lastPathComponent] && Vault.waiting == [big.path], "\(full)")
        try fm.removeItem(at: big); _ = await Vault.settle()

        let off = await tool(["detach", at.path, "-force"]); Vault.look()
        let c = try shot(image)
        check("디스크가 빠져도 계속 찍힘", off && Vault.isSet && Vault.spot() == nil && c.deletingLastPathComponent().path == Vault.inside.path && Vault.waiting == [c.path] && Vault.items().map(\.lastPathComponent) == [c.lastPathComponent], "\(c.path)")
        let none = await Vault.settle(); Ties.tidy(now: Date(timeIntervalSinceNow: 30 * 86_400))
        check("빠진 동안에는 옮기거나 잊지 않음", none.done == 0 && Vault.waiting.count == 1 && Ties.all().count == 1, "")
        let on = await attach(); Vault.look(); let back = await Vault.settle()
        check("다시 연결하면 옮김", on && back.done == 1 && Vault.waiting.isEmpty && names(place).count == 2 && names(Vault.inside).isEmpty && Vault.items().count == 2 && noted(there), "\(back) \(names(place))")
        try Vault.choose(nil, bringing: false); _ = await tool(["detach", at.path, "-force"]); try? fm.removeItem(at: dmg); try? fm.removeItem(at: at)
    }

    private static func cleaning(_ image: CGImage, _ work: URL, _ check: (String, Bool, String) -> Void) throws {
        let fm = FileManager.default, mine = work.appendingPathComponent("정리", isDirectory: true); try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        for t in Ties.all() { try fm.removeItem(at: t.folder) }
        try Vault.choose(mine, bringing: false)
        func age(_ u: URL, _ days: Double) throws { let d = Date(timeIntervalSinceNow: -days * 86_400); try fm.setAttributes([.creationDate: d, .modificationDate: d], ofItemAtPath: u.path) }
        let old = try shot(image), fresh = try shot(image), touched = try shot(image), theirs = mine.appendingPathComponent("남의 것.png")
        try Library.writePNG(image, to: theirs, scale: 1); _ = Vault.items()
        // 같은 그림이면 편집 정보를 나눠 쓰므로, 고친 것만 다른 그림으로 둔다.
        try Library.writePNG(image.cropping(to: CGRect(x: 0, y: 0, width: 200, height: 100))!, to: touched, scale: 1); try note(touched)
        for u in [old, touched, theirs] { try age(u, 40) }
        check("오래된 것만 고름", Vault.old(30).map(\.lastPathComponent) == [old.lastPathComponent] && Vault.old(90).isEmpty && Vault.old(0).isEmpty, "\(Vault.old(30).map(\.lastPathComponent)) \(fresh.lastPathComponent)")
        check("방금 고친 것과 남의 파일은 고르지 않음", !Vault.old(30).contains { [touched, theirs].map(\.lastPathComponent).contains($0.lastPathComponent) }, "")
        let r = Vault.room()
        check("쓰는 공간을 나눠 셈", r.images > 0 && r.sources > 0 && r.movies == 0 && r.total == r.images + r.sources, "\(r)")
        check("보이는 자리 이름", VaultSections.path(URL(fileURLWithPath: "/Users/a/Library/Mobile Documents/com~apple~CloudDocs/디자인/캡처"), home: "/Users/a") == "iCloud Drive › 디자인" && VaultSections.path(URL(fileURLWithPath: "/Users/a/캡처"), home: "/Users/a") == "홈 폴더", "")
    }

    private static func look(_ image: CGImage, _ work: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let mine = work.appendingPathComponent("Peeko 캡처", isDirectory: true); try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        func snap(_ name: String) async {
            for dark in [false, true] {
                let h = NSHostingView(rootView: Page { VaultSections() }.background(Color(nsColor: .windowBackgroundColor)))
                let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 540, height: 430), styleMask: [.titled], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = h; w.orderFrontRegardless(); await Moment.pass(500)
                EditorTest.snapshot(h, dir.appendingPathComponent("vault-\(name)-\(dark ? "dark" : "light").png")); w.close()
            }
        }
        await snap("inside")
        try? Vault.choose(mine, bringing: false); _ = try? shot(image); await snap("folder")
        try? FileManager.default.removeItem(at: mine); Vault.look(); for _ in 0..<3 { _ = try? shot(image) }; await snap("lost")
        check("빠진 폴더에 못 넣은 것을 셈", Vault.waiting.count == 3, "\(Vault.waiting.count)")
        try? Vault.choose(nil, bringing: false)
    }
}
private extension Library {
    /// 다른 앱이 만든 것처럼 적어 두지 않고 쓴다.
    static func writeOdd(_ image: CGImage, _ d: URL) throws -> URL { let u = d.appendingPathComponent("다른 앱.png"); try writePNG(image, to: u, scale: 1); return u }
}
