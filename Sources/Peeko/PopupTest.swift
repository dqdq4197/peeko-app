import AppKit
import SwiftUI

/// 팝업이 열려 있을 때의 Esc와 바깥 클릭, 닫힌 뒤 자판이 돌아오는지 점검한다.
@MainActor
enum PopupTest {
    static func run(base: CGImage, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))
        func click(_ x: CGFloat, _ y: CGFloat, at t: TimeInterval) {
            let p = c.convert(CGPoint(x: x, y: y).applying(c.transform), to: nil)
            for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let v = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: t, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if k == .leftMouseDown { c.mouseDown(with: v) } else { c.mouseUp(with: v) }
            }
        }
        func esc() { c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!) }
        var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
        var shut = 0
        func open() -> UUID { let id = UUID(); e.popup.began(id) { shut += 1; e.popup.finished(id) }; return id }

        e.drawing.marks = []; e.tool = .counter
        click(200, 200, at: now); let first = e.selected
        _ = open(); esc()
        check("팝업이 열려 있으면 Esc는 팝업만 닫음", shut == 1 && first != nil && e.selected == first && !e.popup.isOpen, "")
        esc(); check("한 번 더 누르면 선택을 풂", e.selected == nil, "")

        _ = open(); click(400, 300, at: now); let kept = e.drawing.marks.count
        // 시스템이 먼저 닫고 같은 클릭이 뒤늦게 온 경우.
        let id = open(), pressed = now; e.popup.finished(id); click(400, 300, at: pressed)
        let late = e.drawing.marks.count; click(400, 300, at: now + 0.01)
        check("팝업을 닫은 클릭으로 번호를 찍지 않음", kept == 1 && late == 1 && e.drawing.marks.count == 2, "\(kept) \(late) \(e.drawing.marks.count)")

        e.tool = .text; e.selected = nil; click(300, 420, at: now + 0.01); c.field?.string = "글"
        _ = open(); click(560, 420, at: now); let writing = c.field?.string == "글"
        w.makeFirstResponder(nil); let lost = w.firstResponder !== c.field
        let back = open(); e.popup.finished(back); try? await Task.sleep(for: .milliseconds(60))
        check("닫힌 뒤 쓰던 글을 이어서 씀", writing && lost && c.field != nil && w.firstResponder === c.field, "")
        _ = open(); _ = c.field.map { c.textView($0, doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
        let still = c.field != nil && !e.popup.isOpen
        _ = c.field.map { c.textView($0, doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
        check("글을 쓰는 중의 Esc도 팝업부터", still && c.field == nil && e.drawing.marks.last?.text == "글", "")

        let a = open(), b = open(); e.popup.finished(a); let other = e.popup.isOpen; e.popup.finished(b)
        check("다른 팝업으로 바꿔 열면 새 팝업을 지킴", other && !e.popup.isOpen, "")
        let entry = NSTextView(); w.contentView?.addSubview(entry); w.makeFirstResponder(entry); c.takeKeys()
        check("막대의 입력란에서는 자판을 뺏지 않음", w.firstResponder === entry, "")

        // 막대가 바뀌면 팝업만 남지 않는다.
        func gone(_ change: () -> Void) -> Bool { _ = open(); change(); let g = !e.popup.isOpen; e.popup.close(); return g }
        let m0 = Mark(tool: .counter, start: CGPoint(x: 200, y: 200), end: CGPoint(x: 200, y: 200), color: CGColor(gray: 0, alpha: 1), width: 4)
        let m1 = Mark(tool: .counter, start: CGPoint(x: 300, y: 260), end: CGPoint(x: 300, y: 260), color: CGColor(gray: 0, alpha: 1), width: 4)
        e.drawing = Drawing(); e.drawing.marks = [m0, m1]; e.tool = .select
        let bar = [gone { e.toggleBackdrop() }, gone { e.toggleBackdrop() }, gone { e.tool = .arrow }, gone { e.tool = .select; e.pick([m0.id, m1.id]) }, gone { e.deleteSelected() }]
        e.undo(); let align = !gone { e.align(.left) } && !gone { e.undo() }
        check("막대가 바뀌면 팝업도 닫히고, 정렬과 취소 중에는 남음", bar.allSatisfy { $0 } && align && e.group.count == 2, "\(bar) \(align)")
        w.close()
    }
}
