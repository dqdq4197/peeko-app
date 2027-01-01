import AppKit
import ScreenCaptureKit
import SwiftUI

/// 조작 패널을 영역 바로 아래(자리가 없으면 위, 그래도 없으면 화면 안쪽 하단)에 놓는다.
@MainActor
func makeControlPanel<V: View>(_ view: V, near rect: CGRect, on screen: NSScreen) -> KeyPanel {
    let host = FirstMouseHost(rootView: view)
    let size = host.fittingSize, area = screen.visibleFrame
    var y = rect.minY - size.height - 12
    if y < area.minY { y = rect.maxY + 12 }
    if y + size.height > area.maxY { y = area.minY + 16 }
    let x = min(max(rect.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
    let p = KeyPanel.overlay(frame: CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), level: .statusBar)
    p.contentView = host
    p.isMovableByWindowBackground = true
    // 버튼을 눌러도 쓰던 앱이 키보드를 계속 받는다. 포커스를 가져오면 키 표시도 끊긴다.
    p.becomesKeyOnlyIfNeeded = true
    p.allowsToolTipsWhenApplicationIsInactive = true
    p.alphaValue = 0
    p.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
    return p
}

/// 화면이 바뀔 때마다 프레임을 받아 바로 이어 붙인다. 이어 붙이는 동안 밀린 프레임은 건너뛰고 가장 새것을 쓴다.
private final class ScrollFeed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Report { var outcome: Stitcher.Outcome?, pixels: Int, offset: Int, position: Int, upward: Bool, most: Int, preview: Peek? }
    /// from은 그림의 맨 위가 전체의 맨 위에서 떨어진 거리(pt).
    struct Peek { var image: CGImage, from: CGFloat, above: Bool, below: Bool }
    let queue = DispatchQueue(label: "peeko.scroll", qos: .userInteractive)
    var onReport: (@MainActor (Report) -> Void)?
    var onError: (@MainActor (Error) -> Void)?
    private let thumb: CGSize, most: Int?
    private var stitcher: Stitcher?, shown = 0.0, waiting = false

    init(thumb: CGSize, most: Int?) { self.thumb = thumb; self.most = most }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let b = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return }
        let s = stitcher ?? Stitcher(width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b), most: most)
        stitcher = s
        let outcome = s.add(base.assumingMemoryBound(to: UInt8.self), rowBytes: CVPixelBufferGetBytesPerRow(b))
        // 미리보기는 눈으로 따라갈 만큼만 새로 그린다. 스크롤이 멈추면 새 프레임이 오지 않으므로 마지막 모습은 따로 챙긴다.
        // 이미 찍은 곳을 지날 때는 그림이 그대로이므로, 보이는 자리가 밀릴 때만 그린다.
        var preview: Peek?
        let stale = outcome != .moved || s.slid(width: Int(thumb.width * 2), height: Int(thumb.height * 2))
        if thumb.width > 0, stale, outcome != .noMatch, !waiting {
            if CACurrentMediaTime() - shown > 0.012 { preview = draw(s) }
            else { waiting = true; queue.asyncAfter(deadline: .now() + 0.02) { self.waiting = false; self.report(nil, s, self.draw(s)) } }
        }
        report(outcome, s, preview)
    }
    private func draw(_ s: Stitcher) -> Peek? {
        shown = CACurrentMediaTime()
        return s.peek(width: Int(thumb.width * 2), height: Int(thumb.height * 2)).map { Peek(image: $0.image, from: CGFloat($0.from / 2), above: $0.above, below: $0.below) }
    }
    private func report(_ outcome: Stitcher.Outcome?, _ s: Stitcher, _ preview: Peek?) {
        let r = Report(outcome: outcome, pixels: s.totalHeight, offset: s.offset, position: s.position, upward: s.upward, most: s.maxHeight, preview: preview)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onReport?(r) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { Task { @MainActor in self.onError?(error) } }

    func result(here: Bool) async -> CGImage? { await withCheckedContinuation { c in queue.async { c.resume(returning: self.stitcher?.result(here: here)) } } }
}

@MainActor
final class ScrollCapture: ObservableObject {
    private(set) static var current: ScrollCapture?
    static var isRunning: Bool { current != nil }
    /// 점검할 때 결과를 카드 대신 받는다.
    static var onResult: ((CGImage?) -> Void)?
    /// 점검할 때 가장 긴 길이를 줄인다.
    static var most: Int?
    var windows: [NSWindow] { panels + [marks?.panel].compactMap { $0 } }

