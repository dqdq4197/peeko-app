import AppKit
import ScreenCaptureKit
import SwiftUI

/// 찍을 때 함께 담는 포인터: 자리, 파일 두 벌, 편집기에서 옮기고 키우고 지우기.
@MainActor
enum SnapTest {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    /// 글과 단추가 있는 앱 화면.
    private static func shot(_ w: Int, _ h: Int, space: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3)!) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(rgb(0.97, 0.97, 0.98)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for i in 0..<(h / 60) { c.setFillColor(rgb(0.75, 0.77, 0.8)); c.fill(CGRect(x: 60, y: CGFloat(i) * 60 + 20, width: CGFloat(200 + i * 137 % 500), height: 14)) }
        c.setFillColor(rgb(0.15, 0.45, 0.95)); c.addPath(CGPath(roundedRect: CGRect(x: w / 2 - 110, y: h / 2 - 34, width: 220, height: 68), cornerWidth: 16, cornerHeight: 16, transform: nil)); c.fillPath()
        return c.makeImage()!
    }
    /// 창 없이 도는 점검에서는 시스템 화살표가 비어 있어, macOS와 같은 크기로 직접 그린다.
    private static func drawnArrow() -> CGImage {
        let c = CGContext(data: nil, width: 280, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: 10, y: 10)
        c.addLines(between: [CGPoint(x: 5, y: 35), CGPoint(x: 5, y: 12), CGPoint(x: 10.5, y: 17), CGPoint(x: 14, y: 9), CGPoint(x: 17.5, y: 10.5), CGPoint(x: 14, y: 18.5), CGPoint(x: 21.5, y: 18.5)])
        c.closePath(); c.setLineJoin(.round); c.setLineWidth(2.4)
        c.setFillColor(rgb(0, 0, 0)); c.setStrokeColor(rgb(1, 1, 1)); c.drawPath(using: .fillStroke)
        return c.makeImage()!
    }
    private static func bytes(_ i: CGImage) -> [UInt8] {
        let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: i.width * i.height * 4))
    }
    /// 다른 화소의 테두리(왼쪽 아래 원점)와 가장 큰 차이.
    private static func diff(_ a: CGImage, _ b: CGImage) -> (box: CGRect, most: Int) {
        let x = bytes(a), y = bytes(b); var r = CGRect.null, most = 0
        guard x.count == y.count else { return (.infinite, 255) }
        for i in stride(from: 0, to: x.count, by: 4) {
            let d = max(abs(Int(x[i]) - Int(y[i])), abs(Int(x[i + 1]) - Int(y[i + 1])), abs(Int(x[i + 2]) - Int(y[i + 2])))
            if d > 2 { most = max(most, d); let p = i / 4; r = r.union(CGRect(x: p % a.width, y: a.height - 1 - p / a.width, width: 1, height: 1)) }
        }
        return (r, most)
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let store = UserDefaults(suiteName: "snap-\(getpid())")!
        defer { store.removePersistentDomain(forName: "snap-\(getpid())") }
        check("처음에는 꺼져 있음", !store.bool(forKey: Pref.capturePointer), "")
        let arrow = drawnArrow()
        // 화면의 (300, 200)에서 600×400을 찍었고, 가운데 단추를 짚고 있었다.
        let area = CGRect(x: 300, y: 200, width: 600, height: 400), at = CGPoint(x: 600, y: 400), hot = CGPoint(x: 5, y: 5), size = CGSize(width: 28, height: 40)
        let snap = PointerSnap(at: at, image: arrow, size: size, hot: hot)
        let image = shot(1200, 800)
        guard let over = snap.over(area), let mark = over.mark(CGSize(width: 1200, height: 800)) else { check("포인터 표시", false, ""); return }
        check("짚은 곳이 이미지의 같은 곳에", abs(mark.spot.x - 600) < 0.01 && abs(mark.spot.y - 400) < 0.01 && abs(mark.rect.width - size.width * 2) < 0.01 && abs(mark.pointerSize - 1) < 0.02, "\(mark.spot) \(mark.rect.size) \(mark.pointerSize)")
        check("밖을 짚고 있으면 담지 않음", snap.over(CGRect(x: 0, y: 0, width: 200, height: 200)) == nil, "")
        var top = snap; top.at = CGPoint(x: 0, y: 1112); var low = snap; low.at = CGPoint(x: 0, y: 0)
        let whole = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        check("화면 맨 위 줄도 담음", top.over(whole) != nil && low.over(whole) == nil, "")
        let half = over.mark(CGSize(width: 600, height: 400))
        check("1배로 줄여도 같은 곳", half.map { abs($0.spot.x - 300) < 0.01 && abs($0.rect.width - size.width) < 0.01 } == true, "")
        // 창: 맨 앞 창을 짚었을 때만, 둘레를 꾸민 만큼 밀려서.
        let windows: [(id: CGWindowID, frame: CGRect)] = [(1, CGRect(x: 500, y: 300, width: 300, height: 200)), (2, area)]
        let front = snap.over(window: 1, in: windows, pixels: CGSize(width: 680, height: 480), scale: 2)?.mark(CGSize(width: 680, height: 480))
        check("창을 찍으면 둘레만큼 밀림", front.map { abs($0.spot.x - 240) < 0.01 && abs($0.spot.y - 240) < 0.01 } == true, "\(front?.spot ?? .zero)")
        check("다른 창에 가린 창에는 담지 않음", snap.over(window: 2, in: windows, pixels: CGSize(width: 1200, height: 800), scale: 2) == nil, "")

        // 파일: 얹은 PNG와 따로인 편집 정보
        let url = dir.appendingPathComponent("snap.png"), side = dir.appendingPathComponent("snap.peeko")
        for u in [url, side] { try? FileManager.default.removeItem(at: u) }
        do {
            try Library.write(image, to: url, scale: 2, pointer: over, side: side)
            guard let flat = Library.loadImage(url) else { check("얹은 이미지", false, ""); return }
            let p = try Project.load(side), d = diff(flat.image, image)
            check("PNG에는 포인터가 보이고 다른 곳은 그대로", d.most > 100 && mark.rect.insetBy(dx: -2, dy: -2).contains(d.box) && flat.scale == 2, "\(d.box) / \(mark.rect)")
            check("이미지의 색 공간을 지킴", flat.image.colorSpace?.name == image.colorSpace?.name, "\(flat.image.colorSpace?.name as String? ?? "-")")
            check("편집 정보에는 따로", p.untouched && p.drawing.marks.count == 1 && diff(p.image, image).most == 0 && p.drawing.marks[0].hot == mark.hot && abs(p.drawing.marks[0].pointerSize - 1) < 0.02, "\(p.drawing.marks.first?.pointerSize ?? 0)")
            try await edit(p, flat.image, dir: dir, store: store, check: check)
        } catch { check("포인터 저장", false, "\(error)") }
        let plain = dir.appendingPathComponent("snap-plain.png"), none = dir.appendingPathComponent("snap-plain.peeko")
        try? Library.write(image, to: plain, scale: 2, side: none)
        check("꺼져 있으면 전과 같음", Library.loadImage(plain).map { diff($0.image, image).most == 0 } == true && !FileManager.default.fileExists(atPath: none.path), "")
        // 화면 전체 크기에서 걸리는 시간
        let wide = shot(3420, 2224), full = PointerSnap(at: at, image: arrow, size: size, hot: hot).over(CGRect(x: 0, y: 0, width: 1710, height: 1112))
        func time(_ s: PointerSnap?) -> Double { let t = CACurrentMediaTime(); try? Library.write(wide, to: dir.appendingPathComponent("snap-wide.png"), scale: 2, pointer: s, side: dir.appendingPathComponent("snap-wide.peeko")); return CACurrentMediaTime() - t }
        let bare = time(nil), both = time(full)
        check("화면 전체도 오래 걸리지 않음", both < SelfTest.slack(bare * 2.5 + 0.25), String(format: "없이 %.0fms, 함께 %.0fms", bare * 1000, both * 1000))

        // 고르는 화면에서 포인터가 제자리에 보인다.
        let screen = NSScreen.main!, v = SelectionView(screen: screen, image: image, mode: .area, hint: "점검", loupe: false, place: area)
        v.show(snap); v.layoutSubtreeIfNeeded()
        let l = v.layer?.sublayers?.first
        check("고르는 동안 제자리에 보임", l.map { abs($0.frame.minX + hot.x - 300) < 0.01 && abs($0.frame.maxY - hot.y - 200) < 0.01 } == true, "\(l?.frame ?? .zero)")
        EditorTest.snapshot(NSHostingView(rootView: CaptureSettings().frame(width: 520, height: 420)).sized(520, 420), dir.appendingPathComponent("snap-settings.png"))
    }

    /// 실제 포인터가 macOS가 직접 그려 준 것과 같은 자리, 같은 모양으로 찍히는지. 마우스는 움직이지 않는다.
    static func live(dir: URL) async {
        var out: [String] = []
        func check(_ n: String, _ ok: Bool, _ d: String) { out.append("\(ok ? "PASS" : "FAIL")  \(n)  \(d)") }
        defer { try? out.joined(separator: "\n").write(to: dir.appendingPathComponent("snap.txt"), atomically: true, encoding: .utf8) }
        guard let snap = PointerSnap.now(), let screen = NSScreen.screens.first(where: { snap.covers($0.frame) }) else { check("포인터를 읽음", false, ""); return }
        let area = CGRect(x: snap.at.x.rounded() - 60, y: snap.at.y.rounded() - 60, width: 120, height: 120).intersection(screen.frame)
        do {
            let content = try await Capture.content(), clean = try await Capture.image(of: screen, rect: area, content: content)
            let config = SCStreamConfiguration()
            config.showsCursor = true; config.sourceRect = Capture.sourceRect(area, inScreenFrame: screen.frame)
            config.width = clean.width; config.height = clean.height; config.captureResolution = .best
            let real = try await SCScreenshotManager.captureImage(contentFilter: try Capture.filter(for: screen, content: content), configuration: config)
            let still = hypot(NSEvent.mouseLocation.x - snap.at.x, NSEvent.mouseLocation.y - snap.at.y) < 1.5
            guard let m = snap.over(area)?.mark(CGSize(width: clean.width, height: clean.height)), let mine = Library.stamped(clean, m) else { check("표시를 만듦", false, ""); return }
            for (n, i) in [("real", real), ("mine", mine)] { try Library.writePNG(i, to: dir.appendingPathComponent("snap-\(n).png"), scale: 2) }
            let a = diff(real, clean).box, b = diff(mine, clean).box
            let off = max(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.minY - b.minY), abs(a.maxY - b.maxY))
            check("macOS가 그린 포인터와 같은 자리", !a.isNull && !b.isNull && off <= 1, "\(a) / \(b), 어긋남 \(off)px, 자리 \(snap.at), 그동안 멈춰 있음 \(still), 크기 \(snap.size) 짚는 점 \(snap.hot) 그림 \(snap.image.width)×\(snap.image.height)")
        } catch { check("화면을 찍음", false, "\(error.localizedDescription)") }
    }

    private static func edit(_ p: (image: CGImage, scale: CGFloat, drawing: Drawing, untouched: Bool), _ flat: CGImage, dir: URL, store: UserDefaults, check: (String, Bool, String) -> Void) async throws {
        let e = Editor(image: p.image, scale: p.scale, defaults: store); e.drawing = p.drawing; e.tool = .select
        let same = diff(e.renderer.export(e.drawing)!, flat)
        check("편집기에서 내보내도 찍은 것과 같음", same.most <= 12, "\(same.most)")
        let c = CanvasView(editor: e), size = CGSize(width: 1040, height: 760)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(300))
        defer { w.orderOut(nil) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ n: Int = 1) -> NSEvent { NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)! }
        func drag(_ a: CGPoint, _ b: CGPoint) {
            c.mouseDown(with: mouse(.leftMouseDown, a))
            for i in 1...6 { let k = CGFloat(i) / 6; c.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k))) }
            c.mouseUp(with: mouse(.leftMouseUp, b))
        }
        func snapshot(_ n: String) async { try? await Task.sleep(for: .milliseconds(450)); host.layoutSubtreeIfNeeded(); EditorTest.snapshot(host, dir.appendingPathComponent("snap-\(n).png")) }
        let first = e.drawing.marks[0], hold = CGPoint(x: first.rect.midX, y: first.rect.midY)
        drag(hold, CGPoint(x: hold.x + 200, y: hold.y - 100))
        let moved = e.drawing.marks[0]
        check("끌어 옮김", abs(moved.spot.x - first.spot.x - 200) < 1 && abs(moved.spot.y - first.spot.y + 100) < 1 && e.selected == moved.id && e.canUndo, "\(moved.spot)")
        await snapshot("moved")
        let g = moved.pointerGrip
        drag(g, CGPoint(x: moved.spot.x + (g.x - moved.spot.x) * 3, y: moved.spot.y + (g.y - moved.spot.y) * 3))
        let big = e.drawing.marks[0]
        check("키워도 짚는 곳은 그대로", abs(big.pointerSize - 3) < 0.05 && hypot(big.spot.x - moved.spot.x, big.spot.y - moved.spot.y) < 0.01, "\(big.pointerSize)배 \(big.spot)")
        await snapshot("big")
        c.mouseDown(with: mouse(.leftMouseDown, big.pointerGrip)); c.mouseUp(with: mouse(.leftMouseUp, big.pointerGrip))
        c.mouseDown(with: mouse(.leftMouseDown, big.pointerGrip, 2)); c.mouseUp(with: mouse(.leftMouseUp, big.pointerGrip, 2))
        check("손잡이를 더블클릭하면 찍을 때 크기", abs(e.drawing.marks[0].pointerSize - 1) < 0.001, "\(e.drawing.marks[0].pointerSize)")
        // 이미지를 돌려도 포인터는 바로 서 있고 같은 곳을 짚는다.
        let before = e.drawing.marks[0]
        e.turn(.right); let turned = e.drawing.marks[0], want = before.spot.applying(Turn.right.transform(CGSize(width: 1200, height: 800)))
        check("이미지를 돌려도 바로 서서 같은 곳", hypot(turned.spot.x - want.x, turned.spot.y - want.y) < 0.01 && turned.rect.size == before.rect.size, "\(turned.spot) / \(want)")
        e.undo()
        e.selected = e.drawing.marks[0].id; e.deleteSelected()
        let clean = diff(e.renderer.export(e.drawing)!, e.renderer.export(Drawing())!)
        check("지우면 가려진 곳이 돌아옴", e.drawing.marks.isEmpty && clean.most == 0, "\(clean.most)")
        e.undo(); check("⌘Z로 되살림", e.drawing.marks.count == 1 && e.drawing.marks[0].insert != nil, "")
        // 저장했다 다시 열고, 다른 표시처럼 복사할 수 있다.
        let u = dir.appendingPathComponent("snap-again.peeko")
        e.drawing.marks[0].resizePointer(2)
        try Project(scale: 2, png: Project.png(p.image)!, drawing: e.drawing).write(to: u)
        let again = try Project.load(u)
        check("다시 열어도 같음", !again.untouched && abs(again.drawing.marks[0].pointerSize - 2) < 0.02 && again.drawing.marks[0].spot == e.drawing.marks[0].spot, "\(again.drawing.marks[0].pointerSize)")
        e.duplicateSelected(); check("복제", e.drawing.marks.count == 2 && e.drawing.marks[1].tool == .pointer && abs(e.drawing.marks[1].pointerSize - 2) < 0.02, "\(e.drawing.marks.count)")
    }
}

private extension NSHostingView {
    func sized(_ w: CGFloat, _ h: CGFloat) -> Self { frame = CGRect(x: 0, y: 0, width: w, height: h); layoutSubtreeIfNeeded(); return self }
}
