import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// ScreenCaptureKit 스트림을 받아 파일로 넘긴다. writer는 queue에서만 만진다.
private final class StreamSink: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "peeko.recorder")
    let writer: MovieWriter
    /// 누른 때와 자리. queue에서만 만진다.
    var clicks: [ClickSpot] = []
    var onError: ((Error) -> Void)?
    /// 포인터 없는 화면. 여기서 문제가 생기면 이것만 그만두고 녹화는 이어 간다.
    var clean: MovieWriter?, track: PointerTrack?
    var cleanStream: SCStream?
    /// 창 하나만 녹화할 때 창과 우리가 얹는 것을 한 장으로 만든다. 얹는 것은 따로 찍는다.
    var mixer: FilmMixer?, overStream: SCStream?, keysStream: SCStream?, step = 1.0 / 60, cleanStep = 1.0 / 60
    /// 지금 창을 찍는 스트림과, 첫 장면이 오면 갈아탈 스트림.
    var current: SCStream?, next: (stream: SCStream, take: () -> Void)?
    /// 다른 화면으로 옮기는 동안에는 얹는 것을 받지 않는다.
    var overAway = false
    private var seams: [SCStreamOutputType: SoundSeam] = [:]
    private var mixed = -Double.infinity, cleaned = -Double.infinity, late: CMTime?, turn = 0
    /// 따로 찍는 내 모습. 본 영상의 처음에 맞춘다.
    var face: MovieWriter?
    private var earlyFace: CVPixelBuffer?
    /// 본 영상보다 먼저 온 장면. 본 영상이 시작되면 그 시각에 놓는다.
    private var early: CVPixelBuffer?
    private var reported = false
    init(writer: MovieWriter) { self.writer = writer }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid else { return }
        switch type {
        case .screen:
            let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]]
            guard let raw = info?.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
                  let buffer = sample.imageBuffer else { return }
            let t = sample.presentationTimeStamp
            if let mixer {
                if let n = next, stream === n.stream { current = n.stream; next = nil; n.take() }
                let above = stream === overStream || stream === keysStream
                guard above ? !overAway : stream === current else { return }
                let layer = FilmMixer.Layer(buffer: buffer, density: CGFloat(CVPixelBufferGetWidth(buffer)) / max(1, mixer.screen.width))
                if stream === overStream { mixer.over = layer } else if stream === keysStream { mixer.keys = layer } else {
                    let box = (info?.first?[.boundingRect]).flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) }
                    guard mixer.take(layer, bounds: box, at: t.seconds) else { return }
                }
                mix(at: t); return
            }
            if stream === cleanStream {
                if writer.started { clean?.appendVideo(buffer, at: t, from: writer.origin); if clean?.failure != nil { clean = nil } } else { early = buffer }
                return
            }
            writer.appendVideo(buffer, at: t)
            if let e = early, writer.started { early = nil; clean?.appendVideo(e, at: t, from: writer.origin) }
            report()
        case .audio: hear(sample, .audio, .system, stream)
        default: hear(sample, type, .microphone, stream)
        }
    }
    private func hear(_ sample: CMSampleBuffer, _ type: SCStreamOutputType, _ track: MovieWriter.Track, _ stream: SCStream) {
        guard mixer != nil else { writer.appendAudio(sample, track: track); return }
        guard let current else { return }
        for s in seams[type, default: SoundSeam()].take(sample, from: ObjectIdentifier(stream), current: ObjectIdentifier(current)) { writer.appendAudio(s, track: track) }
    }
    /// 이전 스트림의 소리를 다 이어받았는지.
    var joined: Bool { guard let current else { return true }; return seams.values.allSatisfy { $0.voice == nil || $0.voice == ObjectIdentifier(current) } }
    /// 이전 스트림을 끄기 전에 남은 소리를 정리한다.
    func leaveOld() {
        guard let current else { return }
        for k in Array(seams.keys) { for s in seams[k]!.leave(for: ObjectIdentifier(current)) { writer.appendAudio(s, track: k == .audio ? .system : .microphone) } }
    }
    /// 갈아타던 스트림에서 늦게 온 장면이 끝난 파일에 들어가지 않게 한다.
    func close() { current = nil; next = nil; mixer?.frozen = true }
    func retry() {
        let t = CMClockGetTime(CMClockGetHostTimeClock())
        if writer.pausedAt == nil, mixer?.retry(at: t.seconds) == true { mix(at: t, now: true) }
    }
    /// 두 겹이 따로 오므로 한 장면 사이에 두 번 만들지 않는다. 건너뛴 것은 조금 뒤에 만들어 마지막 모습을 놓치지 않는다.
    private func mix(at t: CMTime, now: Bool = false) {
        guard let mixer, !mixer.frozen, writer.pausedAt == nil else { late = nil; return }
        guard now || t.seconds - mixed >= step * 0.7 else {
            if late == nil { let mine = turn; queue.asyncAfter(deadline: .now() + step) { [self] in if turn == mine, let l = late { late = nil; mix(at: l, now: true) } } }
            late = t; return
        }
        late = nil; turn += 1
        let both = clean != nil && t.seconds - cleaned >= cleanStep * 0.7
        guard let out = mixer.mix(clean: both) else { return }
        // 두 겹의 시각이 조금씩 엇갈려도 뒤로 가지 않는다.
        let at = mixed.isFinite ? max(t, CMTime(seconds: mixed + 0.001, preferredTimescale: 1_000_000)) : t
        mixed = at.seconds; if both { cleaned = mixed }
        writer.appendVideo(out.main, at: at)
        if let c = out.clean, writer.started { clean?.appendVideo(c, at: at, from: writer.origin); if clean?.failure != nil { clean = nil } }
        report()
    }
    func addFace(_ buffer: CVPixelBuffer, at t: CMTime) {
        guard let f = face else { return }
        guard writer.started else { earlyFace = buffer; return }
        if let e = earlyFace { earlyFace = nil; f.appendVideo(e, at: writer.origin, from: writer.origin) }
        f.appendVideo(buffer, at: t, from: writer.origin)
        if f.failure != nil { face = nil }
    }
    func hold(at time: CMTime) { writer.hold(at: time); clean?.hold(at: time); face?.hold(at: time); report() }
    func pause(at time: CMTime) { writer.pause(at: time); clean?.pause(at: time); face?.pause(at: time) }
    func resume(at time: CMTime) { writer.resume(at: time); clean?.resume(at: time); face?.resume(at: time); if mixer?.base != nil { mix(at: time, now: true) } }
    func dropClean() { clean = nil; early = nil; face = nil; earlyFace = nil }
    private func report() { if !reported, let e = writer.failure { reported = true; onError?(e) } }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            if stream === self.cleanStream { self.dropClean() } else if stream === self.keysStream { self.keysStream = nil; self.mixer?.keys = nil }
            else if stream === self.overStream { self.overStream = nil; self.mixer?.over = nil } else if self.mixer == nil || stream === self.current { self.onError?(error) }
        }
    }
}