    enum Phase: Equatable { case ready, joining, back, lost, auto, away, waiting, stuck, end, permission, full, saving }
    /// 길이 안내. 창을 띄워 묻지 않고 막대 안에서만 알린다.
    enum Length: Equatable { case fine, long, nearly(Int) }
    /// 이보다 길면 그림을 줄여서 보여 주는 앱이 있다. 이 앱도 다른 그림에 붙일 때 이 크기로 줄인다.
    static let long = Insert.maxSide
    static func length(_ pixels: Int, most: Int) -> Length {
        pixels * 100 >= most * 85 ? .nearly(most - pixels) : pixels > long ? .long : .fine
    }
    @Published private(set) var phase = Phase.ready
    @Published private(set) var pixels = 0
    @Published private(set) var auto = false
    @Published private(set) var preview: CGImage?
    /// 미리보기 밖으로 위아래에 더 있는지.
    @Published private(set) var more = More()
    struct More: Equatable { var above = false, below = false }
    private var from: CGFloat = 0
    @Published private(set) var length = Length.fine
    /// 길다는 말은 처음 넘었을 때 잠깐만 한다.
    @Published private(set) var tellsLong = false
    /// 되돌아갔거나 놓쳤을 때, 미리보기에서 지금 보는 자리.
    @Published private(set) var spot: ClosedRange<CGFloat>?
    /// 자동 스크롤이 갈 쪽. 마지막으로 스크롤한 쪽을 따라가고, 단추의 화살표로 미리 보여 준다.
    @Published private(set) var aim = Aim()
    struct Aim: Equatable {
        var up = false, mark = 0
        /// slack보다 많이 되돌아가야 바뀐다. 손은 아래로 밀었는데 화면만 위로 돌아오는 것(wheelUp이 반대)은 끝에서 튕긴 것이다.
        mutating func follow(_ at: Int, slack: Int, wheelUp: Bool?) {
            if up ? at <= mark : at >= mark { mark = at; return }
            guard abs(at - mark) > slack else { return }
            if wheelUp == nil || wheelUp == !up { up.toggle() }
            mark = at
        }
    }
    private var wheel: (time: Double, up: Bool)?, watch: Any?
    /// 자라는 쪽.
    @Published private(set) var upward = false
    /// 지나쳤다가 되돌아온 자리에서 끝낼 수 있는지.
    @Published private(set) var canCut = false
    let thumb: CGSize
    private let rect: CGRect, screen: NSScreen
    private var panels: [KeyPanel] = []
    private var marks: AreaMarks?
    private var stream: SCStream?
    private let feed: ScrollFeed
    private var activity: NSObjectProtocol?
    private var lostSince: Double?
    // 자동 스크롤
    private var ticker: Moment.Rhythm?, speed: CGFloat = 0, carry: CGFloat = 0, grew = 0.0, autoStart = 0, lastTick = 0.0, first = 0, offset = 0

    static func start(_ rect: CGRect, on screen: NSScreen) {
        guard current == nil else { return }
        let c = ScrollCapture(rect: rect, screen: screen)
        current = c
        c.begin()
    }
    static func stop() { current?.finish(save: true) }

    init(rect: CGRect, screen: NSScreen) {
        self.rect = rect; self.screen = screen
        // 미리보기를 둘 자리가 옆에 없으면 만들지 않는다.
        let room = max(screen.visibleFrame.maxX - rect.maxX, rect.minX - screen.visibleFrame.minX)
        thumb = room >= 150 ? CGSize(width: 116, height: min(420, max(160, rect.height - 16))) : .zero
        feed = ScrollFeed(thumb: thumb, most: Self.most)
    }

