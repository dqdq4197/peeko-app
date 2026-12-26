@testable import PeekoCore
import AppKit
import SwiftUI

/// 글 상자의 꼬리와 흰 테두리를 실제 마우스·키 이벤트로 점검한다.
@MainActor
enum BoxTailTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        func shot(_ n: String) async { await settle(450); EditorTest.snapshot(host, dir.appendingPathComponent("boxtail-\(n).png")) }
        await settle()
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1 }
        func event(_ t: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func press(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = []) {
            c.mouseDown(with: event(.leftMouseDown, a, f))
            c.mouseDragged(with: event(.leftMouseDragged, P((a.x + b.x) / 2, (a.y + b.y) / 2), f)); c.mouseDragged(with: event(.leftMouseDragged, b, f))
        }
        func drag(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = []) { press(a, b, f); c.mouseUp(with: event(.leftMouseUp, b, f)) }
        func click(_ p: CGPoint, _ f: NSEvent.ModifierFlags = []) { c.mouseDown(with: event(.leftMouseDown, p, f)); c.mouseUp(with: event(.leftMouseUp, p, f)) }
        func key(_ code: UInt16, _ f: NSEvent.ModifierFlags = []) {
            let v = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
            if f.contains(.command) { _ = c.performKeyEquivalent(with: v) } else { c.keyDown(with: v) }
        }
        let red = CGColor(srgbRed: 0.93, green: 0.22, blue: 0.24, alpha: 1), view = 1 / c.transform.a
        func note(_ s: String, _ p: CGPoint, _ tail: CGPoint = .zero, style: Int = 2, width: CGFloat = 4, color: CGColor? = nil) -> Mark {
            var m = Mark(tool: .text, start: p, end: p, color: color ?? red, width: width); m.text = s; m.style = style; m.tail = tail; return m
        }
        let one = note("여기를 누르세요", P(300, 330))
        e.drawing.marks = [one]; e.tool = .select; e.selected = one.id
        var now: Mark { e.drawing.marks[0] }
        let b = one.textBox, grip = P(b.midX, b.minY - 18 * view)
        check("글 상자에만 꼬리 손잡이", one.handles.count == 7 && note("가", .zero, style: 0).handles.count == 6 && one.bounds == b && one.boxPath.boundingBoxOfPath.equalTo(b), "")
        await shot("rest")
        drag(grip, P(grip.x + 70, grip.y - 90))
        let tip = P(grip.x + 70, grip.y - 90)
        check("글 상자에서 꼬리 꺼내기", now.hasTail && near(now.tip, tip) && now.textBox == b && now.width == one.width && now.wrap == 0, "\(now.tip)")
        await shot("out")
        check("꼬리도 눌러 고르고 빈 모서리는 안 잡힘", now.hit(P((now.tailRoot.x + tip.x) / 2, (now.tailRoot.y + tip.y) / 2), slack: 2) && !now.hit(P(b.minX, tip.y + 5), slack: 2), "")
        // 폭과 글자 크기를 바꿔도 가리키는 곳은 그대로
        let low = now.textBox
        drag(P(low.minX - 4 * view, low.midY), P(low.minX + 50, low.midY), .command)
        let wrapped = now.wrap > 0 && now.start.x > one.start.x && near(now.tip, tip)
        e.undo(); e.selected = one.id
        drag(P(low.minX - 4 * view, low.minY - 4 * view), P(low.minX - 60, low.minY - 20), .command)
        let grown = now.width > one.width && now.start != one.start && near(now.tip, tip)
        e.undo(); e.selected = one.id
        check("폭과 크기를 바꿔도 가리키는 곳은 그대로", wrapped && grown, "\(wrapped) \(grown)")
        drag(P(b.midX, b.midY), P(b.midX + 30, b.midY + 20), .command)
        check("글 상자를 끌면 끝은 그대로", near(now.tip, tip) && near(now.start, P(one.start.x + 30, one.start.y + 20)), "")
        e.undo(); e.selected = one.id
        e.style = 0; let hidden = !now.hasTail && now.tail != .zero && now.bounds == now.textBox
        e.style = 2; check("글자만으로 바꾸면 숨고 상자로 바꾸면 돌아옴", hidden && now.hasTail && near(now.tip, tip), "")
        // 글을 고치는 동안과 고친 뒤
        e.rim = true
        key(36); await settle()
        let entry = c.subviews.compactMap { $0 as? NSTextView }.first
        entry?.string = "여기를 눌러서 저장하고 나가세요"; entry.map { c.textDidChange(Notification(name: NSText.didChangeNotification, object: $0)) }
        await shot("writing")
        c.commitText(select: true)
        check("글을 고쳐도 가리키는 곳은 그대로", entry != nil && now.text.hasPrefix("여기를 눌러서") && near(now.tip, tip) && now.rim && now.textBox.width > b.width, "")
        e.selected = one.id
        let mid = P(now.textBox.midX, now.textBox.midY - 1)
        drag(now.tip, mid); check("상자로 되돌리면 꼬리가 없어짐", now.tail == .zero && !now.hasTail, "\(now.tail)")

        // 어느 방향이든 끝까지 이어지고 상자가 줄지 않는지
        var bad: [String] = []
        for text in ["가", "여기를 누르세요", "바뀐 설정은\n바로 저장돼요"] { for i in 0..<36 { for far in [20.0, 160.0] {
            var m = note(text, P(400, 300)); let r = m.textBox, a = CGFloat(i) * .pi / 18
            // 상자에서 far만큼 떨어진 사각형 위의 점
            let k = 1 / max(abs(cos(a)) / (r.width / 2 + far), abs(sin(a)) / (r.height / 2 + far))
            m.point(to: P(r.midX + cos(a) * k, r.midY + sin(a) * k))
            let path = m.boxPath, q = m.tailRoot, inner = r.insetBy(dx: 2, dy: 2)
            let end = P(q.x + (m.tip.x - q.x) * 0.95, q.y + (m.tip.y - q.y) * 0.95), over = P(q.x + (m.tip.x - q.x) * 1.05, q.y + (m.tip.y - q.y) * 1.05)
            let whole = [P(inner.minX, inner.minY), P(inner.maxX, inner.minY), P(inner.minX, inner.maxY), P(inner.maxX, inner.maxY), P(inner.midX, inner.minY), P(inner.midX, inner.maxY), P(inner.minX, inner.midY), P(inner.maxX, inner.midY)].allSatisfy { path.contains($0) }
            if !m.hasTail || !path.contains(end) || path.contains(over) || !whole { bad.append("\(text.prefix(2))/\(i * 10)°/\(far)") }
        } } }
        check("글 상자 꼬리는 어느 방향이든 이어짐", bad.isEmpty, "\(bad.count) " + bad.prefix(5).joined(separator: " "))
        // 끝을 상자 둘레로 한 바퀴 돌릴 때 꼬리가 나오는 자리가 건너뛰지 않는지
        var jump: CGFloat = 0
        for text in ["가", "여기를 누르세요", "바뀐 설정은\n바로 저장돼요"] {
            var m = note(text, P(400, 300)), last: CGPoint?; let r = m.textBox
            for i in 0...3600 {
                let a = CGFloat(i) * .pi / 1800
                m.point(to: P(r.midX + cos(a) * (r.width / 2 + 90), r.midY + sin(a) * (r.height / 2 + 90)))
                if let l = last { jump = max(jump, hypot(m.tailRoot.x - l.x, m.tailRoot.y - l.y)) }
                last = m.tailRoot
            }
        }
        check("꼬리가 모서리를 매끄럽게 돎", jump < 2, String(format: "한 걸음에 최대 %.2f", jump))
        do {
            let hid = note("가", P(10, 10), P(50, -60), style: 0), data = try PropertyListEncoder().encode(hid)
            check("숨은 꼬리도 저장", try PropertyListDecoder().decode(Mark.self, from: data).tail == hid.tail, "")
        } catch { check("숨은 꼬리도 저장", false, "\(error)") }

        // 번호와 함께 놓은 모습
        var n = Mark(tool: .counter, start: P(560, 480), end: .zero, color: red, width: 6); n.number = 1; n.tail = P(60, -56)
        let violet = CGColor(srgbRed: 0.48, green: 0.31, blue: 0.88, alpha: 1)
        e.selected = nil
        e.drawing.marks = [note("아래를 눌러요", P(120, 470), P(90, -90)), n, note("바뀐 설정은\n바로 저장돼요", P(690, 470), P(-60, -110)), note("새 기능", P(130, 240), P(230, 30)),
                           note("위", P(480, 180), P(14, 90)), note("왼쪽", P(720, 200), P(-120, -20), color: violet), note("대각선", P(300, 90), P(200, -40), color: violet)]
        e.selected = e.drawing.marks[2].id
        await shot("all")
        let kept = e.drawing.marks
        e.selected = nil
        e.drawing.marks = (0..<8).map { i in
            var m = note("모서리", P(110 + CGFloat(i % 4) * 230, 450 - CGFloat(i / 4) * 230)); let r = m.textBox, a = (-14 - CGFloat(i) * 9) * .pi / 180
            m.point(to: P(r.midX + cos(a) * 130, r.midY + sin(a) * 130)); return m
        }
        await shot("corner")
        e.drawing.marks = kept
        let W = 1000, H = 560, ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.15, green: 0.21, blue: 0.29, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        var d = e.drawing; for i in d.marks.indices { d.marks[i].rim = true }
        if let on = Renderer(ctx.makeImage()!).export(d), let png = NSBitmapImageRep(cgImage: on).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("boxtail-rim.png"))
        }
        // 경계 화소를 피하도록 굵은 글 상자의 테두리 한가운데를 읽는다.
        func above(_ rim: Bool) -> NSColor? {
            var m = note("가", P(300, 200), width: 16); m.rim = rim
            var d = Drawing(); d.marks = [m]
            return Renderer(ctx.makeImage()!).export(d).flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(m.textBox.midX), y: H - 1 - Int(m.textBox.maxY + m.width * 0.225)) }
        }
        let on = above(true), off = above(false)
        check("글 상자 바깥에 흰 테두리", (on?.greenComponent ?? 0) > 0.97 && (on?.blueComponent ?? 0) > 0.97 && (off?.greenComponent ?? 1) < 0.3, "\(on?.greenComponent ?? -1) \(off?.greenComponent ?? -1)")
        w.close()
    }
}
