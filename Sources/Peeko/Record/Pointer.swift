import AppKit
import QuartzCore

/// 녹화에 보이는 포인터 강조의 모양.
struct PointerStyle: Equatable {
    enum Shape: String, CaseIterable, Codable {
        case glow, disc, ring
        var title: String { switch self { case .glow: "빛"; case .disc: "원"; case .ring: "고리" } }
    }
    enum Tint: String, CaseIterable, Codable {
        case yellow, orange, pink, purple, blue, green, white
        var title: String {
            switch self { case .yellow: "노랑"; case .orange: "주황"; case .pink: "분홍"; case .purple: "보라"; case .blue: "파랑"; case .green: "초록"; case .white: "하양" }
        }
        var color: CGColor {
            switch self {
            case .yellow: CGColor(srgbRed: 1, green: 0.80, blue: 0.12, alpha: 1)
            case .orange: CGColor(srgbRed: 1, green: 0.50, blue: 0.18, alpha: 1)
            case .pink: CGColor(srgbRed: 1, green: 0.32, blue: 0.56, alpha: 1)
            case .purple: CGColor(srgbRed: 0.62, green: 0.42, blue: 1, alpha: 1)
            case .blue: CGColor(srgbRed: 0.20, green: 0.56, blue: 1, alpha: 1)
            case .green: CGColor(srgbRed: 0.18, green: 0.78, blue: 0.45, alpha: 1)
            case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            }
        }
    }
    enum Size: String, CaseIterable {
        case small, medium, large
        var title: String { switch self { case .small: "작게"; case .medium: "보통"; case .large: "크게" } }
        var radius: CGFloat { switch self { case .small: 18; case .medium: 24; case .large: 33 } }
    }
    enum Mode: Int, CaseIterable, Codable {
        case off, click, always
        var title: String { switch self { case .off: "끔"; case .click: "클릭할 때"; case .always: "항상" } }
    }
    var mode = Mode.click, shape = Shape.glow, tint = Tint.yellow, size = Size.medium

    /// 켜고 끄기는 예전부터 쓰던 값을 그대로 쓴다.
    static func load(_ d: UserDefaults) -> PointerStyle {
        func pick<T: RawRepresentable>(_ key: String, _ other: T) -> T where T.RawValue == String { d.string(forKey: key).flatMap(T.init) ?? other }
        return PointerStyle(mode: !d.bool(forKey: Pref.recordClicks) ? .off : d.bool(forKey: Pref.pointerAlways) ? .always : .click,
                            shape: pick(Pref.pointerShape, .glow), tint: pick(Pref.pointerTint, .yellow), size: pick(Pref.pointerSize, .medium))
    }
    /// 달라진 것만 적는다.
    func save(_ d: UserDefaults) {
        let old = Self.load(d)
        if mode != old.mode {
            d.set(mode != .off, forKey: Pref.recordClicks)
            if mode != .off { d.set(mode == .always, forKey: Pref.pointerAlways) }
        }
        if shape != old.shape { d.set(shape.rawValue, forKey: Pref.pointerShape) }
        if tint != old.tint { d.set(tint.rawValue, forKey: Pref.pointerTint) }
        if size != old.size { d.set(size.rawValue, forKey: Pref.pointerSize) }
    }
}

/// 누른 자리에서 물결이 퍼진다. '항상'이면 포인터를 따라다니며 누를 때 오므라들고, '클릭할 때'면 평소에는 아무것도 없다.
/// 녹화와 설정의 미리보기가 함께 쓴다.
@MainActor
final class PointerMark {
    /// 물결은 누른 자리에 남고 몸통만 포인터를 따라간다.
    let layer = CALayer()
    let style: PointerStyle
    private let place = CALayer(), body = CALayer(), press = CALayer()
    private var pressedAt = 0.0, pressedFrom = CGPoint.zero, release: DispatchWorkItem?, linger: DispatchWorkItem?
    /// '클릭할 때'라도 누른 채 끌거나 오래 누르면, 누르고 있다는 것이 보이게 몸통을 띄운다.
    private var long = false
    private var frozen: [CALayer] = []
    private(set) var held = false, inside = false
    /// 아주 짧은 클릭도 눌린 모습이 보이게 붙잡아 두는 시간.
    static let least = 0.14, squeeze: CGFloat = 0.74
    var spot: CGPoint { place.position }
    var shown: Bool { body.opacity > 0 }

