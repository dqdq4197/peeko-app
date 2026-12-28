import AVFoundation
import AppKit

struct CameraDevice: Identifiable, Equatable {
    let id: String, name: String
    static func all() -> [CameraDevice] {
        if CameraFeed.fake != nil { return [CameraDevice(id: "face", name: "FaceTime HD 카메라"), CameraDevice(id: "phone", name: "iPhone 카메라")] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified)
            .devices.map { CameraDevice(id: $0.uniqueID, name: $0.localizedName) }
    }
}

enum CameraAccess {
    /// 점검할 때만 정한다.
    static var forced: Bool?
    private static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var allowed: Bool { forced ?? (status == .authorized) }
    static var denied: Bool { forced.map { !$0 } ?? (status == .denied || status == .restricted) }
    /// 아직 정하지 않았을 때만 macOS가 묻는다.
    static func request() async -> Bool { if let forced { return forced }; return await AVCaptureDevice.requestAccess(for: .video) }
    static func openSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) }
}

/// 카메라에서 장면을 받는다. 화면에 보일 것은 가장 새것만 남기고, 녹화하는 동안에는 모두 넘긴다.
final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// 점검에서 카메라 대신 쓰는 그림. 켠 뒤 지난 때를 받는다.
    static var fake: ((Double) -> CVPixelBuffer?)?
    let id: String
    private let session = AVCaptureSession(), work = DispatchQueue(label: "peeko.camera.work"), queue = DispatchQueue(label: "peeko.camera")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?, tap: ((CVPixelBuffer, CMTime) -> Void)?, timer: DispatchSourceTimer?

    init(_ id: String) {
        self.id = id
        super.init()
        if let fake = Self.fake {
            let t = DispatchSource.makeTimerSource(queue: queue), from = CACurrentMediaTime()
            t.schedule(deadline: .now(), repeating: 1.0 / 30)
            t.setEventHandler { [weak self] in if let b = fake(CACurrentMediaTime() - from) { self?.take(b, CMClockGetTime(CMClockGetHostTimeClock())) } }
            t.resume(); timer = t
            return
        }
        work.async { [self] in
            guard let device = AVCaptureDevice(uniqueID: id) ?? AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { return }
            let output = AVCaptureVideoDataOutput()
            session.beginConfiguration()
            session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            guard session.canAddInput(input), session.canAddOutput(output) else { session.commitConfiguration(); return }
            session.addInput(input)
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()
        }
    }
    func stop() {
        timer?.cancel(); timer = nil
        film(nil)
        work.async { [session] in if session.isRunning { session.stopRunning() } }
    }
    /// 녹화하는 동안 모든 장면을 받는다. 시각은 화면 녹화와 같은 시계로 맞춘다.
    func film(_ run: ((CVPixelBuffer, CMTime) -> Void)?) { lock.lock(); tap = run; lock.unlock() }
    var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latest }
    private func take(_ b: CVPixelBuffer, _ t: CMTime) { lock.lock(); latest = b; let run = tap; lock.unlock(); run?(b, t) }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let b = sample.imageBuffer else { return }
        let host = CMClockGetHostTimeClock(), t = sample.presentationTimeStamp
        take(b, session.synchronizationClock.map { CMSyncConvertTime(t, from: $0, to: host) } ?? t)
    }
}

/// 녹화할 영역의 구석에 떠 있는 내 모습. 영역을 고를 때부터 녹화가 끝날 때까지 같은 창을 쓴다.
/// 얼굴 창만 영상에 찍히고, 앉을 자리와 손잡이는 따로 있는 창이라 찍히지 않는다.
@MainActor
final class FaceCam {
    private(set) static var current: FaceCam?
    static var defaults = UserDefaults.standard
    /// 다른 기능을 점검하는 동안에는 진짜 카메라를 켜지 않는다.
    static var usable: Bool { CameraFeed.fake != nil || !CommandLine.arguments.contains { $0.hasPrefix("--") && $0.hasSuffix("-test") } }
    static func mirrored(_ d: UserDefaults) -> Bool { d.object(forKey: Pref.cameraMirror) as? Bool ?? true }

    private let feed: CameraFeed, art = FaceLayers()
    private let seats: KeyPanel, film: KeyPanel, touch: KeyPanel
    private let hands = Hands(), tip = BadgeLayer(), wait = CALayer()
    private var ticker: FrameTicker?
    private weak var owner: AnyObject?
    private var covers: () -> [CGRect] = { [] }, leaving: DispatchWorkItem?
    private var area = CGRect.zero, jump = true, up = false
    /// 화면에 걸린 장면이 카메라로 돌아가 다시 쓰이지 않게 잡아 둔다.
    private var held: [CVPixelBuffer] = []
    private var hold: (sizing: Bool, from: CGPoint, by: CGSize, size: Double, moved: Bool)?
    private(set) var recording = false
    private(set) var look: FaceLook

