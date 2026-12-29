@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 영상에 설명 글 넣기.
@MainActor
enum NoteTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func image(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    /// 왼쪽 위에서 잰 화소.
    private static func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> [UInt8] { EditorTest.pixel(i, x, i.height - 1 - y) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("note-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults }
        sums(dir, check)
        let url = dir.appendingPathComponent("note.mov")
        do { try await DemoFilm.make(url); try await work(url, dir, check); try await window(url, dir, check) } catch { check("설명 글", false, "\(error)") }
    }

    private static func sums(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let k = { (s: String) in NoteRun.parse(s) }
        check("단축키를 찾아냄", k("⌘C를 눌러 복사") == [.key("⌘"), .key("C"), .text("를 눌러 복사")] && k("cmd+shift+4로") == [.key("⌘"), .key("⇧"), .key("4"), .text("로")] && k("⌥Space") == [.key("⌥"), .key("Space")] && k("Ctrl + F12") == [.key("⌃"), .key("F12")] && k("끝나면 ⏎") == [.text("끝나면 "), .key("⏎")], "\(k("cmd+shift+4로")) \(k("Ctrl + F12"))")
        check("보통 글은 그대로", ["A+B 시험", "shift 근무", "Command Line", "나+너", "salt+c", "2+2=4"].allSatisfy { k($0) == [.text($0)] }, "\(["A+B 시험", "shift 근무", "Command Line", "나+너", "salt+c", "2+2=4"].map(k))")
        let a = NoteRun.arrow
        check("방향키를 찾아냄", ["←", "↑", "↓", "→"].allSatisfy { k(a($0) + "로 고르기") == [.key($0), .text("로 고르기")] && k("⌘" + a($0)) == [.key("⌘"), .key($0)] && k("shift+" + $0) == [.key("⇧"), .key($0)] } && k(a("↑") + a("↓")) == [.key("↑"), .key("↓")] && k("␣ ⎋") == [.key("Space"), .text(" "), .key("Esc")], "\(k(a("←") + "로 고르기")) \(k("␣ ⎋"))")
        check("말 사이의 화살표는 글자로", k("파일 → 열기") == [.text("파일 → 열기")] && k("← 뒤로") == [.text("← 뒤로")] && a("⌘") == "⌘", "\(k("파일 → 열기"))")
        let wide = CGSize(width: 1920, height: 1200), tall = CGSize(width: 675, height: 1200), long = "주문을 누르면 바로 다음 화면에서 결제 방법을 고를 수 있습니다"
        for c in [wide, tall, CGSize(width: 300, height: 200)] { for s in Note.Style.allCases { for z in Note.sizes {
            let n = Note(start: 0, end: 1, text: String(repeating: long + " ", count: 6), style: s, size: z), a = NoteArt(n, card: c), f = a.frame(0.5, 1)
            if !CGRect(origin: .zero, size: c).contains(f) || a.draw(space: ZoomPainter.film) == nil { check("긴 글도 화면 안에", false, "\(c) \(s) \(z) \(f)") }
        } } }
        let one = NoteArt(Note(start: 0, end: 1, text: long), card: wide), two = NoteArt(Note(start: 0, end: 1, text: long), card: tall)
        check("좁은 화면에서는 줄을 바꿈", one.lines.count == 1 && two.lines.count >= 2 && two.box.width <= 675 * 0.85, "\(one.lines.count) \(two.lines.count) \(two.box)")
        check("직접 바꾼 줄도 지킴", NoteArt(Note(start: 0, end: 1, text: "가\n나 다"), card: wide).lines == [[.text("가")], [.text("나 다")]], "")
        check("띄어쓰기 없는 긴 글도 나눔", NoteArt(Note(start: 0, end: 1, text: String(repeating: "가", count: 100)), card: tall).box.width <= 675 * 0.85, "")
        let same = NoteArt(Note(start: 0, end: 1, text: "저장", size: 1), card: wide), m = NoteArt.margin(wide)
        check("끝에 붙인 글은 길이와 상관없이 여백이 같음", abs(same.frame(1, 1).maxX - (1920 - m)) < 0.01 && abs(one.frame(0.5, 1).maxY - (1200 - m)) < 0.01 && abs(one.frame(0, 0).minX - m) < 0.01, "")
        let id = UUID(), b = { NoteFilm.beat(id, 1, 4, $0) }
        var jump = 0.0; for i in 0..<240 { jump = max(jump, abs((b(1 + Double(i) / 80)?.alpha ?? 0) - (b(1 + Double(i + 1) / 80)?.alpha ?? 0))) }
        check("부드럽게 나타나고 사라짐", b(0.99) == nil && b(4) == nil && b(1)!.alpha < 0.01 && b(2)!.alpha == 1 && b(2)!.drop == 0 && b(3.99)!.alpha < 0.05 && jump < 0.12, "\(jump)")
        let raw = [Note(start: 5, end: 6, text: "나"), Note(start: 1, end: 3, text: "가"), Note(start: 2, end: 4, text: "겹침"), Note(start: 7, end: 8), Note(start: 9, end: 99, text: "밖"), Note(start: 7, end: 8, text: "x", x: .nan)]
        check("깨지거나 겹친 글은 버림", Note.checked(raw, 10).map(\.text) == ["가", "나"], "\(Note.checked(raw, 10).map(\.text))")
        // 눈으로 볼 그림
        for (i, t) in ["←\u{FE0E}→\u{FE0E}로 고르고 ⏎", "⌘←\u{FE0E} ⇧↓\u{FE0E} ⌥↑\u{FE0E} ␣ ⎋ ⇥ ⌫", "파일 → 열기를 누르세요"].enumerated() {
            if let g = NoteArt(Note(start: 0, end: 1, text: t), card: wide).draw(space: ZoomPainter.film) { try? Library.writePNG(g, to: dir.appendingPathComponent("note-keys-\(i).png"), scale: 1) }
        }
        for (i, c) in [wide, tall].enumerated() {
            let g = Renderer.bitmap(Int(c.width), Int(c.height))!; g.setFillColor(CGColor(srgbRed: 0.93, green: 0.9, blue: 0.85, alpha: 1)); g.fill(CGRect(origin: .zero, size: c))
            for j in 0..<30 { g.setFillColor(CGColor(srgbRed: CGFloat(j % 3) / 3 + 0.2, green: 0.5, blue: CGFloat(j % 5) / 5, alpha: 1)); g.fill(CGRect(x: CGFloat(j) * c.width / 30, y: CGFloat(j % 4) * c.height / 8, width: c.width / 60, height: c.height / 6)) }
            let base = g.makeImage()!
            for s in Note.Style.allCases {
                let n = Note(start: 0, end: 3, text: s == .title ? "주문 한 번에 끝내기" : "⌘⇧4를 누르고 주문을 누르면 바로 결제로 넘어갑니다", style: s, y: s.rest)
                g.draw(base, in: CGRect(origin: .zero, size: c)); NoteFilm([n], card: c, space: CGColorSpace(name: CGColorSpace.sRGB)!)?.paint(1.5, at: CGRect(origin: .zero, size: c), g)
                try? Library.writePNG(g.makeImage()!, to: dir.appendingPathComponent("note-art-\(i)-\(s.rawValue).png"), scale: 1)
            }
        }
    }

    private static func work(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url), m.raw != nil else { check("글을 넣을 영상 열기", false, ""); return }
        let clean = m.done.count
        m.seek(2); m.insertNote(); check("재생선 자리에서 바로 쓰기 시작", m.notes.count == 1 && m.writing == m.notes[0].id && m.side == .note && abs(m.notes[0].start - 2) < 0.02 && abs(m.notes[0].length - Note.usual) < 0.05, "\(m.notes)")
        m.finishWriting(); check("아무것도 안 쓰면 없던 일", m.notes.isEmpty && m.done.count == clean && !m.changed, "\(m.done.count)")
        m.insertNote(); m.type("⌘C를 눌러 복사합니다"); m.setNote(size: 1.3); m.finishWriting()
        check("넣고 쓴 것이 한 번에 취소됨", m.done.count == clean + 1 && m.changed && m.pickedWords?.size == 1.3, "\(m.done.count)")
        check("파일에 남음", MovieNote.work(url, duration: 14)?.notes == m.notes, "")
        m.undo(); let gone = m.notes.isEmpty && m.pickedNote == nil; m.redo(); check("취소와 되돌리기", gone && m.notes.count == 1, "")
        m.seek(3); m.insertNote(); check("글이 있는 자리에서는 그 글을 고침", m.notes.count == 1 && m.writing == m.notes[0].id, ""); m.finishWriting()
        // 옮기기와 겹침
        m.seek(8); m.insertNote(); m.type("둘째"); m.finishWriting()
        let a = m.notes[0], c = m.notes[1]
        m.edit { m.drag(a, .whole, by: 20) }; check("이웃을 넘지 않음", abs(m.notes[0].end - c.start) < 0.02 && abs(m.notes[0].length - a.length) < 0.02, "\(m.notes.map { ($0.start, $0.end) })"); m.undo()
        m.edit { m.drag(a, .start, by: 20) }; check("너무 짧아지지 않음", abs(m.notes[0].length - Note.shortest) < 0.02, "\(m.notes[0].length)"); m.undo()
        m.pickNote(c.id); let at = m.notes[1].start; m.nudge(0.5); check("화살표 키로 옮김", abs(m.notes[1].start - at - 0.5) < 0.02, ""); m.undo()
        // 모양을 바꾸면 자리도
        m.pickNote(a.id); m.setNote(.title); check("제목은 가운데로", m.notes[0].y == 0.5 && m.notes[0].style == .title, ""); m.changeNote { $0.x = 0.3; $0.y = 0.2 }; m.setNote(.pill); check("직접 옮긴 자리는 지킴", m.notes[0].y == 0.2 && m.notes[0].x == 0.3, ""); m.undo(); m.undo(); m.undo()
        check("셋 다 따로 취소", m.notes[0] == a, "\(m.notes[0])")
        // 복사와 붙이기
        let board = NSPasteboard(name: .init("peeko-note-\(getpid())")); defer { board.releaseGlobally() }
        m.copyNote(board); m.seek(11.4); let ok = m.pasteNote(board), p = m.pickedWords
        check("같은 모양으로 붙음", ok && m.notes.count == 3 && p?.text == a.text && p?.size == 1.3 && p?.id != a.id && p.map { abs($0.start - 11.4) < 0.02 } == true, "\(String(describing: p))"); m.undo()
        m.seek(a.start + 0.5); _ = m.pasteNote(board); check("글 위에서 붙이면 바로 뒤에", m.pickedWords.map { abs($0.start - a.end) < 0.03 } == true && m.notes.count == 3, "\(m.notes.map { ($0.start, $0.end) })"); m.undo()
        board.clearContents(); board.setString("다른 앱의 글\n", forType: .string); m.seek(11.4); check("다른 앱의 글자도 붙음", m.pasteNote(board) && m.pickedWords?.text == "다른 앱의 글", ""); m.undo()
        board.clearContents(); check("붙일 것이 없으면 그대로", !m.pasteNote(board) && m.notes.count == 2, "")
        // 저장
        m.setZoom(false)
        func size(_ n: Note, _ card: CGSize) -> CGRect { NoteArt(n, card: card).frame(n.x, n.y) }
        let out = try await m.export(); defer { if out != url { try? FileManager.default.removeItem(at: out) } }
        let i = try await image(out, 3.2), src = try await image(url, 3.2), r = size(a, CGSize(width: i.width, height: i.height)); try? Library.writePNG(i, to: dir.appendingPathComponent("note-out.png"), scale: 1)
        func gap(_ x: Int, _ y: Int) -> Int { let p = pixel(i, x, y), q = pixel(src, x, y); return (0..<3).map { abs(Int(p[$0]) - Int(q[$0])) }.max()! }
        let inside = pixel(i, Int(r.minX + r.height * 0.45), Int(r.minY + 8))
        check("저장한 영상에 글이 담김", i.width == src.width && inside[0] < 150 && gap(Int(r.minX) + 40, Int(r.midY)) > 30, "\(r) \(inside)")
        check("글 밖은 그대로", [(40, 40), (Int(r.midX), Int(r.minY) - 60), (Int(r.minX) - 40, Int(r.midY))].allSatisfy { gap($0.0, $0.1) < 14 }, "")
        let q = try await image(out, 6), w = try await image(url, 6), y = Int(r.midY)
        check("글이 없는 때는 그대로", stride(from: 600, to: 1300, by: 50).allSatisfy { abs(Int(pixel(q, $0, y)[0]) - Int(pixel(w, $0, y)[0])) < 14 }, "")
        // 줌이 있어도 글은 같은 자리에
        m.edit { m.zoomOn = true; m.zooms = [Zoom(start: 1.5, end: 6, scale: 2, stops: [.init(t: 1.5, x: 0.3, y: 0.3)])] }
        let near = try await m.export(), z = try await image(near, 3.2); try? Library.writePNG(z, to: dir.appendingPathComponent("note-zoom.png"), scale: 1); try? FileManager.default.removeItem(at: near)
        // 자판 하나의 밝은 자리를 견준다.
        func bright(_ i: CGImage) -> CGRect { var b = CGRect.null; for x in stride(from: Int(r.minX), to: Int(r.minX + r.height * 1.6), by: 2) { for y in stride(from: Int(r.minY) + 6, to: Int(r.maxY) - 6, by: 2) where pixel(i, x, y).prefix(3).allSatisfy({ $0 > 236 }) { b = b.union(CGRect(x: x, y: y, width: 1, height: 1)) } }; return b }
        let one = bright(i), two = bright(z); check("줌이 다가가도 글의 자리와 크기는 그대로", one.width > 20 && abs(one.minX - two.minX) < 4 && abs(one.width - two.width) < 5 && abs(one.minY - two.minY) < 4, "\(one) \(two)"); m.undo()
        // 배경, 비율, 자르기와 함께
        m.changeStage { $0.backdrop = 5; $0.padding = 0.07; $0.ratio = 1 }
        let wrap = try await m.export(); try? Library.writePNG(try await image(wrap, 3.2), to: dir.appendingPathComponent("note-backdrop.png"), scale: 1); try? FileManager.default.removeItem(at: wrap); m.undo()
        // GIF
        var short = Trim(duration: 14); short.setStart(3); short.setEnd(3.5)
        for (n, plate) in [("plain", nil as Plate?), ("plate", { m.changeStage { $0.backdrop = 5; $0.padding = 0.07 }; let p = m.gifPlate(); m.undo(); return p }())] {
            let gif = dir.appendingPathComponent("note-\(n).gif"), card = plate?.card.size ?? CGSize(width: 960, height: 600), f = m.noteFilm(card: card, space: CGColorSpace(name: CGColorSpace.sRGB)!)
            try await GIF.convert(url, to: gif, trim: short, plate: plate, pointer: nil, notes: f)
            let g = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 2, nil)!, r = size(a, card), o = plate.map { CGPoint(x: $0.card.minX, y: $0.size.height - $0.card.maxY) } ?? .zero
            let p = pixel(g, Int(o.x + r.minX + r.height * 0.45), Int(o.y + r.minY + 5))
            check("GIF에도 글이 담김 (\(n))", p[0] < 160, "\(g.width)×\(g.height) \(p)")
        }
        // 조각을 지우면 함께
        let reel = m.reel; m.reel = Reel(duration: 14, clips: [Clip(start: 0, end: 1.5), Clip(start: 7, end: 14)]); check("지운 곳의 글은 보이지 않음", m.joinedNotes.map(\.text) == ["둘째"] && abs(m.joinedNotes[0].start - 2.5) < 0.03, "\(m.joinedNotes.map { ($0.text, $0.start) })"); m.reel = reel
        while m.done.count > clean { m.undo() }
        check("모두 취소하면 원본 그대로", !m.changed && m.notes.isEmpty, ""); m.close()
        let again = await MovieModel.load(url); check("다시 열어도 글이 없음", again?.notes.isEmpty == true, ""); again?.close()
    }

    private static func window(_ url: URL, _ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        guard let m = await MovieModel.load(url) else { check("글 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1240, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless(); defer { w.close() }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("note-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func key(_ s: String, _ code: UInt16 = 0, _ f: NSEvent.ModifierFlags = []) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)! }
        await nap(700)
        guard let s = find(host, MovieStage.Screen.self) else { check("영상 자리", false, ""); return }
        func run(_ ms: Int) async { for _ in 0..<ms / 16 { s.tick(); await nap(16) } }
        check("처음에는 글 줄이 없음", !m.showsNotes, "")
        m.seek(2); m.insertNote(); await run(500)
        guard let pen = find(host, NotePen.self) else { check("글상자가 열림", false, ""); return }
        check("글상자에 바로 쓸 수 있음", w.firstResponder === pen && m.pen === pen && s.noteSpot != nil, "\(String(describing: s.noteSpot))"); snap("empty")
        let narrow = s.noteSpot!.width
        pen.insertText("주문을 누르면", replacementRange: pen.selectedRange()); await run(100); check("쓰는 대로 담기고 상자가 맞춰짐", m.notes[0].text == "주문을 누르면" && s.noteSpot!.width != narrow, "\(s.noteSpot!)")
        // 한글을 조합하는 동안 모양이 바뀌어도 끊기지 않아야 한다.
        pen.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: pen.selectedRange()); await run(50); pen.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await run(50)
        check("한글 조합이 이어짐", pen.hasMarkedText() && pen.string == "주문을 누르면한" && m.notes[0].text == pen.string, "\(pen.string)"); pen.insertText("", replacementRange: pen.markedRange()); pen.unmarkText()
        // 방향키는 한 번에 지워지고, 글과 함께 담겨 다시 열어도 자판으로 남는다.
        do {
            let plain = pen.string; m.typeKey(NoteRun.arrow("←")); m.typeKey(NoteRun.arrow("→")); await run(60)
            let kept = m.notes[0].text, again = (try? JSONDecoder().decode(Note.self, from: JSONEncoder().encode(m.notes[0])))?.text ?? "", runs = NoteRun.parse(again)
            pen.deleteBackward(nil); let one = NoteRun.parse(pen.string).last; pen.deleteBackward(nil); await run(60)
            check("방향키 단추", kept == plain + "←\u{FE0E}→\u{FE0E}" && again == kept && runs.suffix(2) == [.key("←"), .key("→")] && one == .key("←") && pen.string == plain, "\(runs) \(pen.string)")
        }
        m.typeKey("⌘"); check("기호 단추는 쓰던 자리에", pen.string.hasSuffix("⌘"), pen.string); pen.insertText(" 바로 ⌘⏎", replacementRange: NSRange(location: (pen.string as NSString).length - 1, length: 1)); await run(100); snap("typing")
        check("쓰는 동안 단축키가 새지 않음", pen.take(key("z", 6)) && m.zooms.isEmpty && pen.string.hasSuffix("z"), pen.string); pen.deleteBackward(nil)
        check("⌘A와 ⌘C는 글상자에서", pen.take(key("a", 0, .command)) && pen.selectedRange().length == (pen.string as NSString).length, "")
        pen.setSelectedRange(NSRange(location: (pen.string as NSString).length, length: 0)); let box = s.noteSpot!, rows = pen.wanted.height
        pen.insertText("\n둘째 줄", replacementRange: pen.selectedRange()); await run(60); check("줄을 바꾸면 상자도 커짐", pen.wanted.height > rows * 1.8 && s.noteSpot!.height > box.height * 1.4, "\(pen.wanted)");
        pen.insertText("", replacementRange: (pen.string as NSString).range(of: "\n둘째 줄"))
        await run(60); let typed = s.noteSpot!
        pen.doCommand(by: #selector(NSResponder.insertNewline(_:))); await run(300)
        check("⏎로 마침", m.writing == nil && m.notes[0].text == "주문을 누르면 바로 ⌘⏎" && find(host, NotePen.self) == nil, "\(m.notes[0].text)"); snap("done")
        check("마쳐도 글의 자리가 튀지 않음", abs(s.noteSpot!.midX - typed.midX) < 2 && abs(s.noteSpot!.maxY - typed.maxY) < 2, "\(typed) \(s.noteSpot!)")
        // 끌어서 옮기기
        let n = m.done.count, room = s.room, r0 = s.convert(s.noteSpot!, to: nil), from = CGPoint(x: r0.midX, y: r0.midY)
        mouse(.leftMouseDown, from); for i in 1...10 { mouse(.leftMouseDragged, CGPoint(x: from.x - CGFloat(i) * 4 + 3, y: from.y + CGFloat(i) * room.height * 0.045)); await run(16) }
        snap("drag"); let mid = s.noteSpot!; mouse(.leftMouseUp, CGPoint(x: from.x - 37, y: from.y + room.height * 0.45)); await run(200)
        check("끈 만큼 옮겨짐", abs(mid.midX - (s.convert(r0, from: nil).midX - 37)) < 3 && m.notes[0].x != 0.5 && m.done.count == n + 1 && m.writing == nil && !m.playing, "\(mid) \(m.notes[0].x) \(m.notes[0].y)")
        let r1 = s.convert(s.noteSpot!, to: nil), p1 = CGPoint(x: r1.midX, y: r1.midY), to = CGPoint(x: p1.x + 34, y: p1.y + room.height * 0.5)
        mouse(.leftMouseDown, p1); mouse(.leftMouseDragged, CGPoint(x: p1.x + 20, y: p1.y + 20)); mouse(.leftMouseDragged, to); await run(60); snap("guide"); mouse(.leftMouseUp, to); await run(100)
        check("가운데와 끝에 달라붙음", m.notes[0].x == 0.5 && m.notes[0].y == 0, "\(m.notes[0].x) \(m.notes[0].y)")
        // 누르면 고치기, 밖을 누르면 마치기
        let r2 = s.convert(s.noteSpot!, to: nil); mouse(.leftMouseDown, CGPoint(x: r2.midX, y: r2.midY)); mouse(.leftMouseUp, CGPoint(x: r2.midX, y: r2.midY)); await run(150)
        check("누르면 그 자리에서 고침", m.writing == m.notes[0].id && find(host, NotePen.self)?.string == m.notes[0].text, "")
        let off = s.convert(CGPoint(x: room.midX, y: room.midY), to: nil); mouse(.leftMouseDown, off); mouse(.leftMouseUp, off); await run(150); check("밖을 누르면 담기만 함", m.writing == nil && !m.playing && m.notes.count == 1, "")
        check("고른 글의 ⌘C", m.pickedWords != nil && !m.noteKey(key("s", 1, .command)), "")
        // 모서리를 끌어 크기 바꾸기. 위 가운데에 붙어 있으니 위 끝은 그대로여야 한다.
        m.pickNote(m.notes[0].id); await run(100); let b0 = s.noteSpot!, steps = m.done.count, tip = CGPoint(x: b0.maxX + 4 - (b0.height / 2 + 4) * 0.293, y: b0.minY - 4 + (b0.height / 2 + 4) * 0.293), far = CGPoint(x: b0.midX + (tip.x - b0.midX) * 1.6, y: b0.maxY + (tip.y - b0.maxY) * 1.6)
        mouse(.leftMouseDown, s.convert(tip, to: nil)); for i in 1...8 { let k = CGFloat(i) / 8; mouse(.leftMouseDragged, s.convert(CGPoint(x: tip.x + (far.x - tip.x) * k, y: tip.y + (far.y - tip.y) * k), to: nil)); await run(16) }
        await run(60); snap("stretch"); mouse(.leftMouseUp, s.convert(far, to: nil)); await run(60); let b1 = s.noteSpot!
        check("모서리를 끌면 손을 따라 커짐", abs(m.notes[0].size - 1.6) < 0.06 && abs(b1.width / b0.width - 1.6) < 0.08 && abs(b1.maxY - b0.maxY) < 1.5 && abs(b1.midX - b0.midX) < 1.5 && m.done.count == steps + 1 && m.writing == nil, "\(m.notes[0].size) \(b0) \(b1)")
        m.undo(); m.changeNote { $0.x = 1; $0.y = 1 }; await run(60); let c0 = s.noteSpot!; m.stretchNote(1.7); await run(60); let c1 = s.noteSpot!; m.setNote(.sub); await run(60); let c2 = s.noteSpot!
        check("크기와 모양을 바꿔도 맞춘 끝은 그대로", abs(c0.maxX - c1.maxX) < 1 && abs(c0.minY - c1.minY) < 1 && abs(c2.maxX - c1.maxX) < 1 && abs(c2.minY - c1.minY) < 1 && c1.width > c0.width * 1.4, "\(c0) \(c1) \(c2)"); m.undo(); m.undo(); m.undo()
        m.stretchNote(1.29); let near = m.notes[0].size; m.stretchNote(99); let top = m.notes[0].size; m.stretchNote(0.01); check("프리셋에 붙고 끝을 넘지 않음", near == 1.3 && top == Note.most && m.notes[0].size == Note.least, "\(near) \(top)"); m.undo(); m.undo(); m.undo(); m.pickNote(m.notes[0].id); await run(300); snap("panel")
        let back = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
        let erased = m.eraseKey(back) && m.notes.isEmpty; m.undo(); let kept = !m.eraseKey(back) && m.notes.count == 1; m.pickNote(m.notes[0].id); check("자판의 ⌫로 고른 글만 지움", erased && kept, "\(erased) \(kept)")
        m.edit { m.zoomOn = true; m.zooms = [Zoom(start: 5, end: 7, stops: [.init(t: 5, x: 0.5, y: 0.5)])] }; m.pick(m.zooms[0].id); check("줌도 같은 ⌫로 지움", m.eraseKey(back) && m.zooms.isEmpty && m.notes.count == 1, ""); m.undo(); m.undo(); m.pickNote(m.notes[0].id)
        for st in Note.Style.allCases { m.setNote(st); await run(350); snap("look-\(st.rawValue)") }
        m.changeStage { $0.ratio = 9.0 / 16; $0.fills = true }; await run(800); snap("tall"); m.undo(); await run(600)
        m.dropPick(); await run(300); snap("idle"); check("고른 것이 없으면 안내", m.pickedWords == nil && m.side == .note, "")
        m.seek(1.8); m.togglePlay(); await SelfTest.until(700, tick: s.tick) { m.playing && s.noteSpot == nil }; let live = s.noteSpot, ran = m.playing; m.stopPlaying(); await run(200); check("재생하는 동안에는 잡히지 않음", ran && live == nil, "")
        m.pickNote(m.notes[0].id); m.removeNote(); await run(300); check("지우기", m.notes.isEmpty && s.noteSpot == nil, "")
        w.appearance = NSAppearance(named: .aqua); m.seek(2); m.insertNote(); m.type("밝은 모양"); m.finishWriting(); await run(500); snap("light"); m.close()
    }
}
