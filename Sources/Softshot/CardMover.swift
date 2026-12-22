import AppKit

/// 감쇠 스프링 한 축. 도중에 목표가 바뀌어도 속도가 이어진다.
struct Spring {
    var value: CGFloat, velocity: CGFloat = 0, target: CGFloat
    var response: CGFloat = 0.45, damping: CGFloat = 0.86

    mutating func step(_ dt: CGFloat) {
        let omega = 2 * CGFloat.pi / response, n = 8, h = dt / CGFloat(n)
        for _ in 0..<n {
            velocity += (omega * omega * (target - value) - 2 * damping * omega * velocity) * h
            value += velocity * h
        }
    }
    var settled: Bool { abs(target - value) < 0.3 && abs(velocity) < 6 }
}

/// 카드 창을 화면 주사율에 맞춰 움직인다. 새 명령이 오면 현재 위치와 속도에서 이어 간다.
@MainActor
final class CardMover: NSObject {
    private let panel: NSPanel
    private var x: Spring, y: Spring
    private var alpha: CGFloat, alphaTarget: CGFloat = 1, alphaRate: CGFloat = 12
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var done: (() -> Void)?

    init(_ panel: NSPanel, at origin: CGPoint, alpha: CGFloat) {
        self.panel = panel
        self.alpha = alpha
        x = Spring(value: origin.x, target: origin.x)
        y = Spring(value: origin.y, target: origin.y)
        super.init()
        apply()
    }

    /// 손가락을 그대로 따라간다.
    func follow(_ p: CGPoint, alpha a: CGFloat) {
        stop()
        x.value = p.x; x.velocity = 0
        y.value = p.y; y.velocity = 0
        alpha = a
        apply()
    }

    func go(to p: CGPoint, alpha a: CGFloat, velocity: CGVector? = nil, response: CGFloat = 0.45, damping: CGFloat = 0.86,
            fade: CGFloat = 12, done: (() -> Void)? = nil) {
        self.done = done
        x.target = p.x; y.target = p.y
        if let velocity { x.velocity = velocity.dx; y.velocity = velocity.dy }
        x.response = response; y.response = response
        x.damping = damping; y.damping = damping
        alphaTarget = a; alphaRate = fade
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { finish(); return }
        guard link == nil else { return }
        guard let l = (panel.screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(tick(_:))) else { finish(); return }
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        last = 0
        link = l
        l.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ l: CADisplayLink) {
        // 첫 프레임이나 밀린 프레임에서 한꺼번에 건너뛰지 않게 한다.
        let dt = last == 0 ? l.duration : min(l.targetTimestamp - last, 1.0 / 30)
        last = l.targetTimestamp
        x.step(dt); y.step(dt)
        alpha += (alphaTarget - alpha) * (1 - exp(-alphaRate * dt))
        // 사라지는 카드는 투명해지면 바로 끝낸다.
        if alphaTarget == 0 ? alpha < 0.02 : (x.settled && y.settled && abs(alphaTarget - alpha) < 0.01) { finish() } else { apply() }
    }

    private func finish() {
        stop()
        x.value = x.target; y.value = y.target
        x.velocity = 0; y.velocity = 0
        alpha = alphaTarget
        apply()
        let d = done
        done = nil
        d?()
    }
    func stop() { link?.invalidate(); link = nil }
    private func apply() {
        panel.setFrameOrigin(CGPoint(x: x.value, y: y.value))
        panel.alphaValue = alpha
    }
}
