import AppKit
import Carbon.HIToolbox

struct RecordOptions {
    enum Keys: String { case off, shortcuts, all }
    var countdown = 0, pointer = PointerStyle(mode: .off), keys = Keys.off, dim = false
    var systemAudio = false
    /// 1초에 담을 장수. 화면이 따라오지 못하면 화면에 맞춘다.
    var rate = Pace.usual
    /// 마이크 장치. 안 쓰면 nil, 시스템 기본은 "".
    var microphone: String?
    /// 내 모습을 찍을 카메라. 안 쓰면 nil, 있는 것 가운데 첫 번째는 "".
    var camera: String?
    /// 녹화가 끝나면 GIF로 바꾼다. 소리는 녹음하지 않는다.
    var gif = false
    /// 나중에 포인터를 고칠 수 있게 포인터 없는 화면도 함께 찍는다.
    var raw = true
    /// 조작 버튼을 노치에 둘지, 영역 아래 막대에 둘지.
    var style = IslandStyle.bar

    static var current: RecordOptions { load(.standard) }
    static func load(_ d: UserDefaults) -> RecordOptions {
        RecordOptions(countdown: d.integer(forKey: Pref.recordCountdown), pointer: .load(d),
                      keys: Keys(rawValue: d.string(forKey: Pref.recordKeys) ?? "") ?? .off, dim: d.bool(forKey: Pref.recordDim),
                      systemAudio: d.bool(forKey: Pref.systemAudio), rate: Pace.load(d),
                      microphone: d.bool(forKey: Pref.microphone) ? d.string(forKey: Pref.microphoneID) ?? "" : nil,
                      camera: d.bool(forKey: Pref.camera) ? d.string(forKey: Pref.cameraID) ?? "" : nil,
                      raw: d.object(forKey: Pref.recordRaw) as? Bool ?? true, style: IslandStyle.load(d))
    }
}

/// 녹화에 보여 줄 키 글자. 빠르게 이어 친 글자는 한 줄로 모으고, 같은 단축키를 반복하면 횟수를 붙인다.
struct KeyCaption {
    let mode: RecordOptions.Keys
    private var last = "", count = 0, typed = "", at = -Double.infinity, capital = -Double.infinity
    init(mode: RecordOptions.Keys) { self.mode = mode }

    /// 보여 줄 글. 표시하지 않는 키라면 nil.
    mutating func add(_ combo: KeyCombo, characters: String?, at time: TimeInterval) -> String? {
        let recent = time - at < 1.5
        // ⇧를 누른 채 대문자를 이어 쓰는 중의 빈칸과 지우기는 글을 쓰는 것이다.
        let writing = time - capital < 1.5 && [kVK_Space, kVK_Delete].contains(combo.code)
        capital = combo.modifiers == .shift && (writing || characters?.first.map { $0.isASCII && $0.isUppercase } == true) ? time : -Double.infinity
        if combo.isAllowed || combo.isShifted && !writing {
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
        // 빈칸만 있으면 아무것도 없는 상자로 보인다.
        return typed.allSatisfy { $0 == " " } ? combo.keyName : String(Hangul.compose(typed).suffix(24))
    }
}

/// 녹화 영역 위에 놓는 투명한 창. 포인터 강조와 누른 키를 그리며, 이 창만 녹화에 함께 찍힌다.
/// 포인터 없는 화면에는 누른 키만 남아야 하므로 창을 따로 쓴다.
@MainActor
final class RecordOverlay {
    private var panels: [KeyPanel] = []
    private let root = CALayer()
    private(set) var pointerWindow: CGWindowID?, keysWindow: CGWindowID?
    /// 따라가던 창이 숨어 있는 동안에는 강조하지 않는다.
    var asleep = false
    private var monitors: [Any] = [], ear: KeyEar?
    private(set) var pointer: PointerMark?
    private var ticker: FrameTicker?
    /// 포인터가 있는 곳. 점검에서는 정해 둔 길을 따라가게 한다.
    var locate: () -> CGPoint = { NSEvent.mouseLocation }
    private var caption: CALayer?
    private var captions: KeyCaption
    private var hide: DispatchWorkItem?
    /// 이때까지는 그림이 바뀌고 있다고 본다.
    private var busy = 0.0, spot = CGPoint.zero
    private var rect: CGRect, keysRect: CGRect
    private let scale: CGFloat