@MainActor
final class Recorder: ObservableObject {
    private(set) static var current: Recorder?
    static var onChange: (() -> Void)?

    @Published var elapsed = 0
    @Published var paused = false
    @Published var ready = false
    /// 창 하나만 녹화하는데 그 창이 숨어 있는지. 화면은 마지막 장면에 멈추고 소리는 이어진다.
    @Published private(set) var away = false
    /// 녹화하는 자리. 창을 따라가면 창과 함께 움직인다.
    private var rect: CGRect
    private let screen: NSScreen
    /// 따라가며 녹화하는 창.
    let target: FilmTarget?
    /// 무엇을 녹화하는지. 창 하나를 녹화할 때만 있다.
    var caption: String? { target.map { away ? "창이 숨어 있음" : $0.name } }
    private var follow: WindowWatch?, seat: FilmSeat?, shownOn: CGDirectDisplayID = 0, known = Set<pid_t>(), sorting: Task<Void, Never>?, unsorted = false
    private var sorted = Set<CGWindowID>(), overs: [SCStream] = [], watching: (on: CGDirectDisplayID, fps: Int)?, shifting = false, launch: NSObjectProtocol?
    private let options: RecordOptions
    /// 점검할 때만 정한다. 정하면 카드를 띄우지 않는다.
    private let custom: URL?
    let url: URL
    private(set) var overlay: RecordOverlay?
    private var stream: SCStream?
    private var sink: StreamSink?
    private var wide = false, cleanConfig: SCStreamConfiguration?, headDone: Task<Bool, Never>?
    private var filmed = false
    private var raw: RawStore.Raw?, cleanStart: Task<Void, Never>?
    private(set) var pointer: PointerWatch?
    private var panels: [KeyPanel] = []
    private(set) var marks: AreaMarks?
    private(set) var controls: KeyPanel?
    /// 다시 녹화할 때 옮겨 둔 조작 막대의 자리를 잇는다.
    private static var controlsOrigin: CGPoint?
    private var timer: Timer?
    /// 멈추기 전까지 녹화한 시간과, 지금 이어서 녹화하기 시작한 시각.
    private var before = 0.0, since: Double?
    private var activity: NSObjectProtocol?
    private var warned = false, nextLook = 5
    /// 마이크도 함께 녹음하는지. 그러면 안내 소리가 잦아든 뒤에 녹화를 잇는다.
    private var hears = false, waking: Task<Void, Never>?
    /// 멈추고 이을 수 있는지. 녹화가 시작된 뒤부터 끝내기 전까지다.
    private var live = false
    private var watch: [Any] = [], pressed: CGPoint?

    private init(rect: CGRect, screen: NSScreen, options: RecordOptions, custom: URL?, target: FilmTarget? = nil) {
        self.rect = rect; self.screen = screen; self.options = options; self.custom = custom; self.target = target
        url = custom ?? Library.newURL("mov")
    }

    /// 점검에서 화면을 찍지 않고 멈춤과 이어짐만 본다. 실제 녹화는 화면 기록 권한이 있어야 한다.
    static func rehearse(_ url: URL, hears: Bool, window: FilmTarget? = nil, away: Bool = false) throws -> Recorder {
        let r = Recorder(rect: .zero, screen: NSScreen.screens[0], options: RecordOptions(), custom: url, target: window); r.away = away
        r.sink = StreamSink(writer: try MovieWriter(url: url, width: 64, height: 64, fps: 60, tracks: [])); r.hears = hears; r.live = true
        return r
    }

    #if TOOLS
    /// 마이크 없이도 마이크를 쓸 때의 차례를 본다.
    static var hearsAnyway = false
    /// 소개 영상에 조작 막대만 보인다. 실제로 녹화하지는 않는다.
    static func shown(_ rect: CGRect, on screen: NSScreen) -> Recorder { Recorder(rect: rect, screen: screen, options: RecordOptions(), custom: nil) }
    #endif

