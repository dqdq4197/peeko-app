import AppKit

/// 손으로 그은 선에서 알아본 반듯한 모양. 선, 화살표, 사각형, 타원만 알아본다. 애매하면 바꾸지 않는다.
struct Neat {
    /// 바뀔 표시. 그은 것과 같은 표시라 이름표가 같다.
    var mark: Mark
    /// 그은 점마다 옮겨 갈 자리.
    var places: [CGPoint]

    /// unit은 화면 1pt에 드는 이미지 픽셀. 손떨림의 크기는 화면에서 재야 한다.
    static func find(_ m: Mark, unit: CGFloat) -> Neat? {
        guard m.isStroke, m.points.count > 4 else { return nil }
        let p = even(m.points, 96), box = frame(p), size = hypot(box.width, box.height), all = length(p)
        guard size >= 28 * unit, let a = p.first, let b = p.last else { return nil }
        if far(a, b) < min(all * 0.2, size * 0.4) { return closed(m, p, box) }
        // 마커와 형광펜은 재질을 지켜야 해서 촉이 있는 화살표로 바꾸지 않는다.
        if m.tool == .pen, !m.isMarker, let n = arrow(m, p, unit, size) { return n }
        guard all < far(a, b) * 1.12, bulge(p[...]) < far(a, b) * 0.06 else { return nil }
        var out = m
        out.start = a; out.end = level(a, b)
        let s = out.start, e = out.end
        if m.tool == .pen, !m.isMarker { out.become(.line) } else { out.points = [s, mix(s, e, 0.5), e]; out.weights = [] }
        return Neat(mark: out, places: shares(m.points).map { mix(s, e, $0) })
    }

    // MARK: 화살표

    /// 한 번에 그은 화살표. 끝에서 되돌아 촉의 두 날개를 그린 것이다.
    private static func arrow(_ m: Mark, _ p: [CGPoint], _ unit: CGFloat, _ size: CGFloat) -> Neat? {
        let c = corners(p, max(3 * unit, size * 0.045))
        guard c.count > 2, let k = (1..<c.count - 1).first(where: { i in
            let a = p[c[i - 1]], b = p[c[i]], d = p[c[i + 1]]
            return (b.x - a.x) * (d.x - b.x) + (b.y - a.y) * (d.y - b.y) < -0.17 * far(a, b) * far(b, d)
        }) else { return nil }
        let at = c[k], shaft = p[0...at], tip = p[at], long = length(Array(shaft)), rest = length(Array(p[at...]))
        guard at > 4, rest > long * 0.12, rest < long * 1.9 else { return nil }
        // 촉은 화살대 끝이 향하는 쪽의 양옆으로, 뒤를 향해 벌어져야 한다.
        let back = p[Int(Double(at) * 0.75)], d = far(back, tip), ux = (tip.x - back.x) / d, uy = (tip.y - back.y) / d
        var left: CGFloat = 0, right: CGFloat = 0
        for q in p[at...] {
            let x = (q.x - tip.x) * ux + (q.y - tip.y) * uy, y = (q.y - tip.y) * ux - (q.x - tip.x) * uy
            guard x < long * 0.08, hypot(x, y) < long * 0.75 else { return nil }
            left = max(left, y); right = max(right, -y)
        }
        guard min(left, right) > max(long * 0.05, 2 * unit) else { return nil }
        var out = m
        out.start = p[0]; out.end = tip; out.become(.arrow)
        let chord = far(p[0], tip)
        guard chord > long * 0.6 else { return nil }
        if bulge(shaft) < chord * 0.07 { out.end = level(p[0], tip) } else {
            out.style = 1
            out.bendTo(even(Array(shaft), 3)[1])
            let curve = (0...48).map { out.along(CGFloat($0) / 48) }
            guard shaft.allSatisfy({ q in curve.map { far($0, q) }.min()! < chord * 0.07 }) else { return nil }
        }
        // 화살대는 선을 따라, 날개는 촉으로 모인다.
        let cut = long / (long + rest), e = out.end, prev = out.along(0.9), angle = atan2(e.y - prev.y, e.x - prev.x), head = min(m.width * 4.5, chord)
        let wings = [0.45, -0.45].map { CGPoint(x: e.x - cos(angle + $0) * head, y: e.y - sin(angle + $0) * head) }
        let places = zip(m.points, shares(m.points)).map { q, s in
            s <= cut ? out.along(s / cut) : wings.map { near(q, e, $0) }.min { far($0, q) < far($1, q) }!
        }
        return Neat(mark: out, places: places)
    }

