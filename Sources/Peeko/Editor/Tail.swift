import CoreGraphics

/// 번호와 글 상자에서 뻗어 나와 무언가를 가리키는 물방울 모양 꼬리.
extension Mark {
    /// 번호가 들어가는 원이나 사각형의 자리. 꼬리는 빼고 본다.
    var disc: CGRect { CGRect(x: start.x - counterRadius, y: start.y - counterRadius, width: counterRadius * 2, height: counterRadius * 2) }
    /// 끝이 이보다 가까우면 꼬리 없이 반듯하게 그린다.
    private var tailReach: CGFloat { counterRadius * 1.35 }
    var hasTail: Bool {
        if tool == .text { return isBox && tail != .zero && !textBox.insetBy(dx: -fontSize * 0.3, dy: -fontSize * 0.3).contains(tip) }
        return tool == .counter && hypot(tail.x, tail.y) > tailReach
    }
    var isBox: Bool { tool == .text && (style == 2 || style == 4) }
    /// 꼬리와 흰 테두리를 달 수 있는 모양인지.
    var isBadge: Bool { tool == .counter || isBox }
    /// 꼬리를 뺀 몸통.
    var body: CGRect { tool == .text ? textBox : disc }
    /// i번째 손잡이가 꼬리 끝인지.
    func isTail(_ i: Int) -> Bool { tool == .counter || tool == .text && i == Self.textTail }
    /// 글의 손잡이 가운데 꼬리의 순서.
    static let textTail = 6
    /// 흰 테두리가 바깥으로 나가는 두께.
    var rimWidth: CGFloat { rim && isBadge ? width * 0.45 : 0 }
    /// 거의 흰 표시에는 흰 테두리가 보이지 않으므로 어두운 테두리를 두른다.
    var rimColor: CGColor {
        let c = color.components ?? [], pale = c.count >= 3 && min(c[0], c[1], c[2]) > 0.9
        return pale ? Self.contrast(color) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }
    /// 꼬리의 끝. 표시를 옮기면 함께 움직인다.
    var tip: CGPoint { CGPoint(x: start.x + tail.x, y: start.y + tail.y) }
    /// 꼬리 끝을 이 점에 둔다. 몸통 가까이면 꼬리를 없앤다.
    mutating func point(to p: CGPoint) {
        tail = CGPoint(x: p.x - start.x, y: p.y - start.y)
        if !hasTail { tail = .zero }
    }
    /// 꼬리까지 이은 둘레. inset만큼 안쪽으로 줄인다.
    func counterPath(inset: CGFloat = 0) -> CGPath {
        let b = disc.insetBy(dx: inset, dy: inset), r = b.width / 2, square = style == 2
        guard hasTail, r > 0 else {
            return square ? CGPath(roundedRect: b, cornerWidth: b.width * 0.26, cornerHeight: b.width * 0.26, transform: nil) : CGPath(ellipseIn: b, transform: nil)
        }
        let angle = atan2(tail.y, tail.x), u = CGPoint(x: cos(angle), y: sin(angle)), length = hypot(tail.x, tail.y) - inset
        /// 꼬리 방향으로 a, 그 왼쪽으로 b만큼 간 점.
        func at(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: start.x + u.x * a - u.y * b, y: start.y + u.y * a + u.x * b) }
        /// 가운데에서 t 방향으로 본 둘레의 점.
        func edge(_ t: CGFloat) -> CGPoint {
            let c = cos(t), s = sin(t)
            var k = r
            if square {
                let o = r * 0.48, x = abs(c), y = abs(s)   // 모서리 반지름은 반듯할 때와 같은 0.52r
                k = r / max(x, y)
                if min(x, y) * k > o { let d = (x + y) * o; k = d + max(0, d * d - 2 * o * o + (r - o) * (r - o)).squareRoot() }
            }
            return CGPoint(x: start.x + c * k, y: start.y + s * k)
        }
        /// 둘레를 따라 꼬리 쪽으로 k만큼 이어 간 점. 몸통과 꼬리가 꺾이지 않고 이어지게 한다.
        func along(_ t: CGFloat, _ way: CGFloat, _ k: CGFloat) -> CGPoint {
            let p = edge(t), q = edge(t + way * 0.01), l = max(0.0001, hypot(q.x - p.x, q.y - p.y))
            return CGPoint(x: p.x + (q.x - p.x) / l * k, y: p.y + (q.y - p.y) / l * k)
        }
        let open: CGFloat = 50 * .pi / 180, gap = max(0, length - r), w = r * 0.07
        let lead = min(r * 0.62, r * 0.3 + gap * 0.3), slim = min(gap * 0.55, r * 1.5)
        let path = CGMutablePath()
        path.move(to: edge(angle + open))
        for i in 1...160 { path.addLine(to: edge(angle + open + (2 * .pi - open * 2) * CGFloat(i) / 160)) }
        path.addCurve(to: at(length - w, -w), control1: along(angle - open, 1, lead), control2: at(length - slim, -w * 1.5))
        path.addQuadCurve(to: at(length - w, w), control: at(length + w, 0))
        path.addCurve(to: edge(angle + open), control1: at(length - slim, w * 1.5), control2: along(angle + open, -1, lead))
        path.closeSubpath()
        return path
    }

    private func boxCorner(_ b: CGRect) -> CGFloat { min(fontSize * 0.28, b.height / 2, b.width / 2) }
    /// 꼬리가 나오는 자리를 둘레를 따라 잰 거리와, 그 양옆으로 벌어지는 폭.
    private func boxRoot(_ e: Edge) -> (at: CGFloat, base: CGFloat) {
        let b = e.rect, c = e.corner, dx = tip.x - b.midX, dy = tip.y - b.midY, w = b.width / 2 - c, h = b.height / 2 - c
        func spread(_ half: CGFloat) -> CGFloat { min(fontSize * 0.72, half) }
        func held(_ v: CGFloat, _ half: CGFloat) -> CGFloat { let l = max(0, half - spread(half)); return max(-l, min(l, v)) }
        let flat = e.on(x: held(dx, w), top: dy > 0), side = e.on(y: held(dy, h), right: dx > 0)
        // 대각선 쪽에서는 한 변에서 다른 변으로 모서리를 돌아 이어서 옮겨 간다.
        let over = max(0, abs(dx) - b.width / 2), up = max(0, abs(dy) - b.height / 2)
        let raw = max(0, min(1, (atan2(over * 0.7, up) * 180 / .pi - 30) / 30)), t = raw * raw * (3 - 2 * raw)
        var gap = (side - flat).truncatingRemainder(dividingBy: e.length)
        if gap > e.length / 2 { gap -= e.length } else if gap < -e.length / 2 { gap += e.length }
        return (flat + gap * t, spread(w) + (spread(h) - spread(w)) * t)
    }
    /// 꼬리가 몸통에서 나오는 곳.
    var tailRoot: CGPoint {
        guard isBox else { return start }
        let b = textBox, e = Edge(rect: b, corner: boxCorner(b))
        return e.point(boxRoot(e).at).at
    }
    /// 글 상자의 둘레. 꼬리가 있으면 가까운 변에서 매끈하게 이어진다.
    var boxPath: CGPath {
        let b = textBox, c = boxCorner(b)
        guard hasTail else { return CGPath(roundedRect: b, cornerWidth: c, cornerHeight: c, transform: nil) }
        let e = Edge(rect: b, corner: c), r = boxRoot(e), root = e.point(r.at).at
        let length = max(0.001, hypot(tip.x - root.x, tip.y - root.y)), u = CGPoint(x: (tip.x - root.x) / length, y: (tip.y - root.y) / length)
        /// 꼬리 끝에서 k만큼 물러나 왼쪽으로 w만큼 간 점.
        func back(_ k: CGFloat, _ w: CGFloat) -> CGPoint { CGPoint(x: tip.x - u.x * k - u.y * w, y: tip.y - u.y * k + u.x * w) }
        let q = fontSize * 0.055, lead = r.base * 0.55, slim = min(length * 0.62, fontSize * 2.2)
        let first = e.point(r.at + r.base), last = e.point(r.at - r.base)
        let path = CGMutablePath()
        path.move(to: first.at)
        for s in e.stops(from: r.at + r.base, to: r.at - r.base + e.length) { path.addLine(to: e.point(s).at) }
        path.addLine(to: last.at)
        path.addCurve(to: back(q, -q), control1: CGPoint(x: last.at.x + last.way.x * lead, y: last.at.y + last.way.y * lead), control2: back(slim, -q * 3.4))
        path.addQuadCurve(to: back(q, q), control: back(-q, 0))
        path.addCurve(to: first.at, control1: back(slim, q * 3.4), control2: CGPoint(x: first.at.x - first.way.x * lead, y: first.at.y - first.way.y * lead))
        path.closeSubpath()
        return path
    }
    /// 모서리가 둥근 상자의 둘레를 오른쪽 변의 아래 끝에서 시계 반대 방향으로 잰다.
    struct Edge {
        let rect: CGRect, corner: CGFloat
        private var w: CGFloat { rect.width - corner * 2 }
        private var h: CGFloat { rect.height - corner * 2 }
        private var arc: CGFloat { corner * .pi / 2 }
        var length: CGFloat { (w + h) * 2 + arc * 4 }
        /// 위나 아래 변에서 가운데로부터 x만큼 간 자리.
        func on(x: CGFloat, top: Bool) -> CGFloat { top ? h + arc + w / 2 - x : h * 2 + w + arc * 3 + w / 2 + x }
        /// 오른쪽이나 왼쪽 변에서 가운데로부터 y만큼 간 자리.
        func on(y: CGFloat, right: Bool) -> CGFloat { right ? h / 2 + y : h + w + arc * 2 + h / 2 - y }
        /// 거리 s에 있는 점과 나아가는 방향.
        func point(_ s: CGFloat) -> (at: CGPoint, way: CGPoint) {
            var s = s.truncatingRemainder(dividingBy: length); if s < 0 { s += length }
            // 오른쪽, 위, 왼쪽, 아래 변과 그 끝의 모서리를 차례로 지난다.
            let sides: [(CGFloat, CGPoint, CGPoint)] = [
                (h, CGPoint(x: rect.maxX, y: rect.minY + corner), CGPoint(x: 0, y: 1)), (w, CGPoint(x: rect.maxX - corner, y: rect.maxY), CGPoint(x: -1, y: 0)),
                (h, CGPoint(x: rect.minX, y: rect.maxY - corner), CGPoint(x: 0, y: -1)), (w, CGPoint(x: rect.minX + corner, y: rect.minY), CGPoint(x: 1, y: 0))]
            for (long, from, d) in sides {
                if s <= long { return (CGPoint(x: from.x + d.x * s, y: from.y + d.y * s), d) }
                s -= long
                if s <= arc, corner > 0 {
                    // 바깥 방향 n에서 d 쪽으로 도는 사분원
                    let t = s / corner, n = CGPoint(x: d.y, y: -d.x), end = CGPoint(x: from.x + d.x * long - n.x * corner, y: from.y + d.y * long - n.y * corner)
                    return (CGPoint(x: end.x + (n.x * cos(t) + d.x * sin(t)) * corner, y: end.y + (n.y * cos(t) + d.y * sin(t)) * corner), CGPoint(x: d.x * cos(t) - n.x * sin(t), y: d.y * cos(t) - n.y * sin(t)))
                }
                s -= arc
            }
            return (sides[0].1, sides[0].2)
        }
        /// 두 거리 사이에서 선이 꺾이거나 휘는 자리. 곧은 변은 양 끝만 있으면 된다.
        func stops(from a: CGFloat, to b: CGFloat) -> [CGFloat] {
            var all: [CGFloat] = [], s: CGFloat = 0
            for long in [h, w, h, w] { s += long; for i in 0...16 { all.append(s + arc * CGFloat(i) / 16) }; s += arc }
            return (-1...2).flatMap { k in all.map { $0 + length * CGFloat(k) } }.filter { $0 > a && $0 < b }
        }
    }
    /// 꼬리까지 이은 둘레.
    var badgePath: CGPath { isBox ? boxPath : counterPath() }
}
