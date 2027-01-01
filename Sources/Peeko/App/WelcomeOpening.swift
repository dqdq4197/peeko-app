import AppKit

/// 안내 창이 캡처할 영역을 고르듯 열린다. 어두워진 화면에서 십자선이 영역을 끌면 그 안에 창이 드러나고,
/// 놓으면 네 모서리가 아이콘의 모서리로 모인다. 클릭하거나 아무 키나 누르면 바로 끝난다.
@MainActor
final class WelcomeOpening {
    /// 다가오기, 끌기, 멈칫하기, 모이기.
    static let near = 0.33, pull = 0.76, rest = 0.11, gather = 0.62
    static var long: Double { near + pull + rest + gather }
    private(set) static var current: WelcomeOpening?

    private let window: NSWindow, landing: CGRect, landed: () -> Void
    private let panel: KeyPanel, home: CGRect
    private let dim = CALayer(), picture = CALayer(), cut = CAShapeLayer(), edge = CAShapeLayer(), cross = CAShapeLayer(), corners = CAShapeLayer(), label = CATextLayer()
    private var frames: Frames?, passed = 0.0, ended = false, monitor: Any?

    /// landing은 창 안에서 모서리가 모일 자리(왼쪽 위 기준)다.
    static func run(_ w: NSWindow, landing: CGRect, level: NSWindow.Level = .floating, landed: @escaping () -> Void) {
        current?.finish()
        guard !Motion.still, let screen = w.screen ?? NSScreen.main, let o = WelcomeOpening(w, screen, landing, level, landed) else { w.alphaValue = 1; landed(); return }
        current = o; o.begin()
    }
    private init?(_ w: NSWindow, _ screen: NSScreen, _ landing: CGRect, _ level: NSWindow.Level, _ landed: @escaping () -> Void) {
        // 창을 그대로 그림으로 떠서, 드러나는 동안에는 그 그림을 잘라 보여 준다.
        guard let v = w.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }
        window = w; self.landing = landing; self.landed = landed
        // 점검에서는 창이 화면 밖에 있다.
        let area = screen.frame.contains(w.frame) ? screen.frame : w.frame.insetBy(dx: -60, dy: -60)
        home = w.frame.offsetBy(dx: -area.minX, dy: -area.minY)
        panel = KeyPanel.overlay(frame: area, level: level)
        let host = NSView(frame: CGRect(origin: .zero, size: area.size)), root = CALayer()
        host.layer = root; host.wantsLayer = true; panel.contentView = host
        let scale = screen.backingScaleFactor
        dim.backgroundColor = NSColor.rgb(0x0E0E22).withAlphaComponent(0.5).cgColor; dim.frame = host.bounds; dim.opacity = 0
        picture.contents = image; picture.frame = home; picture.mask = cut; cut.fillColor = .white
        edge.fillColor = nil; edge.strokeColor = .white; edge.lineWidth = 1.5
        let c = CGMutablePath(); for (a, b) in [((-14.0, 0.0), (-3.0, 0.0)), ((3, 0), (14, 0)), ((0, -14), (0, -3)), ((0, 3), (0, 14))] { c.move(to: CGPoint(x: a.0, y: a.1)); c.addLine(to: CGPoint(x: b.0, y: b.1)) }
        cross.path = c; cross.strokeColor = .white; cross.lineWidth = 1.6
        corners.fillColor = nil; corners.strokeColor = .white; corners.lineCap = .round; corners.isHidden = true
        for l in [cross, corners] { l.shadowColor = .black; l.shadowOpacity = 0.3; l.shadowRadius = 2; l.shadowOffset = CGSize(width: 0, height: -1) }
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular); label.fontSize = 12; label.alignmentMode = .center; label.foregroundColor = .white
        label.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor; label.cornerRadius = 6; label.contentsScale = scale; label.isHidden = true
        for l in [dim, picture, edge, label, cross, corners] { root.addSublayer(l) }
    }
    /// 점검에서 그림으로 남긴다.
    var stage: NSView? { panel.contentView }
    private func begin() {
        window.alphaValue = 0
        draw(0); panel.orderFrontRegardless()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, !self.ended else { return e }
            self.finish(); return nil
        }
        frames = Frames(panel.contentView!) { [weak self] s in
            guard let self else { return }
            passed += min(s.long, 1.0 / 20)
            if passed >= Self.long { finish() } else { draw(passed) }
        }
        // 화면이 꺼져 있어 넘어가지 않더라도 창이 숨은 채로 남지 않게 한다.
        Moment.after(5) { [weak self] in self?.finish() }
    }
    private static func soft(_ k: Double) -> Double { k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2 }
    /// t초 때의 모습.
    func draw(_ t: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let start = CGPoint(x: home.minX, y: home.maxY)
        let a = min(1, t / Self.near), b = min(1, max(0, (t - Self.near) / Self.pull)), c = max(0, (t - Self.near - Self.pull - Self.rest) / Self.gather)
        if c <= 0 {
            dim.opacity = Float(min(1, a * 1.6)); cross.opacity = Float(min(1, a * 3))
            let out = 1 - pow(1 - a, 3), k = b * b * (3 - 2 * b), r = CGRect(x: start.x, y: start.y - home.height * min(1, pow(k, 1.12)), width: home.width * k, height: home.height * min(1, pow(k, 1.12)))
            cross.position = b > 0 ? CGPoint(x: r.maxX, y: r.minY) : CGPoint(x: start.x - 70 * (1 - out), y: start.y + 34 * (1 - out))
            cut.path = CGPath(rect: r.offsetBy(dx: -home.minX, dy: -home.minY), transform: nil)
            edge.path = CGPath(rect: r, transform: nil); edge.isHidden = b <= 0
            label.isHidden = r.width < 90; label.string = "\(Int(r.width)) × \(Int(r.height))"; label.frame = CGRect(x: r.maxX - 82, y: r.minY - 28, width: 82, height: 19)
            return
        }
        if corners.isHidden { release() }
        dim.opacity = Float(max(0, 1 - c * 2))
        let k = Self.soft(min(1, c)), from = home.insetBy(dx: -7, dy: -7), to = CGRect(x: home.minX + landing.minX, y: home.maxY - landing.maxY, width: landing.width, height: landing.height)
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        let u = landing.width / EyeIcon.frame.width
        corners.lineWidth = mix(5, EyeIcon.line * u)
        corners.path = CornerMarks.path(CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY), width: mix(from.width, to.width), height: mix(from.height, to.height)), arm: mix(26, EyeIcon.arm * u), bend: mix(11, EyeIcon.bend * u))
    }
    /// 손을 놓은 순간. 그림을 진짜 창으로 바꾼다.
    private func release() {
        window.alphaValue = 1
        for l in [picture, edge, cross, label] as [CALayer] { l.isHidden = true }
        corners.isHidden = false
        // 드러난 창까지 어두워지지 않게 그 자리를 비운다.
        let hole = CAShapeLayer(), p = CGMutablePath()
        p.addRect(dim.bounds); p.addPath(CGPath(roundedRect: home, cornerWidth: 12, cornerHeight: 12, transform: nil))
        hole.path = p; hole.fillRule = .evenOdd; dim.mask = hole
    }
    func finish() {
        guard !ended else { return }
        ended = true
        frames?.invalidate(); frames = nil
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        window.alphaValue = 1
        landed()
        if passed >= Self.long {
            // 아이콘에 모서리가 그려질 때까지 모인 모서리를 겹쳐 둔다. 먼저 치우면 한순간 사라졌다 나타난다.
            draw(Self.long); panel.ignoresMouseEvents = true
            Moment.after(0.2) { [panel] in panel.close() }
        } else { panel.close() }
        if Self.current === self { Self.current = nil }
    }
}

