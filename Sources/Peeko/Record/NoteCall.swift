import AppKit

/// 말풍선이 가리키는 곳과, 거기서 상자까지의 거리. 화면이 다가가도 상자가 함께 따라간다.
struct NoteTip: Codable, Equatable {
    /// 상자가 놓인 쪽.
    enum Side: String, Codable, CaseIterable {
        case above, below, right, left
        var tall: Bool { self == .above || self == .below }
        var across: Side { switch self { case .above: .below; case .below: .above; case .right: .left; case .left: .right } }
        /// 가리키는 글자와 포인터를 가리지 않게 비워 두는 거리. 포인터는 아래로 뻗어 있다.
        var clear: Double { switch self { case .above: 2; case .below: 2.7; case .right: 2.4; case .left: 2.2 } }
        /// 작은 꼬리로 붙어 있을 때의 거리.
        var near: Double { clear + 1.65 }
    }
    /// 원본 화면에서의 자리(0~1, 왼쪽 위 기준).
    var x = 0.5, y = 0.5
    var side = Side.above
    /// 상자의 가까운 변까지의 거리와, 옆으로 밀린 만큼. 단위는 NoteArt.unit.
    var gap = Side.above.near, slide = 0.0
    /// 상자를 직접 옮겼으면 놓은 쪽에 그대로 둔다. 아니면 다 들어가는 쪽을 알아서 고른다.
    var own = false
    /// 작은 꼬리로 붙어 있는지.
    var glued: Bool { gap <= side.near + 0.01 }

    var checked: NoteTip? {
        guard [x, y, gap, slide].allSatisfy(\.isFinite) else { return nil }
        var t = self
        t.x = min(1, max(0, x)); t.y = min(1, max(0, y)); t.gap = min(300, max(side.near, gap)); t.slide = min(300, max(-300, slide))
        return t
    }
    /// 지금 보이는 화면에서의 자리.
    func point(_ view: CGRect, _ card: CGSize) -> CGPoint { CGPoint(x: (x - view.minX) / view.width * card.width, y: (y - view.minY) / view.height * card.height) }
}

/// 한 장면에 그릴 말풍선의 윤곽. 왼쪽 위가 0이다.
struct NoteShape {
    var rect: CGRect, radius: CGFloat
    /// 상자와 꼬리를 하나로 이은 모양.
    var body: CGPath
    var line: CGPath? = nil, dot: CGPoint? = nil, dotSize: CGFloat = 0, unit: CGFloat
    /// 0이면 작은 꼬리, 1이면 가는 선.
    var far: CGFloat = 0
    var bounds: CGRect {
        var r = body.boundingBoxOfPath
        if let l = line { r = r.union(l.boundingBoxOfPath) }
        if let d = dot { r = r.union(CGRect(x: d.x, y: d.y, width: 0, height: 0).insetBy(dx: -dotSize, dy: -dotSize)) }
        return r.insetBy(dx: -unit * 3.2, dy: -unit * 3.2).integral
    }

    /// 상자 바깥으로 테두리를 두를 자리.
    func outline(_ gap: CGFloat) -> CGPath { body.union(body.copy(strokingWithWidth: gap * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)) }