    init(rect: CGRect, scale: CGFloat, pointer style: PointerStyle, keys: RecordOptions.Keys) {
        self.rect = rect; keysRect = rect; self.scale = scale
        captions = KeyCaption(mode: keys)
        if style.mode != .off {
            let mark = PointerMark(style: style)
            let layer = CALayer(), v = lay(layer)
            pointerWindow = panels.last.map { CGWindowID($0.windowNumber) }
            layer.addSublayer(mark.layer)
            pointer = mark
            ticker = FrameTicker(v) { [weak self] in self?.follow(); self?.nudge() }
            watch([.leftMouseDown, .rightMouseDown]) { $0.down(at: $0.locate(), right: $1.type == .rightMouseDown) }
            watch([.leftMouseUp, .rightMouseUp]) { me, _ in me.up() }
        }
        if keys != .off {
            let v = lay(root)
            keysWindow = panels.last.map { CGWindowID($0.windowNumber) }
            if ticker == nil { ticker = FrameTicker(v) { [weak self] in self?.nudge() } }
            ear = KeyEar { [weak self] e in
                // 비밀번호 칸처럼 보안 입력 중일 때는 어떤 키도 보여 주지 않는다.
                guard !e.isARepeat, !IsSecureEventInputEnabled() else { return }
                self?.key(KeyCombo(Int(e.keyCode), e.modifierFlags), characters: e.characters)
            }
        }
    }
    @discardableResult private func lay(_ layer: CALayer) -> NSView {
        let p = KeyPanel.overlay(frame: rect, level: .statusBar), v = NSView()
        p.ignoresMouseEvents = true
        v.layer = layer
        v.wantsLayer = true
        layer.masksToBounds = true
        p.contentView = v
        p.orderFrontRegardless()
        Capture.visibleWindows.insert(CGWindowID(p.windowNumber))
        panels.append(p)
        return v
    }
    private func watch(_ mask: NSEvent.EventTypeMask, _ run: @escaping @MainActor (RecordOverlay, NSEvent) -> Void) {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { if let self { run(self, e) } }
        }) { monitors.append(m) }
    }
    /// 녹화하는 창을 따라간다. keys는 누른 키를 보여 줄 자리로, 창이 화면 밖으로 나가도 화면 안에 있다.
    func move(to r: CGRect, keys k: CGRect? = nil) {
        let k = k ?? r
        guard r != rect || k != keysRect else { return }
        rect = r; keysRect = k
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for p in panels { p.setFrame(CGWindowID(p.windowNumber) == keysWindow ? k : r, display: false) }
        // 떠 있는 키 표시도 새 크기의 가운데로 옮긴다.
        if let c = caption { c.frame.origin.x = (k.width - c.frame.width) / 2 }
    }
    /// 떠 있는 키 표시의 자리(창 안 좌표).
    var shown: CGRect? { caption?.frame }
    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        ear?.close(); ear = nil
        ticker?.stop(); ticker = nil
        hide?.cancel()
        for p in panels { Capture.visibleWindows.remove(CGWindowID(p.windowNumber)); p.close() }
        panels = []
    }

    // MARK: 포인터

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - rect.minX, y: p.y - rect.minY) }

    func down(at p: CGPoint, right: Bool = false) {
        guard !asleep, rect.contains(p) else { return }
        pointer?.down(at: local(p), right: right); wake()
    }
    func up() { pointer?.up(); wake() }
    /// 화면이 그려질 때마다 포인터 자리에 맞춘다. 마우스 이벤트를 기다리면 한 박자 늦는다.
    private func follow() {
        let p = locate()
        pointer?.move(to: local(p), inside: !asleep && rect.contains(p))
        if p != spot { spot = p; wake() }
    }
    private func wake() { busy = Moment.now + 1.2 }
    /// 투명한 창 안의 그림만 바뀌면 macOS가 녹화 화면을 새로 그리지 않아, 사라진 강조와 키가 영상에 끝까지 남을 때가 있다.
    /// 바뀌는 동안에는 창의 투명도를 눈에 안 띄게 건드려 다시 그리게 한다.
    private func nudge() {
        let on = Moment.now < busy
        for p in panels { let a: CGFloat = on && p.alphaValue == 1 ? 0.99 : 1; if p.alphaValue != a { p.alphaValue = a } }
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
        wake()
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.25)
                CATransaction.setCompletionBlock { box.removeFromSuperlayer() }
                box.opacity = 0
                CATransaction.commit()
                self?.wake()
                if self?.caption === box { self?.caption = nil }
            }
        }
        hide = work
        Moment.after(1.5, work)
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

