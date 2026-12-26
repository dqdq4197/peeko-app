@testable import PeekoCore
import AppKit
import SwiftUI

/// 여러 표시를 함께 고르고 옮기고 바꾸는지 실제 마우스·키 이벤트로 점검한다.
@MainActor
enum GroupTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        func shot(_ n: String) async { await settle(450); EditorTest.snapshot(host, dir.appendingPathComponent("group-\(n).png")) }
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
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1)
        func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ change: (inout Mark) -> Void = { _ in }) -> Mark { var m = Mark(tool: t, start: a, end: b, color: red, width: 4); change(&m); return m }
        // 0 화살표(비스듬함) 1 사각형 2 글 3 번호 4 가리기
        let marks = [mark(.arrow, P(100, 100), P(300, 300)), mark(.rect, P(400, 120), P(500, 200)), mark(.text, P(400, 300), .zero) { $0.text = "함께" },
                     mark(.counter, P(600, 160), P(600, 160)) { $0.number = 1 }, mark(.pixelate, P(700, 300), P(800, 340)) { $0.style = 2 }]
        let id = marks.map(\.id)
        func reset() { e.selected = nil; e.drawing = Drawing(); e.drawing.marks = marks; e.tool = .select }
        func at(_ i: Int) -> Mark { e.drawing.marks.first { $0.id == id[i] }! }
        reset()

        press(P(380, 100), P(640, 340)); let live = e.group == [id[1], id[2], id[3]]
        await shot("band")
        c.mouseUp(with: event(.leftMouseUp, P(640, 340), []))
        check("빈 곳을 끌어 여럿 고르기", live && e.group == [id[1], id[2], id[3]] && e.selected == nil && !e.canUndo, "\(e.group.count)개")
        await shot("mixed")
        drag(P(110, 220), P(160, 290)); check("비스듬한 선은 닿아야 고름", e.picked.isEmpty, "\(e.picked.count)")
        drag(P(180, 260), P(260, 170)); check("하나만 닿으면 하나만 고름", e.selected == id[0] && e.group.isEmpty, "")

        click(P(400, 160), .shift); let two = e.group == [id[0], id[1]]
        click(P(750, 320), .shift); let three = e.group.count == 3
        click(P(400, 160), .shift); click(P(750, 320), .shift)
        check("⇧클릭으로 더하고 빼기", two && three && e.selected == id[0] && e.group.isEmpty, "")
        drag(P(380, 100), P(640, 340), .shift); check("⇧를 누르고 끌면 더하기", e.group.count == 4 && e.picked.contains(id[0]), "\(e.group.count)")
        click(P(900, 500)); check("빈 곳을 누르면 모두 풀림", e.picked.isEmpty, "")

        e.tool = .arrow; c.selectAll(nil)
        check("⌘A로 모두 고르기", e.group == Set(id) && e.tool == .select, "")
        await shot("all")
        drag(P(200, 200), P(230, 180), .command)
        let moved = id.indices.allSatisfy { near(at($0).start, P(marks[$0].start.x + 30, marks[$0].start.y - 20)) }
        check("함께 옮기기", moved && e.group == Set(id), "")
        e.undo(); check("옮기기는 한 번에 취소", e.drawing.marks == marks && !e.canUndo, "")
        c.selectAll(nil); click(P(200, 200)); check("고른 것 하나를 누르면 그것만", e.selected == id[0] && e.group.isEmpty && !e.canUndo, "")

        e.pick([id[1], id[2]])
        drag(P(400, 160), P(403, 163 + 7)); let ruled = e.drawing.marks[1].start.x - 400 == e.drawing.marks[2].start.x - 400
        check("옮기는 동안 서로의 간격은 그대로", ruled && e.drawing.marks[1].start.y - 120 == e.drawing.marks[2].start.y - 300, "")
        reset(); e.pick([id[1], id[3]])
        drag(P(400, 160), P(440, 220), [.option, .command])
        check("⌥를 누르고 끌면 함께 복제", e.drawing.marks.count == 7 && Array(e.drawing.marks.prefix(5)) == marks && e.drawing.marks.last?.number == 2 && e.group.isDisjoint(with: id) && e.group.count == 2, "")
        reset(); e.pick([id[1], id[3]]); key(2, .command)
        check("⌘D로 함께 복제", e.drawing.marks.count == 7 && e.group.count == 2 && e.group.isDisjoint(with: id), "")
        e.undo(); check("복제는 한 번에 취소", e.drawing.marks == marks, "")
        e.pick([id[1], id[3], id[4]]); key(51); let gone = e.drawing.marks.map(\.id) == [id[0], id[2]] && e.picked.isEmpty
        e.undo(); check("함께 지우고 한 번에 취소", gone && e.drawing.marks == marks, "")
        e.pick([id[0], id[1]]); key(124); key(126, .shift)
        check("화살표 키로 함께 옮기기", near(at(0).start, P(101, 110)) && near(at(1).start, P(401, 130)), "")

        reset(); e.pick(Set(id)); e.color = .blue; e.thickness = 9
        let blue = [0, 1, 2, 3].allSatisfy { at($0).color.components![2] > 0.9 } && at(4).color == red
        check("색은 색이 있는 것만, 굵기는 선만", blue && at(0).width == 9 && at(1).width == 9 && at(2).width == 4 && at(3).width == 4, "")
        reset(); e.pick([id[2]]); e.drawing.marks.append(mark(.text, P(400, 400), .zero) { $0.text = "둘째" }); e.pick([id[2], e.drawing.marks[5].id]); e.textSize = 48
        check("글만 고르면 크기도 함께", at(2).width == 8 && e.drawing.marks[5].width == 8, "\(at(2).width)")
        await shot("texts")
        key(53); check("Esc로 선택 풀기", e.picked.isEmpty && e.tool == .select, "")
        e.pick([id[0], id[1]]); e.tool = .rect; check("다른 도구를 쥐면 풀림", e.picked.isEmpty, "")

        reset(); e.drawing.crop = CGRect(x: 380, y: 80, width: 280, height: 300)
        for i in e.drawing.marks.indices { e.drawing.marks[i].cropped = [0, 4].contains(i) }
        c.selectAll(nil); check("잘라 내어 안 보이는 것은 빼고 고름", e.group == [id[1], id[2], id[3]], "\(e.group.count)")

        // 넣은 이미지와 표시를 함께 옮기면 이미지는 화소에 맞고 너무 멀어지지 않는다.
        reset()
        let pic = Mark.image(Insert(image: base, scale: 1), CGRect(x: 820, y: 40, width: 100, height: 60))
        e.drawing.marks.append(pic); e.pick([id[1], pic.id])
        drag(P(400, 160), P(420.4, 180.6), .command)
        let r = e.drawing.marks[5].rect, dx = r.minX - 820, dy = r.minY - 40
        check("이미지와 표시 함께 옮기기", r.minX == r.minX.rounded() && abs(dx - 20.4) < 1 && near(at(1).start, P(400 + dx, 120 + dy)) && r.size == pic.rect.size, "\(dx) \(dy)")
        w.close()
    }
}
