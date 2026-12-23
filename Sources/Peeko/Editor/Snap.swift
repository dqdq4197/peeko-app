import CoreGraphics

/// 표시를 옮기거나 크기를 바꿀 때 다른 표시와 이미지의 가장자리, 가운데에 맞춘다.
struct Snap {
    var xs: [CGFloat], ys: [CGFloat]
    /// 이 거리 안에 들어오면 붙는다. 이미지 좌표 기준.
    var reach: CGFloat

    struct Guides: Equatable { var x: CGFloat?; var y: CGFloat? }

    init(to rects: [CGRect], reach: CGFloat) {
        xs = rects.flatMap { [$0.minX, $0.midX, $0.maxX] }
        ys = rects.flatMap { [$0.minY, $0.midY, $0.maxY] }
        self.reach = reach
    }

    /// 후보 가운데 가장 가까운 선까지의 거리와 그 선.
    private func nearest(_ values: [CGFloat], _ lines: [CGFloat]) -> (shift: CGFloat, line: CGFloat)? {
        var best: (shift: CGFloat, line: CGFloat)?
        for v in values { for l in lines where abs(l - v) <= reach && abs(l - v) < abs(best?.shift ?? .infinity) { best = (l - v, l) } }
        return best
    }
    func move(_ r: CGRect) -> (dx: CGFloat, dy: CGFloat, guides: Guides) {
        let x = nearest([r.minX, r.midX, r.maxX], xs), y = nearest([r.minY, r.midY, r.maxY], ys)
        return (x?.shift ?? 0, y?.shift ?? 0, Guides(x: x?.line, y: y?.line))
    }
    func point(_ p: CGPoint) -> (point: CGPoint, guides: Guides) {
        let x = nearest([p.x], xs), y = nearest([p.y], ys)
        return (CGPoint(x: x?.line ?? p.x, y: y?.line ?? p.y), Guides(x: x?.line, y: y?.line))
    }
}