    private init(_ id: String) {
        feed = CameraFeed(id)
        look = Self.load()
        func panel() -> KeyPanel {
            let p = KeyPanel.overlay(frame: .zero, level: .screenSaver), v = NSView()
            p.ignoresMouseEvents = true; p.becomesKeyOnlyIfNeeded = true
            v.wantsLayer = true; p.contentView = v
            return p
        }
        seats = panel(); film = panel(); touch = panel()
        touch.contentView = hands; hands.cam = self
        seats.contentView?.layer?.addSublayer(art.back); film.contentView?.layer?.addSublayer(art.box); hands.layer?.addSublayer(art.front)
        tip.contentsScale = 2; tip.opacity = 0; tip.set("끌어서 옮기기  ·  구석에 붙습니다"); hands.layer?.addSublayer(tip)
        // 카메라가 켜지는 동안 빈 동그라미로 두지 않는다.
        wait.contents = NSImage(systemSymbolName: "person.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 60, weight: .regular).applying(.init(paletteColors: [.white.withAlphaComponent(0.35)])))
        wait.contentsGravity = .resizeAspect; art.box.addSublayer(wait)
        ticker = FrameTicker(hands) { [weak self] in self?.tick() }
    }
    private static func load() -> FaceLook {
        var l = defaults.data(forKey: Pref.cameraLook).flatMap { try? JSONDecoder().decode(FaceLook.self, from: $0) }?.checked() ?? FaceLook()
        l.shown = true; l.flipped = mirrored(defaults)
        return l
    }
    private func save() { if let d = try? JSONEncoder().encode(look) { Self.defaults.set(d, forKey: Pref.cameraLook) } }

    // MARK: 켜고 끄기

    private static func take(_ id: String) -> FaceCam {
        if let c = current { if c.feed.id == id || id.isEmpty { c.leaving?.cancel(); c.leaving = nil; return c }; c.close() }
        let c = FaceCam(id); current = c
        return c
    }
    /// 영역을 고르는 화면 위에 띄운다. 막대를 가리는 동안에는 흐려져 비켜 준다.
    static func show(_ area: CGRect, camera id: String, for owner: AnyObject, covers: @escaping () -> [CGRect]) {
        guard usable, CameraAccess.allowed else { return }
        let c = take(id)
        c.owner = owner; c.covers = covers; c.look.flipped = mirrored(defaults)
        c.place(area, level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1))
    }
    /// 녹화가 끝날 때까지 띄워 두고 영상에도 찍히게 한다.
    static func record(_ area: CGRect, camera id: String) {
        let c = take(id)
        c.owner = nil; c.covers = { [] }; c.recording = true
        c.look.flipped = mirrored(defaults)
        c.place(area, level: NSWindow.Level(NSWindow.Level.statusBar.rawValue - 1))
        Capture.visibleWindows.insert(c.window)
    }
    /// 녹화하는 창을 따라간다.
    func move(to r: CGRect) { if recording, up { place(r, level: film.level) } }
    func hide(for o: AnyObject) { if owner === o, up { lower() } }
    /// 고르기에서 카운트다운으로, 다시 녹화하기로 이어질 때 카메라가 꺼졌다 켜지지 않게 잠시 기다린다.
    func leave() {
        lower(); recording = false; owner = nil; hold = nil
        Capture.visibleWindows.remove(window)
        feed.film(nil)
        leaving?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.close() } }
        leaving = w; Moment.after(2, w)
    }
    static func end() { current?.close() }
    private func close() {
        leaving?.cancel(); lower(); ticker?.stop(); ticker = nil; feed.stop()
        Capture.visibleWindows.remove(window)
        for p in [seats, film, touch] { p.close() }
        if Self.current === self { Self.current = nil }
    }
    private func lower() { up = false; hold = nil; for p in [seats, film, touch] { p.orderOut(nil) } }
    private func place(_ r: CGRect, level: NSWindow.Level) {
        let panels = [seats, film, touch]
        for p in panels where p.level != level { p.level = level }
        if r != area { area = r; jump = true; for p in panels { p.setFrame(r, display: false) }
            // 창틀만 먼저 바뀐 장면이 찍히지 않게 얼굴 자리도 바로 맞춘다.
            if up { tick() }
        }
        guard !up else { return }
        up = true; jump = true; tick()
        for p in panels { p.orderFrontRegardless() }
        let grow = CABasicAnimation(keyPath: "opacity"); grow.fromValue = 0; grow.duration = 0.2; film.contentView?.layer?.add(grow, forKey: "appear")
    }

    // MARK: 녹화

    var window: CGWindowID { CGWindowID(film.windowNumber) }
    /// 카메라 장면의 크기.
    var size: (width: Int, height: Int)? { feed.frame.map { (CVPixelBufferGetWidth($0), CVPixelBufferGetHeight($0)) } }
    /// 첫 장면이 올 때까지 기다린다.
    func wait() async -> Bool {
        for _ in 0..<80 { if feed.frame != nil { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return false
    }
    func film(_ run: ((CVPixelBuffer, CMTime) -> Void)?) { feed.film(run) }

    // MARK: 그리기

    /// 얼굴이 놓인 자리(화면 전체 좌표).
    var spot: CGRect? { up ? art.spot?.offsetBy(dx: area.minX, dy: area.minY) : nil }
    var grip: CGPoint? { art.grip.map { CGPoint(x: $0.x + area.minX, y: $0.y + area.minY) } }
    /// 마우스가 있는 곳. 점검에서는 정해 둔 곳을 쓴다.
    var locate: () -> CGPoint = { NSEvent.mouseLocation }
    private var over: Bool {
        let p = locate()
        if let g = grip, hypot(p.x - g.x, p.y - g.y) < 13 { return true }
        guard let s = spot else { return false }
        return FaceReader.path(s, look.shape.radius(s.size)).contains(p)
    }
    func tick() {
        guard up else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if let b = feed.frame, b !== held.last {
            held.append(b); if held.count > 3 { held.removeFirst() }
            art.feed.contents = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue()
            // 투명한 창 안의 그림만 바뀌면 macOS가 녹화 화면을 새로 그리지 않을 때가 있어, 창도 눈에 안 띄게 건드린다.
            if recording { film.alphaValue = film.alphaValue == 1 ? 0.995 : 1 }
        }
        let away = hold == nil && spot.map { s in covers().contains { $0.insetBy(dx: -6, dy: -6).intersects(s) } } == true
        if !recording { let goal: CGFloat = away ? 0.12 : 1; if abs(film.alphaValue - goal) > 0.01 { film.alphaValue += (goal - film.alphaValue) * 0.25 } else { film.alphaValue = goal } }
        let on = !away && (hold != nil || over)
        if touch.ignoresMouseEvents == on { touch.ignoresMouseEvents = !on; if !on { hands.left() } }
        var hand = FaceLayers.Hand()
        if let h = hold { hand.sizing = h.sizing; if !h.sizing, h.moved { hand.moving = true; hand.offset = CGSize(width: h.by.width, height: -h.by.height) } }
        art.update(FaceShow(look: look, spans: [], from: 0, to: 0), deck: nil, ready: true, at: 0, view: .unit, size: area.size, live: false, seat: on, hand: hand, still: jump || Motion.still && hold == nil)
        jump = false
        let b = art.box.bounds, side = min(b.width, b.height) * 0.46
        wait.isHidden = feed.frame != nil; wait.frame = CGRect(x: b.midX - side / 2, y: b.midY - side / 2, width: side, height: side)
        let hint: Float = on && hold == nil && !Self.defaults.bool(forKey: Pref.cameraMoved) ? 1 : 0
        if tip.opacity != hint { tip.opacity = hint }
        if hint > 0, let s = art.spot { tip.center(CGPoint(x: s.midX, y: s.maxY + 34 < area.height ? s.maxY + 22 : s.minY - 22), in: CGRect(origin: .zero, size: area.size)) }
    }

    /// 지금 클릭을 받는지. 아니면 아래에 있는 앱이 받는다.
    var catches: Bool { up && !touch.ignoresMouseEvents }
    /// 점검에서 마우스를 움직이지 않고 누른다.
    func send(_ t: NSEvent.EventType, _ p: CGPoint) {
        guard catches, let e = NSEvent.mouseEvent(with: t, location: touch.convertPoint(fromScreen: p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: touch.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        touch.sendEvent(e)
    }

    // MARK: 손

    private func down(_ p: CGPoint, clicks: Int) {
        if let g = grip, hypot(p.x - g.x, p.y - g.y) < 13 {
            if clicks == 2 { look.size = FaceLook().size; save(); return }
            hold = (true, p, .zero, look.size, false)
        } else { hold = (false, p, .zero, look.size, false); NSCursor.closedHand.set() }
    }
    private func pull(_ p: CGPoint) {
        guard var h = hold else { return }
        let dx = p.x - h.from.x, dy = p.y - h.from.y
        if !h.moved { guard hypot(dx, dy) > 3 else { return }; h.moved = true; Self.defaults.set(true, forKey: Pref.cameraMoved) }
        h.by = CGSize(width: dx, height: dy); hold = h
        if h.sizing { look.size = look.sized(h.size, dx, dy, in: area.size) }
    }
    private func drop() {
        guard let h = hold else { return }
        hold = nil
        if !h.sizing, h.moved, let s = art.spot {
            let to = FaceLook.Corner.at(right: s.midX > area.width / 2, bottom: s.midY < area.height / 2)
            if to != look.corner { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now); look.corner = to }
        }
        save()
    }

    /// 얼굴 위에 마우스가 있을 때만 클릭을 받는다.
    final class Hands: NSView {
        fileprivate weak var cam: FaceCam?
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; setAccessibilityElement(true); setAccessibilityLabel("내 모습") }
        required init?(coder: NSCoder) { fatalError() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        private func point(_ e: NSEvent) -> CGPoint { window?.convertPoint(toScreen: e.locationInWindow) ?? .zero }
        override func mouseMoved(with e: NSEvent) { if cam?.hold == nil { NSCursor.openHand.set() } }
        fileprivate func left() { NSCursor.arrow.set() }
        override func mouseDown(with e: NSEvent) { cam?.down(point(e), clicks: e.clickCount) }
        override func mouseDragged(with e: NSEvent) { cam?.pull(point(e)) }
        override func mouseUp(with e: NSEvent) { cam?.drop(); NSCursor.openHand.set() }
    }
}
