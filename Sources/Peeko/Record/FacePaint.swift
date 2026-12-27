import AVFoundation
import AppKit
import CoreImage

/// 저장할 때 쓰는 얼굴 영상.
struct FaceFilm: Sendable {
    let url: URL, show: FaceShow, plan: [Clip], seconds: Double
    /// 다른 영상을 이어 붙였으면 얼굴 파일의 어디를 원본의 언제 쓰는지.
    struct Bit: Sendable, Equatable { var start: Double, length: Double, at: Double }
    var bits: [Bit]?
    func open(_ trim: Trim) async throws -> FaceReader { try await FaceReader(self, trim) }
}

/// 얼굴 영상을 앞에서부터 차례로 읽어 화면 위에 얹는다. 한 번에 한 곳에서만 쓴다.
final class FaceReader: @unchecked Sendable {
    let show: FaceShow
    private let reader: AVAssetReader, output: AVAssetReaderTrackOutput, asset: AVAsset, upright: CGAffineTransform
    private var now: CVPixelBuffer?, next: (t: Double, buffer: CVPixelBuffer)?
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private var art: (pose: FaceShow.Pose, mask: CIImage, under: CIImage?, ring: CIImage?)?

    init(_ f: FaceFilm, _ trim: Trim) async throws {
        show = f.show
        let source = AVURLAsset(url: f.url)
        guard let t = try await source.loadTracks(withMediaType: .video).first else { throw CaptureError("내 모습 영상을 읽을 수 없습니다.") }
        _ = try await t.load(.timeRange, .preferredTransform)
        let plan = f.plan.isEmpty ? [Clip(start: 0, end: f.seconds)] : f.plan
        asset = try f.bits.map { b in try Reel.compose([Lane(.video, b.map { .init(track: t, start: $0.start, length: $0.length, at: $0.at) })], plan, size: .zero).film } ?? Reel.compose([t], plan)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureError("내 모습 영상을 읽을 수 없습니다.") }
        let p = try await track.load(.preferredTransform)
        upright = CGAffineTransform(a: p.a, b: -p.b, c: -p.c, d: p.d, tx: 0, ty: 0)
        reader = try AVAssetReader(asset: asset)
        // 구간의 첫 장면이 그보다 조금 앞에서 시작했을 수 있다.
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, trim.start - 0.2), preferredTimescale: 600_000), end: CMTime(seconds: trim.end, preferredTimescale: 600_000))
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CaptureError("내 모습 영상을 읽을 수 없습니다.") }
        read()
    }
    private func read() {
        next = nil
        while let s = output.copyNextSampleBuffer() { if let b = s.imageBuffer { next = (s.presentationTimeStamp.seconds, b); return } }
    }
    /// 그때의 얼굴. 카메라가 조금 늦게 켜졌으면 첫 장면을, 먼저 꺼졌으면 마지막 장면을 쓴다.
    private func frame(_ t: Double) -> CVPixelBuffer? {
        while let n = next, n.t <= t + 0.002 || now == nil { now = n.buffer; read() }
        return now
    }
    /// 화면이 멈춰 있어도 얼굴은 움직인다.
    func beat(_ t: Double, view: CGRect) -> Int? { show.pose(t, view: view, card: CGSize(width: 100, height: 100)) == nil ? nil : Int(t * 30 + 0.01) }

    /// 화면 크기의 판에 얹을 그림(왼쪽 아래 기준). 보이지 않으면 nil.
    func layer(_ t: Double, view: CGRect, card: CGSize) -> CIImage? {
        guard let buffer = frame(t), let p = show.pose(t, view: view, card: card) else { return nil }
        var i = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        if !upright.isIdentity { i = i.transformed(by: upright) }
        if show.look.flipped { i = i.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        i = i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
        let all = i.extent.size, r = CGRect(x: p.rect.minX, y: card.height - p.rect.maxY, width: p.rect.width, height: p.rect.height), k = max(r.width / all.width, r.height / all.height)
        i = i.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
            .transformed(by: CGAffineTransform(translationX: r.midX - all.width * k / 2, y: r.midY - all.height * k / 2))
        let a = art(p, r, card)
        let mask = p.alpha < 1 ? a.mask.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: p.alpha)]) : a.mask
        func faded(_ i: CIImage) -> CIImage { p.alpha < 1 ? i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: p.alpha, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: p.alpha, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: p.alpha, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: p.alpha)]) : i }
        var out = i.cropped(to: r.integral.insetBy(dx: -1, dy: -1)).applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        if let ring = a.ring { out = faded(ring).composited(over: out) }
        if let under = a.under { out = out.composited(over: faded(under)) }
        return out.cropped(to: CGRect(origin: .zero, size: card))
    }
    /// 모양과 그림자는 자리가 바뀔 때만 다시 그린다.
    private func art(_ p: FaceShow.Pose, _ r: CGRect, _ card: CGSize) -> (mask: CIImage, under: CIImage?, ring: CIImage?) {
        var key = p; key.alpha = 1
        if let a = art, a.pose == key { return (a.mask, a.under, a.ring) }
        let pad = (min(r.width, r.height) * 0.3 * p.shade).rounded(.up) + 2, box = r.insetBy(dx: -pad, dy: -pad).integral.intersection(CGRect(origin: .zero, size: card))
        func draw(_ run: (CGContext) -> Void) -> CIImage {
            guard let c = CGContext(data: nil, width: max(1, Int(box.width)), height: max(1, Int(box.height)), bitsPerComponent: 8, bytesPerRow: 0, space: ZoomPainter.film, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
            c.translateBy(x: -box.minX, y: -box.minY); run(c)
            return c.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY)) } ?? .empty()
        }
        let path = Self.path(r, p.radius), white = CGColor(gray: 1, alpha: 1)
        let mask = draw { $0.addPath(path); $0.setFillColor(white); $0.fillPath() }
        let under = p.shade < 0.01 ? nil : draw { c in
            let s = Self.shadow(r.size)
            // 그림자만 남도록 모양은 판 밖에 그린다. 검은 모양이 남으면 얼굴 가장자리에 어두운 선이 비친다.
            let away = card.width * 2
            c.setShadow(offset: CGSize(width: away, height: -s.drop), blur: s.blur * 2, color: CGColor(gray: 0, alpha: s.dark * p.shade))
            c.translateBy(x: -away, y: 0); c.addPath(path); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath()
        }
        let ring = p.line < 0.1 ? nil : draw { c in
            c.addPath(path); c.clip(); c.addPath(path); c.setLineWidth(p.line * 2); c.setStrokeColor(white); c.strokePath()
        }
        art = (key, mask, under, ring)
        return (mask, under, ring)
    }
    static func path(_ r: CGRect, _ radius: CGFloat) -> CGPath { let k = max(0, min(radius, r.width / 2, r.height / 2)); return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil) }
    static func shadow(_ s: CGSize) -> (blur: CGFloat, drop: CGFloat, dark: CGFloat) { let m = min(s.width, s.height); return (m * 0.055, m * 0.025, 0.34) }

    /// 왼쪽 아래에서 재는 그림의 card 자리에 얹는다.
    func paint(_ t: Double, view: CGRect, card: CGRect, _ c: CGContext) {
        guard let i = layer(t, view: view, card: card.size), !i.extent.isEmpty, let m = context.createCGImage(i, from: i.extent, format: .RGBA8, colorSpace: ZoomPainter.film) else { return }
        c.draw(m, in: i.extent.offsetBy(dx: card.minX, dy: card.minY))
    }
}

