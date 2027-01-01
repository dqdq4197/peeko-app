@testable import PeekoCore
import AppKit
import SwiftUI

/// 이미지 속 글자 고쳐 쓰기를 화소와 실제 이벤트로 점검한다.
@MainActor
enum RewriteTest {
    /// 바탕마다 다른 색과 굵기의 글이 있는 화면. words를 끄면 바탕만 그린다.
    private struct Row { var text: String, size: CGFloat, weight: NSFont.Weight, kind = 0, ink: CGColor, ground: Int }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static let rows: [Row] = [
        Row(text: "담당자 김민수 010 연락처", size: 32, weight: .regular, ink: rgb(0.1, 0.1, 0.12), ground: 0),
        Row(text: "Invoice total amount 48,900", size: 28, weight: .bold, ink: rgb(0.05, 0.3, 0.75), ground: 0),
        Row(text: "Dark mode sidebar title", size: 30, weight: .medium, ink: rgb(0.92, 0.92, 0.94), ground: 1),
        Row(text: "부드럽게 변하는 배경 위의 글", size: 40, weight: .semibold, ink: rgb(1, 1, 1), ground: 2),
        Row(text: "let value = makeRequest()", size: 26, weight: .regular, kind: 2, ink: rgb(0.7, 0.15, 0.45), ground: 3),
        Row(text: "Photo caption goes here", size: 36, weight: .bold, ink: rgb(1, 1, 1), ground: 4),
        Row(text: "저장하기", size: 28, weight: .semibold, ink: rgb(1, 1, 1), ground: 5),
    ]
    private static let W = 1200, tall = 110
    private static func band(_ i: Int) -> CGRect { CGRect(x: 0, y: (rows.count - 1 - i) * tall, width: W, height: tall) }
    private static func picture(words: Bool) -> CGImage {
        let c = Renderer.bitmap(W, tall * rows.count)!
        for (i, r) in rows.enumerated() {
            let b = band(i)
            c.setFillColor([rgb(1, 1, 1), rgb(0.12, 0.12, 0.14), rgb(0, 0, 0), rgb(0.96, 0.96, 0.97), rgb(0, 0, 0), rgb(1, 1, 1)][r.ground]); c.fill(b)
            if r.ground == 2 {
                c.saveGState(); c.clip(to: b)
                c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(0.2, 0.35, 0.9), rgb(0.75, 0.3, 0.6)] as CFArray, locations: nil)!, start: b.origin, end: CGPoint(x: b.maxX, y: b.maxY), options: [])
                c.restoreGState()
            }
            if r.ground == 4 { for y in stride(from: 0, to: tall, by: 5) { for x in stride(from: 0, to: W, by: 5) {
                let v = 0.28 + 0.12 * sin(CGFloat(x) / 37) * cos(CGFloat(y) / 19) + CGFloat((x * 7919 + y * 104729) % 97) / 97 * 0.05
                c.setFillColor(rgb(v * 0.7, v, v * 0.8)); c.fill(CGRect(x: Int(b.minX) + x, y: Int(b.minY) + y, width: 5, height: 5))
            } } }
            if r.ground == 5 { c.setFillColor(rgb(0, 0.48, 1)); c.addPath(CGPath(roundedRect: CGRect(x: 60, y: b.minY + 28, width: 190, height: 54), cornerWidth: 14, cornerHeight: 14, transform: nil)); c.fillPath() }
            guard words else { continue }
            c.textPosition = CGPoint(x: 90, y: b.minY + 42); c.setFillColor(r.ink)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: r.text, attributes: [.font: Mark.font(r.kind, r.size, r.weight.rawValue), Mark.inkFromContext: true])), c)
        }
        return c.makeImage()!
    }

    /// 실제로 뜬 창에 이벤트를 차례로 보내, 더블클릭부터 글을 쳐서 마치기까지 사람이 할 때와 같은 길로 본다.
    static func live(dir: URL, check: (String, Bool, String) -> Void) async {
        func nap(_ ms: Int) async { await Moment.pass(ms) }
        let store = UserDefaults.box("rewrite-live-\(getpid())")
        defer { store.removePersistentDomain(forName: "rewrite-live-\(getpid())") }
        let e = Editor(image: picture(words: true), scale: 1, defaults: store), c = CanvasView(editor: e), room = PanelRoom(), bar = TitleBar()
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; room.window = w; room.canvas = c
        bar.attach(w, content: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}, room: room, bar: bar))
        w.center(); AppWindows.present(w)
        w.makeFirstResponder(c); await nap(600)
        check("창이 뜨면 바로 단축키를 받음", w.firstResponder === c, "\(w.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ n: Int) {
            let v = NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!
            // 점검 창이 활성 창이 아니면 macOS가 첫 클릭을 넘기지 않는다. 그때는 그 자리에 있는 뷰에 바로 준다.
            if w.isKeyWindow { NSApp.postEvent(v, atStart: false); return }
            guard let hit = w.contentView!.hitTest(w.contentView!.superview!.convert(v.locationInWindow, from: nil)) else { return }
            if t == .leftMouseDown { hit.mouseDown(with: v) } else { hit.mouseUp(with: v) }
        }
        func key(_ s: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            // 점검은 앱을 뒤에 띄우므로 키는 앱이 아니라 창에 바로 보낸다.
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                let v = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
                if flags.contains(.command) { if t == .keyDown { _ = w.press(v) } } else { w.sendEvent(v) }
            }
        }
        func double(_ p: CGPoint) async { for n in 1...2 { mouse(.leftMouseDown, p, n); mouse(.leftMouseUp, p, n); await nap(90) }; await nap(350) }
        key("t", 17); for _ in 0..<SelfTest.patient(100) where e.textLines == nil { await nap(50) }
        let spot = CGPoint(x: 420, y: band(1).minY + 52)   // 48,900
        check("T로 텍스트 도구", e.tool == .text, "\(e.tool)")
        mouse(.leftMouseDown, spot, 1); mouse(.leftMouseUp, spot, 1); await nap(450)
        let once = c.field.map { ($0.string as NSString).substring(with: $0.selectedRange()) }
        check("실제 창에서 한 번 클릭하면 바로 고침", once == "48,900" && w.firstResponder === c.field, "\(once ?? "-")")
        key("\u{1b}", 53); await nap(700)
        check("고치지 않고 Esc면 그대로", e.drawing.marks.isEmpty && c.field == nil && !e.canUndo, "\(e.drawing.marks.count)")
        await double(spot)
        let word = c.field.map { ($0.string as NSString).substring(with: $0.selectedRange()) }
        EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-rewrite-open.png"))
        check("실제 창에서 더블클릭하면 낱말이 골라짐", e.tool == .text && word == "48,900" && w.firstResponder === c.field, "\(word ?? "-")")
        for (s, k) in [("7", 26), ("5", 23), ("0", 29)] as [(String, UInt16)] { key(s, k); await nap(40) }
        key("\r", 36); await nap(350)
        let done = e.drawing.marks.first?.text
        EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-rewrite-done.png"))
        check("쳐서 고치고 Return으로 마침", done == "Invoice total amount 750" && c.field == nil && e.drawing.marks.count == 1, "\(done ?? "-")")
        key("z", 6, .command); await nap(300)
        check("⌘Z 한 번으로 원래대로", e.drawing.marks.isEmpty, "\(e.drawing.marks.count)")
        w.close()
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 글자 인식을 코어보다 많이 한꺼번에 시켜도 멈추지 않아야 한다.
        let many = ProcessInfo.processInfo.activeProcessorCount * 2, page = SelfTest.pageImage(width: 640, height: 400), began = Date()
        let ended = await withTaskGroup(of: Int.self) { g in
            g.addTask { try? await Task.sleep(for: .seconds(SelfTest.patient(60))); return -1 }
            for _ in 0..<many { g.addTask { _ = await TextLines.find(in: page); return 1 } }
            var n = 0
            for await v in g { if v < 0 { break }; n += v; if n == many { break } }
            g.cancelAll()
            return n
        }
        check("글자 인식을 한꺼번에 많이 시켜도 멈추지 않음", ended == many, String(format: "%d/%d, %.1f초", ended, many, Date().timeIntervalSince(began)))
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func bytes(_ i: CGImage) -> [UInt8] { let c = Renderer.bitmap(i.width, i.height)!; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * i.height)) }
        let shot = picture(words: true), bare = picture(words: false), clean = bytes(bare), full = bytes(shot), stride = clean.count / shot.height
        /// 줄 하나에서 두 그림이 가장 크게 다른 정도와 평균.
        func off(_ a: [UInt8], _ b: [UInt8], _ i: Int) -> (most: Int, mean: Double) {
            var most = 0, sum = 0, n = 0
            for y in i * tall..<(i + 1) * tall { for x in 0..<W { for c in 0..<3 { let k = y * stride + x * 4 + c, d = abs(Int(a[k]) - Int(b[k])); most = max(most, d); sum += d; n += 1 } } }
            return (most, Double(sum) / Double(n))
        }
        let suite = "rewrite-test-\(getpid())", store = UserDefaults.box(suite)
        defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: shot, scale: 1, defaults: store)
        let start = Date()
        e.tool = .text
        for _ in 0..<SelfTest.patient(200) where e.textLines == nil { await Moment.pass(50) }
        print("INFO  글자 찾기 \(Int(Date().timeIntervalSince(start) * 1000)) ms")

        var made: [Mark?] = [], slowest = 0.0
        for (i, r) in rows.enumerated() {
            let y = band(i).minY + 42 + r.size * 0.3
            guard let p = e.phrase(at: P(105, y)) else { made.append(nil); check("글자 찾기: \(r.text)", false, "없음"); continue }
            let t = Date(), m = e.rewritten(p)
            slowest = max(slowest, Date().timeIntervalSince(t))
            made.append(m)
            guard let m else { check("바꿀 글 만들기: \(r.text)", false, "nil"); continue }
            var gone = Drawing(), same = Drawing(), one = m
            one.text = ""; gone.marks = [one]
            var kept = m; kept.text = r.text; same.marks = [kept]   // 인식이 틀려도 모양만 견준다.
            let g = off(bytes(e.renderer.export(gone)!), clean, i), s = off(bytes(e.renderer.export(same)!), full, i), was = off(full, clean, i)
            check("지운 자리에 티가 없음: \(r.text)", g.most <= (r.ground == 4 ? 60 : r.ground == 2 ? 4 : 1), "가장 큰 차이 \(g.most)")
            let c = m.color.components ?? [], want = r.ink.components!
            check("색과 크기와 굵기가 비슷함: \(r.text)", zip(c, want).allSatisfy { abs($0 - $1) < 0.06 } && abs(m.fontSize / r.size - 1) < 0.05 && abs((m.heft ?? 9) - r.weight.rawValue) < 0.21 && m.font == r.kind,
                  "크기 \(m.fontSize)/\(r.size) 굵기 \(m.heft ?? 9)/\(r.weight.rawValue) 서체 \(m.font) 읽음 '\(m.text)'")
            check("다시 써도 원래 자리: \(r.text)", s.mean < was.mean * 0.35, String(format: "%.2f / %.2f", s.mean, was.mean))
        }
        check("바탕 되살리기가 빠름", slowest < SelfTest.slack(0.15), "\(Int(slowest * 1000)) ms")
        guard let first = made[0], let button = made[6] else { return }

        // 실제 창에서
        let c = CanvasView(editor: e), size = CGSize(width: 1040, height: 760)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded(); await Moment.pass(200)
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int, _ flags: NSEvent.ModifierFlags = []) -> NSEvent { NSEvent.mouseEvent(with: type, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)! }
        /// 입력 칸이 위에 있으면 실제처럼 그 칸이 먼저 받는다.
        func press(_ p: CGPoint, _ clicks: Int) {
            let v = c.convert(p.applying(c.transform), to: nil), top = host.hitTest(host.superview!.convert(v, from: nil))
            (top is TextEntry ? top! : c).mouseDown(with: mouse(.leftMouseDown, p, clicks)); c.mouseUp(with: mouse(.leftMouseUp, p, clicks))
        }
        func double(_ p: CGPoint) { press(p, 1); press(p, 2) }
        func finish() { c.field?.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }
        let name = P(first.patch!.rect.minX + 150, first.patch!.rect.midY)
        c.mouseMoved(with: mouse(.mouseMoved, name, 0))
        let lit = c.readable; await shoot("hover")
        let told = c.editHint.shown
        c.mouseMoved(with: mouse(.mouseMoved, name, 0, .option)); let plain = c.readable == nil && !c.editHint.shown
        c.mouseMoved(with: mouse(.mouseMoved, name, 0))
        check("머물면 안내가 나오고 ⌥를 누르면 사라짐", told && plain && c.readable != nil, "\(told) \(plain)")
        c.mouseMoved(with: mouse(.mouseMoved, P(1000, 300), 0))
        check("글자 위에 올리면 테두리", lit != nil && c.readable == nil, "\(lit ?? .zero)")
        func shoot(_ n: String) async { await Moment.pass(450); host.layoutSubtreeIfNeeded(); EditorTest.snapshot(host, dir.appendingPathComponent("rewrite-\(n).png")) }

        c.mouseDown(with: mouse(.leftMouseDown, name, 1, .option)); c.mouseUp(with: mouse(.leftMouseUp, name, 1, .option))
        check("⌥클릭하면 글자 위에 새 글", c.field?.string == "" && e.drawing.marks.isEmpty, "\(c.field?.string ?? "-")"); finish()
        press(name, 1)
        let open = c.field, word = open.map { ($0.string as NSString).substring(with: $0.selectedRange()) }
        check("클릭하면 그 낱말이 골라져 열림", word == "김민수" && e.drawing.marks.count == 1 && c.readable == nil, "\(word ?? "-")")
        await shoot("open")
        press(name, 2); check("더블클릭해도 같음", c.field === open && open.map { ($0.string as NSString).substring(with: $0.selectedRange()) } == "김민수", "")
        finish()
        check("그대로 마치면 없던 일", e.drawing.marks.isEmpty && !e.canUndo && c.field == nil, "\(e.drawing.marks.count)")
        press(name, 1); c.field?.insertText("홍길동", replacementRange: c.field!.selectedRange()); finish()
        let changed = e.selectedMark
        check("고친 글이 골라진 채 남음", changed?.text.contains("홍길동") == true && changed?.patch != nil && e.canUndo, "\(changed?.text ?? "-")")
        await shoot("changed")
        e.undo(); let none = e.drawing.marks.isEmpty && !e.canUndo; e.redo()
        check("한 번에 취소하고 되살림", none && e.drawing.marks == [changed].compactMap { $0 }, "")
        // 다시 열어 비우면 지운 채로 남고, 지운 자리를 지우면 원래 글자가 돌아온다.
        double(P(e.drawing.marks[0].start.x + 60, name.y)); c.field?.selectAll(nil); c.field?.insertText("", replacementRange: c.field!.selectedRange()); finish()
        let wiped = e.selectedMark, blank = off(bytes(e.renderer.export(e.drawing)!), clean, 0).most
        c.mouseMoved(with: mouse(.mouseMoved, name, 0))
        check("비우면 지워진 채로 남음", wiped?.erased == true && blank <= 1 && e.phrase(at: name) == nil, "\(blank)")
        await shoot("erased")
        e.duplicateSelected(); let one = e.drawing.marks.count; e.deleteSelected()
        check("지운 자리를 지우면 원래 글자", one == 1 && bytes(e.renderer.export(e.drawing)!) == full, "")

        // 옮기면 원래 자리는 덮인 채로 글만 움직인다.
        press(P(button.patch!.rect.midX, button.patch!.rect.midY), 1); if c.field == nil { press(P(button.patch!.rect.midX, button.patch!.rect.midY), 1) }; c.field?.selectAll(nil); c.field?.insertText("보내기", replacementRange: c.field!.selectedRange()); finish()
        let sent = e.selectedMark!, hold = P(sent.textBox.midX, sent.textBox.midY)
        c.mouseDown(with: mouse(.leftMouseDown, hold, 1)); for i in 1...4 { c.mouseDragged(with: mouse(.leftMouseDragged, P(hold.x + CGFloat(i) * 100, hold.y), 1, .command)) }; c.mouseUp(with: mouse(.leftMouseUp, P(hold.x + 400, hold.y), 1))
        let moved = e.selectedMark!
        check("글만 옮겨지고 덮은 자리는 그대로", abs(moved.start.x - sent.start.x - 400) < 1 && moved.patch == sent.patch && e.phrase(at: hold) == nil, "\(moved.start.x - sent.start.x)")
        await shoot("moved")
        // 가린 글은 열리지 않는다.
        var hide = Mark(tool: .pixelate, start: first.patch!.rect.origin, end: P(first.patch!.rect.maxX, first.patch!.rect.maxY), color: rgb(0, 0, 0), width: 1); hide.style = 2
        e.drawing.marks.append(hide); check("가린 글은 다시 드러나지 않음", e.phrase(at: name) == nil, ""); e.drawing.marks.removeLast()
        // 글이 없는 곳에서는 전처럼 새 글을 쓴다.
        e.selected = nil; press(P(1000, 380), 1)
        check("빈 곳은 새 글", c.field?.string == "" && e.drawing.marks.count == 1, ""); finish()

        let file = dir.appendingPathComponent("rewrite-\(getpid()).peeko")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Project(scale: 1, png: Project.png(shot)!, drawing: e.drawing).write(to: file)
            let back = try Project.load(file)
            check("저장하고 다시 열어도 같음", back.drawing.marks[0].patch?.rect == moved.patch?.rect && back.drawing.marks[0].heft == moved.heft && bytes(Renderer(back.image).export(back.drawing)!) == bytes(e.renderer.export(e.drawing)!), "")
        } catch { check("저장하고 다시 열어도 같음", false, "\(error)") }
        var all = Drawing(); all.marks = made.compactMap { $0 }
        try? Library.writePNG(shot, to: dir.appendingPathComponent("rewrite-before.png"), scale: 1)
        if let i = e.renderer.export(all) { try? Library.writePNG(i, to: dir.appendingPathComponent("rewrite-after.png"), scale: 1) }
        w.orderOut(nil)

        // 앞의 번호와 글머리표는 아이콘으로 여기지 않는다.
        do {
            let heads = ["1", "2.", "10", "A", "가", "•"], c = Renderer.bitmap(700, 480)!; c.setFillColor(rgb(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: 700, height: 480)); c.setFillColor(rgb(0.1, 0.1, 0.1))
            for (i, h) in heads.enumerated() { for (t, x) in [(h, 60), ("Settings 화면", 110)] as [(String, CGFloat)] {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: Mark.font(0, 28, NSFont.Weight.regular.rawValue), Mark.inkFromContext: true]))
                c.textPosition = CGPoint(x: x, y: 420 - CGFloat(i) * 70); CTLineDraw(line, c)
            } }
            let kept = await TextLines.find(in: c.makeImage()!).texts.flatMap { $0 }.filter { heads.contains($0) }
            check("번호와 글머리표는 글로 남음", kept.count >= (SelfTest.virtual ? 4 : 5), "\(kept)")
        }

        // 색이 칠해진 배지와 좁은 단추 안의 글. 조각은 그대로 두고 글자만 지운다.
        func badges(_ words: Bool) -> CGImage {
            let c = Renderer.bitmap(900, 200)!; c.setFillColor(rgb(0.96, 0.96, 0.97)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
            for (x, w, t, z) in [(60, 60, "8", 38), (220, 84, "24", 38), (400, 150, "보내기", 38), (640, 190, "Sign in", 40)] as [(CGFloat, CGFloat, String, CGFloat)] {
                let r = CGRect(x: x, y: 70, width: w, height: 60); c.setFillColor(rgb(0.9, 0.2, 0.2)); c.addPath(CGPath(roundedRect: r, cornerWidth: 30, cornerHeight: 30, transform: nil)); c.fillPath()
                guard words else { continue }
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: Mark.font(0, z, NSFont.Weight.semibold.rawValue), Mark.inkFromContext: true])), g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                c.setFillColor(rgb(1, 1, 1)); c.textPosition = CGPoint(x: r.midX - g.midX, y: r.midY - g.midY); CTLineDraw(line, c)
            }
            return c.makeImage()!
        }
        do {
            let e = Editor(image: badges(true), scale: 1, defaults: store), flat = bytes(badges(false)); e.tool = .text
            for _ in 0..<SelfTest.patient(200) where e.textLines == nil { await Moment.pass(50) }
            var gone = Drawing(), found: [String] = []
            for x in [90, 262, 475, 735] as [CGFloat] { if let p = e.phrase(at: P(x, 100)), var m = e.rewritten(p) { found.append(m.text); m.text = ""; gone.marks.append(m) } }
            // 가상 컴퓨터의 글자 인식은 홀로 있는 숫자의 자리를 잘못 잡기도 한다. 그때는 그 배지만 빼고, 찾은 글이 깨끗이 지워지는지 본다.
            let missed = SelfTest.virtual && !found.contains("8"), wide = flat.count / 200
            if missed { print("INFO  배지의 8을 못 찾음  \(e.textLines?.texts ?? []) \(e.textLines?.lines ?? [])") }
            let image = e.renderer.export(gone)!, most = zip(bytes(image), flat).enumerated().map { i, v in missed && i % wide < 140 * 4 ? 0 : abs(Int(v.0) - Int(v.1)) }.max()!
            try? Library.writePNG(image, to: dir.appendingPathComponent("rewrite-badges.png"), scale: 1)
            check("배지와 단추 안의 글만 지움", found == (missed ? [] : ["8"]) + ["24", "보내기", "Sign in"] && most <= 2, "\(found) 가장 큰 차이 \(most)")
        }
    }
    /// 실제 앱 화면처럼 작고 촘촘한 글. 모두 바꿔도 화면이 크게 달라지지 않아야 한다. 색이 있는 아이콘이나 단색 아이콘이 글 옆에 붙은 메뉴를 견본으로 그려서 쓴다.
    /// 글자 인식이 아이콘과 옆 글을 두 줄로 나눠 준 때. 모니터의 색에 따라 그러기도 하므로, 나뉜 것을 직접 만들어 본다.
    private static func lone(_ check: (String, Bool, String) -> Void) {
        func line(_ s: String, _ size: CGFloat) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white])) }
        /// 왼쪽에 head를, 그 옆에 '파일'을 그리고 두 줄로 읽었다고 하면 남는 왼쪽 글.
        func left(_ read: String, gap: CGFloat = 20, _ head: (CGContext) -> CGRect) -> String {
            let c = CGContext(data: nil, width: 400, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(gray: 0.12, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 100)); c.setStrokeColor(CGColor(gray: 0.7, alpha: 1))
            let a = head(c), word = line("파일", 26), g = CTLineGetBoundsWithOptions(word, .useGlyphPathBounds)
            c.textPosition = CGPoint(x: a.maxX + gap - g.minX, y: 50 - g.midY); CTLineDraw(word, c)
            let b = CGRect(x: a.maxX + gap, y: 50 - g.height / 2, width: g.width, height: g.height)
            return TextLines.unlone([([b], ["파일"]), ([a], [read])], in: c.makeImage()!)[1][0]
        }
        let icon = { (c: CGContext) -> CGRect in let r = CGRect(x: 40, y: 36, width: 22, height: 28); c.setLineWidth(2.5); c.stroke(r.insetBy(dx: 1.25, dy: 1.25)); return r }
        func word(_ s: String) -> (CGContext) -> CGRect { { c in let l = line(s, 26), g = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds); c.textPosition = CGPoint(x: 40, y: 50 - g.midY); CTLineDraw(l, c); return CGRect(x: 40 + g.minX, y: 50 - g.height / 2, width: g.width, height: g.height) } }
        check("따로 읽힌 아이콘도 글로 여기지 않음", left("L", icon) == "", left("L", icon))
        check("따로 읽힌 진짜 글자와 번호는 그대로", ["L", "1", "2.", "A", "가"].allSatisfy { left($0, word($0)) == $0 }, "\(["L", "1", "2.", "A", "가"].map { left($0, word($0)) })")
        check("멀리 떨어진 글과는 견주지 않음", left("L", gap: 120, icon) == "L", "")
        // 작은 단위 옆의 큰 숫자는 아이콘만큼 크다. 서체가 달라도 글로 남아야 한다.
        var least = 1.0, lost: [String] = []
        for f in ["SF", "Helvetica", "Times New Roman", "Menlo", "Georgia", "AppleSDGothicNeo-Bold", "Palatino-Roman", "Courier New"] { for s in ["3", "7", "12", "A", "B", "L", "48", "O"] {
            let big: (CGContext) -> CGRect = { c in
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont(name: f, size: 38) ?? NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.white])), g = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
                c.textPosition = CGPoint(x: 40, y: 50 - g.midY); CTLineDraw(l, c); let r = CGRect(x: 40 + g.minX, y: 50 - g.height / 2, width: g.width, height: g.height)
                least = min(least, TextLines.likeness(s, r, in: c.makeImage()!)); return r
            }
            if left(s, big) != s { lost.append(f + " " + s) }
        } }
        check("작은 글 옆의 큰 숫자는 글로 남음", lost.isEmpty, "\(lost) 가장 덜 닮은 것 \(least)"); 
        let c = CGContext(data: nil, width: 400, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.setStrokeColor(CGColor(gray: 0.7, alpha: 1)); let at = icon(c)
        print("INFO  글자의 닮음 \(least), 아이콘을 글자로 볼 때 \(["L", "D", "O", "1", "0"].map { String(format: "%@ %.2f", $0, TextLines.likeness($0, at, in: c.makeImage()!)) })")
    }
    static func screens(dir: URL, check: (String, Bool, String) -> Void) async {
        lone(check)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        for name in ["light", "dark", "light-mono", "dark-mono"] {
            let host = NSHostingView(rootView: MenuSample(mono: name.hasSuffix("mono"))), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 720, height: 600), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: name.hasPrefix("dark") ? .darkAqua : .aqua); host.sizingOptions = []; w.contentView = host; w.orderFrontRegardless(); await Moment.pass(250)
            defer { w.close() }
            guard let rep = EditorTest.sharp(host) else { check("견본 그림 있음: \(name)", false, ""); continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("rewrite-\(name)-sample.png"))
            guard let image = rep.cgImage else { check("견본 그림 있음: \(name)", false, ""); continue }
            let e = Editor(image: image, scale: 2)
            e.tool = .text
            for _ in 0..<SelfTest.patient(200) where e.textLines == nil { await Moment.pass(50) }
            var gone = Drawing(), same = Drawing(), tried = 0
            for words in e.textLines?.lines ?? [] { for r in words {
                guard let p = e.phrase(at: P(r.midX, r.midY)), !same.marks.contains(where: { $0.patch!.rect.contains(P(r.midX, r.midY)) }) else { continue }
                tried += 1
                if let m = e.rewritten(p) { same.marks.append(m); var o = m; o.text = ""; gone.marks.append(o) }
            } }
            for (n, d) in [("same", same), ("gone", gone)] { if let i = e.renderer.export(d) { try? Library.writePNG(i, to: dir.appendingPathComponent("rewrite-\(name)-\(n).png"), scale: 1) } }
            // 옆 메뉴의 글은 아이콘과 붙어 있다. 아이콘 가운데와 글은 떨어져 있어야 한다.
            let side = same.marks.filter { $0.patch!.rect.maxX < 340 && $0.text.contains { $0 >= "가" && $0 <= "힣" } }.map { $0.patch!.rect.minX }
            check("옆 아이콘은 건드리지 않음: \(name)", side.count >= 5 && side.allSatisfy { $0 > 78 }, "\(side)")
            // ⌘ 그림은 숫자로 읽히지만 고칠 수 없어야 한다.
            let icons = [140, 212, 284, 356, 428, 500].compactMap { y in e.phrase(at: P(54, CGFloat(image.height) - y)).map { "\(Int(y)) '\($0.text)'" } }
            // 가상 컴퓨터는 같은 그림도 다르게 읽어 하나쯤 틀린다. 무엇을 틀렸는지 남기고, 보통 Mac에서는 하나도 봐주지 않는다.
            if !icons.isEmpty { print("INFO  아이콘을 글로 읽음: \(name) \(icons)") }
            check("아이콘을 글로 여기지 않음: \(name)", icons.count <= (SelfTest.virtual ? 1 : 0), "\(icons)")
            check("실제 화면의 글도 고칠 수 있음: \(name)", tried > 8 && same.marks.count >= tried - 1, "\(same.marks.count)/\(tried)")
        }
    }
}

