import AppKit
import Combine

/// 캡처 카드 한 장. 마우스를 올리면 버튼이 나오고, 더블클릭은 편집, 끌면 파일 전달, 두 손가락으로 밀면 치운다.
@MainActor
final class CardView: NSView, NSDraggingSource {
    nonisolated static let normalSize = CGSize(width: 220, height: 146)
    /// 설정에서 고른 크기.
    static var size: CGSize {
        let scale: CGFloat = switch UserDefaults.standard.string(forKey: Pref.cardSize) { case "small": 0.8; case "large": 1.3; default: 1 }
        return CGSize(width: (normalSize.width * scale).rounded(), height: (normalSize.height * scale).rounded())
    }

    struct Action {
        let title: String, symbol: String
        let run: () -> Void
    }
    enum Swipe { case dismiss, stash, none }

    let url: URL
    /// 더블클릭.
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    var onPreview: () -> Void = {}
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}
    var onSwipe: (CGSize) -> Void = { _ in }
    /// 결과와 손을 뗀 순간의 속도(pt/초, 화면 좌표).
    var onSwipeEnd: (Swipe, CGVector) -> Void = { _, _ in }
    /// 카드가 놓인 구석. 화면 바깥쪽으로 밀면 치운다.
    var corner: () -> CardCorner = { .left }
    /// 바깥쪽에 다른 모니터가 있으면 그 경계의 x좌표. 그쪽으로 파일을 끌 수도 있어야 한다.
    var outerEdge: () -> CGFloat? = { nil }
    /// 밀리는 동안 창이 움직이므로 창 좌표 대신 화면 좌표로 잰다.
    var pointer: (NSEvent) -> CGPoint = { _ in NSEvent.mouseLocation }
    var makeMenu: () -> NSMenu? = { nil }
    lazy var startDrag: (NSEvent) -> Void = { [weak self] in self?.beginFileDrag($0) }

    private(set) var hovering = false
    /// 사용자가 만지고 있는 동안은 자동으로 닫지 않는다.
    var inUse: Bool { hovering || pressed != nil || horizontal != nil || dragging || (clicked && focused) }
    /// 앱이 활성화되며 저절로 포커스를 받은 것과 직접 클릭한 것을 구분한다.
    private var dragging = false, clicked = false
    private(set) var buttons: [CardButton] = []
    private let thumbnail: NSImage
    private let picture = CALayer(), shade = CALayer()
    private let controls = NSView()
    private let hint = NSTextField(labelWithString: "")
    private let defaultHint: String
    private var pressed: NSEvent?
    private var pressPoint = CGPoint.zero, pushPoint: CGPoint?
    private var total = CGSize.zero, speed = CGVector.zero, lastTime: TimeInterval = 0
    private var horizontal: Bool?, armed = false
    private var look: NSKeyValueObservation?, theme: AnyCancellable?

    init(url: URL, thumbnail: NSImage, hint text: String, corner: [Action], bar: [Action],
         size: CGSize = CardView.normalSize) {
        self.url = url
        self.thumbnail = thumbnail
        defaultHint = text
        super.init(frame: CGRect(origin: .zero, size: size))
        // 창은 그림자 때문에 늘 밝은 모양이라, 카드와 버튼은 시스템 모양을 직접 따른다.
        look = NSApp.observe(\.effectiveAppearance, options: [.initial]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.appearance = Look.desktop }
        }
        theme = NotificationCenter.default.publisher(for: Look.systemChanged).sink { [weak self] _ in MainActor.assumeIsolated { self?.appearance = Look.desktop } }
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        picture.frame = bounds
        picture.contents = thumbnail
        let ratio = thumbnail.size.width / max(1, thumbnail.size.height)
        // 아주 길거나 넓은 캡처는 잘리지 않게 전체를 보여 준다.
        picture.contentsGravity = (0.9...2.4).contains(ratio) ? .resizeAspectFill : .resizeAspect
        layer?.addSublayer(picture)
        shade.frame = bounds
        shade.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        shade.opacity = 0
        layer?.addSublayer(shade)

        controls.frame = bounds
        controls.alphaValue = 0
        addSubview(controls)
        hint.stringValue = text
        hint.font = .systemFont(ofSize: 12, weight: .semibold)
        hint.textColor = .white
        hint.alignment = .center
        hint.frame = CGRect(x: 8, y: bounds.midY - 6, width: bounds.width - 16, height: 18)
        controls.addSubview(hint)

        for (i, a) in corner.enumerated() {
            add(a, at: CGPoint(x: i == 0 ? 8 : bounds.width - 8 - 26, y: bounds.height - 8 - 26))
        }
        let gap: CGFloat = 12, width = CGFloat(bar.count) * 26 + CGFloat(bar.count - 1) * gap
        for (i, a) in bar.enumerated() {
            add(a, at: CGPoint(x: (bounds.width - width) / 2 + CGFloat(i) * (26 + gap), y: 12))
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("캡처 카드 \(url.lastPathComponent)")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func add(_ action: Action, at origin: CGPoint) {
        let b = CardButton(action)
        b.frame.origin = origin
        b.onHover = { [weak self] title in
            guard let self else { return }
            hint.stringValue = title ?? defaultHint
        }
        buttons.append(b)
        controls.addSubview(b)
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateLayer() { refreshColors() }
    override var wantsUpdateLayer: Bool { true }

    /// 다크 모드의 창 그림자에는 진한 검은 윤곽선이 붙는다. 창만 밝은 모양으로 두어 부드러운 그림자만 남긴다.
    static func softShadow(_ panel: NSPanel) {
        panel.appearance = NSAppearance(named: .aqua)
        panel.hasShadow = true
    }
    private var focused: Bool { window?.isKeyWindow ?? false }
    func refreshColors() {
        if !focused { clicked = false }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            layer?.borderColor = focused ? NSColor.controlAccentColor.cgColor : CGColor(gray: 1, alpha: 0.14)
        }
        // 평소에는 그림자로 구분되니, 어두운 배경에서 끝이 보일 만큼만 가늘게 둔다.
        layer?.borderWidth = focused ? 2.5 : 0.5
    }

    // MARK: 마우스 올리기

    func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        if !on { hint.stringValue = defaultHint }
        let time = Motion.duration(on ? 0.24 : 0.32)
        NSAnimationContext.runAnimationGroup {
            $0.duration = time
            $0.timingFunction = Motion.smooth
            controls.animator().alphaValue = on ? 1 : 0
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(time)
        CATransaction.setAnimationTimingFunction(Motion.smooth)
        shade.opacity = on ? 1 : 0
        picture.transform = on ? CATransform3DMakeScale(1.05, 1.05, 1) : CATransform3DIdentity
        CATransaction.commit()
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    /// 숨겨진 버튼은 눌리지 않게 한다.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit is CardButton, hovering { return hit }
        return hit == nil ? nil : self
    }

    // MARK: 클릭과 끌기

    override func mouseDown(with event: NSEvent) {
        pressed = event
        clicked = true
        pressPoint = pointer(event)
        pushPoint = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed else { return }
        let p = pointer(event), dx = p.x - pressPoint.x, dy = p.y - pressPoint.y, way = corner().way
        if let from = pushPoint {
            // 밀다가 안쪽이나 위아래로 끌고 나가면 파일 끌기로 바꾼다.
            // 옆 모니터 안으로 확실히 들어갔으면 닫으려는 것이 아니라 그쪽에 놓으려는 것이다.
            let crossed = outerEdge().map { (p.x - $0) * way > 80 } ?? false
            if dx * way < -16 || abs(dy) > 60 || crossed {
                pushPoint = nil; pressed = nil
                endSwipe(at: event.timestamp, cancelled: true)
                startDrag(start)
                return
            }
            swipe(by: CGSize(width: p.x - from.x, height: 0), at: event.timestamp)
            pushPoint = p
            return
        }
        guard hypot(dx, dy) > 4 else { return }
        if dx * way > 1.5 * abs(dy) {
            beginSwipe(at: start.timestamp)
            horizontal = true
            swipe(by: CGSize(width: dx, height: 0), at: event.timestamp)
            pushPoint = p
        } else {
            pressed = nil
            startDrag(start)
        }
    }
    override func mouseUp(with event: NSEvent) {
        let clicked = pressed != nil, pushed = pushPoint != nil
        pressed = nil; pushPoint = nil
        if pushed { endSwipe(at: event.timestamp) } else if clicked, event.clickCount == 2 { onOpen() }
    }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    private func beginFileDrag(_ event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let s = thumbnail.size, fit = min(160 / max(1, s.width), 110 / max(1, s.height))
        let size = CGSize(width: s.width * fit, height: s.height * fit), p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
                              contents: thumbnail)
        window?.alphaValue = 0.45
        dragging = true
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragEnded(delivered: operation != [], keep: NSEvent.modifierFlags.contains(.option))
    }
    /// 다른 앱에 놓으면 카드를 닫는다. ⌥를 누르고 놓으면 남긴다.
    func dragEnded(delivered: Bool, keep: Bool) {
        window?.alphaValue = 1
        dragging = false
        if delivered, !keep { onClose() }
    }

    // MARK: 두 손가락 밀기

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return }
        // 자연스러운 스크롤 설정과 무관하게 손가락이 움직인 방향으로 맞춘다.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        if event.phase == .began { beginSwipe(at: event.timestamp) }
        if event.phase == .began || event.phase == .changed {
            swipe(by: CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign), at: event.timestamp)
        }
        if event.phase == .ended || event.phase == .cancelled { endSwipe(at: event.timestamp, cancelled: event.phase == .cancelled) }
    }
    private func beginSwipe(at time: TimeInterval) {
        total = .zero; speed = .zero; horizontal = nil; armed = false
        lastTime = time
    }
    /// width는 오른쪽, height는 아래쪽이 양수.
    private func swipe(by d: CGSize, at time: TimeInterval) {
        total.width += d.width; total.height += d.height
        let dt = time - lastTime
        if dt > 0 {
            let mix: CGFloat = speed == .zero ? 1 : 0.5   // 최근 움직임에 무게를 둔 평균 속도
            speed.dx += (d.width / dt - speed.dx) * mix
            speed.dy += (d.height / dt - speed.dy) * mix
            lastTime = time
        }
        if horizontal == nil, hypot(total.width, total.height) > 4 { horizontal = abs(total.width) >= abs(total.height) }
        guard let horizontal else { return }
        // 막힌 방향은 갈수록 뻑뻑하게.
        func resist(_ v: CGFloat) -> CGFloat { (v < 0 ? -1 : 1) * 24 * (1 - exp(-abs(v) / 80)) }
        onSwipe(horizontal ? CGSize(width: total.width * corner().way > 0 ? total.width : resist(total.width), height: 0)
                           : CGSize(width: 0, height: total.height > 0 ? total.height : resist(total.height)))
        let ready = outcome(speed: .zero) != .none
        if ready != armed {   // 놓으면 치워지는 지점을 트랙패드 진동으로 알린다.
            armed = ready
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    /// 천천히 밀면 거리로, 툭 튕기면 속도로 판단한다.
    private func outcome(speed v: CGVector) -> Swipe {
        let way = corner().way, out = total.width * way
        if horizontal == true, out > 12, out + v.dx * way * 0.15 > 70 { return .dismiss }
        if horizontal == false, total.height > 12, total.height + v.dy * 0.15 > 60 { return .stash }
        return .none
    }
    private func endSwipe(at time: TimeInterval, cancelled: Bool = false) {
        if time - lastTime > 0.08 { speed = .zero }   // 멈췄다가 뗀 경우
        let result = cancelled ? .none : outcome(speed: speed)
        let v = horizontal == true ? CGVector(dx: speed.dx, dy: 0) : CGVector(dx: 0, dy: -speed.dy)
        horizontal = nil
        onSwipeEnd(result, v)
    }

    // MARK: 키보드 (카드를 한 번 클릭한 뒤)

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: onPreview()          // Space
        case 36, 76: onOpen()         // Return
        case 53, 51: onClose()        // Esc, Delete
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard focused, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command else { return false }
        switch event.keyCode {        // 한글 입력 상태에서도 되도록 자판 위치로 판단한다.
        case 8: onCopy()
        case 1: onSave()
        case 14: onOpen()
        case 13: onClose()
        default: return false
        }
        return true
    }
}

