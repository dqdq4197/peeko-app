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
        let host = NSHostingView(rootView: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}, saveProject: {}))
        window.contentView = host
        window.setContentSize(size)
        func settle() async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(80)) }
        await settle()

        func event(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
            let inWindow = canvas.convert(p.applying(canvas.transform), to: nil)
            return NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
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

        // 펜, 채운 도형, 손잡이, 고른 표시의 색과 굵기, 텍스트 고치기
        let kept = editor.drawing
        editor.selected = nil
        editor.tool = .pen
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 460, y: 440)))
        for i in 1...20 { canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 460 + CGFloat(i) * 4, y: 440 + 30 * sin(CGFloat(i) / 3)))) }
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 540, y: 440)))
        let pen = editor.drawing.marks.last!
        check("펜", pen.tool == .pen && pen.points.count > 15 && pen.hit(pen.points[8]) && !pen.hit(CGPoint(x: 500, y: 600)), "점 \(pen.points.count)개")

        editor.tool = .rect; editor.filled = true
        drag(CGPoint(x: 100, y: 200), CGPoint(x: 200, y: 300), .command)
        let box = editor.drawing.marks.last!
        let filled = editor.renderer.export(editor.drawing)!
        check("채운 도형", box.filled && pixel(filled, 150, 250) == pixel(filled, 190, 210), "")
        editor.tool = .select
        drag(CGPoint(x: 150, y: 250), CGPoint(x: 150, y: 250))
        drag(CGPoint(x: 200, y: 300), CGPoint(x: 260, y: 330), .command)
        let resized = editor.selectedMark!.rect
        check("손잡이로 크기 조절", editor.selected == box.id && near(CGPoint(x: resized.maxX, y: resized.maxY), CGPoint(x: 260, y: 330))
              && near(resized.origin, CGPoint(x: 100, y: 200)), "\(resized)")
        // 이미지 왼쪽 끝 근처로 옮기면 붙고, ⌘를 누르면 붙지 않는다.
        drag(CGPoint(x: 180, y: 265), CGPoint(x: 83, y: 265), .command)
        let free = editor.selectedMark!.rect.minX
        drag(CGPoint(x: 83, y: 265), CGPoint(x: 83.5, y: 265))
        let stuck = editor.selectedMark!.rect
        check("스냅 정렬", abs(free - 3) < 0.6 && abs(stuck.minX) < 0.01 && abs(stuck.width - resized.width) < 0.01 && canvas.guides == Snap.Guides(), "\(free) → \(stuck.minX)")
        let lines = Snap(to: [CGRect(x: 0, y: 0, width: 100, height: 50)], reach: 5)
        let c = lines.move(CGRect(x: 37, y: 200, width: 20, height: 20)), far = lines.point(CGPoint(x: 70, y: 48))
        check("스냅 가운데와 거리", c.dx == 3 && c.dy == 0 && c.guides == Snap.Guides(x: 50, y: nil) && far.point == CGPoint(x: 70, y: 50), "")
        for w in [5.0, 6, 7] { editor.thickness = w }
        editor.color = Color(red: 0, green: 0, blue: 1)
        let styled = editor.selectedMark!
        editor.undo()
        check("고른 표시 바꾸고 한 번에 취소", styled.width == 7 && styled.color.components![2] == 1
              && editor.drawing.marks.last!.width == 4 && editor.drawing.marks.last!.color == box.color, "")

        // 저장했다가 다시 열어도 같은 그림이고 표시를 고칠 수 있어야 한다.
        let file = dir.appendingPathComponent("test-\(getpid()).softshot")
        defer { try? FileManager.default.removeItem(at: file) }
        var project = Project(scale: 1, png: Project.png(base)!, drawing: editor.drawing)
        project.drawing.backdrop = 2
        project.drawing.crop = CGRect(x: 10, y: 10, width: 700, height: 500)
        do {
            try project.write(to: file)
            let back = try Project.load(file)
            let a = editor.renderer.export(project.drawing)?.dataProvider?.data as Data?
            let b = Renderer(back.image).export(back.drawing)?.dataProvider?.data as Data?
            check("프로젝트 저장하고 다시 열기", a != nil && a == b && back.drawing.marks.map(\.text) == editor.drawing.marks.map(\.text), "표시 \(back.drawing.marks.count)개")
            project.drawing.backdrop = 7; project.drawing.crop = CGRect(x: 9000, y: 9000, width: 5, height: 5); project.drawing.padding = 50
            try project.write(to: file)
            let fixed = try Project.load(file).drawing
            project.drawing.marks[0].start.x = .infinity
            try project.write(to: file)
            let bad = (try? Project.load(file)) == nil
            try Data("x".utf8).write(to: file)
            check("잘못된 프로젝트 파일", fixed.backdrop == nil && fixed.crop == nil && fixed.padding == 0.3 && bad && (try? Project.load(file)) == nil, "")
        } catch { check("프로젝트 저장하고 다시 열기", false, "\(error)") }
        let media = URL(fileURLWithPath: "/tmp/m"), projects = URL(fileURLWithPath: "/tmp/p")
        check("프로젝트 짝 찾기", Project.sidecar(for: media.appendingPathComponent("a b.png"), in: media, projects: projects)?.path == "/tmp/p/a b.softshot"
              && Project.sidecar(for: URL(fileURLWithPath: "/tmp/other/a.png"), in: media, projects: projects) == nil, "")

        let label = editor.drawing.marks.first { $0.tool == .text }!
        let inside = CGPoint(x: label.bounds.midX, y: label.bounds.midY)
        canvas.mouseDown(with: event(.leftMouseDown, inside)); canvas.mouseUp(with: event(.leftMouseUp, inside))
        canvas.mouseDown(with: event(.leftMouseDown, inside, clicks: 2))
        let loaded = canvas.field?.stringValue
        canvas.field?.stringValue = "고친 글"
        canvas.commitText()
        check("텍스트 다시 고치기", loaded == "편집기 점검" && editor.drawing.marks.first { $0.id == label.id }?.text == "고친 글", "")
        await settle()
        snapshot(host, dir.appendingPathComponent("editor-shapes.png"))
        editor.selected = nil; editor.filled = false; editor.drawing = kept

        editor.changeBackdrop { $0.backdrop = Drawing.solid; $0.solidColor = [0, 1, 0, 1]; $0.corner = 0; $0.shadow = 0 }
        for v in [0.1, 0.15, 0.2] { editor.changeBackdrop { $0.padding = v } }
        let backed = editor.renderer.export(editor.drawing)!, pad = Int((CGFloat(max(base.width, base.height)) * 0.2).rounded())
        let panel = NSHostingView(rootView: BackdropPanel(editor: editor).background(Color(nsColor: .windowBackgroundColor)))
        panel.frame = CGRect(origin: .zero, size: panel.fittingSize)
        snapshot(panel, dir.appendingPathComponent("backdrop.png"))
        editor.undo()
        let edge = pixel(backed, 3, 3), corner = pixel(backed, pad + 1, pad + 1)
        check("배경 여백과 단색", backed.width == base.width + pad * 2 && edge[1] > 250 && edge[0] < 5 && corner[0] > 200, "\(backed.width)×\(backed.height) \(edge) \(corner)")
        check("배경 조절 한 번에 취소", editor.drawing == kept, "")

        window.appearance = NSAppearance(named: .darkAqua)
        await settle(); await settle()
        snapshot(host, dir.appendingPathComponent("editor-dark.png"))
        if let rep = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent("editor-dark.png"))) ?? Data()),
           let c = rep.colorAt(x: 6, y: 6)?.usingColorSpace(.sRGB) {
            check("편집기 도구 막대 다크 모드", c.alphaComponent > 0.99 && c.redComponent < 0.35, String(format: "밝기 %.2f", c.redComponent))
        } else { check("편집기 도구 막대 다크 모드", false, "이미지 없음") }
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

    /// 왼쪽 아래 원점 좌표의 색.
    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        return [p[0], p[1], p[2], p[3]]
    }
    private static func snapshot(_ view: NSView, _ url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
