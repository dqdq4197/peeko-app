import AppKit
import SwiftUI

/// 편집기를 화면에 띄우지 않고 실제 마우스·키 이벤트로 조작한다.
@MainActor
enum EditorTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        _ = NSApplication.shared
        let editor = Editor(image: base, scale: 1)
        let canvas = CanvasView(editor: editor)
        let size = CGSize(width: 1040, height: 720)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}))
        window.contentView = host
        window.setContentSize(size)
        func settle() async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(80)) }
        await settle()

        func event(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            let inWindow = canvas.convert(p.applying(canvas.transform), to: nil)
            return NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(_ a: CGPoint, _ b: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            canvas.mouseDown(with: event(.leftMouseDown, a, flags))
            canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), flags))
            canvas.mouseDragged(with: event(.leftMouseDragged, b, flags))
            canvas.mouseUp(with: event(.leftMouseUp, b, flags))
        }
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1 }

        check("편집기 캔버스 배치", canvas.window === window && canvas.bounds.height > 500, "\(canvas.bounds.size)")

        let tools: [(Tool, CGPoint, CGPoint)] = [
            (.pixelate, CGPoint(x: 20, y: 540), CGPoint(x: 420, y: 620)),
            (.arrow, CGPoint(x: 560, y: 120), CGPoint(x: 760, y: 260)),
            (.rect, CGPoint(x: 560, y: 400), CGPoint(x: 740, y: 520)),
            (.ellipse, CGPoint(x: 780, y: 400), CGPoint(x: 940, y: 520)),
        ]
        for (tool, a, b) in tools { editor.tool = tool; drag(a, b) }
        let marks = editor.drawing.marks
        check("드래그로 도형 추가", marks.map(\.tool) == tools.map(\.0)
              && zip(marks, tools).allSatisfy { near($0.start, $1.1) && near($0.end, $1.2) }, "\(marks.count)개")

        editor.tool = .rect
        drag(CGPoint(x: 800, y: 100), CGPoint(x: 900, y: 160), .shift)
        let square = editor.drawing.marks.last!.rect
        check("Shift 정사각형", abs(square.width - square.height) < 1, "\(square.size)")

        editor.tool = .counter
        for x in [480, 520] { let p = CGPoint(x: x, y: 340); drag(p, p) }
        check("번호 증가", editor.drawing.marks.suffix(2).map(\.number) == [1, 2], "")

        editor.tool = .text
        let origin = CGPoint(x: 560, y: 320)
        canvas.mouseDown(with: event(.leftMouseDown, origin))
        let opened = canvas.field != nil
        canvas.field?.stringValue = "편집기 점검"
        canvas.commitText()
        check("텍스트 입력", opened && canvas.field == nil && editor.drawing.marks.last?.text == "편집기 점검", "")

        editor.tool = .select
        let before = editor.drawing.marks[1]
        drag(CGPoint(x: 660, y: 190), CGPoint(x: 690, y: 170))
        let after = editor.drawing.marks[1]
        check("선택해서 이동", editor.selected == before.id
              && near(after.start, CGPoint(x: before.start.x + 30, y: before.start.y - 20)), "")
        editor.undo()
        check("이동 실행 취소", near(editor.drawing.marks[1].start, before.start), "")
        editor.redo()
        check("다시 실행", near(editor.drawing.marks[1].start, after.start), "")

        let count = editor.drawing.marks.count
        let spot = CGPoint(x: square.midX, y: square.midY)
        drag(spot, spot)
        canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!)
        check("Delete로 삭제", editor.drawing.marks.count == count - 1, "")

        drag(CGPoint(x: 650, y: 500), CGPoint(x: 650, y: 500))
        await settle()
        snapshot(host, dir.appendingPathComponent("editor.png"))

        window.appearance = NSAppearance(named: .darkAqua)
        await settle(); await settle()
        snapshot(host, dir.appendingPathComponent("editor-dark.png"))
        window.appearance = NSAppearance(named: .aqua)

        editor.tool = .crop
        drag(CGPoint(x: 440, y: 80), CGPoint(x: 980, y: 560))
        editor.drawing.backdrop = 1
        editor.selected = nil
        await settle()
        let crop = editor.drawing.crop ?? .zero
        check("자르기", crop.size == CGSize(width: 540, height: 480) && editor.tool == .select, "\(crop)")
        snapshot(host, dir.appendingPathComponent("editor-crop.png"))
        window.close()
    }

    private static func snapshot(_ view: NSView, _ url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