    /// 유리 위에 얹을 어두운 색과 그림자, 테두리, 선. 그림은 bounds 크기다.
    func draw(space: CGColorSpace, scale k: CGFloat, dark: CGFloat) -> CGImage? {
        let b = bounds, w = Int(ceil(b.width * k)), h = Int(ceil(b.height * k))
        guard w > 0, h > 0, w < 16000, h < 16000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: k, y: -k); c.translateBy(x: -b.minX, y: -b.maxY)
        // 그림자는 유리 밖에만 진다.
        c.saveGState()
        c.addRect(b); c.addPath(body); c.clip(using: .evenOdd)
        c.setShadow(offset: CGSize(width: 0, height: -unit * 0.6 * k), blur: unit * 2 * k, color: CGColor(gray: 0, alpha: 0.36))
        c.addPath(body); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath()
        c.restoreGState()
        if let line, let dot {
            c.setLineCap(.round)
            c.addPath(line); c.setStrokeColor(CGColor(gray: 1, alpha: 0.95)); c.setLineWidth(unit * 0.72); c.strokePath()
            c.addPath(line); c.setStrokeColor(CGColor(gray: 0.15, alpha: 1)); c.setLineWidth(unit * 0.34); c.strokePath()
            if dotSize > 0 {
                func disc(_ r: CGFloat, _ g: CGFloat) { c.setFillColor(CGColor(gray: g, alpha: 1)); c.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r, width: r * 2, height: r * 2)) }
                disc(dotSize, 1); disc(dotSize * 0.74, 0.15)
            }
        }
        c.addPath(body); c.setFillColor(CGColor(srgbRed: 0.09, green: 0.09, blue: 0.105, alpha: dark)); c.fillPath()
        // 테두리는 안쪽에만 남긴다.
        c.saveGState(); c.addPath(body); c.clip(); c.addPath(body); c.setStrokeColor(CGColor(gray: 1, alpha: 0.2)); c.setLineWidth(max(1, unit * 0.14) * 2); c.strokePath(); c.restoreGState()
        return c.makeImage()
    }
    /// 유리를 오려 낼 모양. r은 그림에 담을 자리.
    func mask(_ r: CGRect, scale k: CGFloat = 1) -> CGImage? {
        guard let c = CGContext(data: nil, width: max(1, Int(r.width * k)), height: max(1, Int(r.height * k)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        c.scaleBy(x: k, y: -k); c.translateBy(x: -r.minX, y: -r.maxY)
        c.addPath(body); c.setFillColor(.white); c.fillPath()
        return c.makeImage()
    }
}

extension NoteArt {
    /// 상자가 놓일 자리. 고른 쪽에 다 들어가지 않으면 들어가는 쪽으로 옮긴다. sides를 주면 그 차례로 찾는다.
    func seat(_ tip: NoteTip, _ at: CGPoint, sides: [NoteTip.Side]? = nil) -> (rect: CGRect, side: NoteTip.Side) {
        let u = Self.unit(card), m = Self.margin(card), q = CGPoint(x: min(card.width, max(0, at.x)), y: min(card.height, max(0, at.y)))
        func fit(_ v: CGFloat, _ size: CGFloat, _ all: CGFloat) -> CGFloat { size > all - m * 2 ? (all - size) / 2 : min(all - m - size, max(m, v)) }
        func place(_ s: NoteTip.Side) -> CGRect {
            let g = CGFloat(s == tip.side ? tip.gap : s.near) * u, d = s.tall == tip.side.tall ? CGFloat(tip.slide) * u : 0
            var r = CGRect(origin: .zero, size: box)
            switch s {
            case .above: r.origin = CGPoint(x: q.x + d - box.width / 2, y: q.y - g - box.height)
            case .below: r.origin = CGPoint(x: q.x + d - box.width / 2, y: q.y + g)
            case .right: r.origin = CGPoint(x: q.x + g, y: q.y + d - box.height / 2)
            case .left: r.origin = CGPoint(x: q.x - g - box.width, y: q.y + d - box.height / 2)
            }
            return CGRect(x: fit(r.minX, box.width, card.width).rounded(), y: fit(r.minY, box.height, card.height).rounded(), width: box.width, height: box.height)
        }
        let all = sides ?? [tip.side, tip.side.across] + NoteTip.Side.allCases.filter { $0 != tip.side && $0 != tip.side.across }
        for s in all { let r = place(s); if Self.gap(r, q, s) >= CGFloat(s.clear + 1.1) * u { return (r, s) } }
        return (place(tip.side), tip.side)
    }
    /// 글이 보이는 동안 가리킬 곳이 움직여도 가장 오래 다 들어가는 쪽. 장면마다 따로 고르면 줌이 움직일 때 상자가 튄다.
    func settle(_ tip: NoteTip, _ views: [CGRect]) -> NoteTip {
        guard !tip.own else { return tip }
        let u = Self.unit(card), all = CGRect(origin: .zero, size: card), at = views.map { tip.point($0, card) }.filter { all.contains($0) }
        var best = (tip.side, -1)
        for s in [tip.side, tip.side.across] + NoteTip.Side.allCases.filter({ $0 != tip.side && $0 != tip.side.across }) {
            var t = tip; t.side = s; t.gap = s.near
            // 꼬리가 곧게 닿는 쪽이 먼저다. 화면 끝에 밀려 어긋나면 짧은 선이 옆구리에서 꺾여 나온다.
            let n = at.reduce(0) { sum, q in
                let r = seat(t, q, sides: [s]).rect
                guard Self.gap(r, q, s) >= CGFloat(s.clear + 1.1) * u else { return sum }
                return sum + (shape(r, s, q).far < 0.3 ? 5 : 2)
            }
            if n > best.1 { best = (s, n) }
        }
        guard best.0 != tip.side else { return tip }
        var t = tip; t.side = best.0; t.gap = best.0.near; t.slide = 0
        return t
    }
    static func gap(_ r: CGRect, _ q: CGPoint, _ s: NoteTip.Side) -> CGFloat { switch s { case .above: q.y - r.maxY; case .below: r.minY - q.y; case .right: r.minX - q.x; case .left: q.x - r.maxX } }

    /// 끌어다 놓은 상자의 자리를 가리키는 곳에서 잰 거리로 바꾼다. 가까우면 작은 꼬리로 붙는다.
    func tip(_ old: NoteTip, _ r: CGRect, _ q: CGPoint) -> NoteTip {
        let u = Self.unit(card), s = NoteTip.Side.allCases.max { Self.gap(r, q, $0) - CGFloat($0.clear) * u < Self.gap(r, q, $1) - CGFloat($1.clear) * u }!
        var t = old
        t.side = s; t.gap = Double(Self.gap(r, q, s) / u); t.slide = Double((s.tall ? r.midX - q.x : r.midY - q.y) / u)
        if t.gap < s.near + 1.3 { t.gap = s.near }
        if abs(t.slide) < 1 { t.slide = 0 }
        return t.checked ?? old
    }

    func shape(_ r: CGRect, _ side: NoteTip.Side, _ q: CGPoint) -> NoteShape {
        let u = Self.unit(card), low = font * 0.74, high = min(tall / 2 + pad.height, r.height / 2)
        // 가리키는 곳이 화면 밖이면 상자만 남는다.
        guard CGRect(origin: .zero, size: card).insetBy(dx: -1, dy: -1).contains(q) else { return NoteShape(rect: r, radius: low, body: FaceReader.path(r, low), unit: u) }
        let n: CGVector = switch side { case .above: CGVector(dx: 0, dy: 1); case .below: CGVector(dx: 0, dy: -1); case .right: CGVector(dx: -1, dy: 0); case .left: CGVector(dx: 1, dy: 0) }
        let e = CGPoint(x: q.x - n.dx * CGFloat(side.clear) * u, y: q.y - n.dy * CGFloat(side.clear) * u)
        // 낮은 상자의 옆에서는 곧은 변 안에 들어가게 꼬리를 좁힌다.
        let base = min(u * 2.1, max(u * 0.95, ((side.tall ? r.width : r.height) / 2 - low) * 0.96))
        // 꼬리는 모서리의 둥근 곳에는 붙지 않는다.
        func hold(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { let i = min(low + base, (b - a) / 2); return min(b - i, max(a + i, v)) }
        let foot: CGPoint = side.tall ? CGPoint(x: hold(e.x, r.minX, r.maxX), y: side == .above ? r.maxY : r.minY) : CGPoint(x: side == .left ? r.maxX : r.minX, y: hold(e.y, r.minY, r.maxY))
        let long = max(0, (e.x - foot.x) * n.dx + (e.y - foot.y) * n.dy), off = side.tall ? abs(e.x - foot.x) : abs(e.y - foot.y)
        let far = min(1, max((long / u - 1.75) / 3.6, off / u / 1.6, 0)), radius = low + (high - low) * far
        var out = NoteShape(rect: r, radius: radius, body: FaceReader.path(r, radius), unit: u, far: far)
        let b = base + (u * 0.17 - base) * far, t = CGVector(dx: -n.dy, dy: n.dx)
        if far < 1, long > 0.5 {
            func p(_ from: CGPoint, _ along: CGFloat, _ across: CGFloat) -> CGPoint { CGPoint(x: from.x + n.dx * along + t.dx * across, y: from.y + n.dy * along + t.dy * across) }
            let tail = CGMutablePath(), s = min(1, long / (u * 1.65)), w = min(b, base), round = min(b, u * 0.32)
            tail.move(to: p(foot, -u * 0.5, -w)); tail.addLine(to: p(foot, 0, -w))
            tail.addCurve(to: p(e, -u * 0.13 * s, -round), control1: p(foot, 0, -w * 0.45), control2: p(e, -u * 0.36 * s, -round * 2.4))
            tail.addQuadCurve(to: p(e, -u * 0.13 * s, round), control: p(e, u * 0.12 * s, 0))
            tail.addCurve(to: p(foot, 0, w), control1: p(e, -u * 0.36 * s, round * 2.4), control2: p(foot, 0, w * 0.45))
            tail.addLine(to: p(foot, -u * 0.5, w)); tail.closeSubpath()
            out.body = out.body.union(tail)
        }
        if far > 0.45 {
            // 상자 옆으로 벗어났으면 옆구리에서 나와 부드럽게 휜다.
            var from = foot, way = n
            if off > u * 0.8 { if side.tall { from = CGPoint(x: e.x > r.midX ? r.maxX : r.minX, y: r.midY); way = CGVector(dx: e.x > r.midX ? 1 : -1, dy: 0) } else { from = CGPoint(x: r.midX, y: e.y > r.midY ? r.maxY : r.minY); way = CGVector(dx: 0, dy: e.y > r.midY ? 1 : -1) } }
            let a = abs((e.x - from.x) * way.dx + (e.y - from.y) * way.dy) * 0.6, z = abs((e.x - from.x) * n.dx + (e.y - from.y) * n.dy) * 0.6, l = CGMutablePath()
            l.move(to: from); l.addCurve(to: e, control1: CGPoint(x: from.x + way.dx * a, y: from.y + way.dy * a), control2: CGPoint(x: e.x - n.dx * z, y: e.y - n.dy * z))
            out.line = l; out.dot = e; out.dotSize = u * 0.98 * min(1, max(0, (far - 0.6) / 0.4))
        }
        return out
    }
}