/// 다른 앱에서 누른 키를 듣기만 한다. 막거나 대신 누르지 않으므로 '입력 모니터링'이면 된다.
@MainActor
final class KeyEar {
    private var port: CFMachPort?, source: CFRunLoopSource?, monitor: Any?
    private let heard: (NSEvent) -> Void

    init(_ heard: @escaping (NSEvent) -> Void) {
        self.heard = heard
        guard KeyAccess.allowed else { return }
        // 입력 모니터링 없이 만들면 녹화하는 중에 macOS가 묻는 창을 띄운다. 손쉬운 사용만 켜 두었으면 전에 쓰던 길로 듣는다.
        if KeyAccess.listens { port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: { _, type, e, me in
            if let me { let ear = Unmanaged<KeyEar>.fromOpaque(me).takeUnretainedValue(); MainActor.assumeIsolated { ear.take(type, e) } }
            return Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) }
        if let port {
            source = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        } else {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in MainActor.assumeIsolated { heard(e) } }
        }
    }
    func take(_ type: CGEventType, _ e: CGEvent) {
        // 앱이 잠깐 바쁘면 macOS가 듣기를 끈다.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let port { CGEvent.tapEnable(tap: port, enable: true) }; return }
        guard type == .keyDown, let n = NSEvent(cgEvent: e), Self.outside(KeyCombo(Int(n.keyCode), n.modifierFlags), to: pid_t(e.getIntegerValueField(.eventTargetUnixProcessID))) else { return }
        heard(n)
    }
    /// 다른 앱에 누른 키인지. Peeko의 창에 쓴 글과 녹화를 멈추는 단축키는 영상에 나오지 않아야 한다.
    static func outside(_ c: KeyCombo, to pid: pid_t) -> Bool { pid != getpid() && !HotKeys.shared.owns(c) }
    func close() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        port = nil; source = nil; monitor = nil
    }
}

/// 다른 앱에서 누른 키를 보려면 입력 모니터링 권한이 필요하다. 전에 손쉬운 사용을 켜 두었으면 그것으로도 된다.
enum KeyAccess {
    static var listens: Bool { CGPreflightListenEventAccess() }
    /// 점검할 때만 정한다.
    nonisolated(unsafe) static var forced: Bool?
    static var allowed: Bool { forced ?? (listens || ControlAccess.scope == .all) }
    /// 서명이 바뀌기 전의 앱에 준 권한은 목록에 켜져 있어도 적용되지 않는다. 앱에서는 두 경우를 구분할 수 없다.
    static let hint = "이미 켜져 있다면 목록에서 Peeko를 지우고 다시 허용하세요."
    static func request() {
        _ = CGRequestListenEventAccess()
    }
    /// macOS가 묻고, 설정이 열리면 안내가 따라간다.
    @MainActor static func ask(home: @escaping () -> CGRect? = { nil }, then: @escaping () -> Void = {}) {
        request(); PermitCard.lead(.keys, open: false, home: home, then: then)
    }
}