    private func begin() {
        marks = AreaMarks(rect, limit: screen.frame)
        panels = [makeControlPanel(ScrollPanel(model: self), near: rect, on: screen)]
        if thumb != .zero { panels.append(previewPanel()) }
        panels.forEach { $0.contentView?.wantsLayer = true }   // 가득 찼을 때 흔든다.
        // 튕김과 스크롤을 가리는 데만 쓴다. 다른 앱의 스크롤을 보는 데는 권한이 필요 없다.
        watch = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            let y = e.scrollingDeltaY
            if y != 0 { MainActor.assumeIsolated { self?.wheel = (Moment.now, y > 0) } }
        }
        _ = HotKeys.shared.holdEscape { [weak self] in self?.finish(save: false) }
        // 쓰던 앱이 키보드를 갖고 있으므로 Return도 전역으로 받는다. 첫 장면이 오기 전에 누른 것은 넘긴다.
        HotKeys.shared.holdReturn { [weak self] in if let self, self.pixels > 0 { self.finish(save: true) } }
        feed.onReport = { [weak self] in self?.take($0) }
        feed.onError = { [weak self] in HUD.show(L("스크롤 캡처가 멈췄습니다: \($0.localizedDescription)")); self?.finish(save: true) }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: L("스크롤 캡처"))
        Task {
            // 패널이 화면에 올라온 뒤 목록을 받아야 우리 앱을 캡처에서 뺄 수 있다.
            try? await Moment.wait(0.2)
            do {
                let scale = screen.backingScaleFactor, config = SCStreamConfiguration()
                config.sourceRect = Capture.sourceRect(rect, inScreenFrame: screen.frame)
                config.width = Int((rect.width * scale).rounded()); config.height = Int((rect.height * scale).rounded())
                config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                config.captureResolution = .best
                config.queueDepth = 4
                config.showsCursor = false
                let s = SCStream(filter: try Capture.filter(for: screen, content: try await Capture.content()), configuration: config, delegate: feed)
                try s.addStreamOutput(feed, type: .screen, sampleHandlerQueue: feed.queue)
                try await s.startCapture()
                guard Self.current === self else { try? await s.stopCapture(); return }   // 켜지는 사이에 취소했다.
                stream = s
                marks?.set(.active)
            } catch {
                HUD.show(L("스크롤 캡처 오류: \(error.localizedDescription)"))
                finish(save: false)
            }
        }
    }
    private func previewPanel() -> KeyPanel {
        let host = NSHostingView(rootView: ScrollPreview(model: self)), size = host.fittingSize, area = screen.visibleFrame
        let x = area.maxX - rect.maxX >= size.width + 20 ? rect.maxX + 12 : rect.minX - size.width - 12
        let p = KeyPanel.overlay(frame: CGRect(x: x.rounded(), y: min(area.maxY - size.height, max(area.minY, rect.maxY - size.height)).rounded(), width: size.width, height: size.height), level: .statusBar)
        p.contentView = host; p.ignoresMouseEvents = true
        p.orderFrontRegardless()
        return p
    }

    private func take(_ r: ScrollFeed.Report) {
        guard Self.current === self, phase != .full else { return }
        if let p = r.preview {
            preview = p.image
            // 위로 자라는 동안 맨 위가 바뀌어도 그림의 자리는 이때 것이다.
            from = p.from; let m = More(above: p.above, below: p.below); if m != more { more = m }
        }
        if r.outcome == .first { first = r.pixels }
        // 이미 찍은 곳을 지나는 동안에도 움직이고 있는 것이다.
        if r.pixels != pixels || (r.outcome == .moved && abs(r.offset - offset) > 2) { grew = Moment.now; went = true }
        pixels = r.pixels; offset = r.offset
        var next = aim
        if auto { next.mark = r.position } else {
            let recent = wheel.flatMap { Moment.now - $0.time < 1 ? $0.up : nil }
            next.follow(r.position, slack: Int(24 * screen.backingScaleFactor), wheelUp: recent)
        }
        if next != aim { aim = next }
        if r.pixels > first, r.upward != upward { upward = r.upward }
        defer { if Self.current === self, phase != .full { measure(r) } }
        switch r.outcome {
        case .first, nil: break
        case .unchanged: if lostSince != nil { lostSince = nil; if phase == .lost { set(.joining) } }
        case .appended: lostSince = nil; set(.joining)
        case .moved: lostSince = nil; set(.back)
        case .noMatch:
            // 한두 장 놓친 것은 금방 다시 이어지므로 알리지 않는다.
            let now = Moment.now
            if let l = lostSince { if now - l > 0.35 { set(.lost) } } else { lostSince = now }
        case .limit:
            fill()
        }
    }
    /// 가득 찼다. 더 할 수 있는 일이 없으므로 묻지 않고 저장하되, 알아보고 Esc로 버릴 틈은 준다.
    func fill() {
        stopAuto(.full)
        spot = nil
        marks?.set(.full); marks?.shake()
        for p in panels { AreaMarks.shake(p.contentView?.layer) }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        if let host = panels.first?.contentView { NSAccessibility.post(element: host, notification: .announcementRequested, userInfo: [.announcement: L("가득 찼습니다. 여기까지 저장합니다"), .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
        Task { try? await Moment.wait(1.5); finish(save: true) }
    }
    /// 점검에서 막대의 모습만 볼 때 쓴다.
    func pose(_ p: Phase, _ pixels: Int, _ preview: CGImage?, most: Int = 60_000, spot: ClosedRange<CGFloat>? = nil, upward: Bool = false, more: More? = nil) {
        aim.up = upward
        let full = preview.map { CGFloat($0.height) / 2 >= thumb.height - 1 } ?? false
        self.more = more ?? More(above: full && !upward, below: full && upward)
        phase = p; auto = p == .auto || p == .away || p == .waiting; self.upward = upward; canCut = p == .back; self.pixels = pixels; self.preview = preview; self.spot = spot
        length = Self.length(pixels, most: most); tellsLong = length == .long
    }
    private func set(_ p: Phase) {
        let p = auto && (p == .joining || p == .back) ? .auto : p
        if phase != p { phase = p }
        marks?.set(p == .lost || p == .away ? .paused : .active)
    }
    private func measure(_ r: ScrollFeed.Report) {
        let now = Self.length(r.pixels, most: r.most)
        if now != length {
            if now == .long {
                tellsLong = true
                Task { try? await Moment.wait(6); tellsLong = false }
            }
            length = now
        }
        let s = Self.spot(position: r.offset, pixels: r.pixels, scale: thumb.width / max(1, rect.width * screen.backingScaleFactor), view: rect.height * screen.backingScaleFactor, from: from, tall: preview.map { CGFloat($0.height) / 2 } ?? thumb.height, upward: r.upward, always: phase == .lost)
        if s != spot { spot = s }
        let far = r.pixels > first && Self.past(position: r.offset, pixels: r.pixels, view: rect.height * screen.backingScaleFactor, upward: r.upward)
        if (far && phase == .back) != canCut { canCut = far && phase == .back }
    }
    /// 자라는 쪽 끝에서 되돌아와 있는지.
    static func past(position: Int, pixels: Int, view: CGFloat, upward: Bool) -> Bool { upward ? position > 8 : CGFloat(pixels - position) > view + 8 }
    /// from부터 tall만큼 보이는 미리보기에서 지금 보는 자리. 미리보기가 따라오므로 늘 안에 있다. 자라는 쪽 끝을 보고 있으면 없다. 놓쳤을 때(always)는 돌아올 자리이므로 늘 있다.
    static func spot(position: Int, pixels: Int, scale: CGFloat, view: CGFloat, from: CGFloat, tall: CGFloat, upward: Bool = false, always: Bool = false) -> ClosedRange<CGFloat>? {
        guard always || past(position: position, pixels: pixels, view: view, upward: upward) else { return nil }
        let top = max(0, min(CGFloat(position) * scale - from, tall - 12))
        return top...max(top + min(12, tall), min(tall, CGFloat(position) * scale - from + view * scale))
    }

    // MARK: 자동 스크롤

    func toggleAuto() {
        if auto { stopAuto(.joining); return }
        guard Permit.control.allowed else {
            phase = .permission
            ControlAccess.ask { [weak self] in guard let self, phase == .permission else { return }; phase = pixels <= first ? .ready : .joining }
            return
        }
        let primary = NSScreen.screens[0].frame.maxY
        CGWarpMouseCursorPosition(CGPoint(x: rect.midX, y: primary - rect.midY))
        heading = aim.up ? -1 : 1; went = false
        auto = true; phase = .auto; speed = 0; carry = 0; autoStart = pixels
        mayTurn = pixels <= first && !aim.up; if mayTurn { upward = false }
        lastTick = Moment.now; grew = lastTick + 0.4
        ticker = Moment.every(1 / 60) { [weak self] in self?.tick() }
    }
    /// 아직 어느 쪽으로도 가지 않았으면, 아래로 가 보고 막혀 있을 때 위로 돌아선다.
    private var mayTurn = false, heading: CGFloat = 1, went = false
    private func stopAuto(_ next: Phase) { ticker?.invalidate(); ticker = nil; auto = false; phase = next }
    /// 뚝뚝 끊어 넘기지 않고 매 순간 조금씩 민다. 놓치면 멈췄다가 되돌아가서 다시 잇는다.
    private func tick() {
        let now = Moment.now, dt = CGFloat(min(0.05, now - lastTick))
        lastTick = now
        guard rect.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) else {
            speed = 0; grew = now; set(.away)
            return
        }
        if phase == .away { set(.auto) }
        let way: CGFloat = heading
        if let l = lostSince {
            speed = 0; grew = now
            if now - l > 6 { stopAuto(.lost) } else if now - l > 0.25 { post(-way * rect.height * 0.6 * dt) }
            return
        }
        let idle = now - grew, moved = pixels > first
        if mayTurn, idle > 0.6, CGFloat(pixels - first) < rect.height * screen.backingScaleFactor * 0.1 {
            // 채팅처럼 맨 아래에서 시작했다.
            mayTurn = false; heading = -1; upward = true; aim.up = true; speed = 0; grew = now
            return
        }
        // 위로 가면 지난 대화를, 아래로 가면 다음 글을 불러오는 곳이 많다. 끝이라고 하기 전에 기다린다.
        if idle > (!moved ? 1.1 : way < 0 ? 3 : 1.8) {
            // 누른 뒤로 전혀 가지 못했으면 저장하지 않는다. 이미 끝에 있는 줄 모르고 눌렀을 수 있다.
            if !moved { stopAuto(.stuck) } else if went { finish(save: true) } else { stopAuto(.end) }
            return
        }
        if moved, idle > 0.7 { set(.waiting) }
        let top = min(1500, max(500, rect.height * 1.6))
        speed = min(top, speed + top * dt * 2.5)
        post(way * speed * dt)
    }
    private func post(_ points: CGFloat) {
        carry += points
        let n = carry.rounded(.towardZero)
        guard n != 0 else { return }
        carry -= n
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -Int32(n), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    /// here면 지나친 쪽을 지금 보는 곳까지 잘라 낸다.
    func finish(save: Bool, here: Bool = false) {
        if let w = watch { NSEvent.removeMonitor(w); watch = nil }
        guard Self.current === self else { return }
        Self.current = nil
        ticker?.invalidate(); ticker = nil
        HotKeys.shared.releaseEscape(); HotKeys.shared.releaseReturn()
        marks?.close()
        auto = false; spot = nil; canCut = false
        let scale = screen.backingScaleFactor, s = stream, activity = activity
        stream = nil
        if !save { fade() }
        Task {
            try? await s?.stopCapture()
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            guard save else { return }
            // 긴 그림은 저장에 1초가 넘게 걸린다. 금방 끝나면 안내 없이 닫는다.
            let slow = Task { try await Moment.wait(0.25); phase = .saving }
            defer { slow.cancel(); fade() }
            let image = await feed.result(here: here)
            if let done = Self.onResult { done(image); return }
            guard let image else { HUD.show(L("캡처된 내용이 없습니다")); return }
            await Actions.deliverLong(image, scale: scale)
        }
    }
    private func fade() {
        let going = panels
        panels = []
        going.forEach { $0.ignoresMouseEvents = true }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; going.forEach { $0.animator().alphaValue = 0 } }, completionHandler: { going.forEach { $0.close() } })
    }
}

