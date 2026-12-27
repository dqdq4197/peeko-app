import AppKit

/// 녹화한 뒤에 고치는 포인터의 모습.
struct PointerLook: Codable, Equatable {
    static let sizes: ClosedRange<Double> = 1...3, radii: ClosedRange<Double> = 12...44
    /// 녹화한 크기의 몇 배로 그릴지.
    var size = 1.0
    /// 손떨림을 얼마나 고를지(0~1).
    var smooth = 0.0
    /// 멈춰 있으면 숨긴다.
    var hide = false
    var mode: PointerStyle.Mode, shape: PointerStyle.Shape, tint: PointerStyle.Tint
    /// 강조의 반지름(포인트).
    var radius: Double

    /// 녹화할 때 고른 그대로.
    init(_ s: PointerStyle) { mode = s.mode; shape = s.shape; tint = s.tint; radius = s.size.radius }
    /// 파일에서 읽은 값이 범위를 벗어나지 않게 한다.
    func checked() -> PointerLook? {
        guard size.isFinite, smooth.isFinite, radius.isFinite else { return nil }
        var l = self
        l.size = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size)); l.smooth = min(1, max(0, smooth)); l.radius = min(Self.radii.upperBound, max(Self.radii.lowerBound, radius))
        return l
    }
}

/// 때를 주면 그때의 포인터와 강조를 그린다. 미리보기와 저장, GIF가 이것 하나를 써서 서로 다르게 보일 수 없다.
struct PointerShow: @unchecked Sendable {
    let track: PointerTrack, images: [CGImage?], look: PointerLook

    /// 한순간의 모습. 자리는 녹화 영역의 왼쪽 위에서 잰 포인트.
    struct Scene: Equatable {
        struct Body: Equatable { var at: CGPoint, scale: Double, alpha: Double, press: Double }
        struct Wave: Equatable { var at: CGPoint, part: Double }
        var at: CGPoint, shape: Int, alpha: Double, body: Body?, waves: [Wave]
    }
    static let idle = 2.0
    private static func out(_ x: Double) -> Double { let k = min(1, max(0, x)); return 1 - (1 - k) * (1 - k) * (1 - k) }

    // MARK: 자리

    private func raw(_ t: Double) -> CGPoint? { track.spot(t).map { CGPoint(x: $0.x * track.width, y: $0.y * track.height) } }
    /// 앞뒤의 자리를 고루 섞어 떨림을 없앤다. 누르는 동안에는 언제나 실제로 누른 자리에 있어야 한다.
    func place(_ t: Double) -> CGPoint? {
        guard let r = raw(t) else { return nil }
        let wide = look.smooth * 0.42
        guard wide > 0.001 else { return r }
        var far = 1.0
        for p in track.presses { far = min(far, t < p.t ? (p.t - t) / 0.35 : t > (p.end ?? p.t) ? (t - (p.end ?? p.t)) / 0.35 : 0) }
        guard far > 0 else { return r }
        var x = 0.0, y = 0.0, all = 0.0
        let lo = track.walls.last { $0 <= t } ?? -.infinity, hi = track.walls.first { $0 > t } ?? .infinity
        for i in -32...32 {
            let w = exp(-Double(i * i) / 355), p = raw(min(hi - 1e-4, max(lo, t + Double(i) / 32 * wide))) ?? r
            x += p.x * w; y += p.y * w; all += w
        }
        let k = Zoom.ease(far)
        return CGPoint(x: r.x + (x / all - r.x) * k, y: r.y + (y / all - r.y) * k)
    }
    /// 멈춘 지 오래되면 사라지고, 다시 움직이기 직전에 돌아온다.
    private func seen(_ t: Double) -> Double {
        guard look.hide, !track.spots.isEmpty else { return 1 }
        let i = track.index(t), before = track.presses.last { $0.t <= t }, after = track.presses.first { $0.t > t }
        if let b = before, b.end == nil || b.end! >= t, t - b.t < 60 { return 1 }
        let last = max(track.spots[i].t, before.map { $0.end ?? $0.t } ?? 0), next = min(i + 1 < track.spots.count ? track.spots[i + 1].t : .infinity, after?.t ?? .infinity)
        return min(1, max(0, 1 - (t - last - Self.idle) / 0.3, 1 - (next - t) / 0.2))
    }

    // MARK: 강조

    /// 짧은 클릭도 눌린 모습이 보이게 붙잡아 둔다.
    private func end(_ p: PointerTrack.Press) -> Double { max(p.end ?? p.t, p.t + PointerMark.least) }
    /// 누른 채 끌거나 오래 누르기 시작한 때.
    private func lingers(_ p: PointerTrack.Press) -> Double {
        var i = track.index(p.t)
        while i < track.spots.count, track.spots[i].t < p.t + 0.28 {
            let s = track.spots[i]
            if s.t >= p.t, hypot((s.x - p.x) * track.width, (s.y - p.y) * track.height) > 4 { return s.t }
            i += 1
        }
        return p.t + 0.28
    }
    private var life: Double { look.mode == .always ? 0.55 : 0.6 }

