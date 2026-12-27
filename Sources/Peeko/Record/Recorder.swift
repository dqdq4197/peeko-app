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
            if stream === cleanStream {
                if writer.started { clean?.appendVideo(buffer, at: t, from: writer.origin); if clean?.failure != nil { clean = nil } } else { early = buffer }
                return
            }
            writer.appendVideo(buffer, at: t)
            if let e = early, writer.started { early = nil; clean?.appendVideo(e, at: t, from: writer.origin) }
            report()
        case .audio: writer.appendAudio(sample, track: .system)
        default: writer.appendAudio(sample, track: .microphone)
        }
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
    func resume(at time: CMTime) { writer.resume(at: time); clean?.resume(at: time); face?.resume(at: time) }
    func dropClean() { clean = nil; early = nil; face = nil; earlyFace = nil }
    private func report() { if !reported, let e = writer.failure { reported = true; onError?(e) } }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { if stream === self.cleanStream { self.dropClean() } else { self.onError?(error) } }
    }
}

@MainActor
final class Recorder: ObservableObject {
    private(set) static var current: Recorder?
    static var onChange: (() -> Void)?

    @Published var elapsed = 0
    @Published var paused = false
    @Published var ready = false
    private let rect: CGRect
    private let screen: NSScreen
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

    private init(rect: CGRect, screen: NSScreen, options: RecordOptions, custom: URL?) {
        self.rect = rect; self.screen = screen; self.options = options; self.custom = custom
        url = custom ?? Library.newURL("mov")
    }