    /// 카운트다운에서 취소하면 false. 돌아갈 화면이 있으면 returning을 켜서 취소 알림을 띄우지 않는다.
    @discardableResult
    static func start(_ rect: CGRect, on screen: NSScreen, options: RecordOptions = .current, url: URL? = nil, returning: Bool = false, window: FilmTarget? = nil) async -> Bool {
        guard current == nil else { return true }
        let r = Recorder(rect: rect, screen: screen, options: options, custom: url, target: window)
        current = r
        onChange?()
        // 권한 창이 녹화가 시작된 뒤에 뜨지 않도록 카운트다운보다 먼저 묻는다.
        if #available(macOS 15, *), options.microphone != nil, !options.gif { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        if let id = options.camera, FaceCam.usable {
            if await CameraAccess.request() { FaceCam.record(rect, camera: id) } else { HUD.show("카메라 권한이 없어 내 모습 없이 녹화합니다") }
        }
        // 창은 움직이므로 자리를 표시하지 않는다.
        if window == nil { r.marks = AreaMarks(rect, limit: screen.frame) }
        if options.countdown > 0, !(await Countdown.run(options.countdown, over: rect, marks: r.marks)) {
            r.close()
            if !returning { HUD.show("녹화를 취소했습니다") }
            return false
        }
        do { try await r.begin() } catch {
            await r.endOver(); r.close()
            HUD.show("녹화를 시작할 수 없습니다: \(error.localizedDescription)")
        }
        return true
    }

    private func begin() async throws {
        var roomy = true, free: Int64 = 0
        if let n = DiskRoom.free(at: url) {
            roomy = DiskRoom.level(n) == .fine; free = n
            switch DiskRoom.level(n) {
            case .fine: break
            case .low: HUD.show("저장 공간이 \(DiskRoom.text(n)) 남아 녹화가 일찍 끝날 수 있습니다"); warned = true
            case .full: throw CaptureError("저장 공간이 \(DiskRoom.text(n))밖에 남지 않았습니다.")
            }
        }
        let systemAudio = options.systemAudio && !options.gif
        var microphone = false
        if #available(macOS 15, *), options.microphone != nil, !options.gif {
            microphone = await AVCaptureDevice.requestAccess(for: .audio)
            if !microphone { HUD.show("마이크 권한이 없어 마이크 없이 녹화합니다") }
        }
        if let target {
            // 카운트다운하는 동안 옮겼을 수 있다.
            guard let w = WindowWatch(target) else { throw CaptureError("녹화할 창이 닫혔습니다.") }
            guard w.seen else { throw CaptureError("녹화할 창이 숨어 있습니다. 창을 꺼낸 뒤 다시 녹화하세요.") }
            follow = w; rect = w.frame; FaceCam.current?.move(to: rect)
        }
        if options.style.usesIsland(on: screen) { Island.on(screen).attach(self) } else {
            let p = makeControlPanel(RecorderPanel(model: self), near: rect, on: screen)
            if let o = Self.controlsOrigin { p.setFrameOrigin(o) }
            controls = p
            panels.append(p)
        }
        if options.dim, target == nil, let p = makeDimPanel(around: rect, on: screen) { panels.append(p) }
        var keys = options.keys
        if keys != .off, !KeyAccess.allowed, custom == nil {
            keys = .off
            HUD.show("손쉬운 사용 권한이 없어 키 입력 없이 녹화합니다")
        }
        if options.pointer.mode != .off || keys != .off {
            overlay = RecordOverlay(rect: rect, scale: screen.backingScaleFactor, pointer: options.pointer, keys: keys)
        }
        if let cam = FaceCam.current, cam.recording, !(await cam.wait()) { FaceCam.end(); HUD.show("카메라가 켜지지 않아 내 모습 없이 녹화합니다") }
        hears = microphone
        #if TOOLS
        if Self.hearsAnyway { hears = true }
        #endif
        let rung = CACurrentMediaTime() + Cue.recording(.start)
        // 패널이 화면에 올라온 뒤 목록을 받아야 우리 앱을 녹화에서 뺄 수 있다.
        try await Task.sleep(for: .milliseconds(250))
        if let target { try await beginWindow(target, systemAudio: systemAudio, microphone: microphone, rung: rung, free: free, roomy: roomy); return }
        let content = try await Capture.content()

        let scale = screen.backingScaleFactor, fps = Pace.fit(options.gif ? Pace.usual : options.rate, screen.maximumFramesPerSecond)
        let config = SCStreamConfiguration()
        config.sourceRect = Capture.sourceRect(rect, inScreenFrame: screen.frame)
        config.width = max(2, Int(rect.width * scale) / 2 * 2)
        config.height = max(2, Int(rect.height * scale) / 2 * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6
        config.showsCursor = true
        hear(config, systemAudio: systemAudio, microphone: microphone)
        let sink = try makeSink(config.width, config.height, fps, systemAudio: systemAudio, microphone: microphone)
        let stream = try makeStream(Capture.filter(for: screen, content: content), config, sink, systemAudio: systemAudio, microphone: microphone)
        if options.raw, !options.gif, roomy { startClean(sink, content: content, config: config, way: Self.cleanWay(config.width * config.height, engine: RawSlim.hasEngine, free: free, rate: fps)) }
        try await run(stream, sink, rung: rung)
    }
    private func hear(_ config: SCStreamConfiguration, systemAudio: Bool, microphone: Bool) {
        config.capturesAudio = systemAudio
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        if #available(macOS 15, *) {
            config.captureMicrophone = microphone
            // 골라 둔 마이크가 빠져 있으면 시스템 기본을 쓴다.
            if microphone, let id = options.microphone, Microphone.all().contains(where: { $0.id == id }) { config.microphoneCaptureDeviceID = id }
        }
    }
    private func makeSink(_ width: Int, _ height: Int, _ fps: Int, systemAudio: Bool, microphone: Bool) throws -> StreamSink {
        let tracks: [MovieWriter.Track] = (systemAudio ? [.system] : []) + (microphone ? [.microphone] : [])
        let sink = StreamSink(writer: try MovieWriter(url: url, width: width, height: height, fps: fps, tracks: tracks))
        sink.onError = { [weak self] error in
            Task { @MainActor in
                HUD.show("녹화가 중단됐습니다: \(error.localizedDescription)")
                await self?.stop()
            }
        }
        return sink
    }
    private func makeStream(_ filter: SCContentFilter, _ config: SCStreamConfiguration, _ sink: StreamSink, systemAudio: Bool = false, microphone: Bool = false) throws -> SCStream {
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
        if systemAudio { try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue) }
        if #available(macOS 15, *), microphone {
            try stream.addStreamOutput(sink, type: .microphone, sampleHandlerQueue: sink.queue)
        }
        return stream
    }

    // MARK: 창 하나만

    /// 창이 가장 많이 걸친 화면.
    static func home(of r: CGRect) -> NSScreen? {
        func part(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.isNull ? 0 : i.width * i.height }
        return NSScreen.screens.max { part($0) < part($1) }
    }
    /// 화면 전체를 비워 두고 찍는 설정.
    private func bare(_ s: NSScreen, fps: Int, cursor: Bool) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = Int(s.frame.width * s.backingScaleFactor); c.height = Int(s.frame.height * s.backingScaleFactor)
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.colorSpaceName = CGColorSpace.sRGB; c.backgroundColor = .clear
        c.ignoreShadowsDisplay = true; c.queueDepth = 6; c.showsCursor = cursor
        return c
    }
    /// 창은 화면에서 나머지를 모두 뺀 채로 찍고, 포인터와 강조와 내 모습은 따로 찍어 얹는다.
    private func beginWindow(_ target: FilmTarget, systemAudio: Bool, microphone: Bool, rung: Double, free: Int64, roomy: Bool) async throws {
        guard let watch = follow, let on = Self.home(of: rect) else { throw CaptureError("녹화할 창이 닫혔습니다.") }
        let content = try await Capture.content(all: true)
        guard let display = content.displays.first(where: { $0.displayID == on.displayID }) else { throw CaptureError("창이 있는 화면을 찾을 수 없습니다.") }
        let fps = Pace.fit(options.gif ? Pace.usual : options.rate, on.maximumFramesPerSecond), seat = FilmSeat(rect.size, density: on.backingScaleFactor)
        let config = bare(on, fps: fps, cursor: false), w = Int(seat.canvas.width), h = Int(seat.canvas.height)
        hear(config, systemAudio: systemAudio, microphone: microphone)
        let sink = try makeSink(w, h, fps, systemAudio: systemAudio, microphone: microphone)
        let ask = Self.asker(target.id, on.displayID)
        guard let place = ask() else { throw CaptureError("녹화할 창이 닫혔습니다.") }
        let mixer = FilmMixer(seat, at: place, dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        shownOn = on.displayID; self.seat = seat; known = Set(content.applications.map(\.processID)).union(watch.crowd.owners)
        mixer.screen = on.frame.size; mixer.popups = watch.crowd.popups
        mixer.ask = ask
        sink.mixer = mixer; sink.step = 1 / Double(fps)
        let stream = try makeStream(Capture.filter(only: target, strangers: watch.crowd.strangers, on: display, content: content), config, sink, systemAudio: systemAudio, microphone: microphone)
        sink.current = stream
        if options.raw, !options.gif, roomy {
            let way = Self.cleanWay(w * h, engine: RawSlim.hasEngine, free: free, rate: fps)
            sink.cleanStep = 1 / Double(way.fps)
            startClean(sink, content: content, config: config, way: way)
        }
        // 얹을 것을 찍지 못해도 창은 녹화한다.
        sink.overStream = try? makeStream(Capture.filter(ours: ours, on: display, content: content), bare(on, fps: fps, cursor: true), sink)
        if raw != nil, let k = overlay?.keysWindow { sink.keysStream = try? makeStream(Capture.filter(ours: [k], on: display, content: content), bare(on, fps: fps, cursor: false), sink) }
        overs = [sink.overStream, sink.keysStream].compactMap { $0 }
        for s in overs { do { try await s.startCapture() } catch { sink.stream(s, didStopWithError: error) } }
        try await run(stream, sink, rung: rung)
        watch.onMove = { [weak self] in self?.moved(to: $0) }
        watch.onState = { [weak self] in self?.turned($0) }
        watch.onCrowd = { [weak self] c in
            guard let self else { return }
            sink.queue.async { sink.mixer?.popups = c.popups }
            if shield(c) { sort() }
        }
        // 앱이 창을 띄우기 전에 미리 뺀다.
        launch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.sort() } }
        watch.onTick = { [weak self] in if let sink = self?.sink { sink.queue.async { sink.retry() } } }
        sorted = watch.crowd.strangers; watching = (on.displayID, fps)
        watch.start()
    }
    private var ours: Set<CGWindowID> { Set([overlay?.pointerWindow, overlay?.keysWindow, FaceCam.current.flatMap { $0.recording ? $0.window : nil }].compactMap { $0 }) }
    private nonisolated static func asker(_ id: CGWindowID, _ display: CGDirectDisplayID) -> () -> CGRect? {
        { SeenWindow.one(id).map { let o = CGDisplayBounds(display).origin; return $0.frame.offsetBy(dx: -o.x, dy: -o.y) } }
    }
    private func moved(to r: CGRect) {
        guard let sink, let target else { return }
        rect = r; overlay?.move(to: r); FaceCam.current?.move(to: r); pointer?.again()
        let ask = Self.asker(target.id, shownOn)
        sink.queue.async { if let r = ask() { sink.mixer?.asked = r } }
        // 다른 모니터로 넘어가면 찍는 화면도 바꾼다.
        if let s = Self.home(of: r), s.displayID != shownOn { shownOn = s.displayID; shifting = true; freeze(); sink.queue.async { sink.overAway = true }; sort() }
    }
    /// 창이 숨었거나 찍는 화면을 바꾸는 동안에는 마지막 장면을 지킨다.
    private func freeze() {
        let on = shifting || follow?.state != .here
        if let sink { sink.queue.async { sink.mixer?.frozen = on } }
    }
    private func turned(_ s: WindowWatch.State) {
        guard sink != nil else { return }
        away = s == .hidden; Island.showing(self)?.objectWillChange.send(); overlay?.asleep = s != .here
        freeze()
        if s == .gone { Task { await stop(); if custom == nil { HUD.show("창이 닫혀 녹화를 끝내고 저장했습니다") } } }
    }
    /// 아직 빼지 못한 창이 녹화하는 창과 겹쳤으면 뺄 때까지 새 장면을 받지 않는다. 뺄 것이 남았는지 돌려준다.
    @discardableResult private func shield(_ c: FilmCrowd) -> Bool {
        let new = c.strangers.subtracting(sorted), covered = !new.isDisjoint(with: c.covers) || !c.guests.isSubset(of: known)
        if let sink { sink.queue.async { sink.mixer?.covered = covered } }
        return !new.isEmpty || !c.owners.isSubset(of: known)
    }
    /// 새 앱이나 창이 나타났거나 다른 화면으로 옮겼을 때 뺄 것을 다시 정한다.
    private func sort() {
        guard sorting == nil else { unsorted = true; return }
        sorting = Task { [weak self] in
            var failed = 0
            repeat {
                self?.unsorted = false
                if await self?.resort() == false {
                    failed += 1
                    // 한 번 안 됐다고 멈춘 채 두지 않는다.
                    if failed < 5, (try? await Task.sleep(for: .milliseconds(300))) != nil { self?.unsorted = true }
                }
            } while self?.unsorted == true && !Task.isCancelled
            self?.sorting = nil
        }
    }
    /// 찍는 도중에 뺄 것을 바꾸면 macOS가 반 초 넘게 화면을 멈춘다. 새로 하나 더 켜 두었다가 첫 장면이 오면 갈아탄다.
    private func resort() async -> Bool {
        guard let sink, let target, let follow, let c = watching, let on = NSScreen.screens.first(where: { $0.displayID == shownOn }) else { return true }
        // 목록을 받는 사이에 뜬 앱을 이미 뺀 것으로 잘못 알지 않게, 먼저 본 것만 뺀 것으로 친다.
        let crowd = follow.crowd
        guard let content = try? await Capture.content(all: true), let display = content.displays.first(where: { $0.displayID == on.displayID }) else { return false }
        let config = bare(on, fps: c.fps, cursor: false), moves = c.on != on.displayID, audio = options.systemAudio && !options.gif, mic = hears
        hear(config, systemAudio: audio, microphone: mic)
        guard let next = try? makeStream(Capture.filter(only: target, strangers: crowd.strangers, on: display, content: content), config, sink, systemAudio: audio, microphone: mic) else { return false }
        let ask = Self.asker(target.id, on.displayID), size = on.frame.size
        sink.queue.async {
            sink.next = (next, {
                guard moves, let m = sink.mixer else { return }
                m.screen = size; m.ask = ask; m.over = nil; m.keys = nil; ask().map { m.asked = $0 }
            })
        }
        do {
            try await next.startCapture()
            for _ in 0..<100 where sink.queue.sync(execute: { sink.next != nil }) { try await Task.sleep(for: .milliseconds(20)) }
        } catch {}
        let took = sink.queue.sync { if sink.next?.stream === next { sink.next = nil }; return sink.current === next }
        guard took, let old = stream else { try? await next.stopCapture(); return stream == nil }
        stream = next
        sorted = crowd.strangers; known = crowd.owners.union(content.applications.map(\.processID)); watching = (on.displayID, c.fps)
        if moves { shifting = shownOn != on.displayID; freeze() }
        if shield(follow.crowd) { unsorted = true }
        // 새 소리가 이전 소리의 끝에 닿을 때까지 둘 다 켜 둔다.
        for _ in 0..<50 where !sink.queue.sync(execute: { sink.joined }) { guard (try? await Task.sleep(for: .milliseconds(20))) != nil else { break } }
        sink.queue.sync { sink.leaveOld() }
        try? await old.stopCapture()
        guard moves else { return true }
        for s in overs { try? await s.updateConfiguration(bare(on, fps: c.fps, cursor: s === sink.overStream)) }
        try? await sink.overStream?.updateContentFilter(Capture.filter(ours: ours, on: display, content: content))
        if let k = overlay?.keysWindow { try? await sink.keysStream?.updateContentFilter(Capture.filter(ours: [k], on: display, content: content)) }
        sink.queue.async { sink.overAway = false }
        return true
    }
    private func endOver() async {
        let all = overs; overs = []
        for s in all { try? await s.stopCapture() }
    }

    private func run(_ stream: SCStream, _ sink: StreamSink, rung: Double) async throws {
        if hears, rung > CACurrentMediaTime() { try await Task.sleep(for: .seconds(rung - CACurrentMediaTime())) }
        Rescue.begin(url)
        do { try await stream.startCapture() } catch { Rescue.end(url); await endClean(sink); dropRaw(); throw error }
        self.stream = stream
        self.sink = sink
        ready = true; live = true
        watchClicks()
        marks?.set(.active)   // 실제로 녹화가 시작된 순간
        since = CACurrentMediaTime()
        // 뒤에 있는 앱이라고 macOS가 타이머를 늦추지 않게 한다.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "화면 녹화")
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.count() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 두 벌을 함께 압축하면 넓은 화면에서는 압축 장치가 모자라 본 영상의 장면이 빠진다. 그때는 따로 있는 장치로 크게 받아 두었다가 나중에 줄인다.
    /// 그 장치가 없거나 저장 공간이 넉넉하지 않으면 원본의 장면 수를 줄인다.
    nonisolated static func cleanWay(_ pixels: Int, engine: Bool, free: Int64, rate: Int = 60) -> (fps: Int, kind: MovieWriter.Kind) {
        // 120장을 두 벌 만드는 것은 작은 영역에서만 한다.
        let most = min(rate, pixels <= 2_000_000 ? 120 : 60)
        if pixels <= 4_000_000 { return (most, .copy) }
        return engine && free >= RawSlim.room ? (most, .wide) : (30, .copy)
    }
    /// 포인터와 그 강조만 뺀 같은 화면을 함께 찍고, 포인터의 움직임을 적기 시작한다. 할 수 없으면 조용히 그만둔다.
    private func startClean(_ sink: StreamSink, content: SCShareableContent, config main: SCStreamConfiguration, way: (fps: Int, kind: MovieWriter.Kind)) {
        guard let raw = try? RawStore.make() else { return }
        let cam = FaceCam.current.flatMap { $0.recording ? $0 : nil }
        if let seat {
            // 창만 녹화할 때는 같은 장면에서 포인터를 뺀 것을 함께 만들므로 따로 찍지 않는다.
            guard let writer = try? MovieWriter(url: way.kind == .wide ? raw.wide : raw.small, width: Int(seat.canvas.width), height: Int(seat.canvas.height), fps: way.fps, tracks: [], kind: way.kind) else { RawStore.drop(raw); return }
            self.raw = raw; wide = way.kind == .wide; sink.clean = writer; watchPointer(sink, cam: cam, raw: raw)
            return
        }
        guard let config = main.copy() as? SCStreamConfiguration, let filter = try? Capture.filter(for: screen, content: content, without: Set([overlay?.pointerWindow, cam?.window].compactMap { $0 })),
              let writer = try? MovieWriter(url: way.kind == .wide ? raw.wide : raw.small, width: main.width, height: main.height, fps: way.fps, tracks: [], kind: way.kind) else { RawStore.drop(raw); return }
        config.showsCursor = false; config.capturesAudio = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(way.fps))
        if #available(macOS 15, *) { config.captureMicrophone = false }
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        guard (try? stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)) != nil else { RawStore.drop(raw); return }
        self.raw = raw; wide = way.kind == .wide; cleanConfig = config
        sink.clean = writer; sink.cleanStream = stream
        cleanStart = Task { do { try await stream.startCapture() } catch { sink.queue.async { sink.dropClean() } } }
        watchPointer(sink, cam: cam, raw: raw)
    }
    private func watchPointer(_ sink: StreamSink, cam: FaceCam?, raw: RawStore.Raw) {
        sink.track = PointerTrack(width: rect.width, height: rect.height); sink.track?.look = PointerLook(options.pointer)
        if let cam, let size = cam.size {
            // 얼굴만 따로 남기지 못하면 원본도 쓰지 않는다. 고칠 때 얼굴이 사라지기 때문이다.
            filmed = true
            sink.face = try? MovieWriter(url: raw.face, width: size.width / 2 * 2, height: size.height / 2 * 2, fps: 30, tracks: [], kind: .copy)
            cam.film { b, t in sink.queue.async { sink.addFace(b, at: t) } }
        }
        pointer = PointerWatch(screen, found: { s in sink.queue.async { sink.track?.shapes.append(s) } }, moved: { [weak self] p, shape, time in
            guard let self else { return }
            let at = spot(p), x = at.x, y = at.y, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
            // 시작하기 전의 자리도 버리지 않고 처음 자리로 삼는다.
            sink.queue.async {
                if sink.writer.started { if let t = sink.writer.position(now) { sink.track?.add(.init(t: t, x: x, y: y, shape: shape)) } }
                else { sink.track?.spots = [.init(t: 0, x: x, y: y, shape: shape)] }
            }
        })
    }
    /// 영상 안의 자리. 0에서 1, 왼쪽 위 원점.
    private func spot(_ p: CGPoint) -> CGPoint {
        seat?.spot(p, window: rect) ?? CGPoint(x: (p.x - rect.minX) / rect.width, y: (rect.maxY - p.y) / rect.height)
    }
    /// 녹화하는 자리를 눌렀는지. 창이 숨어 있으면 그 자리에는 다른 것이 있다.
    private func holds(_ p: CGPoint) -> Bool { !away && rect.contains(p) }
    private func endClean(_ sink: StreamSink) async {
        pointer?.stop(); pointer = nil
        FaceCam.current?.film(nil)
        await cleanStart?.value; cleanStart = nil
        try? await sink.cleanStream?.stopCapture()
    }
    private func dropRaw() { if let raw { RawStore.drop(raw) }; raw = nil }

    /// 편집할 때 누른 곳으로 다가갈 수 있게 적어 둔다. 강조를 꺼도 적는다. 우리 조작 막대를 누른 것은 오지 않는다.
    private func watchClicks() {
        func on(_ mask: NSEvent.EventTypeMask, _ run: @escaping @MainActor (Recorder, NSEvent) -> Void) {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in MainActor.assumeIsolated { if let self { run(self, e) } } }) { watch.append(m) }
        }
        on([.leftMouseDown, .rightMouseDown]) { $0.note(NSEvent.mouseLocation, at: $1.timestamp); $0.press(NSEvent.mouseLocation, right: $1.type == .rightMouseDown, at: $1.timestamp) }
        on(.leftMouseUp) { $0.release(NSEvent.mouseLocation, at: $1.timestamp) }
        on([.leftMouseUp, .rightMouseUp]) { $0.lift(at: $1.timestamp) }
    }
    func note(_ p: CGPoint, at time: TimeInterval) {
        pressed = holds(p) ? p : nil
        guard holds(p), let sink else { return }
        let at = spot(p), x = at.x, y = at.y, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
        sink.queue.async { if let t = sink.writer.position(now) { sink.clicks.append(ClickSpot(t: t, x: x, y: y)) } }
    }
    func press(_ p: CGPoint, right: Bool, at time: TimeInterval) {
        guard holds(p), let sink else { return }
        let at = spot(p), x = at.x, y = at.y, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
        sink.queue.async { if let t = sink.writer.position(now) { sink.track?.presses.append(.init(t: t, x: x, y: y, right: right)) } }
    }
    func lift(at time: TimeInterval) {
        guard let sink else { return }
        let now = CMTime(seconds: time, preferredTimescale: 1_000_000)
        sink.queue.async { if let t = sink.writer.position(now) { sink.track?.lift(at: t) } }
    }
    /// 끌어다 놓았으면 놓은 자리도 보여 줄 곳이다.
    func release(_ p: CGPoint, at time: TimeInterval) {
        guard let from = pressed else { return }
        if hypot(p.x - from.x, p.y - from.y) > 24 { note(p, at: time) }
        pressed = nil
    }

    /// 타이머가 늦거나 빠져도 틀리지 않게 시계로 잰다.
    private func count() {
        let s = Int(before + (since.map { CACurrentMediaTime() - $0 } ?? 0))
        if s != elapsed {
            elapsed = s
            if let sink { let now = CMClockGetTime(CMClockGetHostTimeClock()); sink.queue.async { sink.hold(at: now) } }
        }
        if s >= nextLook { nextLook = s + 5; watchDisk() }
    }
    /// 녹화하는 동안 저장 공간을 살피다가, 파일이 망가지기 전에 끝내고 저장한다.
    private func watchDisk() {
        let url = url
        Task {
            guard let n = await Task.detached(operation: { DiskRoom.free(at: url) }).value, stream != nil else { return }
            switch DiskRoom.level(n) {
            case .fine:
                if n < RawSlim.least { shrinkRest() }
            case .low:
                // 남은 자리를 본 영상에 쓴다.
                if let sink { sink.queue.async { sink.dropClean() } }
                if !warned { warned = true; HUD.show("저장 공간이 \(DiskRoom.text(n)) 남았습니다") }
            case .full:
                await stop()
                HUD.show("저장 공간이 부족해 녹화를 끝내고 저장했습니다")
            }
        }
    }
    /// 크게 받던 원본이 디스크를 채우기 전에, 나머지는 장면 수를 줄여 작게 이어 받는다.
    func shrinkRest() {
        let stream = sink?.cleanStream, config = cleanConfig
        guard wide, let sink, let raw, let size = seat.map({ (Int($0.canvas.width), Int($0.canvas.height)) }) ?? config.map({ ($0.width, $0.height) }) else { return }
        guard let next = try? MovieWriter(url: raw.tail, width: size.0, height: size.1, fps: 30, tracks: [], kind: .copy) else { return }
        wide = false
        config?.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let now = CMClockGetTime(CMClockGetHostTimeClock()), was = paused
        // 앞부분이 끝난 바로 그때부터, 마지막 장면을 처음으로 이어 간다.
        let head: MovieWriter? = sink.queue.sync {
            guard let old = sink.clean, old.started, let b = old.lastBuffer else { return nil }
            let at = old.pausedAt ?? now
            next.appendVideo(b, at: at, from: at)
            if was { next.pause(at: at) }
            sink.clean = next; sink.cleanStep = 1 / 30
            return old
        }
        guard let head else { return }
        headDone = Task { (try? await head.finish(at: now)) != nil }
        if let stream, let config { Task { try? await stream.updateConfiguration(config) } }
    }
    func togglePause() {
        guard live else { return }
        // 이어서 녹화하기를 기다리는 동안 다시 누르면 그대로 멈춰 있는다.
        if let w = waking { w.cancel(); waking = nil; return }
        guard paused else { turn(); Cue.recording(.pause); return }
        let quiet = Cue.recording(.resume)
        guard hears, quiet > 0 else { turn(); return }
        waking = Task {
            do { try await Moment.wait(quiet) } catch { return }
            waking = nil
            if live { turn() }
        }
    }
    private func turn() {
        guard let sink else { return }
        if let s = since { before += CACurrentMediaTime() - s; since = nil } else { since = CACurrentMediaTime() }
        paused.toggle()
        marks?.set(paused ? .paused : .active)
        let now = CMClockGetTime(CMClockGetHostTimeClock()), pause = paused
        sink.queue.async { pause ? sink.pause(at: now) : sink.resume(at: now) }
        if !paused { pointer?.again() }
    }

    /// 카운트다운 중이면 취소하고, 녹화 중이면 저장한다.
    func stop() async {
        guard stream != nil else { _ = Countdown.cancel(); return }
        do {
            try await finish()
            if options.gif { await makeGIF() } else if custom == nil { QuickAccess.shared.show(url) }
        } catch {
            dropRaw()
            defer { sink.map { s in MovieNote.setClicks(s.queue.sync { s.clicks }, url) } }
            // 마무리하지 못했어도 그때까지 적힌 만큼은 살린다.
            guard let s = await Rescue.repair(url) else { HUD.show("녹화 저장 실패: \(error.localizedDescription)"); return }
            if custom == nil { QuickAccess.shared.show(url) }
            HUD.show("녹화가 끊겼지만 \(Rescue.length(s))까지 저장했습니다")
        }
    }
    /// 변환이 끝난 뒤에만 동영상을 지운다. 실패하거나 도중에 앱이 꺼져도 동영상은 캡처 기록에 남는다.
    private func makeGIF() async {
        let out = custom?.deletingPathExtension().appendingPathExtension("gif") ?? Library.newURL("gif")
        if custom == nil { HUD.show("GIF로 만드는 중…") }
        do {
            try await GIF.convert(url, to: out, fps: Double(Pace.loadGIF(.standard)))
            try? FileManager.default.removeItem(at: url)
            if custom == nil { QuickAccess.shared.show(out) }
        } catch {
            try? FileManager.default.removeItem(at: out)
            HUD.show("GIF로 만들지 못해 동영상으로 남겼습니다: \(error.localizedDescription)")
            if custom == nil { QuickAccess.shared.show(url) }
        }
    }
    /// 지금까지 녹화한 것을 휴지통으로 옮긴다. restart면 같은 영역을 처음부터 다시 녹화한다.
    func discard(restart: Bool) async {
        guard stream != nil else { return }
        let origin = controls?.frame.origin
        try? await finish(quietly: restart)
        dropRaw()
        if custom != nil { try? FileManager.default.removeItem(at: url) }
        else if FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            catch { HUD.show("휴지통으로 옮기지 못해 캡처 기록에 남겨 두었습니다") }
        }
        if restart {
            Self.controlsOrigin = origin
            if let target, FilmTarget.of(target.id) == nil { HUD.show("녹화하던 창이 닫혀 다시 녹화할 수 없습니다"); return }
            await Self.start(rect, on: screen, options: options, url: custom, window: target)
            Self.controlsOrigin = nil
        }
        else { HUD.show("녹화를 휴지통으로 옮겼습니다") }
    }
    /// quietly면 끝나는 소리를 내지 않는다. 곧바로 다시 녹화할 때다.
    private func finish(quietly: Bool = false) async throws {
        guard let stream, let sink else { return }
        self.stream = nil; live = false
        waking?.cancel(); waking = nil
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        let look = FaceCam.current?.look
        close()
        async let other: Void = endClean(sink)
        async let above: Void = endOver()
        try? await stream.stopCapture()
        if !quietly { Cue.recording(.stop) }
        await other; await above
        // 큐에 남은 샘플을 모두 처리한 뒤 마무리한다.
        await withCheckedContinuation { c in sink.queue.async { sink.close(); c.resume() } }
        defer { Rescue.end(url) }
        let (clean, track, face) = sink.queue.sync { (sink.clean, sink.track, sink.face) }
        async let copied: Bool = { guard let clean else { return false }; return (try? await clean.finish(at: end)) != nil }()
        async let seen: Bool = { guard let face else { return false }; return (try? await face.finish(at: end)) != nil }()
        do { try await sink.writer.finish(at: end) } catch { _ = await copied; _ = await seen; throw error }
        let whole = await headDone?.value ?? true
        let faced = await seen
        if filmed, faced, let raw, let look { try? PropertyListEncoder().encode(look).write(to: raw.faceLook, options: .atomic) }
        if await copied, whole, !filmed || faced, let raw, let track, !track.spots.isEmpty, (try? RawStore.seal(raw, track, to: url)) != nil { if custom == nil { RawSlim.shrink(raw) } } else { dropRaw() }
        MovieNote.setClicks(sink.queue.sync { sink.clicks }, url)
    }

    private func close() {
        timer?.invalidate()
        if let launch { NSWorkspace.shared.notificationCenter.removeObserver(launch) }; launch = nil
        follow?.stop(); follow = nil; sorting?.cancel(); sorting = nil
        watch.forEach(NSEvent.removeMonitor); watch = []
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        marks?.close()
        marks = nil
        panels.forEach { $0.close() }
        panels = []
        controls = nil
        Island.end(self)
        overlay?.close()
        overlay = nil
        FaceCam.current?.leave()
        Self.current = nil
        Self.onChange?()
    }
}