/// 미리보기의 얼굴. 저장할 때와 같은 셈으로 자리를 정하고, 고친 만큼 부드럽게 따라간다.
@MainActor
final class FaceLayers {
    let layer = CALayer()
    /// 뒤에는 앉을 자리, 앞에는 테두리와 손잡이. 녹화할 때는 영상에 찍히지 않게 얼굴과 다른 창에 둔다.
    let back = CALayer(), front = CALayer(), box = CALayer()
    /// 카메라에서 바로 온 장면. 편집할 때는 쓰지 않는다.
    let feed = CALayer()
    private let hole = CALayer(), dark = CALayer(), ring = CAShapeLayer(), knob = CALayer()
    private var film = AVPlayerLayer(), old: AVPlayerLayer?, seats: [FaceLook.Corner: CAShapeLayer] = [:]
    private(set) var pose: FaceShow.Pose?
    private var ticked = 0.0

    init() {
        for c in FaceLook.Corner.allCases {
            let l = CAShapeLayer(); l.fillColor = CGColor(gray: 0, alpha: 0.12); l.strokeColor = CGColor(gray: 1, alpha: 0.9); l.lineWidth = 1.5; l.lineDashPattern = [5, 4]; l.opacity = 0
            l.shadowOpacity = 0.6; l.shadowRadius = 1.5; l.shadowOffset = .zero
            seats[c] = l; back.addSublayer(l)
        }
        hole.masksToBounds = true; hole.backgroundColor = CGColor(gray: 0.12, alpha: 1); hole.borderColor = .white
        dark.shadowColor = .black
        for l in [dark, hole] { l.cornerCurve = .circular; box.addSublayer(l) }
        film.videoGravity = .resizeAspectFill; hole.addSublayer(film)
        feed.contentsGravity = .resizeAspectFill; hole.addSublayer(feed)
        ring.fillColor = nil; ring.strokeColor = NSColor.controlAccentColor.cgColor; ring.lineWidth = 2; ring.opacity = 0
        knob.backgroundColor = .white; knob.borderColor = NSColor.controlAccentColor.cgColor; knob.borderWidth = 2.5; knob.bounds = CGRect(x: 0, y: 0, width: 13, height: 13); knob.cornerRadius = 6.5; knob.opacity = 0
        for l in [ring, knob] as [CALayer] { front.addSublayer(l) }
        for l in [back, box, front] { layer.addSublayer(l) }
    }
    /// 얼굴이 놓인 자리(왼쪽 아래 기준).
    private(set) var spot: CGRect?
    /// 크기를 바꾸는 손잡이의 가운데.
    private(set) var grip: CGPoint?