struct ScrollPanel: View {
    @ObservedObject var model: ScrollCapture
    @Still private var still
    private var text: (symbol: String, title: String, detail: String) {
        let up = model.aim.up
        return switch model.phase {
        case .ready: ("arrow.up.arrow.down", L("아래나 위로 스크롤하세요"), L("자동도 스크롤한 쪽으로 갑니다"))
        case .joining: ("checkmark", L("이어 붙이는 중"), L("다 됐으면 완료나 return을 누르세요"))
        case .back: ("arrow.uturn.backward", L("이미 찍은 곳입니다"), L("지나친 쪽을 자르려면 '여기까지'"))
        case .lost: ("exclamationmark.triangle", L("이어지는 곳을 놓쳤습니다"), up ? L("아래로 조금 내리면 다시 이어집니다") : L("위로 조금 올리면 다시 이어집니다"))
        case .auto: (up ? "arrow.up.to.line" : "arrow.down.to.line", up ? L("자동으로 올라가는 중") : L("자동으로 내려가는 중"), L("끝에 닿으면 저장합니다"))
        case .away: ("pause.fill", L("잠시 멈췄습니다"), L("마우스를 영역 안에 두면 이어집니다"))
        case .waiting: ("ellipsis", L("끝인지 확인하는 중"), L("더 불러오면 이어서 찍습니다"))
        case .stuck: ("exclamationmark.triangle", L("스크롤되지 않는 곳입니다"), L("스크롤되는 부분을 골라 다시 찍어 보세요"))
        case .end: (up ? "arrow.up.to.line" : "arrow.down.to.line", up ? L("더 올라갈 곳이 없습니다") : L("더 내려갈 곳이 없습니다"), L("반대로 스크롤하면 방향이 바뀝니다"))
        case .permission: ("lock.fill", ControlAccess.scope == .some ? L("모든 앱을 허용해야 합니다") : L("자동 스크롤을 허용해 주세요"), L("켠 뒤 자동을 다시 누르세요"))
        case .full: ("exclamationmark.triangle", L("가득 찼습니다"), L("여기까지 저장합니다. esc로 취소"))
        case .saving: ("square.and.arrow.down", L("저장하는 중"), L("긴 그림이라 조금 걸립니다"))
        }
    }
    /// 이어지는 중일 때만 길이를 말한다. 놓쳤다는 안내가 더 급하다.
    private var detail: String {
        guard model.phase == .joining || model.phase == .auto else { return text.detail }
        switch model.length {
        case .nearly(let n): return L("\(n.formatted()) px 더 담으면 저장합니다")
        case .long where model.tellsLong: return L("일부 앱에서는 줄여서 보일 수 있습니다")
        default: return text.detail
        }
    }
    private static let amber = Color(red: 1, green: 0.72, blue: 0.3)
    private var warns: Bool { [.lost, .stuck, .permission, .full].contains(model.phase) }
    var body: some View {
        let t = text
        HStack(spacing: 10) {
            Image(systemName: t.symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(warns ? AnyShapeStyle(Self.amber) : AnyShapeStyle(.white)).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).contentTransition(.opacity)
            }.lineLimit(1).frame(width: 206, alignment: .leading)
            // 되돌아온 동안에는 길이 대신 여기서 끝내는 단추를 둔다. 막대의 폭은 그대로다.
            ZStack(alignment: .trailing) {
                if model.canCut {
                    button(L("여기까지"), 0.2) { model.finish(save: true, here: true) }.fixedSize().transition(.opacity)
                        .help(model.upward ? "지금 보는 화면보다 위는 잘라 내고 저장" : "지금 보는 화면보다 아래는 잘라 내고 저장")
                } else {
            Text("\(model.pixels) px").font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(model.length == .fine ? .white.opacity(0.8) : Self.amber)
                .contentTransition(still ? .identity : .numericText()).frame(width: 66, alignment: .trailing)
                .help(model.length == .fine ? "지금까지 이어 붙인 길이" : "길이가 \(ScrollCapture.long.formatted()) px를 넘으면 일부 앱에서는 줄여서 보일 수 있습니다")
                }
            }
            .frame(width: 70, alignment: .trailing)
            Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: 20)
            HStack(spacing: 4) {
                autoButton.disabled(model.phase == .full).opacity(model.phase == .full ? 0.4 : 1)
                button(L("취소"), 0.08) { model.finish(save: false) }.help("저장하지 않고 닫기  esc")
                Button { model.finish(save: true) } label: { HStack(spacing: 5) { Text("완료").fixedSize(); Image(systemName: "return").font(.system(size: 10, weight: .bold)).opacity(0.75).accessibilityHidden(true) }.font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 13).frame(height: 28).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0)).help("여기까지 저장  return")
            }.disabled(model.phase == .saving).opacity(model.phase == .saving ? 0.4 : 1)
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: 46)
        .modifier(FloatingSurface()).fixedSize().padding(12)
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.phase)
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.length == .fine)
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.tellsLong)
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.canCut)
        .animation(still ? nil : .easeOut(duration: 0.12), value: model.pixels)
    }
    /// 화살표가 갈 쪽을 가리킨다. 도는 동안에는 같은 자리에서 멈춤이 되어 막대가 움직이지 않는다.
    private var autoButton: some View {
        let up = model.aim.up
        return Button { model.toggleAuto() } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle().fill(.white.opacity(0.2))
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .heavy)).rotationEffect(.degrees(up ? 180 : 0)).opacity(model.auto ? 0 : 1)
                        .animation(still ? nil : .spring(duration: 0.28, bounce: 0.25), value: up)
                    Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold)).opacity(model.auto ? 1 : 0)
                }.frame(width: 17, height: 17)
                // 두 글 가운데 긴 쪽의 폭을 지켜, 바뀌어도 막대가 움직이지 않는다.
                ZStack {
                    Text("자동").opacity(model.auto ? 0 : 1)
                    Text("멈추기").opacity(model.auto ? 1 : 0)
                }.font(.system(size: 12.5, weight: .medium)).fixedSize()
            }.padding(.leading, 6).padding(.trailing, 10).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: model.auto ? 0.2 : 0.08))
        .help(model.auto ? "자동 스크롤 멈추기" : "\(up ? L("위로") : L("아래로")) 끝까지 스크롤하고 저장. 반대로 조금 스크롤하면 방향이 바뀝니다")
        .accessibilityLabel(model.auto ? "멈추기" : up ? "위로 자동 스크롤" : "아래로 자동 스크롤")
    }
    private func button(_ name: String, _ fill: Double, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(name).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 11).frame(height: 28).contentShape(Rectangle()) }.buttonStyle(BarButtonStyle(fill: fill))
    }
}

