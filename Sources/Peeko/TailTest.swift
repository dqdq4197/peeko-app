import AppKit
import SwiftUI

/// 번호의 꼬리를 꺼내고 옮기고 없애는지 실제 마우스·키 이벤트로 점검한다.
@MainActor
enum TailTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(ms)) }
        func shot(_ n: String) async { await settle(450); EditorTest.snapshot(host, dir.appendingPathComponent("tail-\(n).png")) }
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
        func number(_ n: Int, _ p: CGPoint, _ style: Int = 0, _ tail: CGPoint = .zero, width: CGFloat = 6) -> Mark {
            var m = Mark(tool: .counter, start: p, end: p, color: red, width: width); m.number = n; m.style = style; m.tail = tail; return m
        }
        let one = number(1, P(300, 300))
        e.drawing.marks = [one]; e.tool = .select; e.selected = one.id
        var now: Mark { e.drawing.marks[0] }
        let grip = P(one.disc.maxX + 4 * view, one.disc.minY - 4 * view)
        check("꼬리 없는 번호는 전과 같은 모양", !one.hasTail && one.bounds == one.disc && one.counterPath().boundingBoxOfPath.equalTo(one.disc), "")
        await shot("rest")
        drag(grip, P(grip.x + 60, grip.y - 70))
        check("손잡이를 끌면 꼬리가 나옴", now.hasTail && near(now.tip, P(grip.x + 60, grip.y - 70)) && now.start == one.start, "\(now.tip)")
        await shot("out")
        let tip = now.tip, middle = P((now.start.x + tip.x) / 2, (now.start.y + tip.y) / 2)
        check("꼬리도 눌러 고르고 빈 모서리는 안 잡힘", now.hit(middle, slack: 2) && !now.hit(P(tip.x, now.start.y), slack: 2) && !now.touches(CGRect(x: tip.x - 8, y: now.start.y - 8, width: 8, height: 8)), "")
        drag(one.start, P(340, 330), .command)
        check("몸통을 옮기면 꼬리도 함께", near(now.start, P(340, 330)) && near(now.tip, P(tip.x + 40, tip.y + 30)), "\(now.tip)")
        e.undo(); check("옮기기 취소", near(now.start, one.start) && near(now.tip, tip), "")
        e.selected = one.id
        let wide = now.width; e.drawing.marks[0].width = 8; check("크기를 바꿔도 가리키는 곳은 그대로", near(now.tip, tip), ""); e.drawing.marks[0].width = wide
        drag(tip, P(300 + 100, 300 + 8), .shift)
        check("⇧로 45도씩", abs(now.tail.y) < 0.5 && now.tail.x > 90, "\(now.tail)")
        drag(now.tip, P(306, 296)); check("가까이 되돌리면 반듯하게", now.tail == .zero && now == one, "")
        e.undo(); check("없앤 꼬리 취소", now.hasTail, "")
        e.selected = one.id
        click(now.tip)
        let v = c.convert(now.tip.applying(c.transform), to: nil)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let ev = NSEvent.mouseEvent(with: t, location: v, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            if t == .leftMouseDown { c.mouseDown(with: ev) } else { c.mouseUp(with: ev) }
        }
        check("더블클릭하면 반듯하게", now.tail == .zero && e.selected == one.id, "")
        drag(P(302, 300), P(322, 300), .command); check("번호 위를 끌면 꼬리가 아니라 자리가 옮겨짐", now.tail == .zero && near(now.start, P(320, 300)), "\(now.start)")
        e.tool = .counter; e.selected = nil; click(P(600, 200))
        check("새 번호는 꼬리 없이", e.drawing.marks.last!.tail == .zero && e.drawing.marks.count == 2, "")

        // 모든 방향에서 끝이 정확하고 몸통이 줄지 않는지
        var bad: [String] = []
        for style in 0...2 { for i in 0..<24 { for far in [1.4, 2.0, 6.0] {
            let a = CGFloat(i) * .pi / 12, m = number(1, P(300, 300), style, P(cos(a) * 24 * far, sin(a) * 24 * far)), path = m.counterPath()
            let end = P(300 + m.tail.x * 0.97, 300 + m.tail.y * 0.97), over = P(300 + m.tail.x * 1.03, 300 + m.tail.y * 1.03)
            let whole = (0..<36).allSatisfy { k in let t = CGFloat(k) * .pi / 18; return path.contains(P(300 + cos(t) * 23, 300 + sin(t) * 23)) }
            if !path.contains(end) || path.contains(over) || !whole { bad.append("\(style)/\(i * 15)°/\(far)") }
        } } }
        check("어느 방향이든 끝까지 이어짐", bad.isEmpty, bad.prefix(5).joined(separator: " "))

        // 저장, 예전 파일
        let set = [number(1, P(150, 420), 0, P(50, -62)), number(2, P(300, 450), 0, P(130, -190)), number(3, P(520, 420), 1, P(46, -66)), number(4, P(680, 420), 2, P(46, -66)),
                   number(5, P(150, 160), 2, P(80, 0)), number(6, P(330, 120), 1, P(-70, 40)), number(12, P(520, 200), 0, P(0, 90)), number(7, P(700, 180)), number(8, P(820, 200), 2, P(-36, 0))]
        e.drawing.marks = set; e.tool = .select; e.selected = set[2].id
        do {
            let data = try PropertyListEncoder().encode(set[1]), back = try PropertyListDecoder().decode(Mark.self, from: data)
            var raw = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]; raw["tail"] = nil
            let old = try PropertyListDecoder().decode(Mark.self, from: PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0))
            check("꼬리 저장과 예전 번호 열기", back.tail == set[1].tail && old.tail == .zero && old.number == 2, "")
        } catch { check("꼬리 저장과 예전 번호 열기", false, "\(error)") }
        await shot("all")
        w.close()
    }
}
