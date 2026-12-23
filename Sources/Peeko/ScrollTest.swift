import AppKit
import SwiftUI

/// 실제 웹 페이지에서 겪는 상황을 흉내 내 스크롤 캡처의 이어 붙이기를 점검한다.
enum ScrollTest {
    static let w = 1200, h = 1000, long = 7000
    struct Scene {
        var name: String, path: [Int]
        /// 화면에 덧그리는 것. (그리는 곳, 프레임 번호). 원점은 왼쪽 위.
        var over: ((CGContext, Int) -> Void)?
        /// 비교에서 뺄 곳. 페이지 좌표.
        var skip: [CGRect] = []
        var left = 0
    }
    static func bitmap(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    /// 글 줄, 그림, 표가 섞인 페이지. 왼쪽 위 원점.
    static func page() -> CGImage {
        let c = bitmap(w, long)
        c.translateBy(x: 0, y: CGFloat(long)); c.scaleBy(x: 1, y: -1)
        c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: long))
        var seed: UInt64 = 7
        func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        var y = 40
        while y < long - 40 {
            switch rnd(9) {
            case 0:   // 그림
                for i in 0..<12 { for j in 0..<6 { c.setFillColor(color(CGFloat(rnd(100)) / 100, CGFloat(rnd(100)) / 100, CGFloat(rnd(100)) / 100)); c.fill(CGRect(x: 320 + i * 60, y: y + j * 40, width: 60, height: 40)) } }
                y += 280
            case 1:   // 똑같은 칸이 되풀이되는 표
                for i in 0..<9 { c.setFillColor(color(0.93, 0.93, 0.95)); c.fill(CGRect(x: 320, y: y + i * 36, width: 760, height: 2)); c.setFillColor(color(0.3, 0.3, 0.3)); c.fill(CGRect(x: 340, y: y + i * 36 + 14, width: 90, height: 10)); c.fill(CGRect(x: 700, y: y + i * 36 + 14, width: 40 + rnd(60), height: 10)) }
                y += 350
            case 2: y += 160   // 빈 곳
            default:
                for _ in 0..<(2 + rnd(5)) { var x = 320; while x < 1040 { let l = 14 + rnd(70); c.setFillColor(color(0.2, 0.2, 0.2)); c.fill(CGRect(x: x, y: y + rnd(3), width: l, height: 11)); x += l + 9 }; y += 26 }
                y += 20
            }
        }
        return c.makeImage()!
    }
    static func frame(_ page: CGImage, _ y: Int, _ n: Int, _ s: Scene) -> CGImage {
        let c = bitmap(w, h)
        c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let top = max(0, y), bottom = min(long, y + h)
        c.draw(page.cropping(to: CGRect(x: 0, y: top, width: w, height: bottom - top))!, in: CGRect(x: 0, y: h - (bottom - y), width: w, height: bottom - top))
        if let over = s.over { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1); over(c, n) }
        return c.makeImage()!
    }
    static func bytes(_ i: CGImage) -> [UInt8] {
        let c = bitmap(i.width, i.height); c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: i.width * i.height * 4))
    }
    /// 손으로 밀 때처럼 빨라졌다 느려지는 이동.
    static func flick(_ from: Int, _ peak: Int, _ count: Int) -> [Int] {
        var y = from, out: [Int] = []
        for i in 0..<count { y += Int(Double(peak) * sin(Double(i + 1) / Double(count + 1) * .pi)); out.append(y) }
        return out
    }
    static func scenes() -> [Scene] {
        let down = [0] + flick(0, 120, 24) + flick(1850, 160, 24)
        func side(_ c: CGContext, _ n: Int) {
            c.setFillColor(color(0.95, 0.95, 0.97)); c.fill(CGRect(x: 0, y: 0, width: 240, height: h))
            for i in 0..<18 { c.setFillColor(color(0.35, 0.4, 0.5)); c.fill(CGRect(x: 30, y: 40 + i * 50, width: 80 + i * 37 % 90, height: 12)) }
        }
        return [
            Scene(name: "그냥 아래로", path: down),
            Scene(name: "빠르게 밀기", path: [0] + flick(0, 420, 12)),
            Scene(name: "위로 되돌아갔다 다시 아래로", path: [0] + flick(0, 120, 16) + flick(1200, -90, 10) + flick(650, 140, 20)),
            Scene(name: "끝에서 튕김", path: [0] + flick(0, 150, 20) + [1950, 1990, 2010, 2000, 1970, 1955, 1950]),
            Scene(name: "멈춰 있는 왼쪽 메뉴", path: down, over: side, left: 240),
            Scene(name: "비치는 위쪽 막대", path: down, over: { c, _ in c.setFillColor(color(0.97, 0.97, 0.98, 0.8)); c.fill(CGRect(x: 0, y: 0, width: w, height: 90)); c.setFillColor(color(0.1, 0.1, 0.1)); c.fill(CGRect(x: 40, y: 38, width: 160, height: 14)) }, skip: [CGRect(x: 0, y: 0, width: w, height: 90)]),
            Scene(name: "떠 있는 단추", path: down, over: { c, _ in c.setFillColor(color(0.1, 0.4, 1)); c.fillEllipse(in: CGRect(x: 1080, y: 880, width: 80, height: 80)) }),
            Scene(name: "늦게 뜨는 그림", path: down, over: { c, n in if n % 3 != 0 { c.setFillColor(color(0.93, 0.93, 0.93)); c.fill(CGRect(x: 320, y: 760, width: 720, height: 240)) } }),
            Scene(name: "오른쪽 목차와 스크롤 막대", path: down, over: { c, n in
                c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 1090, y: 0, width: 110, height: h))
                for i in 0..<14 { c.setFillColor(i == n / 5 ? color(0.1, 0.4, 1) : color(0.6, 0.6, 0.6)); c.fill(CGRect(x: 1100, y: 120 + i * 55, width: 40 + i * 23 % 40, height: 10)) }
                c.setFillColor(color(0.4, 0.4, 0.4)); c.fill(CGRect(x: 1190, y: 20 + n * 12, width: 7, height: 140)) }, skip: [CGRect(x: 1085, y: 0, width: 115, height: long)]),
            Scene(name: "큰 위쪽 막대와 아래 입력칸", path: down, over: { c, _ in
                c.setFillColor(color(0.2, 0.2, 0.3)); c.fill(CGRect(x: 0, y: 0, width: w, height: 130)); c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 60, y: 50, width: 200, height: 20))
                c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 860, width: w, height: 140)); c.setFillColor(color(0.85, 0.85, 0.9)); c.fill(CGRect(x: 200, y: 880, width: 800, height: 90)) }, skip: [CGRect(x: 0, y: 0, width: w, height: 130)]),
            Scene(name: "움직이는 광고", path: down, over: { c, n in for i in 0..<8 { c.setFillColor(color(CGFloat((n * 7 + i * 3) % 10) / 10, CGFloat((n * 3 + i) % 10) / 10, 0.5)); c.fill(CGRect(x: 20 + i * 30, y: 300, width: 30, height: 260)) } }, skip: [CGRect(x: 20, y: 0, width: 240, height: long)]),
        ]
    }
    /// 길이가 맞는지와, 페이지와 다른 화소의 비율.
    static func score(_ page: [UInt8], _ out: CGImage?, _ s: Scene) -> (height: Int, want: Int, bad: Double) {
        let want = h + min(long - h, s.path.max()!)
        guard let out else { return (0, want, 1) }
        let b = bytes(out); var bad = 0, all = 0
        for y in 0..<min(out.height, want) - h / 5 {   // 마지막 화면에는 떠 있는 것이 남아도 된다.
            for x in stride(from: s.left, to: w, by: 3) where !s.skip.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) {
                let i = (y * w + x) * 4; all += 1
                if abs(Int(b[i]) - Int(page[i])) + abs(Int(b[i + 1]) - Int(page[i + 1])) + abs(Int(b[i + 2]) - Int(page[i + 2])) > 24 { bad += 1 }
            }
        }
        return (out.height, want, Double(bad) / Double(max(1, all)))
    }
    static func run(dir: URL?, check: (String, Bool, String) -> Void) {
        let p = page(), raw = bytes(p)
        for s in scenes() {
            let st = Stitcher(width: w, height: h); var lost = 0, worst = 0.0, total = 0.0
            for (n, y) in s.path.enumerated() {
                let f = frame(p, y, n, s), t = Date()
                if st.add(f) == .noMatch { lost += 1 }
                let d = Date().timeIntervalSince(t) * 1000; worst = max(worst, d); total += d
            }
            let out = st.result(), r = score(raw, out, s)
            let bounce = s.name == "끝에서 튕김" ? 60 : 0
            check("스크롤: \(s.name)", abs(r.height - r.want) <= bounce && r.bad < 0.002, String(format: "%d/%d px, 어긋남 %.1f%%, 놓침 %d/%d, 평균 %.0f 최대 %.0f ms", r.height, r.want, r.bad * 100, lost, s.path.count, total / Double(s.path.count), worst))
            if let dir, let out { try? NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("scroll-\(s.name.replacingOccurrences(of: " ", with: "-")).png")) }
        }
    }

    /// 큰 화면에서도 초당 60장을 따라가는지와 막대의 모습.
    @MainActor
    static func panel(dir: URL, check: (String, Bool, String) -> Void) async {
        let W = 3000, H = 1800, art = page(), st = Stitcher(width: W, height: H)
        var ms: [Double] = [], y = 0
        for _ in 0..<24 {
            let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            c.draw(art.cropping(to: CGRect(x: 0, y: y, width: w, height: H))!, in: CGRect(x: 0, y: 0, width: w, height: H))
            c.draw(art.cropping(to: CGRect(x: 0, y: y + 900, width: w, height: H))!, in: CGRect(x: 1500, y: 0, width: w, height: H))
            let t = Date(); _ = st.add(c.data!.assumingMemoryBound(to: UInt8.self), rowBytes: c.bytesPerRow); ms.append(Date().timeIntervalSince(t) * 1000); y += 73
        }
        let mid = ms.sorted()[ms.count / 2]
        check("큰 화면에서도 한 장을 금방 이어 붙임", st.totalHeight == H + 73 * 23 && mid < 16, String(format: "가운데 %.1f 최대 %.1f ms", mid, ms.max()!))
        let t = Date(), i = st.preview(width: 232, height: 640)
        check("미리보기도 금방", i != nil && Date().timeIntervalSince(t) < 0.02, String(format: "%.1f ms", Date().timeIntervalSince(t) * 1000))
        let m = ScrollCapture(rect: CGRect(x: 300, y: 300, width: 600, height: 336), screen: NSScreen.screens[0])
        let L = ScrollCapture.length
        check("길이 안내: 넘었을 때와 거의 찼을 때", L(16_384, 60_000) == .fine && L(16_385, 60_000) == .long && L(50_999, 60_000) == .long && L(51_000, 60_000) == .nearly(9000) && L(16_700, 19_531) == .nearly(2831), "")
        let cap = Stitcher(width: w, height: h, most: 2500)
        var ends: [Stitcher.Outcome] = []
        for y in stride(from: 0, through: 1800, by: 300) { ends.append(cap.add(art.cropping(to: CGRect(x: 0, y: y, width: w, height: h))!)) }
        let capped = cap.result()!, truth = bytes(art), kept = bytes(capped)
        check("가장 긴 길이에서 멈추고 그때까지는 그대로", ends.contains(.limit) && capped.height == 2500 && kept == Array(truth.prefix(kept.count)), "\(capped.height) \(ends)")
        // 둥근 모서리로 뒤가 비치는 창의 메뉴
        let round = Stitcher(width: w, height: h)
        for y in stride(from: 0, through: 1500, by: 100) {
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: 50, cornerHeight: 50, transform: nil)); c.clip()
            c.draw(art.cropping(to: CGRect(x: 0, y: y, width: w, height: h))!, in: CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(color(0.95, 0.95, 0.97)); c.fill(CGRect(x: 0, y: 0, width: 240, height: h))
            for i in 0..<18 { c.setFillColor(color(0.35, 0.4, 0.5)); c.fill(CGRect(x: 30, y: 40 + i * 50, width: 80 + i * 37 % 90, height: 12)) }
            _ = round.add(c.makeImage()!)
        }
        let sideways = round.result()!, sb = bytes(sideways)
        let dark = (h - 60..<sideways.height - 60).reduce(0) { n, y in n + (0..<200).filter { x in sb[(y * w + x) * 4] < 200 && !(y < h && x >= 30) }.count }
        check("둥근 모서리가 메뉴 아래에 검은 줄로 남지 않음", sideways.height == h + 1500 && dark == 0, "\(sideways.height) \(dark)")
        let far = ScrollCapture.spot(position: 200, pixels: 9000, scale: 0.1, view: 1000, tall: 400), near = ScrollCapture.spot(position: 6000, pixels: 9000, scale: 0.1, view: 1000, tall: 400)
        check("미리보기의 지금 자리", ScrollCapture.spot(position: 8000, pixels: 9000, scale: 0.1, view: 1000, tall: 400) == nil && ScrollCapture.spot(position: 8000, pixels: 9000, scale: 0.1, view: 1000, tall: 400, always: true) == 300...400 && far == 0...12 && near == 100...200, "\(String(describing: far)) \(String(describing: near))")
        let all: [(ScrollCapture.Phase, Int)] = [(.ready, 1800), (.joining, 5240), (.back, 5240), (.lost, 5240), (.auto, 12480), (.away, 12480), (.stuck, 1800), (.permission, 1800), (.joining, 17200), (.auto, 55300), (.full, 60000), (.saving, 60000)]
        var wide: Set<CGFloat> = []
        let sheet = NSImage(size: CGSize(width: 1600, height: 340)); sheet.lockFocus(); NSColor(white: 0.62, alpha: 1).setFill(); NSRect(origin: .zero, size: sheet.size).fill()
        for (n, (phase, px)) in all.enumerated() {
            m.pose(phase, px, i)
            let host = NSHostingView(rootView: ScrollPanel(model: m)); host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded(); wide.insert(host.fittingSize.width)
            if let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: r); r.draw(in: CGRect(x: 10 + CGFloat(n / 4) * (host.bounds.width + 2), y: 340 - 80 * CGFloat(n % 4 + 1), width: host.bounds.width, height: host.bounds.height)) }
        }
        sheet.unlockFocus()
        if let d = sheet.tiffRepresentation, let r = NSBitmapImageRep(data: d) { try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("scroll-panel.png")) }
        check("안내가 바뀌어도 막대 폭은 그대로", wide.count == 1, "\(wide)")
        let layer = CALayer(); AreaMarks.shake(layer)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // 막대는 12pt, 미리보기는 10pt 여백 안에서 흔들려야 잘리지 않는다.
        check("가득 차면 여백 안에서 흔들리고 제자리로", (layer.animation(forKey: "shake") != nil) == !still && AreaMarks.sway.allSatisfy { abs($0) < 10 } && AreaMarks.sway.first == 0 && AreaMarks.sway.last == 0, "동작 줄이기 \(still)")
        m.pose(.auto, 60_000, i); m.fill()
        check("가득 차면 자동 스크롤을 멈추고 알림", m.phase == .full && !m.auto && m.spot == nil, "\(m.phase)")
        // 자라는 중, 자리가 참, 되돌아감, 놓침
        let small = Stitcher(width: w, height: h); _ = small.add(art.cropping(to: CGRect(x: 0, y: 0, width: w, height: h))!)
        let tall = Stitcher(width: w, height: long); _ = tall.add(art)
        for (n, (phase, s, spot)) in [(ScrollCapture.Phase.joining, small, nil), (.joining, tall, nil), (.back, tall, 120...216), (.lost, tall, 200...296)].enumerated() as EnumeratedSequence<[(ScrollCapture.Phase, Stitcher, ClosedRange<CGFloat>?)]> {
            m.pose(phase, 5240, s.preview(width: Int(m.thumb.width * 2), height: Int(m.thumb.height * 2)), spot: spot)
            let side = NSHostingView(rootView: ScrollPreview(model: m)); side.frame.size = side.fittingSize; side.layoutSubtreeIfNeeded()
            EditorTest.snapshot(side, dir.appendingPathComponent("scroll-preview-\(n).png"))
        }
    }

    /// 실제 창을 스크롤하며 찍는다. 화면 기록 권한이 필요하므로 앱으로 실행한다: open build/Peeko.app --args --scroll-test <폴더>
    @MainActor
    static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log = ""
        func note(_ s: String) { log += s + "\n"; try? log.write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        guard CGPreflightScreenCaptureAccess() else { note("화면 기록 권한 없음"); CGRequestScreenCaptureAccess(); return }
        note("손쉬운 사용 권한 \(AXIsProcessTrusted())")
        let screen = NSScreen.main!, k = screen.backingScaleFactor, p = page(), size = CGSize(width: CGFloat(w) / k, height: CGFloat(h) / k)
        final class Doc: NSView { override var isFlipped: Bool { true } }
        let win = NSWindow(contentRect: CGRect(x: screen.visibleFrame.minX + 260, y: (screen.visibleFrame.midY - size.height / 2).rounded(), width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.level = .floating; win.colorSpace = .sRGB
        let scroll = NSScrollView(frame: CGRect(origin: .zero, size: size)), doc = Doc(frame: CGRect(x: 0, y: 0, width: size.width, height: CGFloat(long) / k))
        doc.wantsLayer = true
        let art = CALayer(); art.frame = doc.bounds; art.contents = p; art.contentsScale = k; art.magnificationFilter = .nearest; doc.layer?.addSublayer(art)
        scroll.documentView = doc; scroll.hasVerticalScroller = true
        let box = NSView(frame: CGRect(origin: .zero, size: size)); box.addSubview(scroll)
        // 멈춰 있는 메뉴와 떠 있는 단추
        let menu = NSView(frame: CGRect(x: 0, y: 0, width: 120, height: size.height)); menu.wantsLayer = true; menu.layer?.backgroundColor = color(0.95, 0.95, 0.97)
        for i in 0..<Int(size.height / 28) { let l = CALayer(); l.frame = CGRect(x: 16, y: 14 + i * 28, width: 40 + i * 37 % 45, height: 7); l.backgroundColor = color(0.35, 0.4, 0.5); menu.layer?.addSublayer(l) }
        let dot = NSView(frame: CGRect(x: size.width - 60, y: 20, width: 40, height: 40)); dot.wantsLayer = true; dot.layer?.backgroundColor = color(0.1, 0.4, 1); dot.layer?.cornerRadius = 20
        box.addSubview(menu); box.addSubview(dot); win.contentView = box
        win.orderFrontRegardless(); Capture.visibleWindows.insert(CGWindowID(win.windowNumber))
        try? await Task.sleep(for: .milliseconds(500))
        let rect = win.convertToScreen(box.frame), raw = bytes(p), end = CGFloat(long) / k - size.height
        func at(_ y: CGFloat) { scroll.contentView.scroll(to: CGPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView) }
        func shoot(_ name: String, _ go: () async -> Void) async {
            at(0); try? await Task.sleep(for: .milliseconds(250))
            var image: CGImage?, done = false
            ScrollCapture.onResult = { image = $0; done = true }
            ScrollCapture.start(rect, on: screen)
            try? await Task.sleep(for: .milliseconds(900))
            await go()
            let deepest = Int((scroll.contentView.bounds.minY * k).rounded())
            try? await Task.sleep(for: .milliseconds(150))
            if let f = try? await Capture.image(of: screen, rect: rect.insetBy(dx: -2, dy: -2).intersection(screen.frame)) { try? Library.writePNG(f, to: dir.appendingPathComponent("screen-\(name).png"), scale: k) }
            ScrollCapture.stop()
            for _ in 0..<60 where !done { try? await Task.sleep(for: .milliseconds(50)) }
            guard let image else { note("FAIL \(name): 결과 없음"); return }
            try? Library.writePNG(image, to: dir.appendingPathComponent("live-\(name).png"), scale: k)
            var s = Scene(name: name, path: [deepest]); s.left = 240; s.skip = [CGRect(x: w - 34, y: 0, width: 34, height: long)]
            let r = score(raw, image, s)
            note(String(format: "%@ %@: %d/%d px, 어긋남 %.2f%%", r.height == r.want && r.bad < 0.01 ? "PASS" : "FAIL", name, r.height, r.want, r.bad * 100))
        }
        func glide(_ from: CGFloat, _ to: CGFloat, _ seconds: Double) async {
            let t = CACurrentMediaTime()
            while true {
                let f = min(1, (CACurrentMediaTime() - t) / seconds), e = 1 - pow(1 - f, 3)
                at(((from + (to - from) * e) * k).rounded() / k)
                if f >= 1 { return }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        await shoot("slow") { await glide(0, 1200, 2.5) }
        await shoot("fast") { for i in 0..<5 { await glide(CGFloat(i) * 500, CGFloat(i + 1) * 500, 0.35) } }
        await shoot("back") { await glide(0, 900, 0.8); await glide(900, 300, 0.5); await glide(300, 1500, 0.9) }
        if AXIsProcessTrusted() {
            await shoot("auto") { ScrollCapture.current?.toggleAuto(); let t = CACurrentMediaTime(); while ScrollCapture.isRunning, CACurrentMediaTime() - t < 15 { try? await Task.sleep(for: .milliseconds(50)) }; note(String(format: "자동 %.1f초, 끝 %.0f/%.0f", CACurrentMediaTime() - t, scroll.contentView.bounds.minY, end)) }
        }
        if AXIsProcessTrusted() {
            func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
            func y() -> CGFloat { scroll.contentView.bounds.minY }
            func ok(_ name: String, _ good: Bool, _ more: String) { note("\(good ? "PASS" : "FAIL") \(name): \(more)") }
            let top = NSScreen.screens[0].frame.maxY
            await shoot("auto-pause") {
                guard let c = ScrollCapture.current else { return }
                c.toggleAuto(); await nap(1000)
                CGWarpMouseCursorPosition(CGPoint(x: rect.midX, y: top - rect.maxY - 60)); await nap(500)
                let held = y(), away = c.phase; await nap(1500)
                ok("마우스가 벗어나면 멈추고 저장하지 않음", away == .away && y() == held && ScrollCapture.isRunning, "\(away) \(held) → \(y())")
                CGWarpMouseCursorPosition(CGPoint(x: rect.midX, y: top - rect.midY)); await nap(700)
                ok("돌아오면 이어서 내려감", c.phase == .auto && y() > held, "\(c.phase) \(y())")
                c.toggleAuto(); await nap(400)
                let stopped = y(); await nap(1500)
                ok("멈춤을 누르면 그 자리에 섬", !c.auto && y() == stopped && ScrollCapture.isRunning, "\(c.phase) \(y())")
            }
            at(end); await nap(250)
            ScrollCapture.onResult = { _ in }
            ScrollCapture.start(rect, on: screen); await nap(900)
            let c = ScrollCapture.current; c?.toggleAuto(); await nap(2200)
            ok("더 내려갈 곳이 없으면 저장하지 않고 알림", c?.phase == .stuck && ScrollCapture.isRunning, "\(String(describing: c?.phase))")
            c?.finish(save: false); await nap(400)
        }
        // 가득 찼을 때 흔들리는 모습
        ScrollCapture.most = 3000
        await shoot("full") {
            let go = Task { await glide(0, 1200, 1.2) }
            let t = CACurrentMediaTime()
            while ScrollCapture.current?.phase != .full, CACurrentMediaTime() - t < 4 { try? await Task.sleep(for: .milliseconds(4)) }
            guard let c = ScrollCapture.current, c.phase == .full else { note("FAIL full: 가득 찼다고 알리지 않음"); return }
            let since = CACurrentMediaTime(), all = c.windows.reduce(rect) { $0.union($1.frame) }.intersection(screen.frame)
            for x in c.windows { Capture.visibleWindows.insert(CGWindowID(x.windowNumber)) }
            for i in 0..<8 {
                let at = CACurrentMediaTime() - since
                if let f = try? await Capture.image(of: screen, rect: all) { try? Library.writePNG(f, to: dir.appendingPathComponent(String(format: "shake-%d-%03.0fms.png", i, at * 1000)), scale: k) }
            }
            await go.value
            while ScrollCapture.isRunning, CACurrentMediaTime() - since < 4 { try? await Task.sleep(for: .milliseconds(10)) }
            note(String(format: "가득 찬 뒤 %.2f초에 스스로 저장", CACurrentMediaTime() - since))
            at(CGFloat(3000 - h) / k)
        }
        ScrollCapture.most = nil
        win.close()
    }
}