/// 녹화 중 조작 막대. 상태가 바뀌어도 폭이 변하지 않는다.
struct RecorderPanel: View {
    @ObservedObject var model: Recorder
    @LocalState private var gripping = false
    private static let amber = Color(red: 1, green: 0.62, blue: 0.04)
    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 7) {
                Circle().fill(model.paused || model.away ? Self.amber : Color(red: 0.95, green: 0.3, blue: 0.27)).frame(width: 8, height: 8)
                Text(String(format: "%02d:%02d", model.elapsed / 60, model.elapsed % 60))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit()).fixedSize()
                    .foregroundStyle(.white.opacity(model.paused ? 0.55 : 1))
                    .contentTransition(.numericText()).animation(.snappy(duration: 0.25), value: model.elapsed)
                    .frame(minWidth: 40, alignment: .leading)
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .accessibilityElement(children: .combine).accessibilityValue(model.paused ? "일시정지됨" : "녹화 중")
            // 숨었다고 알릴 때도 폭이 변하지 않게 자리를 정해 둔다.
            if let c = model.caption {
                Text(c).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail).foregroundStyle(model.away ? Self.amber : .white.opacity(0.7))
                    .frame(width: 80, alignment: .leading).padding(.trailing, 2)
            }
            button(model.paused ? "play.fill" : "pause.fill", model.paused ? "계속 녹화" : "일시정지") { model.togglePause() }
            Button { Task { await model.stop() } } label: {
                RoundedRectangle(cornerRadius: 2.5).fill(.white).frame(width: 10, height: 10).frame(width: 30, height: 26)
                    .background(Color(red: 0.87, green: 0.23, blue: 0.21), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            }
            .buttonStyle(BarButtonStyle(fill: 0)).help("녹화 끝내고 저장").accessibilityLabel("녹화 끝내고 저장")
            Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 16).padding(.horizontal, 5)
            button("arrow.counterclockwise", "처음부터 다시 녹화") { Task { await model.discard(restart: true) } }
            button("trash", "녹화 버리기") { Task { await model.discard(restart: false) } }
            grip
        }
        .disabled(!model.ready)
        .opacity(model.ready ? 1 : 0.6)
        .animation(.easeOut(duration: 0.2), value: model.ready)
        .animation(.snappy(duration: 0.22), value: model.paused)
        .padding(5)
        .fixedSize()
        .modifier(FloatingSurface(radius: 13, shadow: false))
    }
    private func button(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(0.85)).frame(width: 28, height: 26).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0)).help(title).accessibilityLabel(title)
    }
    /// 끌어서 옮기는 손잡이.
    private var grip: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2.5, height: 2.5) } }
            }
        }
        .foregroundStyle(.white.opacity(gripping ? 0.85 : 0.35))
        .frame(width: 20, height: 26)
        .background(.white.opacity(gripping ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 7))
        .overlay(HoverSensor(drags: true) { gripping = $0 })
        .animation(.easeOut(duration: 0.12), value: gripping)
        .help("끌어서 옮기기").accessibilityHidden(true)
    }
}