/// 이어 붙인 그림에서 지금 보는 둘레. 스크롤하는 쪽으로 자라고, 자리가 차면 지금 보는 곳을 따라 밀린다. 더 있는 쪽은 흐려진다.
/// 그림은 제자리에 못 박아 두고 바탕과 가리개만 움직인다. 그림까지 움직이면 새 그림으로 바뀔 때마다 떨린다.
struct ScrollPreview: View {
    @ObservedObject var model: ScrollCapture
    @Still private var still
    private var tall: CGFloat { model.preview.map { min(model.thumb.height, CGFloat($0.height) / 2) } ?? 0 }
    private var end: Alignment { model.upward ? .bottom : .top }
    private var grow: Animation? { still ? nil : .easeOut(duration: 0.14) }
    private var size: CGSize { model.thumb }
    var body: some View {
        ZStack(alignment: end) {
            Color.clear.frame(width: size.width + 10, height: tall + 10).modifier(FloatingSurface(radius: 12))
                .animation(grow, value: tall)
            picture.padding(5)
        }
        .frame(width: size.width + 10, height: size.height + 10, alignment: end)
        // 방향이 정해지면 붙는 쪽이 바뀐다. 미끄러지지 않고 서서히 바꾼다.
        .id(model.upward).transition(.opacity)
        .animation(still ? nil : .easeOut(duration: 0.2), value: model.upward)
        .opacity(model.preview == nil ? 0 : 1)
        .padding(10).accessibilityHidden(true)
    }
    private var picture: some View {
        ZStack(alignment: end) {
            Color.clear
            if let i = model.preview { Image(decorative: i, scale: 2).interpolation(.none).transaction { $0.animation = nil } }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) { mark }
        .mask(alignment: end) {
            LinearGradient(stops: [.init(color: .black.opacity(model.more.above ? 0.1 : 1), location: 0), .init(color: .black, location: 0.13), .init(color: .black, location: 0.87), .init(color: .black.opacity(model.more.below ? 0.1 : 1), location: 1)], startPoint: .top, endPoint: .bottom)
                .animation(still ? nil : .easeOut(duration: 0.2), value: model.more)
                .frame(height: tall).clipShape(RoundedRectangle(cornerRadius: 7)).animation(grow, value: tall)
        }
    }
    @ViewBuilder private var mark: some View {
        ZStack(alignment: .top) {
            Color.clear
            if let s = model.spot {
                // 지금 보는 자리. 놓쳤을 때는 여기로 돌아오면 된다.
                let color = model.phase == .lost ? Color(red: 1, green: 0.62, blue: 0.1) : Color.accentColor
                RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.16)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 2))
                    .frame(height: max(8, min(s.upperBound, tall) - s.lowerBound)).padding(.horizontal, 1)
                    .offset(y: (model.upward ? size.height - tall : 0) + s.lowerBound).transition(.opacity)
            }
        }.animation(grow, value: model.spot)
    }
}