    /// 점검에서 화면을 찍지 않고 멈춤과 이어짐만 본다. 실제 녹화는 화면 기록 권한이 있어야 한다.
    static func rehearse(_ url: URL, hears: Bool) throws -> Recorder {
        let r = Recorder(rect: .zero, screen: NSScreen.screens[0], options: RecordOptions(), custom: url)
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
    static func start(_ rect: CGRect, on screen: NSScreen, options: RecordOptions = .current, url: URL? = nil, returning: Bool = false) async -> Bool {
        guard current == nil else { return true }
        let r = Recorder(rect: rect, screen: screen, options: options, custom: url)
        current = r
        onChange?()
        // 권한 창이 녹화가 시작된 뒤에 뜨지 않도록 카운트다운보다 먼저 묻는다.
        if #available(macOS 15, *), options.microphone != nil, !options.gif { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        if let id = options.camera, FaceCam.usable {
            if await CameraAccess.request() { FaceCam.record(rect, camera: id) } else { HUD.show("카메라 권한이 없어 내 모습 없이 녹화합니다") }
        }
        r.marks = AreaMarks(rect, limit: screen.frame)
        if options.countdown > 0, !(await Countdown.run(options.countdown, over: rect, marks: r.marks)) {
            r.close()
            if !returning { HUD.show("녹화를 취소했습니다") }
            return false
        }
        do { try await r.begin() } catch {
            r.close()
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
        if options.style.usesIsland(on: screen) { Island.on(screen).attach(self) } else {
            let p = makeControlPanel(RecorderPanel(model: self), near: rect, on: screen)
            if let o = Self.controlsOrigin { p.setFrameOrigin(o) }
            controls = p
            panels.append(p)
        }
        if options.dim, let p = makeDimPanel(around: rect, on: screen) { panels.append(p) }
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
        config.capturesAudio = systemAudio
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        if #available(macOS 15, *) {
            config.captureMicrophone = microphone
            // 골라 둔 마이크가 빠져 있으면 시스템 기본을 쓴다.
            if microphone, let id = options.microphone, Microphone.all().contains(where: { $0.id == id }) { config.microphoneCaptureDeviceID = id }
        }
        let tracks: [MovieWriter.Track] = (systemAudio ? [.system] : []) + (microphone ? [.microphone] : [])
        let sink = StreamSink(writer: try MovieWriter(url: url, width: config.width, height: config.height, fps: fps, tracks: tracks))
        sink.onError = { [weak self] error in
            Task { @MainActor in
                HUD.show("녹화가 중단됐습니다: \(error.localizedDescription)")
                await self?.stop()
            }
        }
        let stream = SCStream(filter: try Capture.filter(for: screen, content: content), configuration: config, delegate: sink)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
        if systemAudio { try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue) }
        if #available(macOS 15, *), microphone {
            try stream.addStreamOutput(sink, type: .microphone, sampleHandlerQueue: sink.queue)
        }
        if options.raw, !options.gif, roomy { startClean(sink, content: content, config: config, way: Self.cleanWay(config.width * config.height, engine: RawSlim.hasEngine, free: free, rate: fps)) }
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
        guard let config = main.copy() as? SCStreamConfiguration, let filter = try? Capture.filter(for: screen, content: content, without: Set([overlay?.pointerWindow, cam?.window].compactMap { $0 })),
              let writer = try? MovieWriter(url: way.kind == .wide ? raw.wide : raw.small, width: main.width, height: main.height, fps: way.fps, tracks: [], kind: way.kind) else { RawStore.drop(raw); return }
        config.showsCursor = false; config.capturesAudio = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(way.fps))
        if #available(macOS 15, *) { config.captureMicrophone = false }
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        guard (try? stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)) != nil else { RawStore.drop(raw); return }
        self.raw = raw; wide = way.kind == .wide; cleanConfig = config
        sink.clean = writer; sink.cleanStream = stream; sink.track = PointerTrack(width: rect.width, height: rect.height); sink.track?.look = PointerLook(options.pointer)
        if let cam, let size = cam.size {
            // 얼굴만 따로 남기지 못하면 원본도 쓰지 않는다. 고칠 때 얼굴이 사라지기 때문이다.
            filmed = true
            sink.face = try? MovieWriter(url: raw.face, width: size.width / 2 * 2, height: size.height / 2 * 2, fps: 30, tracks: [], kind: .copy)
            cam.film { b, t in sink.queue.async { sink.addFace(b, at: t) } }
        }
        cleanStart = Task { do { try await stream.startCapture() } catch { sink.queue.async { sink.dropClean() } } }
        pointer = PointerWatch(screen, found: { s in sink.queue.async { sink.track?.shapes.append(s) } }, moved: { [rect] p, shape, time in
            let x = (p.x - rect.minX) / rect.width, y = (rect.maxY - p.y) / rect.height, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
            // 시작하기 전의 자리도 버리지 않고 처음 자리로 삼는다.
            sink.queue.async {
                if sink.writer.started { if let t = sink.writer.position(now) { sink.track?.add(.init(t: t, x: x, y: y, shape: shape)) } }
                else { sink.track?.spots = [.init(t: 0, x: x, y: y, shape: shape)] }
            }
        })
    }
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
        pressed = rect.contains(p) ? p : nil
        guard rect.contains(p), let sink else { return }
        let x = (p.x - rect.minX) / rect.width, y = (rect.maxY - p.y) / rect.height, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
        sink.queue.async { if let t = sink.writer.position(now) { sink.clicks.append(ClickSpot(t: t, x: x, y: y)) } }
    }
    func press(_ p: CGPoint, right: Bool, at time: TimeInterval) {
        guard rect.contains(p), let sink else { return }
        let x = (p.x - rect.minX) / rect.width, y = (rect.maxY - p.y) / rect.height, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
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
        guard wide, let sink, let raw, let stream = sink.cleanStream, let config = cleanConfig else { return }
        guard let next = try? MovieWriter(url: raw.tail, width: config.width, height: config.height, fps: 30, tracks: [], kind: .copy) else { return }
        wide = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let now = CMClockGetTime(CMClockGetHostTimeClock()), was = paused
        // 앞부분이 끝난 바로 그때부터, 마지막 장면을 처음으로 이어 간다.
        let head: MovieWriter? = sink.queue.sync {
            guard let old = sink.clean, old.started, let b = old.lastBuffer else { return nil }
            let at = old.pausedAt ?? now
            next.appendVideo(b, at: at, from: at)
            if was { next.pause(at: at) }
            sink.clean = next
            return old
        }
        guard let head else { return }
        headDone = Task { (try? await head.finish(at: now)) != nil }
        Task { try? await stream.updateConfiguration(config) }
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
            await Self.start(rect, on: screen, options: options, url: custom)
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
        try? await stream.stopCapture()
        if !quietly { Cue.recording(.stop) }
        await other
        // 큐에 남은 샘플을 모두 처리한 뒤 마무리한다.
        await withCheckedContinuation { c in sink.queue.async { c.resume() } }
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
    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 7) {
                Circle().fill(model.paused ? Color.orange : Color(red: 0.95, green: 0.3, blue: 0.27)).frame(width: 8, height: 8)
                Text(String(format: "%02d:%02d", model.elapsed / 60, model.elapsed % 60))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit()).fixedSize()
                    .foregroundStyle(.white.opacity(model.paused ? 0.55 : 1))
                    .contentTransition(.numericText()).animation(.snappy(duration: 0.25), value: model.elapsed)
                    .frame(minWidth: 40, alignment: .leading)
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .accessibilityElement(children: .combine).accessibilityValue(model.paused ? "일시정지됨" : "녹화 중")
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
