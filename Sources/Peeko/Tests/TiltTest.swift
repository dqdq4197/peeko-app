@testable import PeekoCore
import AppKit
import SwiftUI

/// 수평 맞추기: 셈, 표시, 찾기, 실제 창에서의 조작을 점검한다.
@MainActor
enum TiltTest {
    private static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ change: (inout Mark) -> Void = { _ in }) -> Mark {
        var m = Mark(tool: t, start: a, end: b, color: rgb(0.9, 0.15, 0.2), width: 6)
        change(&m)
        return m
    }
    private static func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = Renderer.bitmap(w, h)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        draw(c)
        return c.makeImage()!
    }
    /// 눈에 띄게 다른 화소의 비율(%).
    private static func differ(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 100 }
        func bytes(_ i: CGImage) -> [UInt8] { let c = Renderer.bitmap(i.width, i.height)!; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * i.height)) }
        let x = bytes(a), y = bytes(b)
        return Double(x.indices.filter { abs(Int(x[$0]) - Int(y[$0])) > 24 }.count) / Double(x.count) * 100
    }
    /// 시계 방향으로 deg도 기운 바다나 글.
    static func scene(_ w: Int, _ h: Int, _ deg: CGFloat, text: Bool = false) -> CGImage {
        canvas(w, h) { c in
            let W = CGFloat(w), H = CGFloat(h), far = W + H
            c.translateBy(x: W / 2, y: H / 2); c.rotate(by: -deg * .pi / 180)
            if text {
                c.setFillColor(CGColor(gray: 0.15, alpha: 1))
                var n = 7
                for r in -12...12 { var x = -W * 0.42; while x < W * 0.4 { n = (n * 73 + 11) % 997; let l = W * (0.012 + CGFloat(n % 40) / 700); c.fill(CGRect(x: x, y: CGFloat(r) * H / 26, width: l, height: H / 70)); x += l + W * 0.008 } }
            } else {
                c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0.98, 0.86, 0.7), rgb(0.45, 0.68, 0.92)] as CFArray, locations: [0, 1])!, start: .zero, end: P(0, H * 0.6), options: .drawsAfterEndLocation)
                c.setFillColor(rgb(0.13, 0.33, 0.47)); c.fill(CGRect(x: -far, y: -far, width: far * 2, height: far))
                c.setFillColor(rgb(0.96, 0.94, 0.9)); c.fill(CGRect(x: W * 0.12, y: 0, width: W * 0.03, height: H * 0.2))
                c.setFillColor(rgb(0.8, 0.25, 0.2)); c.fill(CGRect(x: W * 0.115, y: H * 0.2, width: W * 0.04, height: H * 0.04))
            }
        }
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        shape(check)
        marks(check)
        let suite = "tilt-test-\(getpid())".box, store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        editing(dir, store, check)
        await finding(store, check)
        together(check)
        await live(dir, store, check)
    }

    private static func shape(_ check: (String, Bool, String) -> Void) {
        var bare = 0, off = 0.0
        for s in [CGSize(width: 600, height: 400), CGSize(width: 300, height: 900), CGSize(width: 2000, height: 120)] { for a in stride(from: CGFloat(-45), through: 45, by: 2.5) {
            let t = Tilt.transform(s, a), back = t.inverted()
            for p in [P(0, 0), P(s.width, 0), P(0, s.height), P(s.width, s.height)] { let q = p.applying(back); if q.x < -0.01 || q.y < -0.01 || q.x > s.width + 0.01 || q.y > s.height + 0.01 { bare += 1 } }
            let q = P(s.width / 2 + 100, s.height / 2).applying(t); off = max(off, abs(atan2(s.height / 2 - q.y, q.x - s.width / 2) * 180 / .pi - a))
        } }
        check("기울여도 빈 모서리가 없음", bare == 0 && off < 0.001, "빈 곳 \(bare), 각도 차이 \(off)")
        let r = Renderer(canvas(600, 400) { c in c.setFillColor(rgb(0.2, 0.6, 0.4)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) })
        var d = Drawing(); d.tilt = 7.3
        let made = r.export(d)!, spots = [(0, 0), (599, 0), (0, 399), (599, 399), (300, 0), (0, 200)].map { EditorTest.pixel(made, $0.0, $0.1) }
        check("저장해도 크기가 그대로이고 가장자리까지 채워짐", made.width == 600 && made.height == 400 && Set(spots.map { "\($0)" }).count == 1, "\(spots)")
    }

    private static func marks(_ check: (String, Bool, String) -> Void) {
        // 사진 속 점 하나를 두르고, 가리고, 가리킨다.
        let dot = P(450, 320), base = canvas(600, 400) { c in c.setFillColor(rgb(0.1, 0.2, 0.9)); c.fill(CGRect(x: 435, y: 305, width: 30, height: 30)) }, r = Renderer(base)
        let around = CGRect(x: 430, y: 300, width: 40, height: 40)
        var d = Drawing()
        d.marks = [mark(.rect, around.origin, P(470, 340)), mark(.arrow, P(200, 100), dot), mark(.counter, dot, .zero) { $0.number = 1 }, mark(.pixelate, around.origin, P(470, 340)) { $0.style = 2 }]
        let n = d.leaned(to: 9, r), to = dot.applying(Tilt.transform(CGSize(width: 600, height: 400), 9))
        func at(_ p: CGPoint) -> Bool { hypot(p.x - to.x, p.y - to.y) < 0.01 }
        check("표시가 짚던 곳을 따라감", at(P(n.marks[0].rect.midX, n.marks[0].rect.midY)) && at(n.marks[1].end) && at(P(n.marks[2].body.midX, n.marks[2].body.midY)), "\(to) \(n.marks[0].rect)")
        var plain = Drawing(); plain.tilt = 9
        let seen = EditorTest.pixel(r.export(plain)!, Int(to.x), Int(to.y))
        check("그림도 같은 곳으로 감", "\(seen)" == "\(EditorTest.pixel(base, 450, 320))", "\(seen)")
        // 가린 것은 어느 각도에서도 조금도 드러나지 않아야 한다.
        var shown = 0
        for a in stride(from: CGFloat(-45), through: 45, by: 5) {
            var h = Drawing(); h.marks = [d.marks[3]]; h = h.leaned(to: a, r)
            let i = r.export(h)!, p = Renderer.bitmap(600, 400)!
            p.draw(i, in: r.full)
            let b = p.data!.assumingMemoryBound(to: UInt8.self)
            for k in 0..<600 * 400 { let q = k / 600 * p.bytesPerRow + k % 600 * 4; let v = [Int(b[q]), Int(b[q + 1]), Int(b[q + 2])]; if v.max()! - v.min()! > 40 { shown += 1 } }
        }
        check("가린 곳은 기울여도 드러나지 않음", shown == 0, "드러난 화소 \(shown)")
        let back = n.leaned(to: 0, r).marks[0].rect
        check("되돌리면 표시도 제자리", abs(back.minX - 430) < 0.01 && abs(back.width - 40) < 0.01, "\(back)")

        for (name, by) in [("오른쪽", Turn.right), ("좌우", Turn.across)] {
            var n = n; n.marks.remove(at: 2)   // 번호의 숫자는 뒤집지 않는다.
            let want = r.export(n).map(by.apply)!, got = r.export(n.turned(by, r))!
            let part = differ(want, got)
            check("기울인 뒤 돌려도 맞음: \(name)", part < 0.3, String(format: "%.2f%%", part))
        }
        // 고친 글자의 바탕은 원본에 붙어 함께 기운다.
        var w = Drawing(); w.marks = [mark(.text, P(430, 300), .zero) { $0.patch = Patch(rect: around, image: canvas(40, 40) { _ in }) }]
        let covered = EditorTest.pixel(r.export(w.leaned(to: 12, r))!, Int(dot.applying(Tilt.transform(r.full.size, 12)).x), Int(dot.applying(Tilt.transform(r.full.size, 12)).y))
        check("지운 글자는 기울여도 다시 보이지 않음", "\(covered)" == "\(EditorTest.pixel(base, 10, 10))", "\(covered)")
        // 붙인 이미지와 그 위의 표시는 그대로 있다.
        var j = Drawing(); j.marks = [.image(Insert(image: base, scale: 1), CGRect(x: 600, y: 0, width: 600, height: 400)), mark(.rect, P(700, 100), P(800, 200)), mark(.rect, P(100, 100), P(200, 200))]
        let k = j.leaned(to: 5, r)
        check("붙인 이미지는 그대로", k.marks[0] == j.marks[0] && k.marks[1] == j.marks[1] && k.marks[2] != j.marks[2] && r.paper(k) == r.paper(j), "")
    }

    private static func editing(_ dir: URL, _ store: UserDefaults, _ check: (String, Bool, String) -> Void) {
        let e = Editor(image: scene(900, 600, 4), scale: 1, defaults: store)
        e.drawing.marks = [mark(.rect, P(120, 300), P(200, 460)), mark(.pixelate, P(500, 100), P(600, 160))]
        let first = e.drawing
        e.tool = .crop
        let frame = CGRect(x: 80, y: 200, width: 400, height: 300); e.cropDraft = frame
        e.leaning(true); for a in stride(from: CGFloat(0.5), through: 12, by: 0.5) { e.setTilt(a) }; e.leaning(false)
        let moved = e.cropDraft!
        e.undo()
        check("한 번 끈 것은 한 번에 취소되고 틀도 돌아옴", e.drawing == first && e.cropDraft == frame && !e.canUndo && moved.size == frame.size && moved != frame, "\(moved)")
        e.leaning(true); e.setTilt(-20); e.setTilt(8); e.setTilt(0); e.leaning(false)
        check("이리저리 돌리다 0°로 오면 처음과 똑같음", e.drawing == first && e.cropDraft == frame, "\(e.drawing.marks[1].rect)")
        e.setTilt(-4, step: true); e.setTilt(99)
        check("45°를 넘지 않음", e.drawing.tilt == 45, "\(e.drawing.tilt)")
        e.setTilt(-4); e.settleCrop()
        let done = e.drawing
        check("자르기를 마쳐도 기울기가 남음", done.tilt == -4 && done.crop?.size == frame.size && e.tool == .select, "\(done.crop ?? .zero)")
        do {
            let file = dir.appendingPathComponent("tilt.peeko")
            try Project(scale: 1, png: Project.png(e.renderer.base)!, drawing: done).write(to: file)
            let p = try Project.load(file), a = Renderer(p.image).export(p.drawing)!, b = e.renderer.export(done)!
            let same = [(10, 10), (200, 150), (390, 290)].allSatisfy { "\(EditorTest.pixel(a, $0.0, $0.1))" == "\(EditorTest.pixel(b, $0.0, $0.1))" }
            check("기울인 채 저장하고 열기", p.drawing.tilt == -4 && p.drawing.crop == done.crop && same, "")
        } catch { check("기울인 채 저장하고 열기", false, "\(error)") }
        e.tool = .crop; e.setTilt(10, step: true); e.cancelCrop()
        check("자르기를 취소하면 기울기도 전으로", e.drawing == done, "\(e.drawing.tilt)")
    }

    private static func finding(_ store: UserDefaults, _ check: (String, Bool, String) -> Void) async {
        var bad: [String] = []
        for text in [false, true] { for a in [CGFloat(-11), -2.4, 0, 1.3, 6] {
            let f = Level.find(in: scene(1200, 800, a, text: text))
            if f.map({ abs($0 - Double(a)) > (text ? 0.15 : 0.3) }) ?? true { bad.append("\(text ? "글" : "바다") \(a) → \(f.map { String(format: "%.2f", $0) } ?? "없음")") }
        } }
        check("기운 정도를 바로 찾음", bad.isEmpty, bad.joined(separator: ", "))
        let blank = Level.find(in: canvas(800, 600) { _ in }), round = Level.find(in: canvas(800, 600) { c in c.setFillColor(rgb(0.9, 0.5, 0.2)); c.fillEllipse(in: CGRect(x: 200, y: 100, width: 400, height: 400)) })
        check("기준이 없으면 억지로 돌리지 않음", blank == nil && round == nil, "\(String(describing: round))")
        let e = Editor(image: scene(3000, 2000, 3.4), scale: 1, defaults: store)
        e.tool = .crop
        let t = Date(); e.level()
        for _ in 0..<SelfTest.patient(200) where e.levels { await Moment.pass(20) }
        check("단추 한 번으로 바로 섬", abs(e.drawing.tilt + 3.4) <= 0.3 && e.canUndo, String(format: "%.1f°, %.2f초", e.drawing.tilt, Date().timeIntervalSince(t)))
    }

    /// 여러 코어가 나눠 그린 것과 한 번에 그린 것이 같은지 본다. 맞춘 화면, 확대해 일부만 보이는 화면, 위아래가 뒤집힌 면에서 견준다.
    private static func together(_ check: (String, Bool, String) -> Void) {
        let image = scene(1984, 1116, 5), rect = CGRect(x: 0, y: 0, width: 5120, height: 2880), space = CGColorSpace(name: CGColorSpace.displayP3)!
        let fit = CGAffineTransform(translationX: 41.3, y: 160.7).scaledBy(x: 0.3875, y: 0.3875), near = CGAffineTransform(translationX: -900.4, y: -700.2).scaledBy(x: 1.3, y: 1.3)
        let flipped = CGAffineTransform(a: 0.3875, b: 0, c: 0, d: -0.3875, tx: 41.3, ty: 1290.4)
        var worst = 0, off = 0, all = 0, used = true
        for (t, deg) in [(fit, 5), (fit, -0.3), (near, -12), (flipped, 7)] as [(CGAffineTransform, CGFloat)] {
            func draw(_ split: Bool) -> [UInt8] {
                let c = CGContext(data: nil, width: 2080, height: 1400, bitsPerComponent: 8, bytesPerRow: 2080 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.setFillColor(CGColor(gray: 0.5, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 2080, height: 1400))
                c.concatenate(t); c.clip(to: rect)
                let turn = Tilt.transform(rect.size, deg)
                if split { used = Renderer.drawTogether(image, rect, turn, space, in: c) && used } else { c.concatenate(turn); c.interpolationQuality = .high; c.draw(image, in: rect) }
                return [UInt8](UnsafeRawBufferPointer(start: c.data!, count: 2080 * 4 * 1400))
            }
            for (a, b) in zip(draw(false), draw(true)) where a != b { off += 1; worst = max(worst, abs(Int(a) - Int(b))) }
            all += 2080 * 4 * 1400
        }
        check("나눠 그려도 그림이 같음", used && worst <= 2 && off < all / 1000, "다른 값 \(off)/\(all), 가장 큰 차이 \(worst)")
        let small = Renderer.bitmap(60, 40)!
        check("작은 그림은 나누지 않음", !Renderer.drawTogether(image, CGRect(x: 0, y: 0, width: 60, height: 40), .identity, space, in: small), "")
    }

    private static func live(_ dir: URL, _ store: UserDefaults, _ check: (String, Bool, String) -> Void) async {
        let photo = ProcessInfo.processInfo.environment["PEEKO_PHOTO"].flatMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        let e = Editor(image: photo ?? scene(5120, 2880, 5), scale: 2, defaults: store), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 700)
        e.drawing.marks = [mark(.rect, P(520, 1500), P(860, 2150)) { $0.width = 14 }, mark(.pixelate, P(3000, 500), P(3600, 800))]
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        let w = NSWindow(contentRect: CGRect(x: 60, y: 60, width: size.width, height: size.height), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.setContentSize(size); w.orderFrontRegardless(); w.makeFirstResponder(c)
        defer { w.close() }
        func nap(_ ms: Int) async { await Moment.pass(ms) }
        func shot(_ n: String) { host.layoutSubtreeIfNeeded(); EditorTest.snapshot(host, dir.appendingPathComponent("tilt-\(n).png")) }
        func find(_ v: NSView) -> DialView? { v as? DialView ?? v.subviews.lazy.compactMap(find).first }
        await nap(300); e.tool = .crop; await nap(900)
        guard let dial = find(host) else { check("다이얼이 보임", false, ""); return }
        let own = dial.convert(dial.bounds, to: nil), low = c.convert(e.paper.applying(c.transform), to: nil).minY
        check("다이얼이 사진을 가리지 않음", own.width > 200 && low > own.maxY + 4, "사진 \(low), 다이얼 \(own.maxY)")
        shot("open")

        func send(_ t: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) {
            let v = NSEvent.mouseEvent(with: t, location: P(own.midX + x, own.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch t { case .leftMouseDown: dial.mouseDown(with: v); case .leftMouseDragged: dial.mouseDragged(with: v); default: dial.mouseUp(with: v) }
        }
        let sheet = c.bitmapImageRepForCachingDisplay(in: c.bounds)!
        func time() -> Double { let t = CACurrentMediaTime(); c.cacheDisplay(in: c.bounds, to: sheet); return (CACurrentMediaTime() - t) * 1000 }
        let before = e.drawing
        send(.leftMouseDown, 0); send(.leftMouseDragged, 2)
        // 옆에서 다른 점검이 돌면 그만큼 밀린다. 밀린 것은 앱이 느린 것이 아니므로 넘으면 두 번까지 다시 잰다. 정말 느리면 세 번 모두 넘는다.
        var cost: [Double] = []
        for _ in 0..<3 {
            cost = []
            for i in 1...45 {
                send(.leftMouseDragged, 2 + CGFloat(i)); await nap(3); c.refresh()
                cost.append(time())
            }
            let s = cost.dropFirst().sorted(); if s[s.count / 2] < SelfTest.slack(16), s.last! < SelfTest.slack(33) { break }
        }
        // 위에서 잰 것은 그림으로 떠낸 때다. 화면에 바로 그릴 때도 같은 길을 타는지 본다.
        let drawn = c.drawn, shared = e.renderer.shared
        c.needsDisplay = true; w.displayIfNeeded(); CATransaction.flush()
        let onScreen = c.drawn - drawn, together = e.renderer.shared - shared
        check("화면에 바로 그릴 때도 나눠 그림", onScreen > 0 && together >= onScreen, "\(together)/\(onScreen)")
        let mid = e.leans, at = e.drawing.tilt; shot("drag")
        send(.leftMouseUp, 47); await nap(100)
        let sorted = cost.dropFirst().sorted()
        check("눈금을 끌면 그만큼 돎", mid && !e.leans && abs(at + 5) < 0.05, "\(at)")
        c.refresh(); let still = time(), again = (0..<5).map { _ in time() }.sorted()[2]
        e.drawing.marks = []; let bare = time(); let flat = { let was = e.drawing; e.drawing = { var d = was; d.tilt = 0; return d }(); let t = (0..<3).map { _ in time() }.sorted()[1]; e.drawing = was; return t }()
        e.drawing.marks = before.leaned(to: at, e.renderer).marks
        check("5K 사진도 손을 바로 따라옴", sorted[sorted.count / 2] < SelfTest.slack(16) && sorted.last! < SelfTest.slack(33), String(format: "처음 %.0fms, 보통 %.1fms, 가장 느린 %.1fms, 기울이지 않으면 %.1fms", cost[0], sorted[sorted.count / 2], sorted.last!, flat))
        check("놓으면 원본으로 또렷하게", !e.renderer.leaning && !e.renderer.live, String(format: "처음 %.0fms, 그다음 %.0fms, 표시 없이 %.0fms, 기울이지 않으면 %.0fms", still, again, bare, flat))
        await nap(200); shot("done")

        e.undo(); await nap(50); c.refresh(); let turning = c.lean != nil
        for _ in 0..<SelfTest.patient(60) where c.lean != nil || dial.shown != 0 { await nap(30) }
        check("되돌리면 부드럽게 돌아옴", (turning || SelfTest.still) && c.lean == nil && dial.shown == 0 && e.drawing == before, "\(turning) \(dial.shown)")
        send(.leftMouseDown, 0); send(.leftMouseDragged, 2); send(.leftMouseDragged, 32); send(.leftMouseDragged, 4); let stuck = e.drawing.tilt; send(.leftMouseUp, 4)
        check("0° 가까이에서는 붙음", stuck == 0, "\(stuck)")
        send(.leftMouseDown, 0); send(.leftMouseUp, 0)
        check("누르기만 하면 바뀌지 않음", e.drawing.tilt == 0 && !e.leans, "")
        e.setTilt(6, step: true); await nap(200); send(.leftMouseDown, 0, clicks: 2); await nap(50)
        check("두 번 누르면 0°", e.drawing.tilt == 0, "")
        e.level(); for _ in 0..<SelfTest.patient(200) where e.levels { await nap(20) }
        await nap(900); shot("level")
        if photo == nil { check("창에서 수평 맞추기", abs(e.drawing.tilt + 5) <= 0.3, "\(e.drawing.tilt)") } else { print("     사진: \(e.drawing.tilt)") }
        e.settleCrop(); await nap(900); shot("end")
        check("마치면 막대가 사라짐", find(host) == nil && e.drawing.tilt != 0, "")
    }
}
