import AppKit
import Carbon.HIToolbox

struct RecordOptions {
    enum Keys: String { case off, shortcuts, all }
    var countdown = 0, clicks = false, keys = Keys.off, dim = false
    var systemAudio = false
    /// 마이크 장치. 안 쓰면 nil, 시스템 기본은 "".
    var microphone: String?
    /// 녹화가 끝나면 GIF로 바꾼다. 소리는 녹음하지 않는다.
    var gif = false
    /// 조작 버튼을 노치에 둘지, 영역 아래 막대에 둘지.
    var style = IslandStyle.bar

    static var current: RecordOptions { load(.standard) }
    static func load(_ d: UserDefaults) -> RecordOptions {
        RecordOptions(countdown: d.integer(forKey: Pref.recordCountdown), clicks: d.bool(forKey: Pref.recordClicks),
                      keys: Keys(rawValue: d.string(forKey: Pref.recordKeys) ?? "") ?? .off, dim: d.bool(forKey: Pref.recordDim),
                      systemAudio: d.bool(forKey: Pref.systemAudio),
                      microphone: d.bool(forKey: Pref.microphone) ? d.string(forKey: Pref.microphoneID) ?? "" : nil,
                      style: IslandStyle.load(d))
    }
}

/// 녹화에 보여 줄 키 글자. 빠르게 이어 친 글자는 한 줄로 모으고, 같은 단축키를 반복하면 횟수를 붙인다.
struct KeyCaption {
    let mode: RecordOptions.Keys
    private var last = "", count = 0, typed = "", at = -Double.infinity
    init(mode: RecordOptions.Keys) { self.mode = mode }

    /// 보여 줄 글. 표시하지 않는 키라면 nil.
    mutating func add(_ combo: KeyCombo, characters: String?, at time: TimeInterval) -> String? {
        let recent = time - at < 1.5
        if combo.isAllowed {
            guard mode != .off else { return nil }
            count = recent && last == combo.title ? count + 1 : 1
            last = combo.title; typed = ""; at = time
            return count > 1 ? "\(last) ×\(count)" : last
        }
        guard mode == .all else { return nil }
        let plain = characters.flatMap { s in
            !s.isEmpty && s.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) } ? s : nil
        }
        typed = String(((recent ? typed : "") + (plain ?? (combo.code == kVK_Space ? " " : combo.keyName))).suffix(120))
        last = ""; count = 0; at = time
        return String(Hangul.compose(typed).suffix(24))
    }
}

/// 녹화 영역 위에 놓는 투명한 창. 클릭 위치와 누른 키를 그리며, 이 창만 녹화에 함께 찍힌다.
@MainActor
final class RecordOverlay {
    private let panel: KeyPanel
    private let root = CALayer()
    private var monitors: [Any] = []
    private var press: CAShapeLayer?
    private var caption: CALayer?
    private var captions: KeyCaption
    private var hide: DispatchWorkItem?
    private let rect: CGRect, scale: CGFloat

