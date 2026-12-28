@testable import PeekoCore
import AppKit
import Quartz
import SwiftUI

/// 다른 앱의 확인 창에 가려 앞으로 나오지 못할 때, 맨 앞 창으로 여기게 한다.
private final class FrontWindow: NSWindow {
    static var forced = false
    override var isKeyWindow: Bool { Self.forced || super.isKeyWindow }
    override var isMainWindow: Bool { Self.forced || super.isMainWindow }
}

/// 실제 보관함 대신 임시 폴더로 기록 창을 확인한다.
@MainActor
enum HistoryTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let folder = dir.appendingPathComponent("history-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        func add(_ name: String, daysAgo: Double, from source: String? = nil) {
            let u = folder.appendingPathComponent(name)
            if let source { try? FileManager.default.copyItem(at: dir.appendingPathComponent(source), to: u) } else { try? Library.writePNG(image, to: u, scale: 1) }
            try? FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: u.path)
        }
        add("a.png", daysAgo: 0); add("b.png", daysAgo: 1); add("c.mov", daysAgo: 0.00001, from: "movie.mov")
        add("d.gif", daysAgo: 400, from: "movie.gif")
        await search(dir: dir, check: check)
        try? Data("x".utf8).write(to: folder.appendingPathComponent("note.txt"))

        let model = HistoryModel(folder: folder)
        let s = model.sections(now: now)
        check("기록 날짜 묶음", s.map(\.items.count) == [2, 1, 1] && s[0].title == "오늘" && s[1].title == "어제" && s[2].title.contains("년"),
              s.map(\.title).joined(separator: ", "))
        model.kind = .image; let images = model.sections().flatMap(\.items).count
        model.kind = .movie; let movies = model.sections().flatMap(\.items).count
        model.kind = .all
        check("기록 종류 거르기", images == 2 && movies == 2, "이미지 \(images), 동영상 \(movies)")
        var small = true
        for i in model.items {
            guard let t = await Thumbnails.load(i.url) else { small = false; continue }
            small = small && max(t.size.width, t.size.height) <= 480
        }
        check("기록 썸네일", small, "")
        add("e.png", daysAgo: -0.00001)
        await Moment.pass(700)
        check("새 캡처 자동 반영", model.items.count == 5, "\(model.items.count)개")

        // 배치: 비율을 지키고, 줄이 넘치지 않고, 서로 겹치지 않는다.
        check("썸네일 폭", HistoryLayout.width(ratio: 1.6, height: 100, room: 800) == 160 && HistoryLayout.width(ratio: 0.1, height: 100, room: 800) == 50
              && HistoryLayout.width(ratio: 9, height: 100, room: 800) == 260 && HistoryLayout.width(ratio: 9, height: 280, room: 500) == 500, "")
        let name = "history-test-\(getpid())".box, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let c = HistoryController(model: model, defaults: defaults), host = c.view
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentViewController = c; w.setContentSize(CGSize(width: 900, height: 620))
        w.setFrameOrigin(CGPoint(x: -20000, y: -20000)); w.orderFrontRegardless()
        await Moment.pass(500)
        func at(_ s: Int, _ i: Int) -> IndexPath { IndexPath(item: i, section: s) }
        let g = c.grid, frames = (0..<g.numberOfSections).flatMap { s in (0..<g.numberOfItems(inSection: s)).compactMap { c.layout.layoutAttributesForItem(at: at(s, $0))?.frame } }
        var apart = true
        for (i, a) in frames.enumerated() { for b in frames.dropFirst(i + 1) where a.insetBy(dx: 1, dy: 1).intersects(b) { apart = false } }
        let real = CGFloat(image.width) / CGFloat(image.height), first = (frames.first?.width ?? 0) - HistoryLayout.ring * 2
        check("비율 배치", frames.count == 5 && apart && frames.allSatisfy { $0.maxX <= 900 } && abs(first - (real * c.layout.height).rounded()) <= 1, "\(frames.count)칸, 첫 칸 폭 \(first)")
        let clip = model.facts[folder.appendingPathComponent("c.mov")]
        check("동영상 길이", (clip?.seconds ?? 0) > 0 && clip?.length != nil, clip?.length ?? "없음")
        check("길이 표시", HistoryFacts(pixels: .zero, seconds: 83.6).length == "1:24" && HistoryFacts(pixels: .zero, seconds: 0.2).length == "0:01", "")

        func press(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                           characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
            _ = mods.contains(.command) ? c.command(e) : c.key(e)
        }
        func names() -> [String] { c.selected.map(\.lastPathComponent) }
        press(124); let one = names(); press(124); let two = names(); press(123); let back = names()
        check("방향키로 고르기", one == ["e.png"] && two == [model.sections()[0].items[1].url.lastPathComponent] && back == one, "\(one) \(two) \(back)")
        press(125); let below = names(); press(126)
        check("위아래 방향키", below == ["b.png"] && names() == one, "\(below) \(names())")
        press(124, "", .shift); press(124, "", .shift); let three = c.selected.count; press(123, "", .shift); let less = c.selected.count
        await Moment.pass(400)
        check("⇧로 넓히고 줄이기", three == 3 && less == 2 && !c.barView.isHidden && c.barView.alphaValue > 0.9, "\(three) → \(less), 막대 \(c.barView.alphaValue)")
        for mode in ["light", "dark"] {
            w.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            await Moment.pass(400)
            // 바탕은 창이 그리므로 창틀까지 함께 그린다.
            guard let v = host.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            let l = rep.colorAt(x: rep.pixelsWide - 12, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)?.redComponent ?? -1
            check("기록 창 \(mode)", mode == "dark" ? l < 0.35 : l > 0.75, String(format: "배경 %.2f", l))
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("history-\(mode).png"))
        }
        c.extend(to: at(2, 0)); press(53)
        await Moment.pass(350)
        check("esc로 고르기 풀기", c.selected.isEmpty && c.barView.isHidden, "")
        press(24, "=", .command); let big = c.layout.height; press(27, "-", .command); c.resize(to: 9999); let most = c.layout.height
        check("썸네일 크기", big > HistoryLayout.normal && most == HistoryLayout.heights.upperBound && defaults.double(forKey: Pref.historySize) == Double(most) && c.slider.doubleValue == Double(most), "\(big), \(most)")
        c.resize(to: HistoryLayout.normal)
        c.select([at(0, 0), at(1, 0)])
        check("끌어 놓을 파일", [at(0, 0), at(1, 0)].compactMap { (c.collectionView(g, pasteboardWriterForItemAt: $0) as? NSURL)?.lastPathComponent } == ["e.png", "b.png"], "")
        check("오른쪽 클릭 메뉴", c.menu(empty: false).items.contains { $0.title == "2개를 휴지통으로 옮기기" } && !c.menu(empty: false).items.contains { $0.title == "편집" }
              && c.menu(empty: true).items.count == 2, "")
        // 같은 이름으로 다시 저장하면 새 그림으로 바뀐다.
        let e = folder.appendingPathComponent("e.png"), before = model.items.first { $0.url == e }?.changed
        await Moment.pass(50); try? Library.writePNG(image, to: e, scale: 1)
        await Moment.pass(600)
        check("다시 저장한 그림 알아보기", model.items.first { $0.url == e }?.changed != before, "")
        model.kind = .movie; await Moment.pass(200)
        check("종류를 바꾸면 고르기 정리", Set(names()).isSubset(of: ["c.mov", "d.gif"]) && g.numberOfSections == 2, "\(names())")
        w.close()
    }

    /// 글자가 적힌 예시 그림. lines의 y는 위에서부터 잰 비율.
    static func page(_ lines: [(String, CGFloat)], size: CGSize = CGSize(width: 1200, height: 800), hue: CGFloat = 0.1) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor(hue: hue, saturation: 0.06, brightness: 0.99, alpha: 1).cgColor); ctx.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (t, y) in lines { (t as NSString).draw(at: CGPoint(x: size.width * 0.1, y: size.height * (1 - y)), withAttributes: [.font: NSFont.systemFont(ofSize: 54, weight: .medium), .foregroundColor: NSColor.black]) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    private static func search(dir: URL, check: (String, Bool, String) -> Void) async {
        let k = ["영수증 합계 18,500원", "Weekly Report", "오늘 회의 자료"].map(TextQuery.key)
        func hit(_ q: String, _ typing: Bool = false) -> Bool { TextQuery(q, typing: typing).found(in: k) }
        check("찾기 규칙", hit("영수증") && hit("합계 18,500") && hit("영수증합계") && hit("weekly") && hit("회의 영수증") && !hit("영수증 없음") && !hit("각"), "")
        check("분해된 한글", hit("영수증".decomposedStringWithCanonicalMapping), "")
        check("한글 치는 중", ["ㅇ", "여", "영", "영ㅅ", "영수", "영숮", "영수즈", "영수증", "회으", "회의"].allSatisfy { hit($0, true) } && !hit("영숨", true) && !hit("영숮"), "")
        check("긴 그림 나누기", TextIndex.tiles(width: 1200, height: 2000).count == 1 && TextIndex.tiles(width: 1000, height: 9000).last?.maxY == 9000
              && zip(TextIndex.tiles(width: 1000, height: 9000), TextIndex.tiles(width: 1000, height: 9000).dropFirst()).allSatisfy { $1.minY < $0.maxY }, "")

        let root = dir.appendingPathComponent("search-\(getpid())", isDirectory: true), media = root.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = media.appendingPathComponent("a.png"), b = media.appendingPathComponent("b.png"), long = media.appendingPathComponent("long.png")
        try? Library.writePNG(page([("영수증", 0.2), ("합계 18,500원", 0.8)]), to: a, scale: 1)
        try? Library.writePNG(page([("Weekly Report", 0.5)]), to: b, scale: 1)
        try? Library.writePNG(page([("처음 문단", 0.02), ("마지막 문단", 0.98)], size: CGSize(width: 1000, height: 6000)), to: long, scale: 1)
        // 다른 곳으로 이어 둔 폴더에서도 같은 파일은 같은 주소여야 한다.
        let link = root.appendingPathComponent("link", isDirectory: true); try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: media)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-real-\(getpid())", isDirectory: true); try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try? Data([1]).write(to: temp.appendingPathComponent("a.png")); defer { try? FileManager.default.removeItem(at: temp) }
        let same = [link, temp].map { d in (try? FileManager.default.contentsOfDirectory(at: d.real, includingPropertiesForKeys: nil))?.contains(d.real.appendingPathComponent("a.png")) == true }
        check("이어 둔 폴더에서도 같은 파일은 같은 주소", same == [true, true] && Library.folder.real == Library.folder, "\(same) \(temp.path) → \(temp.real.path)")
        let model = HistoryModel(folder: media)
        model.text.sync(model.items)
        for _ in 0..<SelfTest.patient(150) where model.text.left > 0 { await Moment.pass(100) }
        func find(_ q: String) -> [String] { model.query = TextQuery(q); return model.sections().flatMap(\.items).map(\.url.lastPathComponent) }
        check("그림 속 글자로 찾기", find("영수증") == ["a.png"] && find("report") == ["b.png"] && find("마지막 문단") == ["long.png"] && find("없는말").isEmpty, "남은 것 \(model.text.left)")
        let top = model.text.boxes(a, TextQuery("영수증")), low = model.text.boxes(long, TextQuery("마지막"))
        check("찾은 자리", top.count == 1 && (0.75...0.9).contains(top[0].midY) && low.count == 1 && low[0].midY < 0.05, "\(top.count)·\(low.count)줄 \(top.first?.midY ?? -1) \(low.first?.midY ?? -1)")
        model.text.stop()
        let file = root.appendingPathComponent("text-index.plist"), again = TextIndex(file: file)
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int
        check("읽어 둔 글자 다시 쓰기", again.matches(model.items.first { $0.url == a }!, TextQuery("영수증")) && mode == 0o600, "권한 \(String(mode ?? 0, radix: 8))")
        // 지우거나 가린 뒤에는 예전 글자가 남지 않는다.
        again.sync(model.items.filter { $0.url != a }, read: false)
        let kept = (try? Data(contentsOf: file)).map { d in ["영수증", "18,500"].contains { d.range(of: $0.data(using: .utf16BigEndian)!) != nil || d.range(of: Data($0.utf8)) != nil } } ?? true
        check("지운 캡처의 글자 지우기", !kept && again.boxes(a, TextQuery("영수증")).isEmpty, "")
        await Moment.pass(30); try? Library.writePNG(page([("가린 그림", 0.5)]), to: a, scale: 1); model.reload()
        model.text.sync(model.items, read: false)
        check("다시 저장하면 새로 읽기", model.text.left == 1 && find("영수증").isEmpty, "")
    }

    /// 실제 창에 마우스와 키보드 이벤트를 넣어 확인한다. 보관함 대신 예시 그림이 든 임시 폴더를 쓴다.
    static func live(dir: URL) async {
        let folder = dir.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String = "") {
            lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)")
            try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("history.txt"), atomically: true, encoding: .utf8)
        }
        func wait(_ ms: Int) async { await Moment.pass(ms) }
        let sizes: [(Int, Int, CGFloat)] = [(1600, 1000, 0.62), (1400, 1000, 0.05), (700, 1000, 0.12), (1800, 1000, 0.55), (1500, 1000, 0.95), (1200, 1000, 0.35), (60, 40, 0.8), (600, 3000, 0.7), (1500, 1000, 0.5), (900, 1000, 0.1)]
        for (n, s) in sizes.enumerated() {
            let ctx = CGContext(data: nil, width: s.0, height: s.1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(NSColor(hue: s.2, saturation: 0.22, brightness: 0.97, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: s.0, height: s.1))
            ctx.setFillColor(NSColor(hue: s.2, saturation: 0.65, brightness: 0.8, alpha: 1).cgColor)
            for r in 0..<6 { ctx.fill(CGRect(x: s.0 / 10, y: s.1 * (r + 1) / 8, width: s.0 * (3 + (r * 5 + n) % 6) / 10, height: s.1 / 22)) }
            let u = folder.appendingPathComponent("\(n).png")
            let words: [Int: CGImage] = [1: page([("주간 회의 자료", 0.3), ("방문자 1,240명", 0.6)], hue: 0.6), 4: page([("영수증", 0.2), ("아메리카노 4,500", 0.5), ("합계 18,500원", 0.8)]), 8: page([("영수증 보관함", 0.35), ("Settings", 0.7)], hue: 0.8)]
            try? Library.writePNG(words[n] ?? ctx.makeImage()!, to: u, scale: 2)
            try? FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-Double(n < 7 ? n * 60 : 86400 + n * 60))], ofItemAtPath: u.path)
        }
        let w = HistoryWindow.make(folder: folder, type: FrontWindow.self), c = w.contentViewController as! HistoryController, g = c.grid
        w.isReleasedWhenClosed = false; w.center(); AppWindows.present(w); await wait(900)
        func shot(_ name: String, _ window: NSWindow? = nil) async {
            // 화면 기록 권한 없이도 돌도록 창이 직접 그린 그림을 남긴다.
            guard let v = (window ?? w).contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        func names() -> [String] { c.selected.map { $0.deletingPathExtension().lastPathComponent } }
        func mid(_ s: Int, _ i: Int) -> CGPoint { let f = c.layout.layoutAttributesForItem(at: IndexPath(item: i, section: s))!.frame; return g.convert(CGPoint(x: f.midX, y: f.midY - 10), to: nil) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ mods: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            NSApp.postEvent(event(t, p, mods, clicks), atStart: false)
        }
        func event(_ t: NSEvent.EventType, _ p: CGPoint, _ mods: NSEvent.ModifierFlags, _ clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: p, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: t == .leftMouseUp ? 0 : 1)!
        }
        /// 다른 앱의 확인 창이 떠 있어 앞으로 나오지 못하면, 눌린 자리의 뷰에 직접 전한다. 뒤따르는 끌기와 떼기는 먼저 줄 세워 둔다.
        func down(_ p: CGPoint, _ mods: NSEvent.ModifierFlags = []) {
            if front { NSApp.postEvent(event(.leftMouseDown, p, mods), atStart: true) } else { w.contentView?.superview?.hitTest(p)?.mouseDown(with: event(.leftMouseDown, p, mods)) }
        }
        func click(_ p: CGPoint, _ mods: NSEvent.ModifierFlags = []) async { mouse(.leftMouseUp, p, mods); down(p, mods); await wait(300) }
        func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = [], to window: NSWindow? = nil) async {
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (window ?? NSApp.keyWindow ?? w).windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                if front { NSApp.postEvent(e, atStart: false) }
                else if t == .keyDown { if !mods.contains(.command) || !g.performKeyEquivalent(with: e) { if chars == "a", mods == .command { g.selectAll(nil) } else { g.keyDown(with: e) } } }
            }
            await wait(350)
        }
        let front = w.isKeyWindow
        if !front { FrontWindow.forced = true }
        lines.append(front ? "창이 앞에 있음" : "SKIP  창이 앞에 나오지 못함: 크게 보기는 확인하지 않음")
        check("처음 초점", w.firstResponder === g, "\(w.frame.size)")
        await click(mid(0, 1)); check("클릭으로 고르기", names() == ["1"], "\(names())")
        await click(mid(0, 3), .command); check("⌘클릭으로 더하기", names() == ["1", "3"], "\(names())")
        await shot("1-select")
        await click(mid(0, 0)); await click(mid(0, 4), .shift); check("⇧클릭으로 이어 고르기", names() == ["0", "1", "2", "3", "4"], "\(names())")
        await click(CGPoint(x: w.contentLayoutRect.maxX - 30, y: mid(0, 0).y)); check("빈 곳을 누르면 풀림", names().isEmpty, "\(names())")
        // 빈 곳에서 끌어 고르기
        let a = g.convert(CGPoint(x: 6, y: 30), to: nil), b = mid(0, 1)
        func step(_ i: Int) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8) }
        if front { down(a); for i in 1...8 { mouse(.leftMouseDragged, step(i)) }; mouse(.leftMouseUp, b) }
        else {
            Task { for i in 1...8 { await wait(40); w.sendEvent(event(.leftMouseDragged, step(i), [])) }; w.sendEvent(event(.leftMouseUp, b, [])); mouse(.leftMouseUp, b) }
            for i in 1...8 { mouse(.leftMouseDragged, step(i)) }
            w.sendEvent(event(.leftMouseDown, a, []))
        }
        await wait(900)
        check("끌어서 고르기", names() == ["0", "1"], "\(names())")
        await key(0, "a", .command); check("⌘A", names().count == sizes.count, "\(names().count)")
        await key(53, "\u{1b}"); await click(mid(0, 1)); await key(124, "\u{F703}", [.function, .numericPad]); check("→ 키", names() == ["2"], "\(names())")
        // 크게 보기
        if front {
        await key(49, " "); await wait(900)
        let ql = QLPreviewPanel.shared()!
        check("Space로 크게 보기", c.looking && ql.currentPreviewItem?.previewItemURL?.lastPathComponent == "2.png", ql.currentPreviewItem?.previewItemURL?.lastPathComponent ?? "없음")
        await shot("2-look", ql)
        await key(124, "\u{F703}", [.function, .numericPad], to: ql); await wait(400)
        check("크게 보며 → 키", names() == ["3"] && ql.currentPreviewItem?.previewItemURL?.lastPathComponent == "3.png", "\(names())")
        await key(49, " ", to: ql); await wait(900); check("Space로 닫기", !c.looking && w.isKeyWindow, "")
        } else { await key(124, "\u{F703}", [.function, .numericPad]) }
        // 휴지통과 되돌리기
        let gone = folder.appendingPathComponent("3.png")
        await key(51, "\u{7f}", .command); await wait(1500)
        check("⌘⌫로 버리고 다음 것 고르기", !FileManager.default.fileExists(atPath: gone.path) && names() == ["4"], "\(names())")
        await key(6, "z", .command); await wait(1200)
        check("⌘Z로 되돌리기", FileManager.default.fileExists(atPath: gone.path) && names() == ["3"], "\(names())")
        // 찾기
        for _ in 0..<SelfTest.patient(150) where c.model.text.left > 0 { await wait(100) }
        await key(3, "f", .command); await wait(300)
        let field = c.search.searchField, editor = field.currentEditor() as? NSTextView
        check("⌘F로 검색 칸", editor != nil && w.firstResponder === editor, "")
        editor?.setMarkedText("영", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(150)
        editor?.insertText("영", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor?.setMarkedText("숮", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(500)
        let half = c.model.sections().flatMap(\.items).map(\.url.lastPathComponent)
        editor?.insertText("수증", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(500)
        let full = c.model.sections().flatMap(\.items).map(\.url.lastPathComponent)
        check("치는 대로 찾기", Set(half) == ["4.png", "8.png"] && full == ["4.png", "8.png"] && w.subtitle == "2개 찾음", "\(half) \(full) \(w.subtitle)")
        w.appearance = NSAppearance(named: .aqua); await wait(300); await shot("7-search")
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:))); await wait(300)
        check("Return으로 결과 고르기", names() == ["4"] && w.firstResponder === g, "\(names())")
        await key(53, "\u{1b}"); await key(53, "\u{1b}"); await wait(300)
        check("esc로 찾기 끝내기", c.model.query.isEmpty && field.stringValue.isEmpty && g.numberOfSections == 2, "")
        w.appearance = nil
        // 크기를 바꿔도 보던 것이 제자리에 있다.
        await click(mid(0, 5)); let y0 = mid(0, 5).y
        c.resize(to: 200); await wait(500); await shot("3-large"); check("크게 해도 보임", g.visibleRect.intersects(c.layout.layoutAttributesForItem(at: IndexPath(item: 5, section: 0))!.frame), "\(Int(y0)) → \(Int(mid(0, 5).y))")
        c.resize(to: HistoryLayout.normal); await wait(300)
        w.setContentSize(CGSize(width: 640, height: 480)); await wait(500); await shot("4-narrow")
        let folded = w.toolbar?.items.filter { $0.view != nil && $0.menuFormRepresentation?.submenu?.items.isEmpty == false }.count ?? 0
        c.kindMenu.performActionForItem(at: 2); await wait(200); let movies = g.numberOfSections
        c.kindMenu.performActionForItem(at: 0); await wait(200)
        check("좁은 창의 » 메뉴", folded == 2 && movies == 0 && g.numberOfSections == 2, "\(folded) \(movies) 보이는 것 \(w.toolbar?.visibleItems?.map(\.itemIdentifier.rawValue) ?? [])")
        w.setContentSize(CGSize(width: 900, height: 620)); await wait(300)
        (g.item(at: IndexPath(item: 0, section: 0)) as? HistoryCell)?.face.hover(true); await wait(300)
        for (n, look) in [("5-dark", NSAppearance.Name.darkAqua), ("6-light", .aqua)] { w.appearance = NSAppearance(named: look); await wait(400); await shot(n) }
        w.close(); await wait(200)
    }
}
