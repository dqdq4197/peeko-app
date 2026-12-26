@testable import PeekoCore
import AppKit
import SwiftUI

/// 텍스트 도구를 쥔 채로 쓴 글을 고르고, 옮기고, 고치고, 크기를 바꾸는지 점검한다.
@MainActor
enum TextTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        await settle()
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func near(_ a: CGPoint, _ b: CGPoint, _ d: CGFloat = 1) -> Bool { hypot(a.x - b.x, a.y - b.y) < d }
        func event(_ t: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags = [], _ clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: f, timestamp: 0,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func click(_ p: CGPoint, _ clicks: Int = 1) { c.mouseDown(with: event(.leftMouseDown, p, [], clicks)); c.mouseUp(with: event(.leftMouseUp, p, [], clicks)) }
        func drag(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = .command) {
            c.mouseDown(with: event(.leftMouseDown, a, f))
            c.mouseDragged(with: event(.leftMouseDragged, P((a.x + b.x) / 2, (a.y + b.y) / 2), f))
            c.mouseDragged(with: event(.leftMouseDragged, b, f))
            c.mouseUp(with: event(.leftMouseUp, b, f))
        }
        func key(_ code: UInt16) {
            c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        var word: Mark { e.drawing.marks.last { $0.tool == .text }! }
        func middle(_ m: Mark) -> CGPoint { P(m.textBox.midX, m.textBox.midY) }

        // 쓰고 바깥을 누르면 마치기만 하고, 그 글이 골라져 있다.
        e.tool = .text; e.style = 0; e.font = 0; e.textSize = 24
        click(P(200, 400)); c.field?.string = "옮길 글"
        click(P(600, 150))
        check("바깥을 누르면 글을 마치고 골라 둠", c.field == nil && e.drawing.marks.count == 1 && e.selected == word.id && e.tool == .text, "")
        await settle(300); EditorTest.snapshot(host, dir.appendingPathComponent("text-picked.png"))

        // 옮기기
        let first = word
        drag(middle(first), P(middle(first).x + 80, middle(first).y - 60))
        check("텍스트 도구로 글 옮기기", c.field == nil && e.drawing.marks.count == 1 && near(word.start, P(first.start.x + 80, first.start.y - 60)) && word.fontSize == first.fontSize, "\(first.start) → \(word.start)")
        e.undo(); check("옮기기는 한 번에 취소", e.drawing.marks.first?.start == first.start, "")
        click(middle(word)); let picked = e.selected == word.id && c.field == nil
        let steps = e.canUndo; e.undo(); let gone = e.drawing.marks.isEmpty; e.redo()
        check("클릭만 하면 고르기만 함", picked && steps && gone && word.start == first.start, "")

        // 더블클릭과 Return으로 고치기
        click(middle(word)); click(middle(word), 2)
        let loaded = c.field?.string; c.field?.string = "고친 글"; c.commitText(select: true)
        check("더블클릭해서 고치기", loaded == "옮길 글" && word.text == "고친 글" && word.id == first.id && e.selected == word.id, loaded ?? "없음")
        key(36); let again = c.field?.string; c.commitText(select: true)
        check("고른 글에서 Return으로 고치기", again == "고친 글" && word.text == "고친 글", "")

        // 모서리: 맞은편은 제자리, 글자 크기는 1pt 단위
        for look in [0, 2] {
            e.style = look
            for (i, name) in [(4, "오른쪽 위"), (2, "왼쪽 아래"), (3, "오른쪽 아래"), (5, "왼쪽 위")] {
                let old = word, a = old.handles[i], f = old.handles[2 + i % 4]
                drag(a, P(f.x + (a.x - f.x) * 2, f.y + (a.y - f.y) * 2))
                let now = word, still = near(now.handles[2 + i % 4], f), pt = e.textSize
                e.undo(); e.selected = word.id
                check("모서리로 글자 크기 (\(look == 2 ? "상자" : "글자"), \(name))", abs(now.fontSize - old.fontSize * 2) <= 1 && still && now.fontSize == now.fontSize.rounded() && CGFloat(pt) == now.fontSize && word.start == old.start, "\(old.fontSize) → \(now.fontSize)")
            }
        }
        e.style = 0
        // 한 방향으로만 끌어도 비율이 지켜지고, 범위를 넘지 않는다.
        let box = word.textBox
        drag(word.handles[4], P(5000, 5000)); let top = word.fontSize; e.undo(); e.selected = word.id
        drag(word.handles[4], P(box.minX - 300, box.minY - 300)); let low = word.fontSize; e.undo(); e.selected = word.id
        check("글자 크기 범위", top == 200 && low == 8, "\(low)~\(top)")

        // 양옆: 글자 크기는 그대로, 폭만
        c.commitText(); click(middle(word), 2); c.field?.string = "옆을 끌면 이 글이 폭에 맞춰 접힙니다"; c.commitText(select: true)
        let long = word, right = long.textBox.maxX
        drag(long.handles[0], P(long.start.x + 130, long.handles[0].y))
        let folded = word
        check("오른쪽을 끌어 폭 바꾸기", abs(folded.wrap - 130) < 1 && folded.lines.count > 1 && folded.fontSize == long.fontSize && folded.start == long.start, "\(folded.lines.count)줄")
        await settle(300); EditorTest.snapshot(host, dir.appendingPathComponent("text-folded.png"))
        drag(folded.handles[4], P(folded.handles[2].x + folded.textBox.width * 1.5, folded.handles[2].y + folded.textBox.height * 1.5))
        check("접힌 글을 키워도 줄이 그대로", word.lines.count == folded.lines.count && abs(word.wrap / folded.wrap - word.fontSize / folded.fontSize) < 0.01, "\(folded.lines.count)줄 → \(word.lines.count)줄, \(word.fontSize)")
        e.undo(); e.selected = word.id
        click(word.handles[0]); click(word.handles[0], 2)
        check("옆 손잡이를 더블클릭하면 글에 맞는 폭", word.wrap == 0 && word.lines.count == 1, "")
        drag(word.handles[1], P(right - 150, word.handles[1].y))
        check("왼쪽을 끌면 오른쪽 끝이 제자리", abs(word.textBox.maxX - right) < 1 && abs(word.wrap - 150) < 1, "\(right) → \(word.textBox.maxX)")

        // 작은 글도 안쪽을 잡으면 옮겨진다.
        e.selected = nil; e.textSize = 12
        click(P(120, 200)); c.field?.string = "점"; c.commitText(select: true)
        let dot = word; drag(middle(dot), P(middle(dot).x + 50, middle(dot).y))
        check("작은 글도 옮겨짐", word.fontSize == 12 && near(word.start, P(dot.start.x + 50, dot.start.y)), "")
        await settle(300); EditorTest.snapshot(host, dir.appendingPathComponent("text-small.png"))

        // 빈 곳은 새 글, 다른 표시 위에도 쓸 수 있다.
        let count = e.drawing.marks.count
        var under = Mark(tool: .rect, start: P(500, 100), end: P(700, 250), color: CGColor(gray: 0, alpha: 1), width: 4); under.filled = true
        e.drawing.marks.append(under)
        click(P(600, 180)); let opened = c.field != nil && e.selected == nil
        c.field?.string = "위에"; c.commitText()
        check("도형 위에 새 글", opened && e.drawing.marks.count == count + 2, "")
        key(53); let still = e.tool; key(53); w.close()
        check("Esc로 물러나기", still == .select || e.tool == .select, "")
    }
}