    init(style: PointerStyle) {
        self.style = style
        let r = style.size.radius, color = style.tint.color
        func circle(_ radius: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil) }
        func shape(_ radius: CGFloat, fill: CGColor?, stroke: CGColor? = nil, _ width: CGFloat = 0) -> CAShapeLayer {
            let s = CAShapeLayer()
            s.path = circle(radius); s.fillColor = fill; s.strokeColor = stroke; s.lineWidth = width
            return s
        }
        // 끝으로 갈수록 천천히 옅어져야 테두리가 보이지 않는다.
        func light(_ wide: CGFloat, _ color: CGColor, _ alphas: [CGFloat], _ stops: [NSNumber]) -> CAGradientLayer {
            let g = CAGradientLayer()
            g.type = .radial
            g.frame = CGRect(x: -wide, y: -wide, width: wide * 2, height: wide * 2)
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.colors = alphas.map { color.copy(alpha: $0)! }
            g.locations = stops
            return g
        }
        let white = style.tint == .white
        press.opacity = 0
        press.addSublayer(style.shape == .glow ? light(r * 1.2, color, [0.75, 0.62, 0.28, 0], [0, 0.45, 0.75, 1]) : shape(r * 0.94, fill: color.copy(alpha: 0.42)))
        switch style.shape {
        case .glow:
            // 하양은 밝은 화면에서 묻히므로 둘레에 옅은 그늘을 깐다.
            if white { body.addSublayer(light(r * 1.6, CGColor(gray: 0, alpha: 1), [0.05, 0.12, 0.20, 0.07, 0], [0, 0.4, 0.62, 0.84, 1])) }
            body.addSublayer(light(r * 1.45, color, white ? [0.95, 0.85, 0.35, 0.06, 0] : [0.62, 0.52, 0.30, 0.10, 0], [0, 0.3, 0.58, 0.82, 1]))
        case .disc:
            body.addSublayer(shape(r, fill: color.copy(alpha: 0.38), stroke: CGColor(gray: 0, alpha: white ? 0.35 : 0.10), 1))
            body.addSublayer(shape(r - 1.25, fill: nil, stroke: CGColor(gray: 1, alpha: 0.55), 1.5))
        case .ring:
            // 밝은 화면에서도 보이게 옅은 그림자를 깐다.
            let s = shape(r - 1.5, fill: nil, stroke: color, 3)
            s.shadowColor = CGColor(gray: 0, alpha: 1); s.shadowOpacity = 0.28; s.shadowRadius = 2.5; s.shadowOffset = .zero
            body.addSublayer(s)
        }
        body.addSublayer(press)
        body.opacity = 0
        place.addSublayer(body)
        layer.addSublayer(place)
    }

    /// 포인터를 따라간다. 영역 밖이면 서서히 사라진다.
    func move(to p: CGPoint, inside now: Bool = true, over time: TimeInterval = 0) {
        if held, !long, hypot(p.x - pressedFrom.x, p.y - pressedFrom.y) > 4 { long = true; settle() }
        if p != place.position {
            CATransaction.begin()
            if time > 0 {
                CATransaction.setAnimationDuration(time)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1))
            } else { CATransaction.setDisableActions(true) }
            place.position = p
            CATransaction.commit()
        }
        if now != inside { inside = now; settle() }
    }
    func down(at p: CGPoint, right: Bool = false) {
        release?.cancel(); release = nil; linger?.cancel()
        held = false; long = false
        move(to: p)
        held = true; pressedAt = CACurrentMediaTime(); pressedFrom = p
        settle()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self, self.held, !self.long { self.long = true; self.settle() } } }
        linger = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
        // 오른쪽 클릭은 물결이 두 번 퍼진다.
        ripple(at: p)
        if right { ripple(at: p, after: 0.13) }
    }
    func up() {
        guard held, release == nil else { return }
        linger?.cancel(); linger = nil
        let left = Self.least - (CACurrentMediaTime() - pressedAt)
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.release = nil; self?.held = false; self?.long = false; self?.settle() } }
        release = work
        if left > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: work) } else { work.perform() }
    }

    /// 지금 상태에 맞는 크기와 진하기로 옮겨 간다.
    private func settle() {
        let visible: Float = (style.mode == .always ? held || inside : held && long) ? 1 : 0, scale = held ? Self.squeeze : 1
        let was = body.presentation() ?? body
        let from = was.value(forKeyPath: "transform.scale") as? CGFloat ?? 1, faded = was.opacity, filled = (press.presentation() ?? press).opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        body.transform = CATransform3DMakeScale(scale, scale, 1)
        body.opacity = visible; press.opacity = held ? 1 : 0
        CATransaction.commit()
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = from; spring.toValue = scale
        // 누를 때는 빠르게 오므라들고, 놓으면 살짝 튕기며 돌아온다.
        spring.mass = 1; spring.stiffness = held ? 700 : 420; spring.damping = held ? 42 : 20
        spring.duration = spring.settlingDuration
        body.add(spring, forKey: "scale")
        func fade(_ l: CALayer, _ a: Float, _ b: Float, _ time: Double) {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = a; f.toValue = b; f.duration = time; f.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(f, forKey: "fade")
        }
        fade(body, faded, visible, visible == 1 ? 0.10 : 0.30)
        fade(press, filled, held ? 1 : 0, held ? 0.08 : 0.28)
    }

    /// 퍼지는 물결 한 겹. '클릭할 때'는 물결이 전부이므로 고른 모양대로 퍼지고, '항상'은 몸통이 따로 있어 가는 선으로 퍼진다.
    private func wave() -> (layer: CALayer, line: CAShapeLayer?) {
        let r = style.size.radius, color = style.tint.color, shape = style.mode == .always ? .ring : style.shape
        if shape == .glow {
            let g = CAGradientLayer()
            g.type = .radial
            g.frame = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            // 가운데가 비어 가장자리로 밀려나는 빛. 하양은 밝은 화면에서도 보이게 바깥에 그늘을 둔다.
            let dark = CGColor(gray: 0, alpha: 0.22), white = style.tint == .white
            g.colors = [color.copy(alpha: 0.30)!, color.copy(alpha: 0.55)!, color.copy(alpha: 0.95)!, white ? dark : color.copy(alpha: 0.35)!, (white ? CGColor(gray: 0, alpha: 0) : color.copy(alpha: 0)!)]
            g.locations = [0, 0.4, 0.68, 0.86, 1]
            let box = CALayer(); box.addSublayer(g)
            return (box, nil)
        }
        let w = CAShapeLayer()
        w.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        w.fillColor = shape == .disc ? color.copy(alpha: 0.5) : nil
        w.strokeColor = color; w.lineWidth = shape == .disc ? 1.5 : 3.5
        if style.tint == .white { w.shadowColor = CGColor(gray: 0, alpha: 1); w.shadowOpacity = 0.4; w.shadowRadius = 2; w.shadowOffset = .zero }
        return (w, shape == .ring ? w : nil)
    }
    private func add(_ w: CALayer, at p: CGPoint, scale: CGFloat = 1, opacity: Float) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        w.position = p; w.transform = CATransform3DMakeScale(scale, scale, 1); w.opacity = opacity
        layer.insertSublayer(w, at: 0)
        CATransaction.commit()
    }
    private func ripple(at p: CGPoint, after wait: Double = 0) {
        let alone = style.mode != .always, (w, line) = wave()
        add(w, at: p, opacity: 0)
        func go(_ key: String, _ a: CGFloat, _ b: CGFloat) -> CABasicAnimation { let x = CABasicAnimation(keyPath: key); x.fromValue = a; x.toValue = b; return x }
        let all = CAAnimationGroup(), fade = CAKeyframeAnimation(keyPath: "opacity")
        // 물결만 있을 때는 포인터 끝에서 태어나 조금 더 오래 보인다.
        fade.values = alone ? [1, 0.9, 0] : [0.95, 0.45, 0]; fade.keyTimes = alone ? [0, 0.45, 1] : [0, 0.5, 1]
        all.animations = [go("transform.scale", alone ? 0.2 : 0.7, alone ? 1.5 : 1.75), fade] + (line == nil ? [] : [go("lineWidth", alone ? 5 : 4, 1)])
        all.duration = alone ? 0.6 : 0.55
        all.beginTime = CACurrentMediaTime() + wait
        all.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.8, 0.35, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { w.removeFromSuperlayer() }
        w.add(all, forKey: "wave")
        CATransaction.commit()
    }
    /// 퍼지는 도중에 멈춘 모습. 움직이지 않는 썸네일에서 '클릭할 때'임을 알아보게 한다.
    func freeze(at p: CGPoint) {
        thaw()
        for (scale, opacity) in [(1.35, 0.35), (0.72, 0.95)] as [(CGFloat, Float)] {
            let w = wave().layer
            add(w, at: p, scale: scale, opacity: opacity)
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.duration = 0.2
            w.add(f, forKey: "in")
            frozen.append(w)
        }
    }
    func thaw() { frozen.forEach { $0.removeFromSuperlayer() }; frozen = [] }
    var isFrozen: Bool { !frozen.isEmpty }
}

/// 화면이 그려질 때마다 부른다.
@MainActor
final class FrameTicker: NSObject {
    private var link: CADisplayLink?
    private let run: () -> Void
    init(_ view: NSView, _ run: @escaping () -> Void) {
        self.run = run
        super.init()
        let l = view.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func tick() { run() }
    func stop() { link?.invalidate(); link = nil }
}