    // MARK: 사각형과 타원

    private static func closed(_ m: Mark, _ p: [CGPoint], _ box: CGRect) -> Neat? {
        let a = box.width / 2, b = box.height / 2, c = CGPoint(x: box.midX, y: box.midY)
        guard min(a, b) > max(a, b) * 0.12, (3.9...9.5).contains(abs(turning(even(p, 32)))) else { return nil }
        let q = p.map { CGPoint(x: ($0.x - c.x) / a, y: ($0.y - c.y) / b) }, r = q.map { hypot($0.x, $0.y) }
        let mean = r.reduce(0, +) / CGFloat(r.count), spread = (r.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / CGFloat(r.count)).squareRoot() / mean
        /// 네 모서리가 얼마나 비었는지. 사각형은 0, 타원은 0.41에 가깝다.
        let empty = [(-1, -1), (1, -1), (1, 1), (-1, 1)].map { x, y in q.map { hypot($0.x - x, $0.y - y) }.min()! }
        let gap = empty.reduce(0, +) / 4
        var out = m
        if gap < 0.23, empty.max()! < 0.42 {
            // 변마다 그은 자리의 가운데를 지난다.
            func side(_ on: (CGPoint) -> CGFloat, _ value: (CGPoint) -> CGFloat, _ edge: CGFloat) -> CGFloat {
                let near = zip(p, q).filter { on($0.1) > 0.8 && on($0.1) >= max(abs($0.1.x), abs($0.1.y)) - 0.001 }.map { value($0.0) }
                return near.isEmpty ? edge : near.reduce(0, +) / CGFloat(near.count)
            }
            guard q.map({ 1 - max(abs($0.x), abs($0.y)) }).reduce(0, +) / CGFloat(q.count) < 0.13 else { return nil }
            var x = (side({ -$0.x }, { $0.x }, box.minX), side({ $0.x }, { $0.x }, box.maxX)), y = (side({ -$0.y }, { $0.y }, box.minY), side({ $0.y }, { $0.y }, box.maxY))
            alike(&x, &y)
            out.start = CGPoint(x: x.0, y: y.0); out.end = CGPoint(x: x.1, y: y.1)
        } else if (0.23...0.56).contains(gap), spread < 0.15 {
            var x = (c.x - a * mean, c.x + a * mean), y = (c.y - b * mean, c.y + b * mean)
            alike(&x, &y)
            out.start = CGPoint(x: x.0, y: y.0); out.end = CGPoint(x: x.1, y: y.1)
        } else { return nil }
        let square = gap < 0.23, f = out.rect
        func place(_ q: CGPoint) -> CGPoint {
            if square { return [(f.minX, f.minY, f.maxX, f.minY), (f.maxX, f.minY, f.maxX, f.maxY), (f.maxX, f.maxY, f.minX, f.maxY), (f.minX, f.maxY, f.minX, f.minY)]
                .map { near(q, CGPoint(x: $0.0, y: $0.1), CGPoint(x: $0.2, y: $0.3)) }.min { far($0, q) < far($1, q) }! }
            let t = atan2((q.y - f.midY) / f.height, (q.x - f.midX) / f.width)
            return CGPoint(x: f.midX + f.width / 2 * cos(t), y: f.midY + f.height / 2 * sin(t))
        }
        if m.tool == .pen, !m.isMarker { out.become(square ? .rect : .ellipse) } else {
            // 이은 자리가 모서리에 오지 않게 아랫변 가운데에서 시작해 조금 겹친다.
            out.points = (0...100).map { i in
                let t = CGFloat(i % 96) / 96 * 2 * .pi - .pi / 2
                if !square { return CGPoint(x: f.midX + f.width / 2 * cos(t), y: f.midY + f.height / 2 * sin(t)) }
                let s = CGFloat(i % 96) / 24, k = Int(s + 0.5) % 4, u = s + 0.5 - (s + 0.5).rounded(.down)
                return [CGPoint(x: f.minX + f.width * u, y: f.minY), CGPoint(x: f.maxX, y: f.minY + f.height * u), CGPoint(x: f.maxX - f.width * u, y: f.maxY), CGPoint(x: f.minX, y: f.maxY - f.height * u)][k]
            }
            out.weights = []; out.start = out.points[0]; out.end = out.points.last!
        }
        return Neat(mark: out, places: m.points.map(place))
    }
    /// 가로와 세로가 비슷하면 정사각형과 원으로 맞춘다.
    private static func alike(_ x: inout (CGFloat, CGFloat), _ y: inout (CGFloat, CGFloat)) {
        let w = x.1 - x.0, h = y.1 - y.0
        guard abs(w - h) < max(w, h) * 0.12 else { return }
        let s = (w + h) / 4, cx = (x.0 + x.1) / 2, cy = (y.0 + y.1) / 2
        x = (cx - s, cx + s); y = (cy - s, cy + s)
    }