/// 아이콘과 작은 글이 나란한 메뉴. 다른 앱에 흔한 모양이다. mono면 글만 한 단색 아이콘이다.
private struct MenuSample: View {
    let mono: Bool
    private let rows: [(String, String, Color)] = [("일반", "gearshape.fill", .gray), ("캡처", "camera.viewfinder", .indigo), ("파일", "doc.fill", .blue), ("녹화", "record.circle", .red), ("카드", "rectangle.stack.fill", .orange), ("단축키", "command", Color(red: 0.42, green: 0.45, blue: 0.55))]
    var body: some View {
        HStack(spacing: 0) {
            List(selection: .constant("카드" as String?)) {
                ForEach(rows, id: \.0) { r in
                    HStack(spacing: 9) {
                        if mono { Image(systemName: r.1.replacingOccurrences(of: ".fill", with: "")).font(.system(size: 14)).foregroundStyle(Color(nsColor: .secondaryLabelColor)).frame(width: 22, height: 22) }
                        else { Image(systemName: r.1).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).frame(width: 22, height: 22).background(r.2.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous)) }
                        Text(r.0).font(.system(size: 13)).foregroundStyle(Color(nsColor: .labelColor))
                    }.padding(.vertical, 3).tag(r.0)
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden).padding(.top, 42).frame(width: 180).background(Color(nsColor: .underPageBackgroundColor).opacity(0.3))
            Divider()
            CardSettings().padding(.top, 52)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
    }
}