/// 카드 위의 둥근 버튼. 앱이 비활성 상태여도 첫 클릭에 눌린다.
@MainActor
final class CardButton: NSButton {
    let name: String
    var onHover: (String?) -> Void = { _ in }
    private let run: () -> Void

    init(_ action: CardView.Action) {
        name = action.title
        run = action.run
        super.init(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        isBordered = false
        title = ""
        image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: action.title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
        imagePosition = .imageOnly
        wantsLayer = true
        layer?.cornerRadius = 13
        recolor()
        target = self
        self.action = #selector(fire)
        setAccessibilityLabel(action.title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { setActive(true) }
    override func mouseExited(with event: NSEvent) { setActive(false) }
    private var active = false
    private func setActive(_ on: Bool) {
        active = on
        recolor()
        onHover(on ? name : nil)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); recolor() }
    private func recolor() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = active ? NSColor.controlAccentColor.cgColor : dark ? CGColor(gray: 0.17, alpha: 0.92) : CGColor(gray: 1, alpha: 0.88)
        contentTintColor = active || dark ? .white : .black
    }
}

/// '동작 줄이기'를 켜면 움직임 없이 바로 바뀐다.
@MainActor
enum Motion {
    static func duration(_ seconds: TimeInterval) -> TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : seconds
    }
    static let smooth = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.24, 1)
    static let leave = CAMediaTimingFunction(name: .easeIn)

    static func move(_ window: NSWindow, to frame: CGRect, alpha: CGFloat, seconds: TimeInterval,
                     curve: CAMediaTimingFunction, done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = duration(seconds)
            c.timingFunction = curve
            window.animator().setFrame(frame, display: true)
            window.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }
}
