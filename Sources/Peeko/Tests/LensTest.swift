import AppKit
import SwiftUI

/// 유리 돋보기를 화소와 실제 이벤트로 점검한다.
@MainActor
enum LensTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func picture(_ w: Int, _ h: Int, _ paint: (CGContext) -> Void) -> CGImage {
            let c = Renderer.bitmap(w, h)!
            c.setFillColor(rgb(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); paint(c)
            return c.makeImage()!
        }
        func bytes(_ i: CGImage) -> [UInt8] { let c = Renderer.bitmap(i.width, i.height)!; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * i.height)) }
        func px(_ i: CGImage, _ x: Int, _ y: Int) -> [Int] { let c = Renderer.bitmap(1, 1)!; c.draw(i, in: CGRect(x: -x, y: -y, width: i.width, height: i.height)); let d = c.data!.assumingMemoryBound(to: UInt8.self); return (0..<4).map { Int(d[$0]) } }
        func lens(_ r: CGRect, _ zoom: CGFloat = 2) -> Mark { var m = Mark(tool: .spotlight, start: r.origin, end: P(r.maxX, r.maxY), color: rgb(1, 0, 0), width: 4); m.style = Lens.style; m.zoom = zoom; return m }
        func red(_ p: [Int]) -> Bool { p[0] > 200 && p[1] < 60 && p[2] < 60 }

        // 가운데는 정한 배율로 커지고 바깥은 그대로다.
        let dot = picture(1200, 800) { c in c.setFillColor(rgb(1, 0, 0)); c.fill(CGRect(x: 580, y: 380, width: 40, height: 40)) }
        var d = Drawing(); d.marks = [lens(CGRect(x: 400, y: 300, width: 400, height: 200))]
        let r = Renderer(dot), two = r.export(d)!
        d.marks[0].zoom = 3; let three = r.export(d)!
        check("가운데가 배율대로 커짐", red(px(two, 637, 400)) && !red(px(two, 644, 400)) && red(px(three, 656, 400)) && !red(px(three, 664, 400)), "\(px(two, 637, 400)) \(px(three, 656, 400))")
        check("멀리 있는 곳은 그대로", px(two, 40, 40) == [255, 255, 255, 255] && px(two, 1150, 760) == [255, 255, 255, 255], "")
        check("유리 아래에 그림자", px(two, 600, 292)[0] < 240 && px(two, 600, 292)[0] < px(two, 600, 508)[0], "\(px(two, 600, 292)[0]) \(px(two, 600, 508)[0])")
        // 가로줄은 가운데에서 곧고, 가장자리에서 바깥 줄과 이어지도록 휜다.
        let bar = picture(1200, 800) { c in c.setFillColor(rgb(1, 0, 0)); c.fill(CGRect(x: 0, y: 420, width: 1200, height: 6)) }
        var round = Drawing(); round.marks = [lens(CGRect(x: 450, y: 250, width: 300, height: 300))]
        let bent = Renderer(bar).export(round)!
        func height(_ x: Int) -> Int { (400..<560).first { red(px(bent, x, $0)) || px(bent, x, $0)[1] < 120 } ?? 0 }
        check("가장자리에서 줄이 휘어 바깥과 이어짐", height(600) == 440 && height(740) < 436 && height(740) >= 418 && height(500) == height(699), "\(height(600)) \(height(720)) \(height(740)) \(height(500))/\(height(699))")

        // 가린 내용은 어디로도 새지 않는다. 모자이크를 돋보기보다 나중에 놓아도 같다.
        let secret = picture(1200, 800) { c in for x in 0..<150 { for y in 0..<50 { c.setFillColor((x + y) % 2 == 0 ? rgb(1, 0, 1) : rgb(0, 1, 0)); c.fill(CGRect(x: 525 + x, y: 375 + y, width: 1, height: 1)) } } }
        var leaks: [Int] = []
        for style in 0...2 { for later in [true, false] {
            var hide = Mark(tool: .pixelate, start: P(515, 365), end: P(685, 435), color: rgb(0, 0, 0), width: 1); hide.style = style
            let l = lens(CGRect(x: 450, y: 300, width: 300, height: 200), 3)
            var d = Drawing(); d.marks = later ? [l, hide] : [hide, l]
            let b = bytes(Renderer(secret).export(d)!)
            leaks.append(stride(from: 0, to: b.count, by: 4).count { (b[$0] > 180 && b[$0 + 1] < 90 && b[$0 + 2] > 180) || (b[$0] < 90 && b[$0 + 1] > 180 && b[$0 + 2] < 90) })
        } }
        check("모자이크로 가린 곳은 돋보기로도 안 보임", leaks.allSatisfy { $0 == 0 }, "\(leaks)")

        // 돋보기보다 먼저 놓은 표시는 함께 커지고, 나중에 놓은 표시는 그대로 위에 있다.
        let blank = picture(1200, 800) { _ in }
        var box = Mark(tool: .rect, start: P(580, 380), end: P(620, 420), color: rgb(1, 0, 0), width: 4); box.filled = true
        let l = lens(CGRect(x: 400, y: 300, width: 400, height: 200))
        d.marks = [box, l]; let low = Renderer(blank).export(d)!; d.marks = [l, box]; let high = Renderer(blank).export(d)!
        check("먼저 놓은 표시만 함께 커짐", red(px(low, 635, 400)) && !red(px(high, 635, 400)) && red(px(high, 610, 400)) && l.layer == 3, "")
        // 자른 바깥은 비치지 않고, 겹친 돋보기도 그려진다.
        var cut = Drawing(); cut.crop = CGRect(x: 0, y: 0, width: 570, height: 800); cut.marks = [lens(CGRect(x: 450, y: 300, width: 300, height: 200), 1.5)]
        let edge = Renderer(dot).export(cut)!, eb = bytes(edge)
        check("잘라 낸 곳은 비치지 않음", edge.width == 570 && !stride(from: 0, to: eb.count, by: 4).contains { eb[$0] > 200 && eb[$0 + 1] < 60 }, "\(edge.width)")
        d.marks = (0..<12).map { lens(CGRect(x: 400 + $0 * 6, y: 300, width: 400, height: 200)) }
        var t = Date(); let many = Renderer(dot).export(d); check("겹친 돋보기 12개도 금방", many != nil && Date().timeIntervalSince(t) < SelfTest.slack(2), "\(Int(Date().timeIntervalSince(t) * 1000)) ms")
        // 투명한 곳
        let clear = Renderer.bitmap(400, 300)!; clear.setFillColor(rgb(1, 0, 0)); clear.fill(CGRect(x: 190, y: 140, width: 20, height: 20))
        var td = Drawing(); td.marks = [lens(CGRect(x: 100, y: 75, width: 200, height: 150))]
        let ti = Renderer(clear.makeImage()!).export(td)!
        check("투명한 이미지는 투명하게", px(ti, 240, 150)[3] < 12 && red(px(ti, 217, 150)) && px(ti, 5, 5)[3] == 0, "\(px(ti, 240, 150)) \(px(ti, 217, 150))")

        // 저장하고 다시 열기, 새 값이 없는 파일, 벗어난 값
        let file = dir.appendingPathComponent("lens-\(getpid()).peeko")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            var d = Drawing(); d.marks = [lens(CGRect(x: 400, y: 300, width: 400, height: 200), 3.5)]
            try Project(scale: 1, png: Project.png(dot)!, drawing: d).write(to: file)
            let back = try Project.load(file).drawing.marks[0]
            d.marks[0].zoom = 99; let high = d.checked(in: CGRect(x: 0, y: 0, width: 1200, height: 800))?.marks[0].zoom
            d.marks[0].zoom = .nan; let bad = d.checked(in: CGRect(x: 0, y: 0, width: 1200, height: 800))
            check("저장하고 다시 열어도 같은 돋보기", back.isLens && back.zoom == 3.5 && high == 4 && bad == nil, "\(back.zoom)")
        } catch { check("저장하고 다시 열어도 같은 돋보기", false, "\(error)") }

        // 실제 창에서
        let real = [("light", "settings-card-light.png"), ("dark", "settings-card-dark.png")].compactMap { n, f in (NSImage(contentsOf: dir.appendingPathComponent(f))?.representations.first as? NSBitmapImageRep)?.cgImage.map { (n, $0) } }
        for (name, image) in real {
            for (kind, mark) in [("pill", lens(CGRect(x: 938, y: 616, width: 624, height: 200))), ("round", lens(CGRect(x: 1090, y: 556, width: 320, height: 320), 2.2)), ("icon", lens(CGRect(x: -80, y: 686, width: 290, height: 290), 2.6))] {
                var d = Drawing(); d.stage.backdrop = name == "dark" ? 6 : 5; d.stage.padding = 0.1; d.marks = [mark]
                if let i = Renderer(image).export(d) { try? Library.writePNG(i, to: dir.appendingPathComponent("lens-\(name)-\(kind).png"), scale: 1) }
            }
        }
        let suite = "lens-test-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: real.first?.1 ?? dot, scale: 2, defaults: store), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(150))
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: type, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func drag(_ a: CGPoint, _ b: CGPoint) { c.mouseDown(with: mouse(.leftMouseDown, a)); for i in 1...4 { let f = CGFloat(i) / 4; c.mouseDragged(with: mouse(.leftMouseDragged, P(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f))) }; c.mouseUp(with: mouse(.leftMouseUp, b)) }
        func key(_ code: UInt16) { c.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!) }
        e.tool = .spotlight; let first = e.style, before = e.drawsLens; e.style = Lens.style
        check("위쪽 그림과 이름표가 돋보기를 알림", !before && e.drawsLens && EditorView.label(.tool(.spotlight)).name.contains("돋보기"), "")
        drag(P(940, 620), P(1420, 800))
        let made = e.selectedMark
        check("끌면 돋보기가 생기고 골라짐", first == 0 && made?.isLens == true && made?.zoom == 2 && abs((made?.rect.width ?? 0) - 480) < 2, "\(made?.rect ?? .zero)")
        key(30); let up = e.selectedMark?.zoom; key(33); key(33); let down = e.selectedMark?.zoom; key(33); e.setPower(2.34)
        check("[ ]와 슬라이더로 배율", up == 2.5 && down == 1.5 && e.selectedMark?.zoom == 2.3 && e.power == 2.3, "\(up ?? 0) \(down ?? 0)")
        e.undo(); let undone = e.selectedMark?.zoom; e.redo()
        check("배율은 한 번에 취소", undone == 2 && e.power == 2.3, "\(undone ?? 0)")
        let from = e.selectedMark!.rect; drag(P(from.midX, from.midY), P(from.midX - 200, from.midY - 100))
        check("돋보기를 끌면 옮겨짐", e.drawing.marks.count == 1 && abs(e.selectedMark!.rect.midX - from.midX + 200) < 2 && e.selectedMark!.zoom == 2.3, "")
        e.undo()
        e.setPower(2); try? await Task.sleep(for: .milliseconds(450)); host.layoutSubtreeIfNeeded()
        EditorTest.snapshot(host, dir.appendingPathComponent("lens-editor.png"))
        // 예전 사각형을 골라 보기만 해도 다음에 그릴 모양은 그대로 돋보기다.
        var old = lens(CGRect(x: 200, y: 200, width: 300, height: 200)); old.style = 0; e.drawing.marks.append(old)
        e.selected = old.id; let shown = e.style == 0 && e.drawsLens
        drag(P(1500, 200), P(1700, 380)); check("위쪽 그림대로 그려짐", shown && e.drawing.marks.last?.isLens == true && e.drawsLens, "")
        e.undo(); e.drawing.marks.removeAll { $0.id == old.id }
        e.tool = .arrow; try? await Task.sleep(for: .milliseconds(450)); EditorTest.snapshot(host, dir.appendingPathComponent("lens-idle.png")); e.tool = .spotlight
        e.selected = nil; e.style = 0; let plain = e.style; check("모양을 바꾸면 위쪽 그림도 돌아옴", !e.drawsLens, ""); e.style = Lens.style
        let again = Editor(image: dot, scale: 2, defaults: store)
        check("다음에 열어도 돋보기와 배율을 기억", plain == 0 && again.tool == .spotlight && again.style == Lens.style && again.power == 2, "\(again.style) \(again.power)")

        // 큰 이미지에서 끄는 동안의 한 장. 화면은 2배 밀도다.
        let huge = picture(3420, 2214) { c in for i in 0..<400 { c.setFillColor(rgb(CGFloat(i % 7) / 7, CGFloat(i % 5) / 5, 0.5)); c.fill(CGRect(x: (i * 97) % 3300, y: (i * 61) % 2100, width: 90, height: 40)) } }
        let hr = Renderer(huge), screen = Renderer.bitmap(2000, 1300)!
        var hd = Drawing(); hd.stage.backdrop = 5; hd.stage.padding = 0.1; hd.marks = [lens(CGRect(x: 900, y: 800, width: 900, height: 420))]
        let out = hr.outputRect(hd), k = 2000 / out.width
        screen.scaleBy(x: k, y: k); screen.translateBy(x: -out.minX, y: -out.minY); screen.interpolationQuality = .high
        hr.draw(hd, in: screen)
        var plainMs: [Double] = [], moveMs: [Double] = [], stillMs: [Double] = []
        for i in 0..<12 {
            var none = hd; none.marks = []; t = Date(); hr.draw(none, in: screen); plainMs.append(Date().timeIntervalSince(t) * 1000)
            hd.marks[0].offset(9, 5); t = Date(); hr.draw(hd, in: screen); moveMs.append(Date().timeIntervalSince(t) * 1000)
            t = Date(); hr.draw(hd, in: screen); stillMs.append(Date().timeIntervalSince(t) * 1000); _ = i
        }
        func mid(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }
        let extra = mid(moveMs) - mid(plainMs), rest = mid(stillMs) - mid(plainMs)
        // 그래픽 가속이 없는 가상 Mac은 모두 느리므로, 돋보기 없이 그리는 시간에도 견준다.
        check("끄는 동안 돋보기 셈", extra < max(SelfTest.slack(25), mid(plainMs) * 0.6), String(format: "바탕 %.1f, 끌 때 +%.1f, 멈췄을 때 +%.1f ms", mid(plainMs), extra, rest))
        w.close()
    }
}
