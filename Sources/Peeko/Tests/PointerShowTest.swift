@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 녹화한 뒤에 고치는 포인터: 자리 셈, 저장, 패널의 조작.
@MainActor
enum PointerShowTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func frame(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    /// 포인터 없는 화면 대신 쓰는 회색 영상. 본 영상과 색이 달라 어느 쪽으로 만들었는지 알 수 있다.
    static func gray(_ url: URL) async throws {
        let w = try MovieWriter(url: url, width: 640, height: 400, fps: 60, tracks: [], kind: .copy)
        for i in 0..<9 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            memset(CVPixelBufferGetBaseAddress(b!)!, 0x80, CVPixelBufferGetDataSize(b!))
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await w.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        try await w.finish(at: CMTime(value: 8, timescale: 1))
    }
    /// 떨면서 오른쪽 아래로 가서 누르고, 멈췄다가, 왼쪽 위로 간다. 그림은 짚는 점이 왼쪽 위인 자주색 네모.
    static func track(arrow: Bool = false) -> PointerTrack {
        var t = PointerTrack(width: 320, height: 200)
        let c = Renderer.bitmap(200, 200)!
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        t.shapes = [.init(png: NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!, width: 20, height: 20, hotX: 0, hotY: 0)]
        if arrow {
            // 점검할 때는 시스템 포인터 그림을 못 얻을 수 있어 비슷하게 그린다.
            let big = Renderer.bitmap(170, 230)!, p = CGMutablePath()
            p.addLines(between: [(20, 210), (20, 45), (58, 80), (84, 22), (112, 34), (87, 91), (138, 91)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath()
            big.setLineJoin(.round); big.setLineWidth(20); big.setStrokeColor(.white); big.addPath(p); big.strokePath(); big.setFillColor(.black); big.addPath(p); big.fillPath()
            t.shapes = [.init(png: NSBitmapImageRep(cgImage: big.makeImage()!).representation(using: .png, properties: [:])!, width: 17, height: 23, hotX: 2, hotY: 2)]
        }
        func go(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) {
            let n = Int((b.0 - a.0) * 60)
            for i in 0...n {
                let k = Double(i) / Double(n), e = k * k * (3 - 2 * k), shake = i == 0 || i == n ? 0 : (i % 2 == 0 ? 0.012 : -0.012)
                t.add(.init(t: a.0 + (b.0 - a.0) * k, x: a.1 + (b.1 - a.1) * e, y: a.2 + (b.2 - a.2) * e + shake, shape: 0))
            }
        }
        go((0, 0.2, 0.2), (1.2, 0.6, 0.6)); go((5.5, 0.6, 0.6), (6.5, 0.2, 0.3))
        t.presses = [.init(t: 1.5, x: 0.6, y: 0.6, end: 1.58), .init(t: 7, x: 0.2, y: 0.3, right: true, end: 7.6)]
        t.look = PointerLook(PointerStyle(mode: .click, shape: .ring, tint: .blue, size: .small))
        return t
    }
    static func made(_ url: URL, _ t: PointerTrack) async throws {
        try? FileManager.default.removeItem(at: url)
        try await ZoomTest.movie(url)
        let raw = try RawStore.make(); try await gray(raw.screen); try RawStore.seal(raw, t, to: url)
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("pointer-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults }
        let t = track()
        func show(_ change: (inout PointerLook) -> Void) -> PointerShow { var l = t.look!; change(&l); return PointerShow(track: t, images: [nil], look: l) }

        // 자리
        let plain = show { _ in }, smooth = show { $0.smooth = 1 }
        func shake(_ s: PointerShow) -> Double { stride(from: 0.3, to: 0.9, by: 1.0 / 60).map { u in let a = s.place(u - 1.0 / 60)!, b = s.place(u)!, c = s.place(u + 1.0 / 60)!; return abs(a.y - 2 * b.y + c.y) }.max()! }
        check("부드럽게 하면 손떨림이 사라짐", shake(plain) > 5 && shake(smooth) < 0.3, "\(shake(plain)) → \(shake(smooth))")
        let press = smooth.place(1.5)!, right = smooth.place(7.3)!
        check("누르는 동안은 언제나 누른 자리", press == CGPoint(x: 192, y: 120) && right == CGPoint(x: 64, y: 60), "\(press) \(right)")
        var jump = 0.0, last = smooth.place(0)!
        for i in 1...960 { let p = smooth.place(Double(i) / 120)!; jump = max(jump, hypot(p.x - last.x, p.y - last.y)); last = p }
        check("누른 자리로 튀지 않고 이어짐", jump < 3, "\(jump)")
        let hide = show { $0.hide = true }
        check("2초 멈추면 숨고 움직이기 전에 돌아옴", [1.0, 1.6, 3.5].allSatisfy { hide.scene($0)!.alpha == 1 } && hide.scene(4.5)!.alpha == 0 && hide.scene(5.49)!.alpha > 0.8 && plain.scene(4.5)!.alpha == 1, "\([1, 3.5, 4.5, 5.49].map { hide.scene($0)!.alpha })")
        // 강조
        let click = plain.scene(1.6)!, twice = plain.scene(7.3)!, after = plain.scene(2.5)!
        check("클릭하면 물결, 오른쪽은 두 겹", click.waves.count == 1 && click.body == nil && twice.waves.count == 2 && twice.body != nil && after.waves.isEmpty && after.body == nil, "\(click.waves.count) \(twice.waves.count)")
        let always = show { $0.mode = .always }, off = show { $0.mode = .off }
        check("항상과 끔", always.scene(3)!.body?.scale == 1 && always.scene(1.56)!.body!.scale < 0.85 && off.scene(1.6)!.waves.isEmpty && off.scene(1.6)!.body == nil, "\(always.scene(1.56)!.body?.scale ?? 0)")
        var odd = PointerLook(PointerStyle()); odd.size = 99; odd.smooth = -3; let fixed = odd.checked(); odd.size = .nan
        check("벗어난 값은 바로잡음", fixed?.size == 3 && fixed?.smooth == 0 && odd.checked() == nil, "")

        // 저장
        let url = dir.appendingPathComponent("pointer.mov"), out = dir.appendingPathComponent("pointer-out.mov")
        do {
            try await made(url, t)
            guard let m = await MovieModel.load(url) else { check("포인터 점검용 동영상", false, ""); return }
            check("열기만 하면 원본 그대로", m.raw != nil && !m.changed && !m.clean && m.pointerFilm == nil, "")
            m.changeLook { $0.size = 2 }
            check("바꾸면 포인터 없는 화면으로", m.changed && m.clean && m.done.count == 1, "")
            var trim = Trim(duration: 8); trim.setStart(3); trim.setEnd(4)
            func save(_ zooms: [Zoom] = [], _ plan: [Clip] = []) async throws { try await MovieExport.run(url, to: out, trim: trim, quality: .original, muted: true, zooms: zooms, plan: plan, plate: m.plate(), pointer: m.pointerFilm) }
            func purple(_ i: CGImage, _ x: Int, _ y: Int) -> Bool { let p = EditorTest.pixel(i, x, i.height - 1 - y); return p[0] > 215 && p[1] < 60 && p[2] > 215 }
            func flat(_ i: CGImage, _ x: Int, _ y: Int) -> Bool { let p = EditorTest.pixel(i, x, i.height - 1 - y); return p.prefix(3).allSatisfy { abs(Int($0) - 134) < 14 } }
            // 짚는 점은 (384, 240), 두 배로 키운 20포인트 네모는 80화소
            try await save(); var i = try await frame(out, 0.5)
            check("짚는 점을 붙잡고 커짐", purple(i, 388, 244) && purple(i, 459, 315) && flat(i, 379, 240) && flat(i, 468, 300) && flat(i, 388, 324) && flat(i, 20, 20), "\(EditorTest.pixel(i, 388, 155)) \(EditorTest.pixel(i, 379, 159))")
            // 줌: 두 배로 다가가 가운데를 보면 짚는 점은 (384-160)*2, (240-100)*2
            try await save([Zoom(start: 0, end: 8, scale: 2, stops: [.init(t: 0, x: 0.5, y: 0.5)])]); i = try await frame(out, 0.5)
            check("줌하면 함께 커짐", purple(i, 453, 285) && purple(i, 600, 390) && flat(i, 443, 285) && flat(i, 615, 300), "")
            // 배경
            m.stage = Stage(backdrop: Drawing.solid, solidColor: [0, 0, 0, 1], padding: 0.1, corner: 0, shadow: 0)
            try await save(); i = try await frame(out, 0.5); let c = m.plate()!.card, top = CGFloat(i.height) - c.maxY
            check("배경 안에 놓임", purple(i, Int(c.minX) + 390, Int(top) + 246) && flat(i, Int(c.minX) + 376, Int(top) + 240), "\(c)")
            m.stage = Stage()
            // 잘라내기와 빨리 감기: 이은 때 0.5초는 원본 5초(4초부터 두 배)
            trim = Trim(duration: 2); try await save([], [Clip(start: 4, end: 8, rate: 2)]); let film = PointerFilm(show: m.show!, screen: m.raw!.screen, reel: Reel(duration: 8, clips: [Clip(start: 4, end: 8, rate: 2)]))
            check("이은 때를 원본의 때로", abs(film.scene(3.25)!.at.x - m.show!.scene(film.reel.source(3.25))!.at.x) < 1e-9, "")
            // 멈춘 화면에서도 포인터는 매끄럽게
            trim = Trim(duration: 8); trim.setStart(0.2); trim.setEnd(1.2); try await save()
            let a = AVURLAsset(url: out), r = try AVAssetReader(asset: a), p = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: nil)
            r.add(p); r.startReading(); var n = 0; while let s = p.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s) }
            check("멈춘 화면 위에서도 매끄럽게", n >= 55, "1초에 \(n)장")
            // GIF
            let gif = dir.appendingPathComponent("pointer.gif"); trim = Trim(duration: 8); trim.setStart(3); trim.setEnd(4)
            try await GIF.convert(url, to: gif, fps: 12, trim: trim, pointer: m.pointerFilm)
            i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 6, nil)!
            check("GIF에도 들어감", purple(i, 390, 246) && purple(i, 455, 310) && flat(i, 376, 240), "\(i.width)×\(i.height)")
            // 다시 열기, 되돌리기
            await nap(850); m.changeLook { $0.tint = .pink }
            let again = await MovieModel.load(url); check("다시 열어도 포인터 그대로", again?.look == m.look && again?.clean == true, ""); again?.close()
            m.undo(); m.undo(); check("모두 되돌리면 원본", m.look == nil && !m.changed && m.canRedo, ""); m.close()
            // 원본이 사라진 영상
            m.redo(); RawStore.drop(RawStore.find(url)!)
            let lost = await MovieModel.load(url); check("원본이 없으면 녹화한 그대로", lost?.raw == nil && lost?.look == nil && lost?.changed == false, ""); lost?.close()
        } catch { check("포인터 저장", false, "\(error)") }
        await window(dir: dir, check: check)
    }

    private static func window(dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("pointer-window.mov")
        do { try await made(url, track(arrow: true)) } catch { check("포인터 편집 창", false, "\(error)"); return }
        guard let m = await MovieModel.load(url) else { check("포인터 편집 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1000, height: 780), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(40) where m.thumbs.count < 12 { await nap(50) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("pointer-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let s = find(host, MovieStage.Screen.self) else { check("미리보기", false, ""); return }
        func ticks(_ n: Int) async { for _ in 0..<n { s.tick(); await nap(8) } }
        func key(_ c: String, _ code: UInt16) async { _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(450); await ticks(12) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!) }
        func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await nap(20); mouse(.leftMouseUp, p); await nap(300) }
        m.seek(3); await nap(200); snap("closed")
        // 오른쪽 아이콘 줄: 누르면 그 패널이 열리고, 열려도 줄은 제자리에 있다.
        let all = m.sides, x = CGFloat(1000) - SideRail.width / 2, rungs = SideRail.Rungs(780 - TitleBar.height - 1, all.count)
        func spot(_ i: Int) -> CGPoint { CGPoint(x: x, y: 780 - TitleBar.height - 1 - rungs.middle(i)) }
        var opened: [MovieModel.Side?] = []; for i in all.indices { await click(spot(i)); opened.append(m.side) }
        await click(spot(all.count - 1)); check("아이콘 줄에서 차례로 열고 다시 누르면 닫힘", opened == all && m.side == nil && !m.changed, "\(opened)")
        check("단추 사이의 틈도 가까운 단추로 침", all.indices.allSatisfy { i in [-27.5, 0, 27.5].allSatisfy { rungs.at(rungs.middle(i) + $0) == i } } && rungs.at(1) == nil && rungs.at(600) == nil, "")
        // 이름까지 넣어도 가장 낮은 창에 모든 도구가 다 들어간다.
        let low = SideRail.Rungs(380 - TitleBar.height - 1, MovieModel.Side.allCases.count)
        check("가장 낮은 창에도 도구가 다 들어감", low.bottom <= 380 - TitleBar.height - 1 && low.cell >= 32 && low.label >= 10, "\(low.bottom)")
        // 창을 줄이는 동안에도 넘치거나 갑자기 튀지 않고, 넉넉하면 더 커지지 않는다.
        let slide = stride(from: CGFloat(332), through: 900, by: 1).map { ($0, SideRail.Rungs($0, 8)) }
        check("창 높이를 따라 고르게 넓어짐", slide.allSatisfy { $0.1.bottom <= $0.0 + 0.01 } && zip(slide, slide.dropFirst()).allSatisfy { (0...0.2).contains($1.1.cell - $0.1.cell) } && slide.last!.1.cell == 52 && rungs.cell == 52, "\(slide.last!.1.bottom)")
        // 쓰고 있는 도구는 점만, 연 도구만 파랑.
        func blues(_ s: MovieModel.Side) -> Int {
            let b = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: b); let k = CGFloat(b.pixelsWide) / 1000, mid = TitleBar.height + 1 + rungs.middle(all.firstIndex(of: s)!); var n = 0
            for y in stride(from: mid - 16, to: mid + 16, by: 1) { for px in stride(from: x - 18, to: x + 18, by: 1) { if let c = b.colorAt(x: Int(px * k), y: Int(y * k))?.usingColorSpace(.sRGB), c.blueComponent > c.redComponent + 0.25 { n += 1 } } }
            return n
        }
        m.setZoom(true); m.open(nil); m.dropPick(); await nap(400); let calm = blues(.zoom); snap("used"); m.toggle(.zoom); await nap(400); let lit = blues(.zoom); snap("used-open")
        check("쓰고 있는 도구는 파랗지 않고, 연 도구만 파람", m.zoomOn && calm == 0 && lit > 20, "\(calm) \(lit)"); m.toggle(.zoom); await nap(300)
        // 왼쪽 위의 되돌리기와 다시 하기
        let turn = CGPoint(x: 12 + 16, y: 780 - TitleBar.height / 2), count = m.done.count
        await click(turn); let back = !m.zoomOn && m.done.count == count - 1; await click(CGPoint(x: turn.x + 34, y: turn.y)); check("왼쪽 위 단추로 되돌리고 다시 하기", back && m.zoomOn && m.done.count == count, "\(back) \(m.done.count)/\(count)")
        m.undo(); m.open(nil); m.dropPick(); await nap(300)
        func inks() -> CGFloat { // 이름표 자리의 어두운 화소
            let b = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: b); let k = CGFloat(b.pixelsWide) / 1000
            return b.colorAt(x: Int((1000 - SideRail.width - 9) * k), y: Int((TitleBar.height + 1 + rungs.middle(all.firstIndex(of: .pointer)!)) * k))?.usingColorSpace(.sRGB)?.redComponent ?? 0
        }
        let bare = inks()
        var p = SideRail.Pointing(), seen: [MovieModel.Side?] = []
        p.move(.zoom); seen.append(p.tip); p.press(.zoom); p.move(.zoom); seen.append(p.tip); p.move(.clip); seen.append(p.tip); p.move(.zoom); seen.append(p.tip); p.move(nil); seen.append(p.tip)
        check("누른 단추의 이름표는 비켜 있다가 다시 올리면 나옴", seen == [.zoom, nil, .clip, .zoom, nil], "\(seen)")
        host.rootView = MovieEditorView(model: m, tip: .pointer); await nap(400); check("아이콘 옆에 이름표가 뜸", abs(inks() - bare) > 0.05, "\(bare) → \(inks())"); snap("tip")
        host.rootView = MovieEditorView(model: m, tip: .sound); m.toggle(.pointer); await nap(500); snap("tip-panel"); m.toggle(.pointer); host.rootView = MovieEditorView(model: m); await nap(400)
        m.toggle(.zoom); w.setContentSize(CGSize(width: 1000, height: 380)); await nap(500); snap("low"); w.appearance = NSAppearance(named: .darkAqua); w.setContentSize(CGSize(width: 1000, height: 780)); await nap(500); snap("rail-dark"); w.appearance = NSAppearance(named: .aqua); m.toggle(.zoom); await nap(400)
        await key("p", 35); snap("open")
        check("P로 포인터 패널이 열림", m.side == .pointer && m.clean && !m.changed && m.time == 3, "\(m.time)")
        await key("b", 11); let swapped = m.side == .backdrop && m.showsBackdrop; await key("p", 35)
        check("패널은 한 번에 하나", swapped && m.side == .pointer, "")
        // 추천 모습 → 크기 막대
        let left = 1000 - SideRail.width - PanelSize.width + 1 + 18, right = CGFloat(1000) - SideRail.width - 18, top = CGFloat(780) - TitleBar.height - 1 - 40
        await click(CGPoint(x: 1000 - SideRail.width - 10 - 24 - 6 - 30, y: 780 - TitleBar.height - 1 - 20)); snap("nice")
        check("추천 모습을 한 번에", m.look?.size == 1.6 && m.look?.smooth == 0.5 && m.done.count == 1, "\(m.shownLook)")
        await nap(850)
        mouse(.leftMouseDown, CGPoint(x: left + 60, y: top - 15)); for x in stride(from: 60.0, through: 190, by: 10) { mouse(.leftMouseDragged, CGPoint(x: left + x, y: top - 15)); await ticks(1) }; mouse(.leftMouseUp, CGPoint(x: left + 190, y: top - 15)); await nap(100)
        check("막대로 크기를 바꿈", m.shownLook.size > 2.4 && m.done.count == 2, "\(m.shownLook.size), \(m.done.count), 폭 \(right - left)")
        // 부드럽게를 잡고 있는 동안에만 길이 보인다.
        m.seek(0.6); await nap(200)
        mouse(.leftMouseDown, CGPoint(x: left + 170, y: top - 38 - 15)); await nap(60); mouse(.leftMouseDragged, CGPoint(x: left + 180, y: top - 38 - 15)); await nap(60); let held = m.smoothing; await ticks(30); snap("trail")
        mouse(.leftMouseUp, CGPoint(x: left + 180, y: top - 38 - 15)); await nap(80)
        check("부드럽게를 잡고 있는 동안에만 길이 보임", held && !m.smoothing && m.shownLook.smooth > 0.6, "\(held) \(m.smoothing) \(m.shownLook.smooth)")
        // 화면 속 포인터를 끈다.
        m.seek(3); await nap(900); await ticks(4)
        let r = s.convert(s.room, to: nil), at = CGPoint(x: r.minX + r.width * 0.6 + 8, y: r.maxY - r.height * 0.6 - 10), before = m.shownLook.size, steps = m.done.count
        mouse(.leftMouseDown, at); for i in 1...10 { mouse(.leftMouseDragged, CGPoint(x: at.x - CGFloat(i) * 4, y: at.y + CGFloat(i) * 4)); await ticks(1) }; snap("pull"); mouse(.leftMouseUp, CGPoint(x: at.x - 40, y: at.y + 40)); await nap(60)
        check("화면 속 포인터를 끌어 크기를 바꿈", abs(before - m.shownLook.size - 80.0 / 110) < 0.06 && m.done.count == steps + 1 && !m.playing, "\(before) → \(m.shownLook.size)")
        mouse(.leftMouseDown, at); mouse(.leftMouseUp, at); mouse(.leftMouseDown, at, 2); mouse(.leftMouseUp, at, 2); await nap(60)
        check("두 번 클릭하면 녹화한 크기", m.shownLook.size == 1 && !m.playing, "\(m.shownLook.size)")
        // 강조: 항상 → 원
        await nap(850); m.seek(1.62); m.changeLook { $0.mode = .always; $0.shape = .disc; $0.tint = .pink; $0.size = 1.6 }; await nap(300); await ticks(20); snap("always")
        await nap(850); m.changeLook { $0.mode = .off }; await nap(300); snap("off"); m.undo()
        w.appearance = NSAppearance(named: .aqua); await nap(300); await ticks(6); snap("light")
        func hidden() -> CGFloat { find(host, NSScrollView.self).map { ($0.documentView?.frame.height ?? 0) - $0.contentView.bounds.height } ?? 999 }
        w.setContentSize(CGSize(width: MovieEditor.narrowest + PanelSize.width, height: 600)); await nap(400); snap("narrow")
        check("작은 창에서도 스크롤 없이 다 보임", hidden() <= 0, "\(hidden())")
        await key("\u{1b}", 53); check("Esc로 닫아도 고친 것은 남음", m.side == nil && m.look != nil, "")
        w.setContentSize(CGSize(width: MovieEditor.narrowest, height: 600)); await nap(400); snap("narrow-closed")
        // 그리는 데 드는 시간
        let show = m.show!, card = CGSize(width: 2400, height: 1500), began = Date()
        for i in 0..<60 { _ = show.scene(1.5 + Double(i) / 120).flatMap { show.draw($0, view: .unit, card: card, space: ZoomPainter.film) } }
        let each = Date().timeIntervalSince(began) / 60 * 1000
        check("한 장면을 그리는 시간", each < SelfTest.slack(6), String(format: "%.1fms", each))
        // 예전 녹화
        let old = dir.appendingPathComponent("pointer-old.mov"); try? FileManager.default.removeItem(at: old); try? await ZoomTest.movie(old)
        if let o = await MovieModel.load(old) {
            o.toggle(.pointer); let h = NSHostingView(rootView: PointerPanel(model: o).frame(height: 420).background(Color(nsColor: .windowBackgroundColor))); h.frame = CGRect(x: 0, y: 0, width: PanelSize.width, height: 420)
            await nap(200); EditorTest.snapshot(h, dir.appendingPathComponent("pointer-old.png")); o.changeLook { $0.size = 2 }
            check("예전 녹화는 바꾸지 않음", o.look == nil && !o.clean && !o.changed && !o.canSize, ""); o.close()
        }
    }

    /// 실제 화면에서 미리보기와 저장한 영상을 비교한다: open Peeko.app --args --pointer-test <폴더>
    static func live(dir: URL) async {
        MovieModel.defaults = nil; RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("pointer.txt"), atomically: true, encoding: .utf8) }
        let url = dir.appendingPathComponent("pointer-live.mov")
        do { try await made(url, track(arrow: true)) } catch { check("동영상", false, "\(error)"); return }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900)
        func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { find($0) }.first }
        guard let s = find(w.contentView!) else { check("미리보기", false, ""); return }
        func shot(_ n: String) async -> CGImage? {
            do { let i = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2); try Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2); return i } catch { check("찍기 \(n)", false, "\(error)"); return nil }
        }
        let before = w.frame; m.seek(1.62); await nap(300); m.toggle(.pointer); await nap(900); _ = await shot("open")
        check("창이 화면 안에서 넓어짐", w.frame.width > before.width + 200 && w.screen!.visibleFrame.contains(w.frame), "\(before.width) → \(w.frame.width)")
        m.changeLook { $0.size = 2.4; $0.smooth = 0.6; $0.mode = .always; $0.shape = .disc; $0.tint = .orange }; m.sized = true; await nap(400)
        do {
            let live = await shot("same"), out = dir.appendingPathComponent("pointer-made.mov")
            try await MovieExport.run(url, to: out, trim: Trim(duration: 8), quality: .original, muted: true, pointer: m.pointerFilm)
            let made = try await frame(out, 1.62), k: CGFloat = 2, r = s.convert(s.room, to: nil), y = w.frame.height - r.maxY
            if let live, let part = live.cropping(to: CGRect(x: (r.minX * k).rounded(), y: (y * k).rounded(), width: (r.width * k).rounded(.down), height: (r.height * k).rounded(.down))), let c = Renderer.bitmap(part.width, part.height), let d = Renderer.bitmap(part.width, part.height) {
                let all = CGRect(x: 0, y: 0, width: part.width, height: part.height)
                c.interpolationQuality = .high; c.draw(made, in: all); d.draw(part, in: all)
                try? Library.writePNG(part, to: dir.appendingPathComponent("a.png"), scale: 1); try? Library.writePNG(c.makeImage()!, to: dir.appendingPathComponent("b.png"), scale: 1)
                let p = c.data!.assumingMemoryBound(to: UInt8.self), q = d.data!.assumingMemoryBound(to: UInt8.self); var sum = 0
                for i in 0..<c.bytesPerRow * part.height { sum += abs(Int(p[i]) - Int(q[i])) }
                let mean = Double(sum) / Double(c.bytesPerRow * part.height)
                check("미리보기와 저장한 영상이 같음", mean < 2, String(format: "평균 %.2f, %d×%d", mean, part.width, part.height))
            } else { check("미리보기와 저장한 영상이 같음", false, "찍지 못함") }
        } catch { check("저장", false, "\(error)") }
        m.smoothing = true; m.seek(0.6); await nap(500); _ = await shot("trail"); m.smoothing = false
        m.seek(0); await nap(300); m.togglePlay(); await SelfTest.play(m, to: 0.5)
        let at = m.player.currentTime().seconds; m.changeLook { $0.size = 1.8 }; await SelfTest.play(m, to: at + 0.4)
        check("재생하면서 바꿔도 이어짐", m.playing && m.player.currentTime().seconds > at + 0.3, "\(at) → \(m.player.currentTime().seconds)"); _ = await shot("playing")
        m.togglePlay(); m.toggle(.pointer); await nap(900)
        check("패널을 닫으면 창 크기도 돌아옴", abs(w.frame.width - before.width) < 1, "\(w.frame.width)")
        w.close()
    }
}