    struct Hand { var offset = CGSize.zero, over = false, moving = false, sizing = false }
    /// 새로 끼운 영상이 준비될 때까지 보던 장면을 남긴다.
    private func swap(_ d: Deck?, _ ready: Bool) {
        if let d, !d.isOn(film, face: true) { old?.removeFromSuperlayer(); old = film.player == nil ? nil : film; film = d.screen(face: true); film.videoGravity = .resizeAspectFill; hole.insertSublayer(film, at: 0) }
        if old != nil, film.isReadyForDisplay, ready { old?.removeFromSuperlayer(); old = nil }
    }
    /// 얼굴이나 자리가 바뀌었으면 true.
    @discardableResult
    func update(_ show: FaceShow?, deck: Deck?, ready: Bool, at t: Double, view: CGRect, size: CGSize, live: Bool, seat: Bool, hand: Hand, still: Bool) -> Bool {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        swap(deck, ready)
        let was = spot, goal = show?.pose(t, view: view, card: size)
        guard let show, size.width > 0, goal != nil || (pose?.alpha ?? 0) > 0.01 else { layer.isHidden = true; pose = nil; spot = nil; grip = nil; return was != nil }
        layer.isHidden = false
        var want = goal ?? { var p = pose!; p.alpha = 0; return p }()
        if hand.moving { want.rect = want.rect.offsetBy(dx: hand.offset.width, dy: hand.offset.height) }
        // 재생하는 동안에는 때에 맞춰 그리고, 멈춘 채 고치면 다가간다. 손으로 옮기는 동안은 손에 붙는다.
        let now = Moment.now, dt = min(0.03, max(0.004, now - ticked)); ticked = now
        if let p = pose, !still, !hand.moving, !live || !p.near(want) && settling > now { let n = p.toward(want, 1 - exp(-CGFloat(dt) * 17)); pose = n.near(want) ? want : n } else { pose = want }
        if live, pose == want { settling = 0 }
        let p = pose!, r = CGRect(x: p.rect.minX, y: size.height - p.rect.maxY, width: p.rect.width, height: p.rect.height)
        box.frame = r; box.opacity = Float(p.alpha)
        hole.frame = box.bounds; hole.cornerRadius = max(0, min(p.radius, r.width / 2, r.height / 2)); hole.borderWidth = p.line < 0.1 ? 0 : p.line
        let s = FaceReader.shadow(r.size)
        dark.frame = box.bounds; dark.shadowPath = FaceReader.path(box.bounds, p.radius); dark.shadowOffset = CGSize(width: 0, height: -s.drop); dark.shadowRadius = s.blur; dark.shadowOpacity = Float(s.dark * p.shade)
        for f in [film, old, feed].compactMap({ $0 as CALayer? }) { f.setAffineTransform(.identity); f.frame = hole.bounds; f.setAffineTransform(CGAffineTransform(scaleX: show.look.flipped ? -1 : 1, y: 1)) }
        spot = r
        // 구석에 온전히 있을 때만 손잡이를 보인다.
        let calm = seat && p.shade > 0.95 && p.alpha > 0.95
        let c = show.look.corner, x: CGFloat = c.right ? -1 : 1, y: CGFloat = c.bottom ? 1 : -1, bend = p.radius * (1 - CGFloat(0.5).squareRoot())
        grip = calm ? CGPoint(x: r.midX + x * (r.width / 2 - bend), y: r.midY + y * (r.height / 2 - bend)) : nil
        if let grip { knob.position = grip }
        ring.path = FaceReader.path(r.insetBy(dx: -3, dy: -3), p.radius + 3)
        fade(ring, calm, still); fade(knob, calm && !hand.moving, still)
        for (k, l) in seats {
            var o = show.look; o.corner = k
            let q = o.frame(size, scale: show.look.shrinks ? pow(max(0.05, view.width, view.height), 0.6) : 1), at = CGRect(x: q.minX, y: size.height - q.maxY, width: q.width, height: q.height)
            l.path = FaceReader.path(at, o.shape.radius(q.size)); fade(l, hand.moving, still)
        }
        return was != spot
    }
    /// 재생하는 중에 고친 것은 잠시 부드럽게 따라간다.
    var settling = 0.0
    private func fade(_ l: CALayer, _ on: Bool, _ still: Bool) {
        let goal: Float = on ? 1 : 0
        guard l.opacity != goal else { return }
        if !still { let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = (l.presentation() ?? l).opacity; f.toValue = goal; f.duration = on ? 0.14 : 0.22; f.timingFunction = CAMediaTimingFunction(name: .easeOut); l.add(f, forKey: "fade") }
        l.opacity = goal
    }
}
