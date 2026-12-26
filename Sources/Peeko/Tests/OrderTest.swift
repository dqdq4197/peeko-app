@testable import PeekoCore
import AppKit
import SwiftUI

/// 앞뒤 순서와 오른쪽 클릭 메뉴를 실제 이벤트로 점검한다.
@MainActor
enum OrderTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size)
        host.layoutSubtreeIfNeeded(); await Moment.pass(100)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), blue = CGColor(srgbRed: 0.1, green: 0.4, blue: 1, alpha: 1)
        func box(_ x: CGFloat, _ y: CGFloat, _ color: CGColor, _ t: Tool = .rect) -> Mark { var m = Mark(tool: t, start: P(x, y), end: P(x + 120, y + 80), color: color, width: 4); m.filled = t == .rect; return m }
        func right(_ p: CGPoint, _ f: NSEvent.ModifierFlags = []) -> NSMenu? {
            c.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func key(_ code: UInt16, _ f: NSEvent.ModifierFlags) -> Bool {
            c.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        func press(_ m: NSMenu?, _ title: String) { if let m, let i = m.items.firstIndex(where: { $0.title == title }), m.items[i].isEnabled { m.performActionForItem(at: i) } }
        func on(_ m: NSMenu?, _ title: String) -> Bool { m?.items.first { $0.title == title }?.isEnabled ?? false }

        // 0·1·2는 서로 겹치고 3은 멀리 있다. 순서는 0 1 3 2.
        let m0 = box(200, 200, red), m1 = box(250, 230, blue), m2 = box(280, 180, red), m3 = box(700, 400, blue)
        var names: [UUID: String] = [m0.id: "a", m1.id: "b", m2.id: "c", m3.id: "d"]
        func reset(_ marks: [Mark]) { e.selected = nil; e.drawing = Drawing(); e.drawing.marks = marks; e.tool = .select }
        var now: String { e.drawing.marks.map { names[$0.id] ?? "?" }.joined() }
        func start() { reset([m0, m1, m3, m2]) }

        start(); e.selected = m0.id; e.order(.forward); let s1 = now; e.order(.forward); let s2 = now; let top = e.ordered(.forward) == nil && e.ordered(.front) == nil
        check("앞으로는 겹친 것을 하나씩 넘음", s1 == "badc" && s2 == "bdca" && top, "\(s1) \(s2)")
        start(); e.selected = m2.id; e.order(.backward); let b1 = now; e.order(.backward); let b2 = now
        check("뒤로도 하나씩, 맨 뒤에서는 멈춤", b1 == "acbd" && b2 == "cabd" && e.ordered(.back) == nil && e.ordered(.backward) == nil, "\(b1) \(b2)")
        start(); e.selected = m0.id; e.order(.front); let f = now; e.order(.back); let k = now; e.undo(); e.undo()
        check("맨 앞과 맨 뒤, 취소해도 선택은 그대로", f == "bdca" && k == "abdc" && now == "abdc" && e.selected == m0.id, "\(f) \(k) \(now)")
        start(); e.pick([m0.id, m3.id]); e.order(.forward); let g1 = now; start(); e.pick([m0.id, m1.id]); e.order(.forward); let g2 = now; e.order(.back); let g3 = now
        check("여럿은 서로의 순서를 지키며 함께", g1 == "badc" && g2 == "dcab" && g3 == "abdc", "\(g1) \(g2) \(g3)")
        start(); e.selected = m3.id; check("겹친 것이 없으면 한 단계는 꺼짐", e.ordered(.forward) == nil && e.ordered(.backward) == nil && e.ordered(.front) != nil, "")

        // 층이 다르면 넘지 않는다.
        let hide = box(210, 210, red, .pixelate), light = box(220, 220, red, .spotlight), pic = Mark.image(Insert(image: base, scale: 1), CGRect(x: 180, y: 180, width: 200, height: 100)), pic2 = Mark.image(Insert(image: base, scale: 1), CGRect(x: 300, y: 200, width: 200, height: 100))
        names[hide.id] = "h"; names[light.id] = "l"; names[pic.id] = "p"; names[pic2.id] = "q"
        reset([pic, m0, hide, pic2, light]); e.selected = m0.id; let alone = Order.allCases.allSatisfy { e.ordered($0) == nil }
        e.selected = light.id; let lit = Order.allCases.allSatisfy { e.ordered($0) == nil }
        e.selected = pic.id; e.order(.forward)
        check("순서는 같은 층 안에서만", alone && lit && now == "qahpl", now)

        // 색으로 실제 그림을 확인한다.
        reset([m0, m1]); func pixel() -> CGFloat { e.renderer.export(e.drawing).flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: 290, y: base.height - 1 - 255) }?.redComponent ?? -1 }
        let under = pixel(); e.selected = m0.id; e.order(.front); check("저장한 그림에서도 앞으로 나옴", under < 0.3 && pixel() > 0.8, "")

        start(); let one = right(P(210, 210))
        check("고르지 않은 표시를 오른쪽 클릭하면 고름", e.selected == m0.id && on(one, "맨 앞으로") && on(one, "앞으로") && !on(one, "뒤로") && !on(one, "맨 뒤로") && one?.items.contains { $0.title == "정렬" } == false, one?.items.map(\.title).joined(separator: ",") ?? "메뉴 없음")
        press(one, "앞으로"); check("메뉴로 순서 바꾸기", now == "badc", now)
        start(); e.pick([m0.id, m3.id]); let two = right(P(720, 420)), sub = two?.items.first { $0.title == "정렬" }?.submenu
        press(sub, "아래"); let same = e.drawing.marks[0].rect.minY == e.drawing.marks[2].rect.minY
        check("고른 것 위에서는 선택을 지키고 정렬도 나옴", e.group == [m0.id, m3.id] && same && sub?.items.contains { $0.title == "가로 간격" } == false, "")
        start(); e.selected = m0.id; let idle = right(P(60, 500)) == nil && e.selected == m0.id
        e.tool = .crop; let crop = right(P(210, 210)) == nil; e.cancelCrop()
        check("빈 곳과 자르는 동안에는 나오지 않음", idle && crop, "")
        start(); press(right(P(710, 410)), "복제"); let copied = e.drawing.marks.count == 5; press(right(P(210, 210)), "삭제")
        check("메뉴로 복제와 삭제", copied && e.drawing.marks.count == 4 && !e.drawing.marks.contains { $0.id == m0.id }, "")
        start(); e.tool = .arrow; _ = right(P(210, 210)); check("그리는 도구를 쥐고도 됨", e.selected == m0.id && e.tool == .arrow, "")

        start(); e.selected = m0.id
        let k1 = key(30, .command), n1 = now, k2 = key(30, [.command, .option]), n2 = now, k3 = key(33, .command), n3 = now, k4 = key(33, [.command, .option]), n4 = now
        e.selected = nil; let none = c.orderKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 30)!)
        check("⌘]·⌘[와 ⌥", k1 && k2 && k3 && k4 && n1 == "badc" && n2 == "bdca" && n3 == "bdac" && n4 == "abdc" && !none, "\(n1) \(n2) \(n3) \(n4)")
        start(); e.pick([m0.id, m1.id, m3.id])
        let all = c.markMenu(), icons = (all.items + (all.items.first { $0.title == "정렬" }?.submenu?.items ?? [])).filter { !$0.isSeparatorItem }
        check("메뉴 그림이 모두 있음", icons.count == 16 && icons.allSatisfy { $0.image != nil }, icons.filter { $0.image == nil }.map(\.title).joined(separator: ","))
        w.close()
    }
}