/// 안내를 마치면 창이 메뉴 막대의 Peeko 아이콘으로 들어간다. 앞으로 어디서 부르는지 보여 준다.
@MainActor
final class WelcomeLeaving {
    static let long = 0.58
    private static var current: WelcomeLeaving?
    private let panel: KeyPanel, picture = CALayer(), from: CGRect, to: CGRect, arrived: () -> Void
    private var frames: Frames?, passed = 0.0
    /// 창은 곧바로 닫아도 된다. 갈 곳이 없거나 움직임을 줄였으면 false.
    static func run(_ w: NSWindow, to spot: CGRect?, level: NSWindow.Level = .popUpMenu, arrived: @escaping () -> Void) -> Bool {
        guard !Motion.still, let spot, let v = w.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let image = rep.cgImage else { return false }
        let l = WelcomeLeaving(image, w.frame, spot, level, arrived); current = l
        return true
    }
    private init(_ image: CGImage, _ a: CGRect, _ b: CGRect, _ level: NSWindow.Level, _ arrived: @escaping () -> Void) {
        let area = a.union(b).insetBy(dx: -40, dy: -40)
        from = a.offsetBy(dx: -area.minX, dy: -area.minY); to = b.offsetBy(dx: -area.minX, dy: -area.minY); self.arrived = arrived
        panel = KeyPanel.overlay(frame: area, level: level); panel.ignoresMouseEvents = true
        let host = NSView(frame: CGRect(origin: .zero, size: area.size)); host.layer = CALayer(); host.wantsLayer = true; panel.contentView = host
        picture.contents = image; picture.frame = from; picture.cornerRadius = 12; picture.masksToBounds = true; host.layer?.addSublayer(picture)
        panel.orderFrontRegardless()
        frames = Frames(host) { [weak self] s in self?.step(s.long) }
        Moment.after(3) { [weak self] in self?.end() }
    }
    private func step(_ s: Double) {
        passed += min(s, 1.0 / 20)
        let t = min(1, passed / Self.long), k = t * t * (3 - 2 * t), side = 1 - (1 - k) * (1 - k)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // 옆으로 먼저 가고 나중에 솟아, 곧은 선이 아니라 휘어 들어간다.
        let size = CGSize(width: from.width + (to.width - from.width) * k, height: from.height + (to.height - from.height) * k)
        picture.frame = CGRect(x: from.midX + (to.midX - from.midX) * side - size.width / 2, y: from.midY + (to.midY - from.midY) * k * k - size.height / 2, width: size.width, height: size.height)
        picture.cornerRadius = 12 * (1 - k) + 3; picture.opacity = Float(1 - max(0, t - 0.75) * 3)
        CATransaction.commit()
        if t >= 1 { end() }
    }
    private func end() {
        guard frames != nil else { return }
        frames?.invalidate(); frames = nil; panel.close(); arrived()
        if Self.current === self { Self.current = nil }
    }
}