    // MARK: 셈

    private static func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
    private static func length(_ p: [CGPoint]) -> CGFloat { zip(p, p.dropFirst()).reduce(0) { $0 + far($1.0, $1.1) } }
    private static func frame(_ p: [CGPoint]) -> CGRect { p.reduce(CGRect(origin: p[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } }
    /// 거의 가로나 세로면 똑바로 맞춘다.
    private static func level(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let x = abs(b.x - a.x), y = abs(b.y - a.y)
        return y < x * 0.06 ? CGPoint(x: b.x, y: a.y) : x < y * 0.06 ? CGPoint(x: a.x, y: b.y) : b
    }
    private static func near(_ q: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy
        return l == 0 ? a : mix(a, b, max(0, min(1, ((q.x - a.x) * dx + (q.y - a.y) * dy) / l)))
    }
    /// 양 끝을 이은 줄에서 가장 멀리 벗어난 거리.
    private static func bulge(_ p: ArraySlice<CGPoint>) -> CGFloat { let a = p.first!, b = p.last!; return p.map { far($0, near($0, a, b)) }.max()! }
    /// 점마다 처음부터 간 길이의 비율.
    private static func shares(_ p: [CGPoint]) -> [CGFloat] {
        var s: [CGFloat] = [0]
        for i in 1..<p.count { s.append(s[i - 1] + far(p[i - 1], p[i])) }
        return s.map { $0 / max(0.001, s.last!) }
    }
    /// 같은 간격으로 n개. 천천히 그은 곳에 점이 몰려도 고르게 본다.
    private static func even(_ p: [CGPoint], _ n: Int) -> [CGPoint] {
        let s = shares(p)
        var i = 1
        return (0..<n).map { k in
            let t = CGFloat(k) / CGFloat(n - 1)
            while i < p.count - 1, s[i] < t { i += 1 }
            return mix(p[i - 1], p[i], s[i] > s[i - 1] ? min(1, max(0, (t - s[i - 1]) / (s[i] - s[i - 1]))) : 0)
        }
    }
    private static func turning(_ p: [CGPoint]) -> CGFloat {
        zip(zip(p, p.dropFirst()), p.dropFirst(2)).reduce(0) { sum, t in
            let ((a, b), c) = t, x = b.x - a.x, y = b.y - a.y, u = c.x - b.x, v = c.y - b.y
            return sum + atan2(x * v - y * u, x * u + y * v)
        }
    }
    /// 꺾인 곳의 번호. 양 끝을 이은 줄에서 slack보다 벗어난 곳을 거듭 나눈다.
    private static func corners(_ p: [CGPoint], _ slack: CGFloat) -> [Int] {
        func split(_ a: Int, _ b: Int) -> [Int] {
            guard b - a > 1 else { return [] }
            let far = (a + 1..<b).map { ($0, Neat.far(p[$0], near(p[$0], p[a], p[b]))) }.max { $0.1 < $1.1 }!
            return far.1 <= slack ? [] : split(a, far.0) + [far.0] + split(far.0, b)
        }
        return [0] + split(0, p.count - 1) + [p.count - 1]
    }
}

private extension Mark {
    /// 색과 굵기는 두고 도형으로 바꾼다.
    mutating func become(_ t: Tool) { tool = t; style = 0; points = []; weights = []; filled = false; sheer = false; dash = false }
}
