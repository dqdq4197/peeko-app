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
    var isBox: Bool { tool == .text && style == 2 }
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

    /// 꼬리가 나오는 변과 그 자리. out은 바깥쪽, side는 변을 따라가는 방향이고 root는 변 위에서 가운데로부터의 거리다.
    private func boxRoot(_ b: CGRect, _ corner: CGFloat) -> (out: CGPoint, side: CGPoint, half: CGFloat, reach: CGFloat, base: CGFloat, root: CGFloat) {
        let dx = tip.x - b.midX, dy = tip.y - b.midY, over = max(0, abs(dx) - b.width / 2), up = max(0, abs(dy) - b.height / 2)
        let flat = up >= over * 0.7
        let out = flat ? CGPoint(x: 0, y: dy < 0 ? -1 : 1) : CGPoint(x: dx < 0 ? -1 : 1, y: 0), side = CGPoint(x: abs(out.y), y: abs(out.x))
        let half = (flat ? b.width : b.height) / 2, base = min(fontSize * 0.72, half - corner), limit = max(0, half - corner - base)
        return (out, side, half, (flat ? b.height : b.width) / 2, base, max(-limit, min(limit, flat ? dx : dy)))
    }
    /// 꼬리가 몸통에서 나오는 곳.
    var tailRoot: CGPoint {
        guard isBox else { return start }
        let b = textBox, r = boxRoot(b, boxCorner(b))
        return CGPoint(x: b.midX + r.side.x * r.root + r.out.x * r.reach, y: b.midY + r.side.y * r.root + r.out.y * r.reach)
    }
    private func boxCorner(_ b: CGRect) -> CGFloat { min(fontSize * 0.28, b.height / 2, b.width / 2) }
    /// 글 상자의 둘레. 꼬리가 있으면 가까운 변에서 매끈하게 이어진다.
    var boxPath: CGPath {
        let b = textBox, c = boxCorner(b)
        guard hasTail else { return CGPath(roundedRect: b, cornerWidth: c, cornerHeight: c, transform: nil) }
        let s = boxRoot(b, c), h = s.half, v = s.reach
        /// 변을 따라 a, 바깥으로 o만큼 간 점.
        func at(_ a: CGFloat, _ o: CGFloat) -> CGPoint { CGPoint(x: b.midX + s.side.x * a + s.out.x * o, y: b.midY + s.side.y * a + s.out.y * o) }
        let tx = (tip.x - b.midX) * s.side.x + (tip.y - b.midY) * s.side.y, ty = (tip.x - b.midX) * s.out.x + (tip.y - b.midY) * s.out.y
        let length = max(0.001, hypot(tx - s.root, ty - v)), ux = (tx - s.root) / length, uy = (ty - v) / length
        /// 꼬리 끝에서 k만큼 물러나 옆으로 w만큼 간 점. w가 양수면 변의 앞쪽이다.
        func back(_ k: CGFloat, _ w: CGFloat) -> CGPoint { at(tx - ux * k + uy * w, ty - uy * k - ux * w) }
        let q = fontSize * 0.055, lead = s.base * 0.55, slim = min(length * 0.62, fontSize * 2.2)
        let path = CGMutablePath()
        path.move(to: at(0, -v))
        path.addArc(tangent1End: at(h, -v), tangent2End: at(h, v), radius: c)
        path.addArc(tangent1End: at(h, v), tangent2End: at(-h, v), radius: c)
        path.addLine(to: at(s.root + s.base, v))
        path.addCurve(to: back(q, q), control1: at(s.root + s.base - lead, v), control2: back(slim, q * 3.4))
        path.addQuadCurve(to: back(q, -q), control: back(-q, 0))
        path.addCurve(to: at(s.root - s.base, v), control1: back(slim, -q * 3.4), control2: at(s.root - s.base + lead, v))
        path.addArc(tangent1End: at(-h, v), tangent2End: at(-h, -v), radius: c)
        path.addArc(tangent1End: at(-h, -v), tangent2End: at(h, -v), radius: c)
        path.closeSubpath()
        return path
    }
    /// 꼬리까지 이은 둘레.
    var badgePath: CGPath { isBox ? boxPath : counterPath() }
}