    init(rect: CGRect, scale: CGFloat, clicks: Bool, keys: RecordOptions.Keys) {
        self.rect = rect; self.scale = scale
        captions = KeyCaption(mode: keys)
        panel = KeyPanel.overlay(frame: rect, level: .statusBar)
        panel.ignoresMouseEvents = true
        let v = NSView()
        v.layer = root
        v.wantsLayer = true
        root.masksToBounds = true
        panel.contentView = v
        panel.orderFrontRegardless()
        Capture.visibleWindows.insert(CGWindowID(panel.windowNumber))
        if clicks {
            watch([.leftMouseDown, .rightMouseDown]) { $0.down(at: NSEvent.mouseLocation, right: $1.type == .rightMouseDown) }
            watch([.leftMouseDragged, .rightMouseDragged]) { me, _ in me.drag(to: NSEvent.mouseLocation) }
            watch([.leftMouseUp, .rightMouseUp]) { me, _ in me.up() }
        }
        if keys != .off {
            watch(.keyDown) { me, e in
                // 비밀번호 칸처럼 보안 입력 중일 때는 어떤 키도 보여 주지 않는다.
                guard !e.isARepeat, !IsSecureEventInputEnabled() else { return }
                me.key(KeyCombo(Int(e.keyCode), e.modifierFlags), characters: e.characters)
            }
        }
    }
    private func watch(_ mask: NSEvent.EventTypeMask, _ run: @escaping @MainActor (RecordOverlay, NSEvent) -> Void) {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { if let self { run(self, e) } }
        }) { monitors.append(m) }
    }
    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hide?.cancel()
        Capture.visibleWindows.remove(CGWindowID(panel.windowNumber))
        panel.close()
    }

    // MARK: 클릭

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - rect.minX, y: p.y - rect.minY) }

    func down(at p: CGPoint, right: Bool = false) {
        up()
        guard rect.contains(p) else { return }
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -20, y: -20, width: 40, height: 40), transform: nil)
        let color: NSColor = right ? .systemBlue : .systemYellow
        ring.fillColor = color.withAlphaComponent(0.35).cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 3
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.position = local(p)
        root.addSublayer(ring)
        CATransaction.commit()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.4; grow.toValue = 1; grow.duration = 0.12
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(grow, forKey: "grow")
        press = ring
    }
    func drag(to p: CGPoint) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        press?.position = local(p)
        CATransaction.commit()
    }
    func up() {
        guard let ring = press else { return }
        press = nil
        // 아주 짧은 클릭도 보이도록 잠깐 머문 뒤 퍼지며 사라진다.
        let fade = CABasicAnimation(keyPath: "opacity"), grow = CABasicAnimation(keyPath: "transform.scale")
        fade.fromValue = 1; fade.toValue = 0
        grow.fromValue = 1; grow.toValue = 1.5
        let group = CAAnimationGroup()
        group.animations = [fade, grow]
        group.duration = 0.3
        group.beginTime = CACurrentMediaTime() + 0.12
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "out")
        CATransaction.commit()
    }

    // MARK: 키

    func key(_ combo: KeyCombo, characters: String?) {
        guard let text = captions.add(combo, characters: characters, at: ProcessInfo.processInfo.systemUptime) else { return }
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.white])
        let size = string.size(), w = min(rect.width - 16, max(48, size.width.rounded(.up) + 32)), h = size.height.rounded(.up) + 16
        guard w > 40 else { return }
        let box = CALayer(), label = CATextLayer()
        box.frame = CGRect(x: (rect.width - w) / 2, y: min(28, max(4, (rect.height - h) / 2)), width: w, height: h)
        box.backgroundColor = CGColor(gray: 0.08, alpha: 0.82)
        box.cornerRadius = 12
        label.string = string
        label.contentsScale = scale
        label.alignmentMode = .center
        label.truncationMode = .start
        label.frame = CGRect(x: 12, y: 8, width: w - 24, height: size.height.rounded(.up))
        box.addSublayer(label)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        caption?.removeFromSuperlayer()
        root.addSublayer(box)
        CATransaction.commit()
        caption = box
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.25)
                CATransaction.setCompletionBlock { box.removeFromSuperlayer() }
                box.opacity = 0
                CATransaction.commit()
                if self?.caption === box { self?.caption = nil }
            }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}

/// 녹화 영역 밖을 어둡게 덮는다. 클릭은 그대로 통과하고 녹화에는 찍히지 않는다.
@MainActor
func makeDimPanel(around rect: CGRect, on screen: NSScreen) -> KeyPanel? {
    guard !rect.contains(screen.frame) else { return nil }
    let p = KeyPanel.overlay(frame: screen.frame, level: .floating)
    p.ignoresMouseEvents = true
    let path = CGMutablePath(), mask = CAShapeLayer(), v = NSView()
    path.addRect(CGRect(origin: .zero, size: screen.frame.size))
    path.addRect(rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
    mask.path = path
    mask.fillRule = .evenOdd
    mask.fillColor = CGColor(gray: 0, alpha: 0.4)
    v.layer = mask
    v.wantsLayer = true
    p.contentView = v
    p.orderFrontRegardless()
    return p
}

/// 다른 앱에서 누른 키를 보려면 손쉬운 사용 권한이 필요하다.
enum KeyAccess {
    static var allowed: Bool { AXIsProcessTrusted() }
    /// 서명이 바뀌기 전의 앱에 준 권한은 목록에 켜져 있어도 적용되지 않는다. 앱에서는 두 경우를 구분할 수 없다.
    static let hint = "이미 켜져 있다면 목록에서 Softshot을 지우고 다시 허용하세요."
    static func request() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
