import AppKit
import ImageIO
import SwiftUI

/// 끌어 놓기를 흉내 낸다.
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var spot: CGPoint
    init(_ p: NSPasteboard, _ spot: CGPoint) { draggingPasteboard = p; self.spot = spot }
    var draggingLocation: NSPoint { spot }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { spot }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        // SwiftUI는 무엇을 끄는지 여기서 읽는다.
        let all = classes.flatMap { c in (draggingPasteboard.readObjects(forClasses: [c], options: searchOptions) ?? []) }
        var stop = ObjCBool(false)
        for (i, o) in all.enumerated() where !stop.boolValue { if let w = o as? NSPasteboardWriting { block(NSDraggingItem(pasteboardWriter: w), i, &stop) } }
    }
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    /// macOS가 진짜 끌기에만 있는 값을 물으면 0으로 답한다.
    override class func resolveInstanceMethod(_ s: Selector!) -> Bool {
        guard let s, NSStringFromSelector(s).hasPrefix("_"), !NSStringFromSelector(s).contains(":") else { return super.resolveInstanceMethod(s) }
        return class_addMethod(self, s, imp_implementationWithBlock({ _ in 0 } as @convention(block) (AnyObject) -> UInt), "Q@:")
    }
}

/// 이미지 합치기와 내보내기.
@MainActor
enum CombineTest {
    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static func paint(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage { let c = Renderer.bitmap(w, h)!; draw(c); return c.makeImage()! }
    private static func flat(_ w: Int, _ h: Int, _ c: CGColor) -> CGImage { paint(w, h) { $0.setFillColor(c); $0.fill(CGRect(x: 0, y: 0, width: w, height: h)) } }
    private static func bytes(_ i: CGImage?) -> Data? { i?.dataProvider?.data as Data? }
    private static func reds(_ i: CGImage) -> Int {
        let c = Renderer.bitmap(i.width, i.height)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<i.height).reduce(0) { n, y in n + (0..<i.width).filter { x in let p = d + y * c.bytesPerRow + x * 4; return p[0] > 150 && p[1] < 100 && p[2] < 100 && p[3] > 0 }.count }
    }

