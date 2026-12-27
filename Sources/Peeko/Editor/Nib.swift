import AppKit

/// 붓펜의 굵기. 천천히 그으면 굵고 빠르게 그으면 가늘다. 필압이 있는 태블릿에서는 누르는 힘을 따른다.
enum Nib {
    /// 고른 굵기에 대한 배율. 가장 가늘 때와 굵을 때.
    static let thin: CGFloat = 0.35, thick: CGFloat = 1.6, first: CGFloat = 0.8
    /// 화면에서 잰 빠르기(pt/초)로 다음 굵기를 정한다. 손이 떨려도 울퉁불퉁하지 않게 조금 늦게 따라간다.
    static func next(_ last: CGFloat, speed: CGFloat, pressure: CGFloat? = nil, after dt: CGFloat) -> CGFloat {
        let u = pressure ?? 1 - min(1, max(0, (speed - 80) / 1400)).squareRoot()
        let aim = thin + (thick - thin) * min(1, max(0, u))
        return ((last + (aim - last) * (1 - exp(-min(0.1, max(0, dt)) / 0.09))) * 100).rounded() / 100
    }
}

extension Mark {
    var isBrush: Bool { tool == .pen && style == 1 }
    var isMarker: Bool { tool == .pen && style == 2 }
    /// 그림자를 넣을 수 있는지. 비치는 마커 아래로 그림자가 보이면 탁해진다.
    var canShadow: Bool { tool.hasShadow && !isMarker }

    /// 붓펜 자국의 윤곽. 펜과 같은 곡선을 따라가며 굵기만 바뀐다. 시작은 살짝, 끝은 길게 가늘어진다.
    var brushPath: CGPath {
        let out = CGMutablePath()
        guard points.count > 1 else { return out }
        let w = weights.count == points.count ? weights : [CGFloat](repeating: 1, count: points.count)
        var line: [(p: CGPoint, w: CGFloat, s: CGFloat)] = [(points[0], w[0], 0)]
        func add(_ p: CGPoint, _ v: CGFloat) {
            let d = hypot(p.x - line.last!.p.x, p.y - line.last!.p.y)
            if d > 0.05 { line.append((p, v, line.last!.s + d)) }
        }
        let step = min(2, max(0.4, width * 0.2))
        for i in points.indices.dropFirst().dropLast() {
            let from = i == 1 ? points[0] : middle(points[i - 1], points[i]), c = points[i], to = middle(c, points[i + 1])
            let a = i == 1 ? w[0] : (w[i - 1] + w[i]) / 2, b = (w[i] + w[i + 1]) / 2
            let n = max(1, Int(((hypot(c.x - from.x, c.y - from.y) + hypot(to.x - c.x, to.y - c.y)) / step).rounded(.up)))
            for j in 1...n {
                let t = CGFloat(j) / CGFloat(n), u = 1 - t
                add(CGPoint(x: u * u * from.x + 2 * u * t * c.x + t * t * to.x, y: u * u * from.y + 2 * u * t * c.y + t * t * to.y), a + (b - a) * t)
            }
        }
        // 끝이 가늘어지는 모양이 나오게 마지막 토막도 나눈다.
        let from = line.last!.p, to = points.last!, n = max(1, Int((hypot(to.x - from.x, to.y - from.y) / step).rounded(.up)))
        for j in 1...n { let t = CGFloat(j) / CGFloat(n); add(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), w.last!) }
        guard line.count > 1 else { return out }

        let all = line.last!.s, open = min(width * 2, all * 0.25), close = min(width * 6, all * 0.4)
        let half = line.map { q -> CGFloat in
            let a = min(1, q.s / open), b = min(1, (all - q.s) / close)
            return max(0.15, width / 2 * q.w * (0.35 + 0.65 * a * (2 - a)) * (0.12 + 0.88 * b * (2 - b)))
        }
        func way(_ i: Int) -> CGPoint {
            let a = line[max(0, i - 1)].p, b = line[min(line.count - 1, i + 1)].p, d = max(0.001, hypot(b.x - a.x, b.y - a.y))
            return CGPoint(x: (b.x - a.x) / d, y: (b.y - a.y) / d)
        }
        func side(_ i: Int, _ k: CGFloat) -> CGPoint { let d = way(i); return CGPoint(x: line[i].p.x - d.y * half[i] * k, y: line[i].p.y + d.x * half[i] * k) }
        // 이웃한 조각이 변을 나눠 갖는 띠. 스스로 겹치는 곳이 뚫리지 않게 도는 방향을 모두 맞춘다.
        for i in 0..<line.count - 1 {
            var q = [side(i, 1), side(i + 1, 1), side(i + 1, -1), side(i, -1)]
            let turn = zip(q, q[1...] + [q[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            if turn < 0 { q.reverse() }
            out.addLines(between: q); out.closeSubpath()
        }
        // 양 끝과 급히 꺾인 곳은 둥글게 메운다.
        for i in line.indices {
            let sharp = i == 0 || i == line.count - 1 || { let a = line[i - 1].p, b = line[i].p, c = line[i + 1].p
                return (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y) < 0.9 * hypot(b.x - a.x, b.y - a.y) * hypot(c.x - b.x, c.y - b.y) }()
            if sharp { out.addEllipse(in: CGRect(x: line[i].p.x - half[i], y: line[i].p.y - half[i], width: half[i] * 2, height: half[i] * 2)) }
        }
        return out
    }
    private func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
}