    func scene(_ t: Double) -> Scene? {
        guard let at = place(t), let spot = track.spot(t) else { return nil }
        let shown = seen(t)
        var s = Scene(at: at, shape: spot.shape, alpha: shown, body: nil, waves: [])
        guard look.mode != .off else { return s }
        let last = track.presses.last { $0.t <= t }, squeeze = Double(PointerMark.squeeze)
        var scale = 1.0, press = 0.0, alpha = 0.0
        if let p = last {
            let e = end(p)
            if t < e { scale = 1 - (1 - squeeze) * Self.out((t - p.t) / 0.1); press = Self.out((t - p.t) / 0.08) }
            else { scale = squeeze + (1 - squeeze) * Self.out((t - e) / 0.25); press = 1 - Self.out((t - e) / 0.28) }
            let from = lingers(p)
            if from < e, t >= from { alpha = t < e ? Self.out((t - from) / 0.1) : 1 - Self.out((t - e) / 0.3) }
        }
        if look.mode == .always {
            // 영역 밖으로 나가면 서서히 사라진다.
            let out = max(0, -at.x, -at.y, at.x - track.width, at.y - track.height)
            alpha = max(0, 1 - out / 20) * shown
        }
        if alpha > 0.004 { s.body = .init(at: at, scale: scale, alpha: alpha, press: press) }
        for p in track.presses where t >= p.t && t < p.t + life + 0.13 {
            for wait in p.right ? [0, 0.13] : [0] {
                let k = (t - p.t - wait) / life
                if k >= 0, k < 1 { s.waves.append(.init(at: CGPoint(x: p.x * track.width, y: p.y * track.height), part: k)) }
            }
        }
        return s
    }

    // MARK: 그리기

