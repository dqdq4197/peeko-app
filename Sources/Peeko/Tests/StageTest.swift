@testable import PeekoCore
import AppKit
import SwiftUI

/// 배경: 비율과 위치, 가운데 맞춤, 사진, 색 뽑기, 프리셋, 옆 패널.
@MainActor
enum StageTest {
    private static func paint(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = Renderer.bitmap(w, h)!
        draw(c)
        return c.makeImage()!
    }
    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static func bytes(_ i: CGImage?) -> Data? { i?.dataProvider?.data as Data? }

    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let real = PictureStore.folder, mine = dir.appendingPathComponent("pictures-\(getpid())", isDirectory: true)
        PictureStore.folder = mine
        defer { PictureStore.folder = real; PictureStore.forget(); try? FileManager.default.removeItem(at: mine) }

        // 이미지 밖으로 나간 표시. 여백, 안쪽 여백, 배경 위에서도 가려지지 않는다.
        do {
            let white = paint(400, 300) { $0.setFillColor(color(1, 1, 1)); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300)) }, w = Renderer(white)
            func red(_ i: CGImage?, _ out: CGRect, _ x: CGFloat, _ y: CGFloat) -> Bool { let p = EditorTest.pixel(i!, Int(x - out.minX), Int(y - out.minY)); return p[0] > 200 && p[1] < 60 && p[2] < 60 }
            var o = Drawing(stage: Stage(backdrop: 0))
            o.stage.padding = 0.2; o.stage.inset = 0.1; o.stage.corner = 0.1
            let l = w.layout(o), low = l.out.minX + 10
            var line = Mark(tool: .line, start: CGPoint(x: 200, y: 150), end: CGPoint(x: low, y: 150), color: color(1, 0, 0), width: 12)
            o.marks = [line, Mark(tool: .rect, start: CGPoint(x: 380, y: 290), end: CGPoint(x: l.out.maxX - 8, y: l.out.maxY - 8), color: color(1, 0, 0), width: 4, filled: true)]
            let i = w.export(o)
            check("표시가 여백과 배경 위에도 보임", red(i, l.out, 100, 150) && red(i, l.out, (l.card.minX + 0) / 2, 150) && red(i, l.out, low + 4, 150) && red(i, l.out, l.card.maxX + 20, l.card.maxY + 20), "판 \(l.card), 배경 \(l.out)")
            if let i { try? Library.writePNG(i, to: dir.appendingPathComponent("stage-over.png"), scale: 1) }

            // 자르기로 잘린 것은 배경 위로 다시 나오지 않고, 옮기면 보인다.
            let e = Editor(image: white, scale: 1)
            line = Mark(tool: .line, start: CGPoint(x: 20, y: 150), end: CGPoint(x: 90, y: 150), color: color(1, 0, 0), width: 12)
            e.drawing.marks = [line, Mark(tool: .line, start: CGPoint(x: 150, y: 80), end: CGPoint(x: 220, y: 80), color: color(1, 0, 0), width: 12)]
            e.tool = .crop; e.cropDraft = CGRect(x: 120, y: 50, width: 200, height: 200); e.tool = .select
            e.drawing.stage = Stage(backdrop: 0); e.drawing.stage.padding = 0.3
            let out = e.renderer.outputRect(e.drawing), cut = e.renderer.export(e.drawing)
            let hidden = !red(cut, out, 80, 150) && red(cut, out, 180, 80)
            let file = dir.appendingPathComponent("cropped.peeko")
            let same = (try? Project(scale: 1, png: Project.png(white)!, drawing: e.drawing).write(to: file)) != nil && (try? Project.load(file))?.drawing.marks.map(\.cropped) == [true, false]
            e.selected = line.id; e.changeSelected { $0.offset(0, 10) }
            check("잘린 표시는 숨고 옮기면 보임", hidden && same && red(e.renderer.export(e.drawing), out, 80, 160), "숨음 \(hidden), 파일 \(same)")
        }

        // 비율과 위치
        let r = Renderer(base)
        var d = Drawing(stage: Stage(backdrop: 0)), wrong: [String] = []
        for ratio in [nil, 1, 4.0 / 3, 1.5, 16.0 / 9, 9.0 / 16] as [CGFloat?] { for align in 0..<9 {
            d.stage.ratio = ratio; d.stage.align = align
            let l = r.layout(d), pad = (max(l.card.width, l.card.height) * d.padding).rounded()
            let left = l.card.minX - l.out.minX, right = l.out.maxX - l.card.maxX, down = l.card.minY - l.out.minY, up = l.out.maxY - l.card.maxY
            let x = align % 3 == 0 ? left == 0 : align % 3 == 2 ? right == 0 : abs(left - right) <= 1 && left >= pad - 1
            let y = align / 3 == 0 ? up == 0 : align / 3 == 2 ? down == 0 : abs(up - down) <= 1 && up >= pad - 1
            let made = r.export(d), whole = made.map { CGSize(width: $0.width, height: $0.height) } == l.out.size
            if !x || !y || !whole || ratio.map({ abs(l.out.width / l.out.height / $0 - 1) > 0.005 }) ?? false { wrong.append("\(ratio ?? 0)/\(align)") }
        } }
        check("배경 비율과 위치", wrong.isEmpty, wrong.joined(separator: " "))

        // 한쪽으로 치우친 내용
        let off = paint(800, 600) { c in c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: 800, height: 600)); c.setFillColor(color(0.1, 0.2, 0.8)); c.fill(CGRect(x: 60, y: 100, width: 300, height: 200)) }
        let o = Renderer(off)
        d = Drawing(stage: Stage(backdrop: 3, corner: 0, shadow: 0, balance: true))
        let even = o.layout(d).card
        check("내용을 가운데로", abs((60 - even.minX) - (even.maxX - 360)) <= 2 && abs((100 - even.minY) - (even.maxY - 300)) <= 2 && 60 - even.minX > 15, "\(even)")
        d.stage.balance = false; d.stage.inset = 0.1
        let wide = o.export(d)!, l = o.layout(d), px = EditorTest.pixel(wide, Int(l.card.minX - l.out.minX) + 10, wide.height / 2)
        check("안쪽 여백은 이미지 색으로", l.card.width == 960 && px[0] > 250 && px[2] > 250, "\(l.card) \(px)")
        let busy = Renderer(paint(300, 200) { c in for i in 0..<30 { c.setFillColor(color(CGFloat(i % 3) / 2, CGFloat(i % 5) / 4, CGFloat(i % 2))); c.fill(CGRect(x: i * 10, y: 0, width: 10, height: 200)) } })
        d = Drawing(stage: Stage(backdrop: 0, balance: true))
        check("가장자리가 복잡하면 그대로", busy.layout(d).card == busy.full, "")

        // 모서리가 투명한 창 캡처
        let shape = paint(400, 300) { c in c.setFillColor(color(1, 1, 1)); c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 400, height: 300), cornerWidth: 40, cornerHeight: 40, transform: nil)); c.fillPath() }
        let w = Renderer(shape)
        d = Drawing(stage: Stage(backdrop: Drawing.solid, solidColor: [0, 1, 0, 1], corner: 0, shadow: 0, inset: 0.1))
        let placed = w.export(d)!, pad = Int((400 * d.padding).rounded()), seen = EditorTest.pixel(placed, pad + 2, pad + 2), mid = EditorTest.pixel(placed, placed.width / 2, placed.height / 2)
        check("창 캡처는 창 모양대로", placed.width == 400 + pad * 2 && seen[0] < 5 && seen[1] > 250 && mid[0] > 250, "\(seen)")

        // 색 뽑기와 흐린 배경
        func rgb(_ c: CGColor) -> [CGFloat] { c.components! }
        let blue = rgb(o.autoColors[0]), plain = Renderer.dominant(paint(50, 50) { $0.setFillColor(color(1, 1, 1)); $0.fill(CGRect(x: 0, y: 0, width: 50, height: 50)) })
        check("이미지에서 색 뽑기", blue[2] > blue[0] + 0.3 && blue[2] > blue[1] && rgb(plain[0])[0] < 0.5, "\(blue.map { ($0 * 100).rounded() / 100 })")
        func rough(_ i: CGImage) -> Int { (0..<200).map { x in abs(Int(EditorTest.pixel(i, x * 3, 6)[0]) - Int(EditorTest.pixel(i, x * 3 + 1, 6)[0])) }.max()! }
        let haze = r.export(Drawing(stage: Stage(backdrop: Stage.selfBlur, padding: 0.1)))!
        check("이미지를 흐린 배경", rough(haze) < 12, "이웃 차이 \(rough(haze))")

        // 사진
        let photo = paint(1200, 800) { c in for i in 0..<60 { c.setFillColor(i % 2 == 0 ? color(0.9, 0.2, 0.1) : color(0.1, 0.3, 0.9)); c.fill(CGRect(x: i * 20, y: 0, width: 20, height: 800)) } }
        let url = dir.appendingPathComponent("photo-\(getpid()).png"), file = dir.appendingPathComponent("stage-\(getpid()).peeko")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: file) }
        try? Project.png(photo)!.write(to: url)
        let name = PictureStore.add(url), again = PictureStore.add(url)
        try? Data("사진 아님".utf8).write(to: file)
        // 아주 완만한 그러데이션. 저장한 것이 본래 색에서 벗어나거나 네모난 계단이 생기면 안 된다.
        if let c = Renderer.bitmap(3840, 400) {
            for x in 0..<3840 { let g = 0.1 + 0.15 * Double(x) / 3840; c.setFillColor(CGColor(srgbRed: g * 0.6, green: g * 0.8, blue: g, alpha: 1)); c.fill(CGRect(x: x, y: 0, width: 1, height: 400)) }
            let smooth = mine.appendingPathComponent("smooth.png"); try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true); try? Library.writePNG(c.makeImage()!, to: smooth, scale: 1)
            let n = PictureStore.add(smooth), kept = n.flatMap(PictureStore.image); try? FileManager.default.removeItem(at: smooth)
            let off = kept.map { k in stride(from: 0, to: min(3840, k.width), by: 7).map { x in zip(EditorTest.pixel(k, x, 200), EditorTest.pixel(c.makeImage()!, x, 200)).map { abs(Int($0) - Int($1)) }.max() ?? 99 }.max() ?? 99 } ?? 99
            check("큰 배경 사진도 줄지 않고 고움", kept?.width == 3840 && off <= 3, "\(kept?.width ?? 0) \(off)")
            if let n { try? FileManager.default.removeItem(at: mine.appendingPathComponent(n + ".jpg")) }; PictureStore.forget()
        }
        check("배경 사진 보관", name != nil && name == again && PictureStore.all() == [name!] && PictureStore.add(file) == nil && PictureStore.data("../../etc/passwd") == nil, "")
        d = Drawing(stage: Stage(backdrop: Stage.picked, picture: name, padding: 0.1))
        let sharp = r.export(d)!
        d.stage.blur = 0.5
        let soft = r.export(d)!
        check("사진 배경과 흐리게", rough(sharp) > 40 && rough(soft) < rough(sharp) / 3, "\(rough(sharp)) → \(rough(soft))")
        do {
            // 사진이 없는 다른 컴퓨터에서 여는 상황
            try Project(scale: 1, png: Project.png(base)!, drawing: d).write(to: file)
            PictureStore.folder = mine.appendingPathComponent("other"); PictureStore.forget()
            let back = try Project.load(file)
            check("프로젝트에 배경 사진 담기", back.drawing == d && bytes(Renderer(back.image).export(back.drawing)) == bytes(soft) && PictureStore.all().isEmpty, "")
            var root = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
            root["picture"] = Data("바뀐 사진".utf8)
            try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0).write(to: file)
            PictureStore.forget()
            check("사진이 없으면 이미지 색으로", try Project.load(file).drawing.backdrop == Stage.autoColor, "")
        } catch { check("프로젝트에 배경 사진 담기", false, "\(error)") }
        PictureStore.folder = mine; PictureStore.forget()

        // 프리셋
        let suite = "peeko-stage-\(getpid())", defaults = UserDefaults.box(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PresetStore(defaults: defaults), look = Stage(backdrop: 5, padding: 0.12, ratio: 1.5, align: 7)
        let kept = store.add(look), twice = store.add(look), none = store.add(Stage())
        store.setAuto(kept?.id)
        let next = PresetStore(defaults: defaults)
        check("배경 설정 담아 두기", twice == nil && none == nil && next.presets.map(\.stage) == [look] && next.auto?.stage == look, "")
        next.remove(kept!.id)
        check("담아 둔 설정 빼기", PresetStore(defaults: defaults).presets.isEmpty && next.auto == nil, "")

        // 편집기 안에서
        let editor = Editor(image: base, scale: 1, defaults: defaults), canvas = CanvasView(editor: editor), size = CGSize(width: 1040, height: 760)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}, saveProject: {}))
        window.contentView = host; window.setContentSize(size)
        func settle() async { for _ in 0..<3 { host.layoutSubtreeIfNeeded(); await Moment.pass(200) } }
        func shot(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("stage-\(n).png")) }
        editor.tool = .rect
        await settle()
        let before = canvas.bounds.width
        editor.toggleBackdrop()
        await settle()
        shot("empty")
        check("배경 패널이 옆에 열림", editor.tool == .select && abs(before - canvas.bounds.width - PanelSize.width) < 1, "\(before) → \(canvas.bounds.width)")
        editor.changeBackdrop { $0.backdrop = 6 }
        await settle(); shot("fill")
        editor.presets.add(editor.drawing.stage)
        editor.changeBackdrop { $0.stage = Stage(backdrop: Stage.picked, picture: name, blur: 0.4, padding: 0.09, corner: 0.03, ratio: 16.0 / 9) }
        editor.presets.setAuto(editor.presets.add(editor.drawing.stage)?.id)
        window.appearance = NSAppearance(named: .darkAqua)
        await settle(); shot("dark")
        if let scroll = find(host, NSScrollView.self) { scroll.contentView.scroll(to: CGPoint(x: 0, y: (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)); await settle(); shot("dark2") }
        window.appearance = NSAppearance(named: .aqua)
        editor.changeBackdrop { $0.stage = Stage(backdrop: Stage.autoColor, padding: 0.09, ratio: 1, align: 7) }
        await settle(); shot("align")

        // 표시를 끄는 동안에는 화면이 흔들리지 않고, 놓으면 맞춘다.
        editor.changeBackdrop { $0.stage = Stage(backdrop: 0, balance: true) }
        var m = Mark(tool: .rect, start: CGPoint(x: 400, y: 200), end: CGPoint(x: 460, y: 260), color: color(1, 0, 0), width: 4, filled: true)
        m.width = 4
        editor.drawing.marks = [m]; editor.selected = nil
        await settle()
        func event(_ t: NSEvent.EventType, _ v: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(v, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let from = CGPoint(x: 430, y: 230).applying(canvas.transform), still = canvas.transform
        canvas.mouseDown(with: event(.leftMouseDown, from))
        var steady = true
        for i in 1...8 { canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: from.x + CGFloat(i) * 22, y: from.y - CGFloat(i) * 12))); steady = steady && canvas.transform == still }
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: from.x + 176, y: from.y - 96)))
        let moved = editor.drawing.marks[0].start.x - 400
        check("표시를 끄는 동안 화면 고정", steady && abs(moved - 176 / still.a) < 12, "\(moved)")
        editor.selected = nil; editor.showsBackdrop = true
        canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        check("Esc로 배경 패널 닫기", !editor.showsBackdrop && editor.drawing.backdrop != nil, "")
        window.close()
    }
    private static func find<T: NSView>(_ v: NSView, _ type: T.Type) -> T? { (v as? T) ?? v.subviews.lazy.compactMap { find($0, type) }.first }
}
