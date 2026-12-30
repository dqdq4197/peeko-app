@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 따로 녹화한 내 모습: 자리 셈, 저장, 패널과 줄, 화면에서 끌기.
@MainActor
enum FaceTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func frame(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    /// 480×270 장면 하나.
    nonisolated static func picture(_ run: (CGContext) -> Void) -> CVPixelBuffer? {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, 480, 270, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
        guard let b else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        CGContext(data: CVPixelBufferGetBaseAddress(b), width: 480, height: 270, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue).map(run)
        return b
    }
    /// 왼쪽은 빨강, 오른쪽은 초록이고 1초마다 밝기가 바뀌는 480×270 영상. person이면 고개를 흔드는 그림 속 사람.
    private static func film(_ url: URL, person: Bool = false, seconds: Double = 8) async throws {
        let w = try MovieWriter(url: url, width: 480, height: 270, fps: 30, tracks: [], kind: .copy)
        for i in 0..<Int(seconds * 30) {
            let t = Double(i) / 30
            guard let b = picture({ c in
                if person { draw(c, t); return }
                let v = t.truncatingRemainder(dividingBy: 2) < 1 ? 1.0 : 0.45
                c.setFillColor(CGColor(srgbRed: v, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 240, height: 270))
                c.setFillColor(CGColor(srgbRed: 0, green: v, blue: 0, alpha: 1)); c.fill(CGRect(x: 240, y: 0, width: 240, height: 270))
            }) else { return }
            try await w.add(b, at: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        try await w.finish(at: CMTime(seconds: seconds, preferredTimescale: 600))
    }
    nonisolated static func draw(_ c: CGContext, _ t: Double) {
        func color(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        let g = CGGradient(colorsSpace: nil, colors: [color(0.56, 0.66, 0.74), color(0.36, 0.45, 0.53)] as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: 270), end: CGPoint(x: 480, y: 0), options: [])
        let x = 240 + 7 * sin(t * 1.7), y = 140 + 2.5 * sin(t * 3.1)
        c.setFillColor(color(0.18, 0.28, 0.35)); c.fillEllipse(in: CGRect(x: 130, y: -120, width: 220, height: 190))
        c.setFillColor(color(0.85, 0.67, 0.52)); c.fill(CGRect(x: x - 19, y: 55, width: 38, height: 50))
        c.setFillColor(color(0.23, 0.16, 0.13)); c.fillEllipse(in: CGRect(x: x - 52, y: y - 22, width: 104, height: 96))
        c.setFillColor(color(0.93, 0.76, 0.61)); c.fillEllipse(in: CGRect(x: x - 43, y: y - 57, width: 86, height: 108))
        c.setFillColor(color(0.23, 0.16, 0.13)); c.fill(CGRect(x: x - 40, y: y + 32, width: 80, height: 18)); c.fillEllipse(in: CGRect(x: x - 21, y: y - 4, width: 8, height: 8)); c.fillEllipse(in: CGRect(x: x + 13, y: y - 4, width: 8, height: 8))
        c.setStrokeColor(color(0.66, 0.39, 0.3)); c.setLineWidth(4); c.setLineCap(.round); c.addArc(center: CGPoint(x: x, y: y - 14), radius: 17, startAngle: .pi * 1.22, endAngle: .pi * 1.78, clockwise: false); c.strokePath()
    }
    private static func made(_ url: URL, _ look: FaceLook, person: Bool = false) async throws {
        try? FileManager.default.removeItem(at: url)
        try await ZoomTest.movie(url)
        let raw = try RawStore.make()
        if person { try await ZoomTest.movie(raw.screen) } else { try await PointerShowTest.gray(raw.screen) }
        try await film(raw.face, person: person)
        try PropertyListEncoder().encode(look).write(to: raw.faceLook)
        try RawStore.seal(raw, PointerShowTest.track(arrow: true), to: url)
    }
    /// 왼쪽 위에서 잰 화소.
    private static func at(_ i: CGImage, _ x: CGFloat, _ y: CGFloat) -> [Int] { EditorTest.pixel(i, Int(x), i.height - 1 - Int(y)).prefix(3).map { Int($0) } }
    private static func red(_ p: [Int]) -> Bool { p[0] > 80 && p[1] < 60 && p[2] < 60 }
    private static func green(_ p: [Int]) -> Bool { p[1] > 80 && p[0] < 60 && p[2] < 60 }
    private static func flat(_ p: [Int]) -> Bool { p.allSatisfy { abs($0 - 134) < 14 } }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("face-originals-\(getpid())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: RawStore.folder); RawStore.folder = was; MovieModel.defaults = defaults }
        math(check)
        do { try await saving(dir, check) } catch { check("내 모습 저장", false, "\(error)") }
        do { try await window(dir, check) } catch { check("내 모습 창", false, "\(error)") }
    }
    private static func math(_ check: (String, Bool, String) -> Void) {
        let card = CGSize(width: 1600, height: 1000)
        var l = FaceLook()
        let all = FaceLook.Corner.allCases.map { c -> CGRect in l.corner = c; return l.frame(card) }
        check("네 구석에 같은 틈으로 앉음", all[0].origin == CGPoint(x: 45, y: 45) && all[3].maxX == 1555 && all[3].maxY == 955 && all[1].maxX == 1555 && all[1].minY == 45 && all[2].minX == 45 && all.allSatisfy { abs($0.width - 280) < 0.01 && abs($0.height - 280) < 0.01 }, "\(all)")
        l.shape = .wide; l.size = 0.6; let thin = l.frame(CGSize(width: 500, height: 1000)); check("좁은 화면에서도 넘치지 않음", thin.minX >= 22 && thin.maxX <= 478 && abs(thin.width / thin.height - 1.6) < 0.01, "\(thin)")
        l = FaceLook()
        func show(_ s: [FaceSpan], _ look: FaceLook = FaceLook()) -> FaceShow { FaceShow(look: look, spans: s, from: 0, to: 20) }
        let a = show([FaceSpan(start: 0, end: 3), FaceSpan(start: 6, end: 9, kind: .hidden), FaceSpan(start: 9, end: 12), FaceSpan(start: 17, end: 20)])
        func p(_ t: Double, _ v: CGRect = .unit) -> FaceShow.Pose? { a.pose(t, view: v, card: card) }
        let whole = CGRect(origin: .zero, size: card), rest = l.frame(card)
        check("처음과 끝에 닿은 구간은 바로 그 모습", p(0)?.rect == whole && p(0)?.radius == 0 && p(20)?.rect == whole, "\(p(0)?.rect ?? .zero)")
        check("크게에서 구석으로 돌아옴", p(3.01)?.rect == rest && p(5)?.rect == rest && p(5)?.radius == 140, "\(p(5)?.rect ?? .zero)")
        check("숨는 동안에는 없음", p(7.5) == nil && (p(6.2)?.alpha ?? 0) < 1 && (p(6.2)?.alpha ?? 0) > 0, "\(p(6.2)?.alpha ?? -1)")
        check("숨김에서 크게로 바로 이어짐", stride(from: 8.5, through: 9.6, by: 0.02).allSatisfy { p($0).map { $0.rect.width > 1599 } ?? true } && p(9)?.alpha == 1, "\(p(8.8)?.rect ?? .zero)")
        var jump: CGFloat = 0, last = p(9.5)!; for i in 1...600 { if let q = p(9.5 + Double(i) / 120) { jump = max(jump, abs(q.rect.width - last.rect.width)); last = q } }; check("커지고 작아짐이 이어짐", jump < 50, "\(jump)")
        let near = p(5, CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)), full = { var k = l; k.shrinks = false; return show([], k).pose(5, view: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), card: card) }()
        check("줌하면 구석에 붙은 채 작아지고, 끄면 그대로", near.map { $0.rect.maxX == 1555 && $0.rect.maxY == 955 && abs($0.rect.width - 280 * pow(0.5, 0.6)) < 0.1 } == true && full?.rect == rest, "\(near?.rect ?? .zero)")
        var odd = FaceLook(); odd.size = 9; odd.border = -1; let fixed = odd.checked(); odd.size = .nan
        check("벗어난 값과 겹친 구간은 바로잡음", fixed?.size == 0.6 && fixed?.border == 0 && odd.checked() == nil && FaceWork(spans: [FaceSpan(start: 4, end: 6), FaceSpan(start: 1, end: 5), FaceSpan(start: 7, end: 30)]).checked(10)?.spans.map(\.start) == [1], "")
    }

    private static func saving(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("face.mov"), out = dir.appendingPathComponent("face-out.mov")
        var look = FaceLook(); look.border = 1; look.corner = .bottomLeft; look.size = 0.4
        try await made(url, look)
        guard let m = await MovieModel.load(url) else { check("내 모습 점검용 동영상", false, ""); return }
        check("녹화한 자리에서 시작하고, 열기만 하면 원본 그대로", m.raw?.face != nil && m.face.look == look && !m.changed && !m.clean && m.faceFilm == nil && m.sides.contains(.face), "")
        m.changeFace { $0.corner = .bottomRight }
        check("바꾸면 얼굴 없는 화면으로", m.changed && m.clean && m.done.count == 1 && m.faceFilm != nil && m.pointerFilm != nil, "")
        func save(_ from: Double = 0, _ to: Double? = nil) async throws { var t = m.trim; if let to { t.setEnd(to) }; t.setStart(from); try await MovieExport.run(url, to: out, trim: t, quality: .original, muted: true, zooms: m.joinedZooms, plan: m.reel.plan, plate: m.plate(), pointer: m.pointerFilm, face: m.faceFilm) }
        // 640×400: 높이 160, 틈 18. 오른쪽 아래 구석이면 (462, 222)부터 (622, 382)까지, 가운데는 (542, 302).
        try await save(); var i = try await frame(out, 0.5)
        check("동그랗게 오려 구석에 얹음", red(at(i, 510, 302)) && green(at(i, 575, 302)) && flat(at(i, 470, 230)) && flat(at(i, 300, 100)), "\(at(i, 510, 302)) \(at(i, 575, 302)) \(at(i, 470, 230))")
        check("흰 테두리와 그림자", at(i, 464, 302).allSatisfy { $0 > 215 } && at(i, 542, 386)[0] < 124 && at(i, 542, 386)[0] > 60, "\(at(i, 464, 302)) \(at(i, 542, 386))")
        let bright = at(i, 510, 302)[0], dim = at(try await frame(out, 1.5), 510, 302)[0], again = at(try await frame(out, 2.1), 510, 302)[0]
        check("화면과 때가 맞음", bright > 200 && dim < 150 && again > 200, "\(bright) \(dim) \(again)")
        m.changeFace { $0.flipped = true; $0.shape = .square }; try await save(0, 1); i = try await frame(out, 0.5)
        check("뒤집기와 네모", green(at(i, 510, 302)) && red(at(i, 575, 302)) && green(at(i, 476, 250)), "\(at(i, 510, 302)) \(at(i, 476, 250))")
        // 멈춘 화면 위에서도 얼굴은 1초에 30장
        let a = AVURLAsset(url: out), r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: nil)
        r.add(o); r.startReading(); var n = 0; while let s = o.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s) }; check("화면이 멈춰 있어도 얼굴은 움직임", n >= 29, "1초에 \(n)장")
        await nap(850); m.changeFace { $0.flipped = false; $0.shape = .circle }
        // 구간
        m.addSpan(at: 0); check("앞에 크게 놓기", m.pickedPart.map { $0.kind == .big && $0.start == 0 } == true, "\(m.pickedPart?.end ?? -1)")
        m.addSpan(at: 6); m.setSpan(.hidden); let h = m.pickedPart!
        try await save(); i = try await frame(out, 0.4); let j = try await frame(out, (h.start + h.end) / 2), k = try await frame(out, 4)
        check("크게는 화면을 채우고 숨기면 없음", red(at(i, 30, 30)) && green(at(i, 610, 370)) && flat(at(j, 510, 302)) && red(at(k, 510, 302)), "\(at(i, 30, 30)) \(at(j, 510, 302)) \(at(k, 510, 302))")
        // 조각: 1~3초를 지우면 이은 때 2초는 원본 4초
        let done = m.done.count
        m.edit { m.reel.split(1); m.reel.split(3); m.reel.remove(m.reel.clips[1].id) }; try await save(); let c = [1.5, 2.5].map { $0 }
        var tones: [Int] = []; for t in c { tones.append(at(try await frame(out, t), 510, 302)[0]) }
        check("조각을 지워도 때가 맞음", tones[0] < 150 && tones[1] > 200, "\(tones)"); while m.done.count > done { m.undo() }
        // 배경과 줌
        m.edit { m.face.spans = [] }
        m.stage = Stage(backdrop: Drawing.solid, solidColor: [0, 0, 0, 1], padding: 0.1, corner: 0, shadow: 0); m.zooms = [Zoom(start: 0, end: 8, scale: 2, stops: [.init(t: 0, x: 0.5, y: 0.5)])]; m.zoomOn = true
        try await save(0, 4); i = try await frame(out, 2); let p = m.plate()!.card, top = CGFloat(i.height) - p.maxY, s = m.faceShow!.pose(2, view: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), card: p.size)!.rect
        check("배경 안, 줌한 화면의 구석에 작게", red(at(i, p.minX + s.midX - 12, top + s.midY)) && green(at(i, p.minX + s.midX + 12, top + s.midY)) && s.width < 110, "\(s)")
        let gif = dir.appendingPathComponent("face.gif"); var t = Trim(duration: 8); t.setStart(3); t.setEnd(4); m.stage = Stage(); m.zoomOn = false
        try await GIF.convert(url, to: gif, fps: 12, trim: t, pointer: m.pointerFilm, face: m.faceFilm); i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 6, nil)!
        check("GIF에도 들어감", red(at(i, 510, 302)) && green(at(i, 575, 302)) && flat(at(i, 300, 100)), "\(at(i, 510, 302))")
        m.changeFace { $0.shown = false }; try await save(0, 1); check("보이지 않게", flat(at(try await frame(out, 0.5), 510, 302)) && !m.showsSpans, "")
        await nap(850); m.changeFace { $0.shown = true; $0.size = 0.3 }
        let next = await MovieModel.load(url); check("다시 열어도 그대로", next?.face == m.face && next?.clean == true, ""); next?.close()
        while m.canUndo { m.undo() }; check("처음으로 되돌아옴", m.face == m.faceBase && !m.changed, ""); m.close()
        // 녹화한 그대로여도 줌을 켜면 얼굴은 따라 커지지 않는다.
        // 거꾸로, 빠르게 갈 때도 얼굴이 화면과 함께 간다.
        if let q = await MovieModel.load(url) {
            for _ in 0..<SelfTest.patient(400) where q.deck.phase == .preparing || q.facePlayer?.currentItem?.status != .readyToPlay { await nap(5) }
            q.seek(7.5); q.shuttle(-1); var far: [Double] = []
            // 바쁜 Mac에서도 영상 끝에 닿지 않게, 잴 때마다 자리를 정하고 실제 시계로 잰다.
            func watch(_ u: Double) async { q.seek(u); for _ in 0..<SelfTest.patient(400) where q.deck.phase == .preparing { await nap(5) }; let h = q.deck.leaves; while Deck.clock < h + 0.6 { await nap(16); if Deck.clock > h + 0.25, let f = q.facePlayer { far.append(abs(f.currentTime().seconds - q.deck.now) / abs(q.deck.pace)) } } }
            await watch(7.5); let back = q.facePlayer?.rate; q.shuttle(-1); await watch(7.5); let two = q.facePlayer?.rate; q.shuttle(1); await watch(1); let on = q.facePlayer?.rate
            check("거꾸로 가도 얼굴이 함께 감", back == -1 && two == -2 && on == 1 && (far.max() ?? 1) < 0.08, "\(back ?? 0) \(two ?? 0) \(on ?? 0), 가장 큰 차이 \(far.max() ?? -1)"); q.close()
        } else { check("거꾸로 가도 얼굴이 함께 감", false, "") }
        guard let z = await MovieModel.load(url) else { return }
        z.edit { z.zoomOn = true; z.zooms = [Zoom(start: 1, end: 5, stops: [.init(t: 1, x: 0.5, y: 0.5)])] }; check("줌만 켜도 얼굴은 따로 얹음", z.clean && z.faceFilm != nil && z.pointerFilm != nil, ""); z.undo(); z.close()
        let plain = dir.appendingPathComponent("face-none.mov"); try? FileManager.default.removeItem(at: plain); try await ZoomTest.movie(plain)
        let q = await MovieModel.load(plain); check("카메라 없이 녹화했으면 아무것도 나오지 않음", q?.sides == [.crop, .backdrop, .pointer, .zoom, .note, .sign, .clip, .sound] && q?.showsSpans == false && q?.facePlayer == nil, ""); q?.close()
    }

    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("face-window.mov"); try await made(url, FaceLook(), person: true)
        guard let m = await MovieModel.load(url) else { check("내 모습 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1000, height: 720), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("face-\(n).png")) }
        func key(_ c: String, _ code: UInt16) async { _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(450) }
        await key("f", 3); check("F로 패널이 열림", m.side == .face && m.clean && !m.changed && m.showsSpans, "")
        func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap(find).first }
        guard let s = find(host) else { check("미리보기", false, ""); return }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: s.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func pull(_ a: CGPoint, _ b: CGPoint, _ n: String? = nil) async {
            mouse(.leftMouseDown, a); await nap(20)
            for i in 1...8 { let k = CGFloat(i) / 8; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)); s.tick(); await nap(16) }
            await nap(200); s.tick(); if let n { snap(n) }; mouse(.leftMouseUp, b); for _ in 0..<45 { s.tick(); await nap(10) }
        }
        for _ in 0..<SelfTest.patient(150) where s.face == nil { s.tick(); await nap(20) }
        s.tick(); let r = s.room; func spot() -> CGRect { let f = m.face.look.frame(r.size); return CGRect(x: r.minX + f.minX, y: r.maxY - f.maxY, width: f.width, height: f.height) }
        check("얼굴이 화면에 앉음", s.face.map { abs($0.minX - spot().minX) < 1.5 && abs($0.minY - spot().minY) < 1.5 && abs($0.width - spot().width) < 1.5 } == true, "\(s.face ?? .zero) \(spot())")
        snap("panel")
        var f = spot(); await pull(CGPoint(x: f.midX, y: f.midY), CGPoint(x: r.minX + 150, y: r.maxY - 130), "drag")
        check("끌어 놓으면 가까운 구석으로", m.face.look.corner == .topLeft && m.done.count == 1 && m.seated && s.face.map { abs($0.minX - spot().minX) < 1.5 && abs($0.maxY - spot().maxY) < 1.5 } == true, "\(m.face.look.corner) \(s.face ?? .zero)"); snap("moved")
        f = spot(); let bend = f.width / 2 * (1 - 0.5.squareRoot()), g = CGPoint(x: f.maxX - bend, y: f.minY + bend), size = m.face.look.size
        await pull(g, CGPoint(x: g.x + 40, y: g.y - 40)); let grown = spot(), grip = CGPoint(x: grown.maxX - grown.width / 2 * (1 - 0.5.squareRoot()), y: grown.minY + grown.width / 2 * (1 - 0.5.squareRoot()))
        check("손잡이가 손을 따라가며 커짐", m.face.look.size > size && abs(grip.x - g.x - 40) < 3 && abs(grip.y - g.y + 40) < 3 && m.done.count == 2, "\(size) → \(m.face.look.size) \(grip) \(g)")
        let playing = m.playing; mouse(.leftMouseDown, CGPoint(x: spot().midX, y: spot().midY)); mouse(.leftMouseUp, CGPoint(x: spot().midX, y: spot().midY)); await nap(100); check("얼굴을 눌러도 재생되지 않음", !playing && !m.playing && m.done.count == 2, "")
        m.undo(); m.undo(); check("한 번씩 되돌아옴", m.face == m.faceBase, "")
        // 줄
        let left: CGFloat = 14 + PlayButton.width + 10 + 12, per = 8 / (1000 - SideRail.width - PanelSize.width - JoinButton.room - 14 - 12 - left), y: CGFloat = StripFoot.height + 13
        func lane(_ u: Double) -> CGPoint { s.convert(CGPoint(x: left + CGFloat(u / per), y: y), from: nil) }
        func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await nap(20); mouse(.leftMouseUp, p); await nap(400) }
        await click(lane(0.5)); check("줄을 누르면 크게 구간", m.pickedPart.map { $0.kind == .big && $0.start == 0 && abs($0.end - 2.4) < 0.05 } == true, "\(m.pickedPart?.start ?? -1) \(m.pickedPart?.end ?? -1)")
        for _ in 0..<60 { s.tick(); await nap(8) }; snap("big"); check("미리보기도 화면을 채움", s.face.map { abs($0.width - r.width) < 1 && abs($0.height - r.height) < 1 } == true, "\(s.face ?? .zero) \(r)")
        check("크게 보이는 동안에는 얼굴을 잡지 않음", !m.canSeat, "")
        await pull(lane(2.4), lane(1.6)); check("끝을 당겨 줄임", m.face.spans.first.map { abs($0.end - 1.6) < 0.06 } == true, "\(m.face.spans.first?.end ?? -1)")
        await click(lane(5)); m.setSpan(.hidden); await nap(300); m.seek(3.5); await nap(300); for _ in 0..<60 { s.tick(); await nap(8) }; snap("spans")
        let h = m.face.spans[1]; await pull(lane((h.start + h.end) / 2), lane((h.start + h.end) / 2 + 1)); check("가운데를 잡아 옮김", m.face.spans.count == 2 && abs(m.face.spans[1].start - h.start - 1) < 0.08 && abs(m.face.spans[1].length - h.length) < 0.02, "\(m.face.spans.map(\.start))")
        await key("\u{8}", 51); check("Delete로 지움", m.face.spans.count == 1 && m.pickedSpan == nil, "\(m.face.spans.count)")
        m.pickSpan(m.face.spans[0].id); m.setZoom(true); m.insertZoom(); check("한 번에 하나만 고름", m.pickedSpan == nil || m.picked == nil, "")
        while m.canUndo { m.undo() }; await nap(300)
        // 좁은 창과 밝은 모양
        w.appearance = NSAppearance(named: .aqua); m.addSpan(at: 4); await nap(400); snap("light"); w.setContentSize(CGSize(width: MovieEditor.narrowest + PanelSize.width, height: 560)); await nap(400); s.tick(); snap("small")
        m.toggle(.face); w.setContentSize(CGSize(width: MovieEditor.narrowest, height: 480)); m.pickSpan(m.face.spans[0].id); await nap(500); s.tick(); snap("narrow")
        check("구간이 있으면 패널을 닫아도 줄이 남음", m.showsSpans && m.side == nil, "")
        while m.canUndo { m.undo() }
    }

    /// 실제 창에서 재생하며 얼굴과 화면의 때가 맞는지: open build/Peeko.app --args --face-test <폴더>
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("face.txt"), atomically: true, encoding: .utf8) }
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true); defer { RawStore.folder = was; MovieModel.defaults = defaults }
        let url = dir.appendingPathComponent("face-live.mov")
        do { try await made(url, FaceLook(), person: true) } catch { check("동영상", false, "\(error)"); return }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900)
        func shot(_ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } }
        m.toggle(.face); await nap(900); await shot("panel"); check("패널", m.side == .face && m.clean, "")
        m.addSpan(at: 0.5); m.addSpan(at: 5); m.setSpan(.hidden); m.seek(3); await nap(600); await shot("corner")
        func gaps(_ n: Int) async -> [Double] { var out: [Double] = []; for _ in 0..<n { await nap(16); if m.player.rate != 0, let f = m.facePlayer, f.rate != 0 { out.append(abs(f.currentTime().seconds - m.player.currentTime().seconds)) } }; return out }
        m.seek(0); await nap(300); m.togglePlay(); var g = await gaps(160); m.togglePlay(); await nap(150)
        check("재생하는 동안 때가 맞음", g.count > 120 && (g.dropFirst(20).max() ?? 1) < 0.05, String(format: "%d번, 가장 큰 차이 %.3f초", g.count, g.dropFirst(20).max() ?? -1)); check("멈추면 함께 멈춤", m.facePlayer?.rate == 0, "")
        m.edit { m.reel.split(2); m.reel.split(4); m.reel.remove(m.reel.clips[1].id); m.reel.setRate(m.reel.clips[1].id, 2) }; m.seek(1); await nap(500); m.togglePlay(); g = await gaps(80); m.togglePlay()
        check("지우고 빨리 감아도 때가 맞음", g.count > 50 && (g.dropFirst(20).max() ?? 1) < 0.05, String(format: "%d번, 가장 큰 차이 %.3f초", g.count, g.dropFirst(20).max() ?? -1))
        m.seek(1.2); await nap(400); await shot("big")
        while m.canUndo { m.undo() }; w.close()
    }
}