    /// 이미지를 끄는 동안 빠르게 그려도 보이는 모습과 저장본이 같은지.
    private static func smooth(_ check: (String, Bool, String) -> Void) async {
        let big = MoveTest.capture(2400, 1600, seed: 1), paste = Insert(image: MoveTest.capture(2000, 1300, seed: 2), scale: 2)
        let editor = Editor(image: big, scale: 2), canvas = CanvasView(editor: editor), r = editor.renderer
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        editor.drawing.stage = Stage(backdrop: Stage.selfBlur, padding: 0.08)
        editor.drawing.marks.append(Mark(tool: .pixelate, start: CGPoint(x: 200, y: 200), end: CGPoint(x: 900, y: 700), color: CGColor(gray: 0, alpha: 1), width: 4))
        editor.tool = .select
        editor.insert([paste], .right)
        canvas.refresh()
        for _ in 0..<SelfTest.patient(60) where r.screenCount < 2 { try? await Task.sleep(for: .milliseconds(25)) }
        let ready = r.screenCount
        var told = 0
        let watch = editor.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }
        func event(_ t: NSEvent.EventType, _ v: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(v, to: nil), modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func picture() -> CGImage {
            let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
            canvas.cacheDisplay(in: canvas.bounds, to: rep); return rep.cgImage!
        }
        let m = editor.selectedMark!.rect, a = CGPoint(x: m.midX, y: m.midY).applying(canvas.transform)
        canvas.mouseDown(with: event(.leftMouseDown, a))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + 5, y: a.y)))
        told = 0
        for i in 2...12 { canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + CGFloat(i) * 4, y: a.y - CGFloat(i) * 2))) }
        let during = told, live = r.live, fast = picture(), saved = bytes(r.export(editor.drawing)), stays = r.live
        r.live = false
        let exact = picture(); r.live = true
        func gap(_ x: CGImage, _ y: CGImage) -> Double {
            func small(_ i: CGImage) -> [UInt8] {
                let c = Renderer.bitmap(180, 128)!; c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: 180, height: 128))
                return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * 128))
            }
            let p = small(x), q = small(y)
            return zip(p, q).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(p.count)
        }
        let off = gap(fast, exact)
        check("끄는 동안에도 같은 모습", ready == 2 && live && off < 1.5, String(format: "사본 %d장, 차이 %.2f/255", ready, off))
        check("끄는 동안 막대는 쉼", during == 0 && editor.quiet, "\(during)번")
        canvas.mouseUp(with: event(.leftMouseUp, a))
        let after = told
        for _ in 0..<SelfTest.patient(80) where r.live { try? await Task.sleep(for: .milliseconds(25)) }
        check("놓으면 원본으로 그리기", !r.live && !editor.quiet && after > 0 && stays && saved == bytes(Renderer(big).export(editor.drawing)), "알림 \(after)번")
        editor.undo()
        check("옮기기 취소", editor.drawing.marks.last?.rect == m, "")
        window.close()
    }

    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let W = CGFloat(base.width), H = CGFloat(base.height), blue = Insert(image: flat(300, 200, color(0, 0, 1)), scale: 1)

        // 네 방향으로 붙이기
        var wrong: [String] = []
        for side in Side.allCases {
            let e = Editor(image: base, scale: 1)
            e.insert([blue], side)
            let p = e.paper, r = e.selectedMark!.rect, out = e.renderer.export(e.drawing)!
            let mid = EditorTest.pixel(out, Int(r.midX - p.minX), Int(r.midY - p.minY))
            let joined = switch side {
            case .left: r.maxX == 0 && r.height == H; case .right: r.minX == W && r.height == H
            case .top: r.minY == H && r.width == W; case .bottom: r.maxY == 0 && r.width == W; case .over: p == e.renderer.full }
            // 원본 자리의 화소는 그대로여야 한다.
            let same = side == .over || EditorTest.pixel(out, Int(-p.minX) + 60, Int(-p.minY) + 60) == EditorTest.pixel(base, 60, 60)
            if !joined || !same || mid[2] < 250 || mid[0] > 5 || CGFloat(out.width) != p.width { wrong.append("\(side)") }
            e.undo()
            if e.drawing != Drawing() || e.paper != e.renderer.full { wrong.append("취소 \(side)") }
        }
        check("이미지 붙이기", wrong.isEmpty, wrong.joined(separator: " "))

        let editor = Editor(image: base, scale: 1), canvas = CanvasView(editor: editor), size = CGSize(width: 1040, height: 720)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}, saveProject: {}))
        window.contentView = host; window.setContentSize(size)
        func settle() async { for _ in 0..<3 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(150)) } }
        func shot(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("combine-\(n).png")) }
        func event(_ t: NSEvent.EventType, _ v: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(v, to: nil), modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        /// ⌘를 누른 채(붙지 않게) 이미지 좌표에서 끈다. 끄는 동안 화면이 움직이면 false.
        func drag(_ a: CGPoint, _ b: CGPoint) -> Bool {
            let t = canvas.transform
            var steady = true
            canvas.mouseDown(with: event(.leftMouseDown, a.applying(t)))
            for i in 1...6 { let f = CGFloat(i) / 6; canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f).applying(t))); steady = steady && canvas.transform == t }
            canvas.mouseUp(with: event(.leftMouseUp, b.applying(t)))
            return steady
        }
        await settle()

        // 붙여넣기
        let board = NSPasteboard(name: .init("peeko-test-\(getpid())"))
        board.clearContents()
        let empty = CanvasView.holdsImage(board)
        board.setData(Project.png(blue.image)!, forType: .png)
        canvas.take(board, side: .right, at: nil)
        for _ in 0..<SelfTest.patient(40) where editor.drawing.marks.isEmpty { try? await Task.sleep(for: .milliseconds(25)) }
        board.releaseGlobally()
        await settle()
        shot("right")
        check("이미지 붙여넣기", !empty && editor.selectedMark?.tool == .image && editor.selectedMark?.rect.minX == W, "")

        // 옮기기와 크기
        guard let r0 = editor.selectedMark?.rect else { window.close(); return }
        let steady = drag(CGPoint(x: r0.midX, y: r0.midY), CGPoint(x: r0.midX + 40, y: r0.midY - 120))
        let r1 = editor.selectedMark!.rect
        await settle()
        check("이미지 옮기면 종이가 넓어짐", steady && abs(r1.minX - r0.minX - 40) < 2 && abs(r1.minY - r0.minY + 120) < 2 && editor.paper == CGRect(x: 0, y: 0, width: W, height: H).union(r1).integral, "\(editor.paper)")
        shot("gap")
        let filled = editor.renderer.export(editor.drawing)!
        editor.fillGaps(false)
        let open = editor.renderer.export(editor.drawing)!
        check("빈 곳 채우기와 투명", EditorTest.pixel(filled, 5, 5)[3] == 255 && EditorTest.pixel(open, 5, 5)[3] == 0, "")
        editor.changeBackdrop { $0.backdrop = 5 }
        await settle(); shot("cards")
        editor.changeBackdrop { $0.backdrop = nil }; editor.fillGaps(true)
        await settle()
        let corner = CGPoint(x: r1.maxX, y: r1.maxY)
        let sized = drag(corner, CGPoint(x: corner.x - r1.width / 2, y: corner.y - r1.height / 2)), r2 = editor.selectedMark!.rect
        check("이미지 크기는 비율대로", sized && abs(r2.width / r2.height - 1.5) < 0.01 && abs(r2.width - r1.width / 2) < 3 && r2.origin == r1.origin, "\(r2.size)")
        _ = drag(CGPoint(x: r2.midX, y: r2.midY), CGPoint(x: r2.midX + 90000, y: r2.midY))
        check("너무 멀리 옮기지 않음", editor.paper.width < W + r2.width + max(W, H) * 0.3, "\(editor.paper.width)")
        editor.resetSelectedSize()
        check("원래 크기로", editor.selectedMark!.rect.size == CGSize(width: 300, height: 200), "")
        editor.attachSelected(.bottom)
        await settle()
        check("다른 쪽에 다시 붙이기", editor.selectedMark!.rect.maxY == 0 && editor.selectedMark!.rect.width == W && editor.paper.maxY == H, "")

        // 넣은 이미지 위의 표시가 먼저 골라지고, 모자이크가 넣은 이미지도 가린다.
        let on = editor.selectedMark!.rect
        let box = Mark(tool: .rect, start: CGPoint(x: on.midX - 40, y: on.midY - 40), end: CGPoint(x: on.midX + 40, y: on.midY + 40), color: color(1, 0, 0), width: 4, filled: true)
        editor.drawing.marks.insert(box, at: 0)
        check("이미지 위의 표시 고르기", editor.drawing.top(at: CGPoint(x: on.midX, y: on.midY))?.id == box.id && editor.drawing.top(at: CGPoint(x: on.minX + 5, y: on.minY + 5))?.tool == .image, "")
        let stripes = Insert(image: paint(600, 400) { c in for i in 0..<60 { c.setFillColor(i % 2 == 0 ? color(0, 0, 0) : color(1, 1, 1)); c.fill(CGRect(x: i * 10, y: 0, width: 10, height: 400)) } }, scale: 1)
        let e2 = Editor(image: base, scale: 1)
        e2.insert([stripes], .right)
        let s = e2.selectedMark!.rect
        func rough() -> Int {
            let out = e2.renderer.export(e2.drawing)!, y = Int(s.midY)
            return (0..<200).map { abs(Int(EditorTest.pixel(out, Int(s.minX) + 60 + $0, y)[0]) - Int(EditorTest.pixel(out, Int(s.minX) + 61 + $0, y)[0])) }.max()!
        }
        let bare = rough()
        e2.drawing.marks.append(Mark(tool: .pixelate, start: CGPoint(x: s.minX + 20, y: s.minY + 20), end: CGPoint(x: s.maxX - 20, y: s.maxY - 20), color: color(0, 0, 0), width: 4))
        check("넣은 이미지도 모자이크로 가리기", bare > 100 && rough() < bare / 2, "\(bare) → \(rough())")

        // 잘라 낸 비밀이 이미지를 붙인 뒤에 드러나지 않아야 한다.
        let secret = paint(600, 400) { c in c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400)); c.setFillColor(color(1, 0, 0)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 150)) }
        let e3 = Editor(image: secret, scale: 1)
        e3.drawing.crop = CGRect(x: 100, y: 200, width: 400, height: 150)
        e3.insert([blue], .right)
        e3.changeSelected { $0.offset(-200, -190) }
        let hidden = e3.renderer.export(e3.drawing)!
        e3.tool = .crop
        let whole = e3.cropDraft == e3.paper && e3.paper.minX == 100
        e3.cancelCrop()
        check("잘라 낸 부분은 다시 나오지 않음", whole && e3.drawing.crop == nil && hidden.height > 300 && reds(hidden) == 0, "\(hidden.width)×\(hidden.height)")
        // 넣은 이미지까지 자른 뒤 또 붙이기
        let two = Insert(image: paint(400, 200) { c in c.setFillColor(color(0, 1, 0)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200)); c.setFillColor(color(1, 0, 0)); c.fill(CGRect(x: 200, y: 0, width: 200, height: 200)) }, scale: 1)
        let e4 = Editor(image: flat(400, 200, color(1, 1, 1)), scale: 1)
        e4.insert([two], .right)
        e4.drawing.crop = CGRect(x: 0, y: 0, width: 600, height: 200)
        e4.insert([blue], .bottom)
        let part = e4.renderer.export(e4.drawing)!
        check("잘린 이미지에 이어 붙이기", e4.paper.width == 600 && reds(part) == 0 && EditorTest.pixel(part, 500, part.height - 50)[1] > 250, "\(e4.paper)")

        // 저장하고 다시 열기
        let file = dir.appendingPathComponent("combine-\(getpid()).peeko"), photo = dir.appendingPathComponent("turned-\(getpid()).jpg")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: photo) }
        do {
            try Project(scale: 1, png: Project.png(e4.renderer.base)!, drawing: e4.drawing).write(to: file)
            let back = try Project.load(file)
            check("합친 이미지 저장하고 열기", back.drawing.cut == e4.drawing.cut && back.drawing.marks.map(\.insert) == e4.drawing.marks.map(\.insert) && back.drawing.marks.map(\.part) == e4.drawing.marks.map(\.part) && bytes(Renderer(back.image).export(back.drawing)) == bytes(part), "")
            var root = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
            root["inserts"] = nil
            try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0).write(to: file)
            check("넣은 이미지가 없는 파일", try Project.load(file).drawing.marks.isEmpty, "")
        } catch { check("합친 이미지 저장하고 열기", false, "\(error)") }
        // 돌려서 찍은 사진
        if let d = CGImageDestinationCreateWithURL(photo as CFURL, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(d, blue.image, [kCGImagePropertyOrientation: 6] as CFDictionary); CGImageDestinationFinalize(d)
        }
        let turned = Insert.load(photo)
        check("사진의 방향", turned?.image.width == 200 && turned?.image.height == 300, "")

        // 넣은 이미지의 글자에도 형광펜이 붙는다.
        let e5 = Editor(image: base, scale: 1)
        e5.tool = .highlight
        for _ in 0..<SelfTest.patient(200) where e5.textLines == nil { try? await Task.sleep(for: .milliseconds(25)) }
        let alone = e5.textLines?.lines.count ?? 0
        e5.insert([Insert(image: base, scale: 1)], .right)
        e5.tool = .highlight
        for _ in 0..<SelfTest.patient(300) where e5.textLines == nil { try? await Task.sleep(for: .milliseconds(25)) }
        let right = e5.textLines?.lines.filter { $0[0].minX > W }.count ?? 0
        check("넣은 이미지의 글자 찾기", alone > 5 && right >= alone - 2, "\(alone)줄, 넣은 쪽 \(right)줄")

        // 내보내기
        let clear = paint(400, 200) { $0.setFillColor(color(0, 0.5, 1)); $0.fill(CGRect(x: 100, y: 0, width: 300, height: 200)) }
        func read(_ o: ExportOptions, _ i: CGImage, width: Int? = nil) -> (CGImage, Int, CGFloat)? {
            guard let d = o.encode(i, scale: 2, width: width), let s = CGImageSourceCreateWithData(d as CFData, nil), let image = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
            return (image, d.count, (CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any])?[kCGImagePropertyDPIWidth] as? CGFloat ?? 0)
        }
        let png = read(ExportOptions(), clear), jpeg = read(ExportOptions(format: .jpeg), clear), heic = read(ExportOptions(format: .heic), clear)
        check("투명한 곳의 형식별 처리", png.map { EditorTest.pixel($0.0, 20, 50)[3] } == 0 && heic.map { EditorTest.pixel($0.0, 20, 50)[3] < 10 } == true
              && jpeg.map { EditorTest.pixel($0.0, 20, 50).allSatisfy { $0 > 245 } } == true, "")
        let half = read(ExportOptions(percent: 50), clear), wide = read(ExportOptions(format: .jpeg), clear, width: 100)
        check("크기와 해상도", png?.2 == 144 && half?.0.width == 200 && half?.0.height == 100 && half?.2 == 72 && wide?.0.width == 100 && wide?.0.height == 50, "\(png?.2 ?? 0) \(half?.2 ?? 0)")
        let fine = read(ExportOptions(format: .jpeg, quality: 0.95), base)?.1 ?? 0, rough2 = read(ExportOptions(format: .jpeg, quality: 0.4), base)?.1 ?? 0
        check("품질에 따른 파일 크기", rough2 > 0 && rough2 < fine * 3 / 4, "\(fine) → \(rough2)")
        let suite = "peeko-export-\(getpid())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let x = Exporter(defaults: defaults)
        let first = x.summary
        x.options = ExportOptions(format: .jpeg, quality: 0.8, percent: 50)
        x.open(editor.renderer.export(editor.drawing), scale: 1, name: "점검")
        for _ in 0..<SelfTest.patient(100) where x.result == nil || x.working { try? await Task.sleep(for: .milliseconds(25)) }
        let guess = x.result?.w
        for dark in [false, true] {
            let panel = NSHostingView(rootView: ExportPanel(exporter: x, save: {}, saveAs: {}).background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 288, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = panel; w.setContentSize(panel.fittingSize)
            panel.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(250))
            EditorTest.snapshot(panel, dir.appendingPathComponent("export-\(dark ? "dark" : "light").png"))
            w.close()
        }
        x.setWidth(320)
        let named = x.summary
        for _ in 0..<SelfTest.patient(100) where x.working || x.result?.w != 320 { try? await Task.sleep(for: .milliseconds(25)) }
        check("예상 결과와 기억", first == nil && guess == Int((editor.paper.width / 2).rounded()) && named == "JPEG 320px" && x.result?.w == 320 && Exporter(defaults: defaults).options.percent == 50, "\(guess ?? 0)")
        x.close()

        await smooth(check)

        window.appearance = NSAppearance(named: .darkAqua)
        editor.insert([Insert(image: base, scale: 1), stripes])
        await settle(); shot("dark")
        window.close()
    }
}
