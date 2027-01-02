@testable import PeekoCore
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
        func settle() async { host.layoutSubtreeIfNeeded(); await Moment.pass(80) }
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
        canvas.field?.string = "편집기 점검"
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
        await settle(); await Moment.pass(400)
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
        drag(CGPoint(x: 83, y: 265), CGPoint(x: 83.5, y: 275))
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
        let file = dir.appendingPathComponent("test-\(getpid()).peeko")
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
            project.drawing.backdrop = 70; project.drawing.crop = CGRect(x: 9000, y: 9000, width: 5, height: 5); project.drawing.padding = 50
            try project.write(to: file)
            let fixed = try Project.load(file).drawing
            project.drawing.marks[0].start.x = .infinity
            try project.write(to: file)
            let bad = (try? Project.load(file)) == nil
            try Data("x".utf8).write(to: file)
            check("잘못된 프로젝트 파일", fixed.backdrop == nil && fixed.crop == nil && fixed.padding == 0.3 && bad && (try? Project.load(file)) == nil, "")
        } catch { check("프로젝트 저장하고 다시 열기", false, "\(error)") }
        let media = URL(fileURLWithPath: "/tmp/m"), projects = URL(fileURLWithPath: "/tmp/p")
        check("프로젝트 짝 찾기", Project.sidecar(for: media.appendingPathComponent("a b.png"), in: media, projects: projects)?.path == "/tmp/p/a b.peeko"
              && Project.sidecar(for: URL(fileURLWithPath: "/tmp/other/a.png"), in: media, projects: projects) == nil, "")

        let label = editor.drawing.marks.first { $0.tool == .text }!
        let inside = CGPoint(x: label.bounds.midX, y: label.bounds.midY)
        canvas.mouseDown(with: event(.leftMouseDown, inside)); canvas.mouseUp(with: event(.leftMouseUp, inside))
        canvas.mouseDown(with: event(.leftMouseDown, inside, clicks: 2))
        let loaded = canvas.field?.string
        canvas.field?.string = "고친 글"
        canvas.commitText()
        check("텍스트 다시 고치기", loaded == "편집기 점검" && editor.drawing.marks.first { $0.id == label.id }?.text == "고친 글", "")
        await settle()
        snapshot(host, dir.appendingPathComponent("editor-shapes.png"))
        editor.selected = nil; editor.filled = false; editor.drawing = kept

        editor.changeBackdrop { $0.backdrop = Drawing.solid; $0.solidColor = [0, 1, 0, 1]; $0.corner = 0; $0.shadow = 0 }
        for v in [0.1, 0.15, 0.2] { editor.changeBackdrop { $0.padding = v } }
        let backed = editor.renderer.export(editor.drawing)!, pad = Int((CGFloat(max(base.width, base.height)) * 0.2).rounded())
        let panel = NSHostingView(rootView: BackdropPanel(editor: editor, presets: editor.presets).background(Color(nsColor: .windowBackgroundColor)))
        panel.frame = CGRect(x: 0, y: 0, width: PanelSize.width, height: 860)
        snapshot(panel, dir.appendingPathComponent("backdrop.png"))
        editor.undo()
        let edge = pixel(backed, 3, 3), corner = pixel(backed, pad + 1, pad + 1)
        check("배경 여백과 단색", backed.width == base.width + pad * 2 && edge[1] > 250 && edge[0] < 5 && corner[0] > 200, "\(backed.width)×\(backed.height) \(edge) \(corner)")
        check("배경 조절 한 번에 취소", editor.drawing == kept, "")

        window.appearance = NSAppearance(named: .darkAqua)
        editor.tool = .rect
        await settle(); await Moment.pass(400)
        snapshot(host, dir.appendingPathComponent("editor-dark.png"))
        editor.tool = .select
        if let rep = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent("editor-dark.png"))) ?? Data()),
           let c = rep.colorAt(x: 6, y: 6)?.usingColorSpace(.sRGB) {
            check("편집기 도구 막대 다크 모드", c.alphaComponent > 0.99 && c.redComponent < 0.35, String(format: "밝기 %.2f", c.redComponent))
        } else { check("편집기 도구 막대 다크 모드", false, "이미지 없음") }
        window.appearance = NSAppearance(named: .aqua)

        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        }
        func pause() async { await Moment.pass(500); await settle() }

        // 확대: 가리킨 곳이 제자리에 있고, 옮겨도 이미지가 화면을 벗어나지 않는다.
        let spotView = CGPoint(x: 300, y: 400), under = spotView.applying(canvas.transform.inverted())
        canvas.zoom(to: 300, at: spotView)
        let held = spotView.applying(canvas.transform.inverted())
        check("확대할 때 가리킨 곳 유지", near(under, held) && abs(canvas.transform.a - 3) < 0.001 && !canvas.isFitted, "\(under) → \(held)")
        await pause()
        snapshot(host, dir.appendingPathComponent("editor-zoom.png"))
        check("배율 표시", editor.zoom == 300, "\(editor.zoom)%")
        editor.tool = .rect
        drag(CGPoint(x: held.x, y: held.y), CGPoint(x: held.x + 30, y: held.y + 20), .command)
        check("확대한 채 그리기", near(editor.drawing.marks.last!.end, CGPoint(x: held.x + 30, y: held.y + 20)), "")
        editor.undo()
        canvas.keyDown(with: key(49))
        drag(CGPoint(x: 300, y: 300), CGPoint(x: 9000, y: 9000))
        let left = CGPoint.zero.applying(canvas.transform)
        canvas.keyUp(with: NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
        check("Space로 옮기기", left.x < 60 && left.y < 110 && left.x > 0 && editor.drawing == kept, "\(left)")
        _ = canvas.performKeyEquivalent(with: key(29, .command))
        check("⌘0 화면에 맞춤", canvas.isFitted, "")
        _ = canvas.performKeyEquivalent(with: key(18, .command))
        check("⌘1 실제 크기", abs(canvas.transform.a - 1) < 0.001, "\(canvas.transform.a)")
        canvas.zoomToFit()

        // 자판 위치로 받으므로 한글 입력 상태에서도 같다.
        canvas.keyDown(with: key(46))
        let byKey = editor.tool
        canvas.keyDown(with: key(9))
        check("도구 단축키", byKey == .pixelate && editor.tool == .select && Set(Tool.allCases.map(\.key.code)).count == Tool.allCases.count, "")

        // 복제
        let n1 = kept.marks.first { $0.number == 1 }!
        drag(n1.start, n1.start)
        check("클릭만으로 움직이지 않음", editor.drawing == kept && editor.selected == n1.id, "")
        _ = canvas.performKeyEquivalent(with: key(2, .command))
        let twin = editor.selectedMark!
        check("⌘D 복제", twin.id != n1.id && twin.number == 3 && editor.drawing.marks.count == kept.marks.count + 1, "번호 \(twin.number)")
        editor.undo()
        let oval = kept.marks.first { $0.tool == .ellipse }!, mid = CGPoint(x: oval.rect.midX, y: oval.rect.midY)
        drag(mid, CGPoint(x: mid.x - 40, y: mid.y - 150), [.option, .command])
        check("⌥ 끌어서 복제", editor.drawing.marks.count == kept.marks.count + 1 && editor.drawing.marks.contains(oval)
              && near(editor.drawing.marks.last!.start, CGPoint(x: oval.start.x - 40, y: oval.start.y - 150)), "")
        await pause()
        snapshot(host, dir.appendingPathComponent("editor-selected.png"))
        editor.undo()
        check("복제 한 번에 취소", editor.drawing == kept, "\(editor.drawing.marks.count)/\(kept.marks.count) 다른 표시: \(zip(editor.drawing.marks, kept.marks).filter { $0 != $1 }.map { "\($0) ← \($1)" })")

        // 도구마다 색과 크기를 기억하고 다음에 열 때 이어진다.
        let suite = "peeko-editor-test-\(getpid())", store = UserDefaults.box(suite)
        defer { store.removePersistentDomain(forName: suite) }
        let first = Editor(image: base, scale: 2, defaults: store)
        first.tool = .highlight
        let yellow = first.markColor.components!
        first.tool = .text; first.thickness = 9
        await SelfTest.reading(first)
        first.tool = .rect; first.thickness = 3; first.color = Color(red: 0, green: 0, blue: 1); first.filled = true
        let second = Editor(image: base, scale: 1, defaults: store)
        let kind = second.tool, size3 = second.thickness, blue = second.markColor.components!, full = second.filled
        second.tool = .text
        let size9 = second.thickness
        second.tool = .highlight
        check("모양 기억", kind == .rect && size3 == 3 && size9 == 9 && full && blue[2] > 0.99 && blue[0] < 0.01
              && yellow[1] > 0.8 && zip(yellow, second.markColor.components!).allSatisfy { abs($0 - $1) < 0.01 }, "\(kind) \(size3) \(size9)")

        await SelfTest.reading(second)
        await reuse(dir: dir, check: check)
        await narrow(dir: dir, check: check)
        await styles(editor, canvas, host, dir: dir, event: { event($0, $1, $2, clicks: $3) }, drag: { drag($0, $1, $2) }, check: check)
        editor.drawing = kept; editor.selected = nil; editor.chosenNumber = nil

        // 자르기: 그리고, 옮기고, 비율을 정하고, 취소하고, 마친다.
        let whole = editor.renderer.full
        editor.tool = .crop
        check("자르기 시작", editor.cropDraft == whole && editor.drawing.crop == nil, "")
        drag(CGPoint(x: 440, y: 80), CGPoint(x: 980, y: 560))
        check("자르기 틀은 마치기 전까지 그대로", editor.cropDraft?.size == CGSize(width: 540, height: 480) && editor.drawing.crop == nil && editor.tool == .crop, "\(editor.cropDraft ?? .zero)")
        drag(CGPoint(x: 700, y: 300), CGPoint(x: 660, y: 290), .command)
        let shifted = editor.cropDraft!
        drag(CGPoint(x: 940, y: 550), CGPoint(x: 900, y: 500), .command)
        check("틀 옮기고 모서리 끌기", shifted.origin == CGPoint(x: 400, y: 70) && editor.cropDraft == CGRect(x: 400, y: 70, width: 500, height: 430), "\(shifted) \(editor.cropDraft!)")
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 900, y: 500)))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 902, y: 503), .command))
        await pause()
        snapshot(host, dir.appendingPathComponent("editor-cropping.png"))
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 902, y: 503)))
        editor.setCropRatio(4)
        let wide = editor.cropDraft!
        editor.turnCrop()
        let tall = editor.cropDraft!
        check("자르기 비율과 돌리기", abs(wide.width / wide.height - 16.0 / 9) < 0.02 && abs(tall.height / tall.width - 16.0 / 9) < 0.02 && whole.contains(tall), "\(wide.size) \(tall.size)")
        editor.sizeCrop(width: 180)
        check("자르기 크기 입력", editor.cropDraft?.size == CGSize(width: 180, height: 320), "\(editor.cropDraft!.size)")
        canvas.keyDown(with: key(53))
        check("Esc로 자르기 취소", editor.tool == .select && editor.cropDraft == nil && editor.drawing == kept, "")
        editor.tool = .crop
        editor.resetCrop()
        drag(CGPoint(x: 440, y: 80), CGPoint(x: 980, y: 560))
        canvas.keyDown(with: key(36))
        editor.drawing.backdrop = 1
        editor.selected = nil
        await pause()
        let crop = editor.drawing.crop ?? .zero
        check("자르기", crop.size == CGSize(width: 540, height: 480) && editor.tool == .select, "\(crop)")
        snapshot(host, dir.appendingPathComponent("editor-crop.png"))
        window.close()
    }

    /// 창을 가장 좁게 줄여도, 그보다 작은 화면에서도 위 막대의 단추가 잘리거나 겹치지 않는다.
    static func narrow(dir: URL, check: (String, Bool, String) -> Void) async {
        check("넓으면 도구가 한가운데", BarRow.middle(1400, 66, 567, 180, 10) == (1400 - 567) / 2, "")
        check("좁으면 도구가 비켜서고 겹치지 않음", BarRow.middle(900, 66, 567, 180, 10) == 900 - 180 - 10 - 567 && BarRow.middle(833, 66, 567, 180, 10) == 76, "")
        let paper = Renderer.bitmap(600, 400)!; paper.setFillColor(CGColor(gray: 0.96, alpha: 1)); paper.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        // 여기서는 창 단추의 자리가 없어, 실제 창보다 그만큼(78) 좁게 본다.
        for (name, width) in [("wide", 1300.0), ("least", Double(AnnotateWindow.narrowest) - 78), ("small", 862.0)] {
            let e = Editor(image: paper.makeImage()!, scale: 1), c = CanvasView(editor: e), size = CGSize(width: width, height: 560)
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
            let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {})); w.contentView = host; w.setContentSize(size)
            host.layoutSubtreeIfNeeded(); await Moment.pass(250); let to = dir.appendingPathComponent("bar-\(name).png"); snapshot(host, to)
            // 파란 저장 단추가 오른쪽 끝에 제 폭으로 있는지 본다. 글자가 말줄임되면 폭이 줄어든다.
            var blue: [Int] = []
            if let i = (try? Data(contentsOf: to)).flatMap(NSBitmapImageRep.init(data:))?.cgImage { let k = CGFloat(i.width) / width, y = i.height - 1 - Int((TitleBar.height / 2 + 1) * k); for x in Int((width - 120) * k)..<i.width { let p = pixel(i, x, y); if p[2] > 180, p[0] < 110 { blue.append(Int(CGFloat(x) / k)) } } }
            let a = blue.first ?? 0, b = blue.last ?? 0
            check("저장 단추가 온전함 (\(name))", abs(Double(b) - (width - 13)) <= 2 && b - a >= 66, "\(a)~\(b) / \(width)"); w.close()
        }
    }

    /// 도구마다의 모양.
    /// 그리는 도구를 쥔 채로 고르고, 옮기고, 고치기.
    static func reuse(dir: URL, check: (String, Bool, String) -> Void) async {
        let paper = Renderer.bitmap(1000, 700)!
        paper.setFillColor(CGColor(gray: 0.96, alpha: 1)); paper.fill(CGRect(x: 0, y: 0, width: 1000, height: 700))
        let e = Editor(image: paper.makeImage()!, scale: 1), c = CanvasView(editor: e)
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(CGSize(width: 1040, height: 760))
        host.layoutSubtreeIfNeeded(); await Moment.pass(200)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func send(_ t: NSEvent.EventType, _ p: CGPoint, _ n: Int = 1) {
            let v = NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!
            switch t { case .leftMouseDown: c.mouseDown(with: v); case .leftMouseDragged: c.mouseDragged(with: v); case .leftMouseUp: c.mouseUp(with: v); default: c.mouseMoved(with: v) }
        }
        func click(_ p: CGPoint, _ n: Int = 1) { send(.leftMouseDown, p, n); send(.leftMouseUp, p, n) }
        func drag(_ a: CGPoint, _ b: CGPoint) { send(.leftMouseDown, a); for i in 1...4 { send(.leftMouseDragged, P(a.x + (b.x - a.x) * CGFloat(i) / 4, a.y + (b.y - a.y) * CGFloat(i) / 4)) }; send(.leftMouseUp, b) }
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1.5 }
        var marks: [Mark] { e.drawing.marks }

        // 그린 직후 끝점을 고치고 옮긴다.
        e.tool = .arrow; e.style = 0; e.filled = false
        e.color = Color(red: 0.9, green: 0.2, blue: 0.2)
        drag(P(100, 100), P(300, 200))
        let fresh = e.selected == marks.last?.id && e.tool == .arrow
        drag(P(300, 200), P(320, 260)); let tip = marks.count == 1 && near(marks[0].end, P(320, 260)) && near(marks[0].start, P(100, 100))
        drag(P(210, 180), P(230, 190)); let moved = marks.count == 1 && near(marks[0].start, P(120, 110))
        check("그린 화살표 바로 다듬기", fresh && tip && moved, "\(fresh) \(tip) \(moved)")
        e.undo(); let one = near(marks[0].start, P(100, 100)); e.undo(); e.undo()
        check("다듬기를 하나씩 취소", one && marks.isEmpty, ""); e.redo(); e.redo(); e.redo()

        // 상자 위에서도 새로 그려지고, 클릭하면 골라진다.
        e.tool = .rect; drag(P(400, 300), P(700, 500)); let box = marks.last!
        drag(P(450, 350), P(550, 450))
        check("빈 상자 안에 그리기", marks.count == 3 && marks[1].rect == box.rect && marks[2].rect.width > 99, "\(marks.count)개")
        e.tool = .arrow
        drag(P(400, 400), P(480, 600))
        check("표시 위에서 끌면 새로 그리기", marks.count == 4 && marks[1].rect == box.rect && marks[3].tool == .arrow, "")
        click(P(700, 420)); let hit = e.selected == box.id && e.tool == .arrow && marks.count == 4 && e.styledTool == .rect
        send(.mouseMoved, P(700, 420)); let hand = c.cursor(at: P(700, 420)) == .openHand && c.cursor(at: P(550, 550)) == .crosshair
        drag(P(700, 420), P(730, 420)); let slid = near(marks[1].start, P(430, 300)) && marks.count == 4
        check("다른 도구로 클릭해서 옮기기", hit && hand && slid, "\(hit) \(hand) \(slid)")
        // 빈 상자의 안쪽과 빈 곳
        click(P(650, 340)); let inside = e.selected == nil
        click(P(700, 300)); let edge = e.selected == box.id; click(P(900, 650))
        check("빈 곳을 누르면 선택 해제", inside && edge && e.selected == nil && marks.count == 4 && e.styledTool == .arrow, "\(inside) \(edge)")
        // 고른 표시의 색이 다음 그림에 섞이지 않는다.
        click(P(700, 300)); e.changeSelected { $0.color = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1) }; e.syncStyle()
        drag(P(800, 100), P(900, 200))
        check("새로 그릴 때는 도구의 색으로", marks.last!.color.components![0] > 0.8, "\(marks.last!.color.components ?? [])")

        // 글을 더블클릭해서 고치기
        e.tool = .text; click(P(100, 550)); c.field?.string = "고칠 글"; c.commitText()
        await SelfTest.reading(e)
        let word = marks.last!, on = P(word.textBox.midX, word.textBox.midY)
        e.tool = .arrow
        click(on); let chosen = e.selected == word.id
        send(.leftMouseDown, on, 2); send(.leftMouseUp, on, 2)
        let open = c.field?.string == "고칠 글"; c.field?.string = "고친 글"; click(P(900, 650))
        check("화살표 도구에서 글 고치기", chosen && open && marks.first { $0.id == word.id }?.text == "고친 글" && e.tool == .arrow && marks.last!.id == word.id, "\(chosen) \(open)")

        // 번호는 있는 번호를 잡고, 없는 곳에 놓는다.
        e.tool = .counter
        click(P(200, 400)); click(P(300, 400)); let two = marks.suffix(2).map(\.number), n = marks.count
        drag(P(200, 400), P(200, 450))
        check("번호 옮기기", two == [1, 2] && marks.count == n && near(marks[n - 2].start, P(200, 450)), "\(two)")
        // 펜은 이어서 긋는다.
        e.tool = .pen
        drag(P(800, 400), P(900, 450)); let free = e.selected == nil; drag(P(850, 425), P(900, 350))
        let strokes = marks.filter { $0.tool == .pen }.count; click(P(850, 425))
        check("펜은 이어서 긋고 클릭하면 고르기", free && strokes == 2 && e.selectedMark?.tool == .pen, "\(strokes)")
        // 넣은 이미지 위에서는 그대로 그린다.
        e.insert([Insert(image: paper.makeImage()!, scale: 1)], .right)
        let r = e.selectedMark!.rect
        e.tool = .rect; click(P(r.midX, r.midY)); let none = e.selected == nil
        drag(P(r.midX, r.midY), P(r.midX + 100, r.midY + 80))
        check("넣은 이미지 위에 그리기", none && marks.last!.tool == .rect && marks.first { $0.tool == .image }!.rect == r, "")
        e.undo(); e.undo()
        // 화면 모습
        e.tool = .arrow; click(P(730, 420)); send(.mouseMoved, P(200, 158))
        host.layoutSubtreeIfNeeded(); await Moment.pass(400)
        snapshot(host, dir.appendingPathComponent("editor-reuse.png"))
        w.close()
    }

    private static func styles(_ editor: Editor, _ canvas: CanvasView, _ host: NSView, dir: URL,
                               event: (NSEvent.EventType, CGPoint, NSEvent.ModifierFlags, Int) -> NSEvent,
                               drag: (CGPoint, CGPoint, NSEvent.ModifierFlags) -> Void, check: (String, Bool, String) -> Void) async {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func near(_ a: CGPoint, _ b: CGPoint, _ d: CGFloat = 1) -> Bool { hypot(a.x - b.x, a.y - b.y) < d }
        func pause(_ ms: Int = 450) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        let base = editor.renderer.base
        editor.drawing = Drawing()

        // 화살표
        editor.tool = .arrow
        editor.color = Color(red: 0.95, green: 0.2, blue: 0.2)
        for (i, v) in [0, 1, 2, 3].enumerated() { editor.selected = nil; editor.style = v; drag(P(520, 80 + CGFloat(i) * 60), P(700, 120 + CGFloat(i) * 60), .command) }
        check("화살표 모양 4가지", editor.drawing.marks.map(\.style) == [0, 1, 2, 3] && editor.drawing.marks[1].bend == Mark.defaultBend, "")
        let curve = editor.drawing.marks[1], m = curve.middle
        editor.tool = .select
        drag(m, m, [])
        let picked = editor.selected
        drag(m, P(m.x - 6, m.y - 90), .command)
        let bent = editor.drawing.marks[1]
        check("곡선 손잡이", picked == curve.id && near(bent.middle, P(m.x - 6, m.y - 90)) && bent.start == curve.start && bent.end == curve.end
              && bent.hit(bent.along(0.25)) && !bent.hit(P((bent.start.x + bent.end.x) / 2, (bent.start.y + bent.end.y) / 2)), "\(m) → \(bent.middle)")
        editor.changeSelected { $0.flip() }
        let flipped = editor.drawing.marks[1]
        check("방향 뒤집기", near(flipped.start, bent.end) && near(flipped.middle, bent.middle), "")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-arrow.png"))
        editor.selected = nil

        // 글자: 여러 줄, 폭, 입력 칸과 그림의 자리
        editor.tool = .text
        var shift: CGFloat = 0, seen = true, sizes: [CGFloat] = []
        for (i, look) in [(0, 0), (1, 1), (2, 0), (2, 2)].enumerated() {
            editor.style = look.0; editor.font = look.1
            let at = P(740, 560 - CGFloat(i) * 80)
            canvas.mouseDown(with: event(.leftMouseDown, at, [], 1))
            if i == 0 { await pause(100); snapshot(canvas, dir.appendingPathComponent("style-entry-empty.png")) }
            canvas.field?.string = "여러 줄 Text\n둘째 줄"
            canvas.textDidChange(Notification(name: NSText.didChangeNotification))
            await pause(100)
            // 입력 중인 화면과 그려진 화면에서 글자 색이 있는 자리를 견준다.
            let writing = ink(canvas), shot = "style-entry\(i).png"
            snapshot(canvas, dir.appendingPathComponent(shot))
            canvas.commitText()
            await pause(100)
            let done = ink(canvas)
            shift = max(shift, abs(writing.minX - done.minX), abs(writing.minY - done.minY), abs(writing.maxY - done.maxY))
            seen = seen && writing.height > 20 && done.height > 20
            sizes.append(editor.drawing.marks.last!.textBox.height)
        }
        let words = editor.drawing.marks.suffix(4)
        check("여러 줄 글자", words.allSatisfy { $0.lines.count == 2 } && words.map(\.style) == [0, 1, 2, 2] && words.map(\.font) == [0, 1, 0, 2], "\(sizes)")
        check("입력 칸과 그림의 자리 일치", seen && shift <= 2, "최대 차이 \(shift)pt")
        let label = editor.drawing.marks.last!
        editor.tool = .select
        drag(P(label.textBox.midX, label.textBox.midY), P(label.textBox.midX, label.textBox.midY), [])
        let grip = editor.selectedMark!.handles[0]
        drag(grip, P(label.start.x + 90, grip.y), .command)
        let folded = editor.selectedMark!
        check("글자 폭 조절", folded.lines.count > 2 && folded.wrap > 60 && folded.wrap < 95 && folded.start == label.start, "\(folded.lines.count)줄, 폭 \(folded.wrap)")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-text.png"))
        editor.undo()

        // 번호
        editor.selected = nil
        editor.tool = .counter
        for (i, v) in [0, 1, 2].enumerated() { editor.selected = nil; editor.style = v; if i == 1 { editor.setNumber(9) }; drag(P(540 + CGFloat(i) * 50, 360), P(540 + CGFloat(i) * 50, 360), []) }
        check("번호 모양과 시작 번호", editor.drawing.marks.suffix(3).map(\.number) == [1, 9, 10] && editor.drawing.marks.suffix(3).map(\.style) == [0, 1, 2] && editor.nextNumber == 11, "")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-counter.png"))

        // 가리기
        editor.tool = .pixelate
        let firstCover = editor.drawing.marks.count
        for (i, v) in [0, 1, 2].enumerated() { editor.selected = nil; editor.style = v; editor.strength = 0; drag(P(20 + CGFloat(i) * 130, 540), P(140 + CGFloat(i) * 130, 625), .command) }
        let covered = editor.renderer.export(editor.drawing)!
        check("검게 칠하기", pixel(covered, 340, 580) == [0, 0, 0, 255], "\(pixel(covered, 340, 580))")
        // 흐린 곳에 원본의 또렷한 가장자리가 남지 않아야 한다.
        func contrast(_ image: CGImage, _ x: Range<Int>, _ y: Int) -> Int { x.map { abs(Int(pixel(image, $0, y)[0]) - Int(pixel(image, $0 + 1, y)[0])) }.max()! }
        let sharp = (550..<620).map { contrast(base, 160..<260, $0) }.max()!, soft = stride(from: 550, to: 620, by: 7).map { contrast(covered, 160..<260, $0) }.max()!
        check("흐림에 글자가 남지 않음", sharp > 80 && soft < 14, "가장자리 \(sharp) → \(soft)")
        editor.tool = .select
        drag(P(80, 580), P(80, 580), [])
        for v in [0.3, 0.6, 1.0] { editor.strength = v }
        let coarse = editor.renderer.export(editor.drawing)!
        func steps(_ image: CGImage) -> Int { (25..<135).filter { pixel(image, $0, 580) != pixel(image, $0 + 1, 580) }.count }
        check("모자이크 세기", editor.drawing.marks[firstCover].strength == 1 && steps(coarse) < steps(covered), "칸 경계 \(steps(covered)) → \(steps(coarse))")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-cover.png"))

        // 형광펜: 글자 줄, 자유롭게, 상자
        editor.selected = nil
        editor.tool = .highlight
        for _ in 0..<SelfTest.patient(100) where editor.textLines == nil { await Moment.pass(100) }
        let found = editor.textLines?.lines ?? []
        check("글자 줄 찾기", found.count >= 10, "\(found.count)줄")
        let left = found.filter { $0[0].minX < 40 && $0[0].midY < 520 }.sorted { $0[0].midY > $1[0].midY }
        if left.count > 3, left[1].count > 2 {
            editor.style = 2
            let a = left[1][1], b = left[2][1]
            drag(P(a.midX, a.midY), P(b.midX, b.midY), [])
            let band = editor.drawing.marks.last!.bands
            check("글자 줄에 맞춘 형광펜", band.count == 2 && abs(band[0].minX - a.minX) < 5 && band[0].maxX >= left[1].last!.maxX - 1 && abs(band[1].maxX - b.maxX) < 5
                  && editor.drawing.marks.last!.style == 2, "\(band.count)줄")
        } else { check("글자 줄에 맞춘 형광펜", false, "글자를 찾지 못함") }
        drag(P(560, 420), P(660, 470), .command)
        check("글자가 없으면 상자", editor.drawing.marks.last!.style == 0 && editor.drawing.marks.last!.rect.width > 99, "")
        editor.style = 1
        canvas.mouseDown(with: event(.leftMouseDown, P(30, 60), [], 1))
        for i in 1...15 { canvas.mouseDragged(with: event(.leftMouseDragged, P(30 + CGFloat(i) * 14, 60 + 6 * sin(CGFloat(i) / 2)), [], 1)) }
        canvas.mouseUp(with: event(.leftMouseUp, P(240, 60), [], 1))
        let free = editor.drawing.marks.last!
        check("자유 형광펜", free.isStroke && free.points.count > 10 && free.strokeWidth == free.width * 5 && editor.usesWidth, "점 \(free.points.count)개")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-highlight.png"))

        // 그림자와 스포트라이트
        editor.tool = .rect
        editor.shadow = true; editor.filled = false
        drag(P(850, 60), P(960, 130), .command)
        check("그림자", editor.drawing.marks.last!.shadow, "")
        editor.selected = nil; editor.shadow = false
        editor.tool = .spotlight
        editor.style = 1
        drag(P(500, 40), P(980, 320), .command)
        editor.changeBackdrop { $0.dim = 0.8 }
        let lit = editor.renderer.export(editor.drawing)!, before = Int(pixel(base, 505, 45)[0])
        check("타원 스포트라이트와 어둡기", abs(Int(pixel(lit, 505, 45)[0]) - before / 5) < 4 && pixel(lit, 740, 60)[0] > 200, "\(pixel(lit, 505, 45)[0])/\(before)")
        await pause()
        snapshot(host, dir.appendingPathComponent("style-spot.png"))

        // 저장하고 다시 열기, 새 값이 없는 예전 파일 열기
        let file = dir.appendingPathComponent("style-\(getpid()).peeko")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Project(scale: 1, png: Project.png(base)!, drawing: editor.drawing).write(to: file)
            let back = try Project.load(file)
            let a = Renderer(back.image).export(back.drawing)?.dataProvider?.data as Data?
            check("모양까지 저장하고 열기", a != nil && a == lit.dataProvider?.data as Data?, "")
            var root = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
            var old = root["drawing"] as! [String: Any]
            for k in ["dim", "picture", "blur", "inset", "balance", "ratio", "align"] { old[k] = nil }
            old["marks"] = (old["marks"] as! [[String: Any]]).map { m in m.filter { !["style", "font", "shadow", "strength", "bend", "wrap"].contains($0.key) } }
            root["drawing"] = old
            try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0).write(to: file)
            let older = try Project.load(file).drawing
            check("예전 프로젝트 열기", older.marks.count == editor.drawing.marks.count && older.dim == 0.6 && older.stage.align == 4 && older.marks.allSatisfy { $0.style == 0 }, "")
        } catch { check("모양까지 저장하고 열기", false, "\(error)") }
        // 다음 점검에 남지 않게 되돌린다.
        for t in Tool.allCases where !t.variants.isEmpty { editor.tool = t; editor.style = 0 }
        editor.tool = .text; editor.font = 0
        editor.tool = .select
    }

    /// 뷰에서 빨간 표시가 차지하는 자리(뷰 좌표). 오른쪽 위쪽 글자 구역만 본다.
    private static func ink(_ view: NSView) -> CGRect {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .zero }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.bitmapData else { return .zero }
        let k = CGFloat(rep.pixelsWide) / view.bounds.width, n = rep.samplesPerPixel
        var r = CGRect.null
        for y in 0..<rep.pixelsHigh { for x in Int(CGFloat(rep.pixelsWide) * 0.69)..<rep.pixelsWide {
            let p = data + y * rep.bytesPerRow + x * n
            if p[0] > 190, p[1] < 90, p[2] < 90 { r = r.union(CGRect(x: CGFloat(x) / k, y: CGFloat(y) / k, width: 1 / k, height: 1 / k)) }
        } }
        return r
    }

    /// 실제 창에서 배율, 자르기, 옵션 막대가 끊기지 않고 이어서 움직이는지 본다.
    static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        let c = CGContext(data: nil, width: 2400, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<24 { for j in 0..<15 { c.setFillColor(CGColor(srgbRed: 0.55 + CGFloat(i) / 60, green: 0.65 + CGFloat(j) / 50, blue: 0.9, alpha: 1)); c.fill(CGRect(x: i * 100, y: j * 100, width: 98, height: 98)) } }
        let editor = Editor(image: c.makeImage()!, scale: 2), canvas = CanvasView(editor: editor)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "편집기 점검"
        let room = PanelRoom()
        room.window = window
        room.canvas = canvas
        let bar = TitleBar()
        bar.attach(window, content: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}, saveProject: {}, room: room, bar: bar))
        let host = window.contentView!
        window.center()
        AppWindows.present(window)
        window.makeFirstResponder(canvas)
        await Moment.pass(600)
        /// 바꾼 뒤 멈출 때까지의 배율. 처음과 끝 사이의 값이 여럿이고 한 방향이어야 부드럽다.
        func watch(_ name: String, shot: String, least: Double = 0, _ change: () -> Void) async {
            let from = canvas.transform.a, began = Date()
            change()
            var seen: [CGFloat] = []
            await Moment.pass(8)
            while Date().timeIntervalSince(began) < 1.5 {
                seen.append(canvas.transform.a)
                if seen.count == 9 { snapshot(host, dir.appendingPathComponent(shot)) }
                if seen.count > 3, !canvas.isMoving, Date().timeIntervalSince(began) > least { break }
                await Moment.pass(8)
            }
            let time = Date().timeIntervalSince(began), to = canvas.transform.a, between = Set(seen.filter { $0 != from && $0 != to })
            let steady = zip(seen, seen.dropFirst()).allSatisfy { to > from ? $1 >= $0 - 0.0001 : $1 <= $0 + 0.0001 }
            check(name, between.count >= 6 && steady && time < 1, String(format: "%.2f → %.2f, 중간 %d번, %.2f초, 잰 횟수 %d", from, to, between.count, time, seen.count))
        }
        // 이미지를 끌고 있을 때의 자리 표시와, 놓은 뒤 넓어진 종이로 물러나는 움직임
        let board = NSPasteboard(name: .init("peeko-live-\(getpid())"))
        board.clearContents()
        board.setData(Project.png(editor.renderer.base)!, forType: .png)
        let edge = CGPoint(x: canvas.bounds.maxX - 40, y: canvas.bounds.midY)
        let drag = FakeDrag(board, canvas.convert(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY), to: nil))
        let over = canvas.draggingEntered(drag)
        await Moment.pass(300)
        snapshot(host, dir.appendingPathComponent("live-drop0.png"))
        drag.spot = canvas.convert(edge, to: nil)
        _ = canvas.draggingUpdated(drag)
        await Moment.pass(300)
        snapshot(host, dir.appendingPathComponent("live-drop1.png"))
        check("끌고 있을 때 자리 표시", over == .copy && canvas.dropHint.alphaValue > 0.9 && canvas.dropHint.frame.maxX > canvas.bounds.midX + 200, "\(canvas.dropHint.frame)")
        let small = canvas.transform.a
        let landed = canvas.performDragOperation(drag)
        canvas.draggingEnded(drag)
        var sizes: [CGFloat] = [], tries = 0
        while tries < 200, sizes.isEmpty || canvas.isMoving || editor.drawing.marks.isEmpty { sizes.append(canvas.transform.a); tries += 1; await Moment.pass(8) }
        check("놓으면 옆에 붙고 물러나기", landed && editor.paper.width == 4800 && Set(sizes).count >= 8 && canvas.transform.a < small, String(format: "%.2f → %.2f, 중간 %d번", small, canvas.transform.a, Set(sizes).count))
        await Moment.pass(300)
        snapshot(host, dir.appendingPathComponent("live-joined.png"))
        board.releaseGlobally()
        editor.undo()
        await Moment.pass(900)
        await watch("확대", shot: "live-zoom.png") { canvas.zoom(to: 200) }
        await watch("화면에 맞춤", shot: "live-fit.png") { canvas.zoomToFit() }
        editor.tool = .crop
        await Moment.pass(400)
        editor.cropDraft = CGRect(x: 1200, y: 300, width: 800, height: 500)
        await watch("자르고 다가가기", shot: "live-crop.png") { editor.settleCrop() }
        await watch("배경 넣고 물러나기", shot: "live-back.png") { editor.changeBackdrop { $0.backdrop = 0; $0.padding = 0.2 } }
        await watch("여백 줄이기", shot: "live-pad.png") { editor.changeBackdrop { $0.padding = 0.12 } }
        await watch("세로 비율로", shot: "live-ratio.png") { editor.changeBackdrop { $0.stage.ratio = 9.0 / 16 } }
        await watch("배경 패널 열기", shot: "live-panel.png", least: 0.6) { editor.changeBackdrop { $0.stage.ratio = nil }; editor.toggleBackdrop() }
        editor.changeBackdrop { $0.backdrop = 1 }
        for i in 0..<3 { await Moment.pass(50); snapshot(host, dir.appendingPathComponent("live-fade\(i).png")) }
        await Moment.pass(500)
        await watch("배경 패널 닫기", shot: "live-close.png", least: 0.6) { editor.toggleBackdrop() }
        await SurfaceTest.live(window, editor, room, dir, check)
        // 지금 바탕화면 사진을 실제로 읽는지 본다. 보관은 점검용 폴더에만 한다.
        let real = PictureStore.folder, mine = dir.appendingPathComponent("pictures")
        PictureStore.folder = mine
        let paper = window.screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }, name = paper.flatMap(PictureStore.add)
        check("지금 바탕화면 사진", name.flatMap(PictureStore.image) != nil, name.flatMap(PictureStore.image).map { "\($0.width)×\($0.height)" } ?? "없음")
        editor.changeBackdrop { $0.stage.picture = name; $0.backdrop = Stage.picked }
        await Moment.pass(600)
        snapshot(host, dir.appendingPathComponent("live-desktop.png"))
        PictureStore.folder = real
        try? FileManager.default.removeItem(at: mine)
        canvas.pick(.rect)
        for i in 0..<4 { await Moment.pass(70); snapshot(host, dir.appendingPathComponent("live-bar\(i).png")) }
        window.orderOut(nil)
        await RewriteTest.live(dir: dir, check: check)
        await TurnTest.live(dir: dir, check: check)
        await ClipTest.live(dir: dir, check: check)
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("editor.txt"), atomically: true, encoding: .utf8)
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
    /// 화면이 1배인 Mac에서도 Retina처럼 2배로 그린 그림. 글자의 자리를 화소로 재는 점검에 쓴다.
    static func sharp(_ view: NSView, by k: CGFloat = 2) -> NSBitmapImageRep? {
        guard SelfTest.virtual || (view.window?.backingScaleFactor ?? 2) < 2 else { return view.bitmapImageRepForCachingDisplay(in: view.bounds) }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * k), pixelsHigh: Int(view.bounds.height * k), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        rep?.size = view.bounds.size
        return rep
    }
    /// 모니터와 상관없이 늘 같은 색으로 그린 그림. 색으로 자리를 찾는 점검은 이것을 본다. 모니터의 색 프로파일대로 그리면 같은 보라색도 값이 다르다.
    static func plain(_ view: NSView, by k: CGFloat = 2) -> NSBitmapImageRep? {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * k), pixelsHigh: Int(view.bounds.height * k), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB)
        rep?.size = view.bounds.size
        if let rep { view.cacheDisplay(in: view.bounds, to: rep) }
        return rep
    }
    static func snapshot(_ view: NSView, _ url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
