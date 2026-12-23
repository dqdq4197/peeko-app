import AppKit

/// 녹화하거나 스크롤 캡처하는 영역의 네 모서리 표시. 영역 바깥에 그리고 마우스를 통과시킨다.
@MainActor
final class AreaMarks {
    enum State {
        case waiting, active, paused
        /// 더 담을 수 없다.
        case full
        var color: CGColor {
            switch self {
            case .waiting: CGColor(gray: 1, alpha: 0.95)
            case .active: CGColor(srgbRed: 0.95, green: 0.36, blue: 0.33, alpha: 1)
            case .paused: CGColor(gray: 1, alpha: 0.5)
            case .full: CGColor(srgbRed: 1, green: 0.72, blue: 0.3, alpha: 1)
            }
        }
        /// 영역에서 떨어진 거리. 시작하면 영역 쪽으로 살짝 조여든다.
        var gap: CGFloat { self == .waiting ? 9 : 5 }
    }
    private(set) var state = State.waiting
    let panel: KeyPanel?
    private let shape = CAShapeLayer()
    private let rect: CGRect
    /// 표시가 다른 모니터로 넘어가지 않게 하는 한계.
    private let limit: CGRect

    init(_ rect: CGRect, limit: CGRect? = nil) {
        let screen = limit ?? NSScreen.screens.first { $0.frame.intersects(rect) }?.frame ?? .infinite
        self.rect = rect
        self.limit = screen.isInfinite ? rect.insetBy(dx: -40, dy: -40) : screen.insetBy(dx: 2, dy: 2)
        // 화면 전체라면 둘레에 그릴 자리가 없다.
        guard !rect.contains(screen) else { panel = nil; return }
        let p = KeyPanel.overlay(frame: rect.insetBy(dx: -24, dy: -24), level: .statusBar)
        p.ignoresMouseEvents = true
        let v = NSView()
        v.wantsLayer = true
        p.contentView = v
        panel = p
        shape.frame = CGRect(origin: .zero, size: p.frame.size)
        shape.contentsScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        shape.fillColor = nil
        shape.lineWidth = 2.5
        shape.lineCap = .round
        // 밝은 화면에서도 흰 선이 보이게 한다.
        shape.shadowOpacity = 0.55; shape.shadowRadius = 2; shape.shadowOffset = .zero
        v.layer?.addSublayer(shape)
        shape.path = path(gap: State.waiting.gap)
        shape.strokeColor = State.waiting.color
        animate("opacity", from: 0, duration: 0.2)
        if !Self.still { animate("path", from: path(gap: 18), duration: 0.28) }
        p.orderFrontRegardless()
    }

    func set(_ new: State) {
        guard new != state, panel != nil else { state = new; return }
        let old = shape.presentation() ?? shape
        let color = old.strokeColor, from = old.path
        state = new
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.strokeColor = new.color
        shape.path = path(gap: new.gap)
        CATransaction.commit()
        animate("strokeColor", from: color, duration: 0.25)
        if !Self.still { animate("path", from: from, duration: 0.3) }
    }
    func close() { panel?.close() }
    func shake() { Self.shake(shape) }

    /// 더 갈 수 없다는 뜻으로 좌우로 짧게 흔든다. 점점 잦아들어 제자리에서 끝난다. 동작 줄이기를 켰으면 흔들지 않는다.
    static let sway: [CGFloat] = [0, -8, 7, -5, 4, -2, 1, 0]
    static func shake(_ layer: CALayer?) {
        guard let layer, !still else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = sway
        a.duration = 0.42
        a.isAdditive = true
        a.calculationMode = .cubic
        layer.add(a, forKey: "shake")
    }

    private static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private func animate(_ key: String, from: Any?, duration: Double) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        shape.add(a, forKey: key)
    }

    /// 전역 좌표의 모서리 위치. 화면 가장자리에 붙은 쪽은 화면 안쪽으로 당긴다.
    func outline(gap: CGFloat) -> CGRect { rect.insetBy(dx: -gap, dy: -gap).intersection(limit) }

    private func path(gap: CGFloat) -> CGPath {
        let origin = panel?.frame.origin ?? .zero
        return Self.corners(outline(gap: gap).offsetBy(dx: -origin.x, dy: -origin.y))
    }

    /// 네 모서리의 둥근 꺾쇠. bars면 변 가운데에도 짧은 막대를 두어 변을 끌 수 있음을 알린다.
    static func corners(_ b: CGRect, bars: Bool = false) -> CGMutablePath {
        let arm = min(20, min(b.width, b.height) * 0.3), r = min(6, arm / 2), p = CGMutablePath()
        for (x, y, sx, sy) in [(b.minX, b.minY, 1.0, 1.0), (b.maxX, b.minY, -1, 1), (b.maxX, b.maxY, -1, -1), (b.minX, b.maxY, 1, -1)] {
            p.move(to: CGPoint(x: x, y: y + sy * arm))
            p.addLine(to: CGPoint(x: x, y: y + sy * r))
            p.addQuadCurve(to: CGPoint(x: x + sx * r, y: y), control: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x + sx * arm, y: y))
        }
        guard bars else { return p }
        // 모서리와 붙어 보일 만큼 짧은 변에는 막대를 그리지 않는다.
        if b.width >= 90 {
            for y in [b.minY, b.maxY] { p.move(to: CGPoint(x: b.midX - 10, y: y)); p.addLine(to: CGPoint(x: b.midX + 10, y: y)) }
        }
        if b.height >= 90 {
            for x in [b.minX, b.maxX] { p.move(to: CGPoint(x: x, y: b.midY - 10)); p.addLine(to: CGPoint(x: x, y: b.midY + 10)) }
        }
        return p
    }
}