    private func scale(_ view: CGRect, _ card: CGSize) -> CGFloat { card.width / (track.width * view.width) }
    func map(_ p: CGPoint, _ view: CGRect, _ card: CGSize) -> CGPoint {
        CGPoint(x: (p.x / track.width - view.minX) / view.width * card.width, y: (p.y / track.height - view.minY) / view.height * card.height)
    }
    /// 포인터 그림이 놓이는 자리와 짚는 점. card의 왼쪽 위에서 잰다.
    func arrow(_ s: Scene, view: CGRect, card: CGSize) -> (frame: CGRect, tip: CGPoint)? {
        guard track.shapes.indices.contains(s.shape), s.alpha > 0.004 else { return nil }
        let i = track.shapes[s.shape], k = scale(view, card) * look.size, tip = map(s.at, view, card)
        return (CGRect(x: tip.x - i.hotX * k, y: tip.y - i.hotY * k, width: i.width * k, height: i.height * k), tip)
    }
    /// 보이는 만큼만 그린 그림과 그 자리(card의 왼쪽 위에서 잰 화소). view는 녹화 영역에서 보이는 곳.
    func draw(_ s: Scene, view: CGRect, card: CGSize, space: CGColorSpace) -> (image: CGImage, frame: CGRect)? {
        let k = scale(view, card), r = look.radius * k, a = arrow(s, view: view, card: card)
        func around(_ p: CGPoint, _ d: CGFloat) -> CGRect { CGRect(x: p.x - d, y: p.y - d, width: d * 2, height: d * 2) }
        var box = a?.frame ?? .null
        if let b = s.body { box = box.union(around(map(b.at, view, card), r * 1.65 + 4 * k)) }
        for w in s.waves { box = box.union(around(map(w.at, view, card), r * 1.8 + 4 * k)) }
        box = box.insetBy(dx: -1, dy: -1).intersection(CGRect(origin: .zero, size: card)).integral
        guard !box.isEmpty, let c = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // 왼쪽 위에서 아래로 재게 뒤집는다.
        c.translateBy(x: -box.minX, y: box.maxY); c.scaleBy(x: 1, y: -1)
        for w in s.waves { wave(c, at: map(w.at, view, card), k, w.part) }
        if let b = s.body { body(c, at: map(b.at, view, card), k, b) }
        if let a, let image = images[s.shape] {
            c.saveGState()
            c.setAlpha(s.alpha); c.interpolationQuality = .high
            c.translateBy(x: a.frame.minX, y: a.frame.maxY); c.scaleBy(x: 1, y: -1)
            c.draw(image, in: CGRect(origin: .zero, size: a.frame.size))
            c.restoreGState()
        }
        return c.makeImage().map { ($0, box) }
    }
    private func light(_ c: CGContext, _ r: CGFloat, _ colors: [CGColor], _ stops: [CGFloat]) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: stops) else { return }
        c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [])
    }
    private func circle(_ r: CGFloat) -> CGRect { CGRect(x: -r, y: -r, width: r * 2, height: r * 2) }
    private var white: Bool { look.tint == .white }
    private func ink(_ a: [CGFloat]) -> [CGColor] { a.map { look.tint.color.copy(alpha: $0)! } }

    /// PointerMark의 몸통과 같은 모양.
    private func body(_ c: CGContext, at p: CGPoint, _ k: CGFloat, _ b: Scene.Body) {
        let r = look.radius, color = look.tint.color
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x: p.x, y: p.y); c.scaleBy(x: k * b.scale, y: k * b.scale)
        c.setAlpha(b.alpha); c.beginTransparencyLayer(in: circle(r * 1.7 + 4), auxiliaryInfo: nil)
        switch look.shape {
        case .glow:
            if white { light(c, r * 1.6, [0.05, 0.12, 0.20, 0.07, 0].map { CGColor(gray: 0, alpha: $0) }, [0, 0.4, 0.62, 0.84, 1]) }
            light(c, r * 1.45, ink(white ? [0.95, 0.85, 0.35, 0.06, 0] : [0.62, 0.52, 0.30, 0.10, 0]), [0, 0.3, 0.58, 0.82, 1])
        case .disc:
            c.setFillColor(color.copy(alpha: 0.38)!); c.fillEllipse(in: circle(r))
            c.setStrokeColor(CGColor(gray: 0, alpha: white ? 0.35 : 0.10)); c.setLineWidth(1); c.strokeEllipse(in: circle(r))
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.55)); c.setLineWidth(1.5); c.strokeEllipse(in: circle(r - 1.25))
        case .ring:
            c.saveGState()
            // 그림자는 배율을 따르지 않으므로 화소로 바꿔 준다.
            c.setShadow(offset: .zero, blur: 5 * k * b.scale, color: CGColor(gray: 0, alpha: 0.28))
            c.setStrokeColor(color); c.setLineWidth(3); c.strokeEllipse(in: circle(r - 1.5))
            c.restoreGState()
        }
        if b.press > 0.004 {
            c.setAlpha(b.press)
            if look.shape == .glow { light(c, r * 1.2, ink([0.75, 0.62, 0.28, 0]), [0, 0.45, 0.75, 1]) }
            else { c.setFillColor(color.copy(alpha: 0.42)!); c.fillEllipse(in: circle(r * 0.94)) }
        }
        c.endTransparencyLayer()
    }
    /// PointerMark의 물결과 같은 모양. part는 0에서 1로 간다.
    private func wave(_ c: CGContext, at p: CGPoint, _ k: CGFloat, _ part: Double) {
        let alone = look.mode != .always, shape = alone ? look.shape : .ring, r = look.radius, color = look.tint.color, x = Self.spread(part)
        let scale = alone ? 0.2 + 1.3 * x : 0.7 + 1.05 * x
        let alpha = alone ? (x < 0.45 ? 1 - 0.1 * x / 0.45 : 0.9 * (1 - (x - 0.45) / 0.55)) : (x < 0.5 ? 0.95 - x : 0.45 * (1 - (x - 0.5) / 0.5))
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x: p.x, y: p.y); c.scaleBy(x: k * scale, y: k * scale)
        c.setAlpha(alpha); c.beginTransparencyLayer(in: circle(r + 8), auxiliaryInfo: nil)
        if shape == .glow {
            let dark = CGColor(gray: 0, alpha: 0.22)
            light(c, r, ink([0.30, 0.55, 0.95]) + [white ? dark : color.copy(alpha: 0.35)!, white ? CGColor(gray: 0, alpha: 0) : color.copy(alpha: 0)!], [0, 0.4, 0.68, 0.86, 1])
        } else {
            if white { c.setShadow(offset: .zero, blur: 4 * k * scale, color: CGColor(gray: 0, alpha: 0.4)) }
            if shape == .disc { c.setFillColor(color.copy(alpha: 0.5)!); c.fillEllipse(in: circle(r)) }
            c.setStrokeColor(color); c.setLineWidth(shape == .disc ? 1.5 : (alone ? 5 : 4) + (1 - (alone ? 5 : 4)) * x); c.strokeEllipse(in: circle(r))
        }
        c.endTransparencyLayer()
    }
    /// 처음에 빠르게 퍼지고 끝에서 잦아드는 빠르기(0.16, 0.8, 0.35, 1).
    static func spread(_ x: Double) -> Double {
        func curve(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s }
        var lo = 0.0, hi = 1.0
        for _ in 0..<18 { let m = (lo + hi) / 2; if curve(m, 0.16, 0.35) < x { lo = m } else { hi = m } }
        return curve((lo + hi) / 2, 0.8, 1)
    }

    /// 부드럽게 한 길과 원래 길. 가까이에 움직임이 없으면 가장 가까운 움직임을 보여 준다.
    func trail(_ t: Double) -> (before: [CGPoint], after: [CGPoint]) {
        guard track.spots.count > 1 else { return ([], []) }
        var mid = t
        if !track.spots.contains(where: { abs($0.t - t) < 0.8 }) { mid = track.spots.dropFirst().min { abs($0.t - t) < abs($1.t - t) }!.t }
        var a: [CGPoint] = [], b: [CGPoint] = []
        for i in -55...55 { let u = mid + Double(i) * 0.02; if u >= 0, let p = raw(u), let q = place(u) { a.append(p); b.append(q) } }
        return (a, b)
    }
}
