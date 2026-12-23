import CoreGraphics

/// 번호 표시에서 뻗어 나와 무언가를 가리키는 물방울 모양 꼬리.
extension Mark {
    /// 번호가 들어가는 원이나 사각형의 자리. 꼬리는 빼고 본다.
    var disc: CGRect { CGRect(x: start.x - counterRadius, y: start.y - counterRadius, width: counterRadius * 2, height: counterRadius * 2) }
    /// 끝이 이보다 가까우면 꼬리 없이 반듯하게 그린다.
    private var tailReach: CGFloat { counterRadius * 1.35 }
    var hasTail: Bool { tool == .counter && hypot(tail.x, tail.y) > tailReach }
    /// 흰 테두리가 바깥으로 나가는 두께.
    var rimWidth: CGFloat { tool == .counter && rim ? width * 0.45 : 0 }
    /// 거의 흰 번호에는 흰 테두리가 보이지 않으므로 어두운 테두리를 두른다.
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
}
