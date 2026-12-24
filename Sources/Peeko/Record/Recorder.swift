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
            writer.appendVideo(buffer, at: sample.presentationTimeStamp)
            report()
        case .audio: writer.appendAudio(sample, track: .system)
        default: writer.appendAudio(sample, track: .microphone)
        }
    }
    func hold(at time: CMTime) { writer.hold(at: time); report() }
    private func report() { if !reported, let e = writer.failure { reported = true; onError?(e) } }
    func stream(_ stream: SCStream, didStopWithError error: Error) { onError?(error) }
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
    private let url: URL
    private(set) var overlay: RecordOverlay?
    private var stream: SCStream?
    private var sink: StreamSink?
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
    private var watch: [Any] = [], pressed: CGPoint?

    private init(rect: CGRect, screen: NSScreen, options: RecordOptions, custom: URL?) {
        self.rect = rect; self.screen = screen; self.options = options; self.custom = custom
        url = custom ?? Library.newURL("mov")
    }

    /// 카운트다운에서 취소하면 false. 돌아갈 화면이 있으면 returning을 켜서 취소 알림을 띄우지 않는다.
    @discardableResult
    static func start(_ rect: CGRect, on screen: NSScreen, options: RecordOptions = .current, url: URL? = nil, returning: Bool = false) async -> Bool {
        guard current == nil else { return true }
        let r = Recorder(rect: rect, screen: screen, options: options, custom: url)
        current = r
        onChange?()
        // 권한 창이 녹화가 시작된 뒤에 뜨지 않도록 카운트다운보다 먼저 묻는다.
        if #available(macOS 15, *), options.microphone != nil, !options.gif { _ = await AVCaptureDevice.requestAccess(for: .audio) }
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
        if let n = DiskRoom.free(at: url) {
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
        // 패널이 화면에 올라온 뒤 목록을 받아야 우리 앱을 녹화에서 뺄 수 있다.
        try await Task.sleep(for: .milliseconds(250))
        let content = try await Capture.content()

        let scale = screen.backingScaleFactor, fps = 60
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
        Rescue.begin(url)
        do { try await stream.startCapture() } catch { Rescue.end(url); throw error }
        self.stream = stream
        self.sink = sink
        ready = true
        watchClicks()
        marks?.set(.active)   // 실제로 녹화가 시작된 순간
        since = CACurrentMediaTime()
        // 뒤에 있는 앱이라고 macOS가 타이머를 늦추지 않게 한다.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "화면 녹화")
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.count() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 편집할 때 누른 곳으로 다가갈 수 있게 적어 둔다. 강조를 꺼도 적는다. 우리 조작 막대를 누른 것은 오지 않는다.
    private func watchClicks() {
        func on(_ mask: NSEvent.EventTypeMask, _ run: @escaping @MainActor (Recorder, NSEvent) -> Void) {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in MainActor.assumeIsolated { if let self { run(self, e) } } }) { watch.append(m) }
        }
        on([.leftMouseDown, .rightMouseDown]) { $0.note(NSEvent.mouseLocation, at: $1.timestamp) }
        on(.leftMouseUp) { $0.release(NSEvent.mouseLocation, at: $1.timestamp) }
    }
    func note(_ p: CGPoint, at time: TimeInterval) {
        pressed = rect.contains(p) ? p : nil
        guard rect.contains(p), let sink else { return }
        let x = (p.x - rect.minX) / rect.width, y = (rect.maxY - p.y) / rect.height, now = CMTime(seconds: time, preferredTimescale: 1_000_000)
        sink.queue.async { if let t = sink.writer.position(now) { sink.clicks.append(ClickSpot(t: t, x: x, y: y)) } }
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
            case .fine: break
            case .low:
                if !warned { warned = true; HUD.show("저장 공간이 \(DiskRoom.text(n)) 남았습니다") }
            case .full:
                await stop()
                HUD.show("저장 공간이 부족해 녹화를 끝내고 저장했습니다")
            }
        }
    }
    func togglePause() {
        guard let sink else { return }
        if let s = since { before += CACurrentMediaTime() - s; since = nil } else { since = CACurrentMediaTime() }
        paused.toggle()
        marks?.set(paused ? .paused : .active)
        let now = CMClockGetTime(CMClockGetHostTimeClock()), pause = paused
        sink.queue.async { pause ? sink.writer.pause(at: now) : sink.writer.resume(at: now) }
    }

    /// 카운트다운 중이면 취소하고, 녹화 중이면 저장한다.
    func stop() async {
        guard stream != nil else { _ = Countdown.cancel(); return }
        do {
            try await finish()
            if options.gif { await makeGIF() } else if custom == nil { QuickAccess.shared.show(url) }
        } catch {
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
            try await GIF.convert(url, to: out)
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
        try? await finish()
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
    private func finish() async throws {
        guard let stream, let sink else { return }
        self.stream = nil
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        close()
        try? await stream.stopCapture()
        // 큐에 남은 샘플을 모두 처리한 뒤 마무리한다.
        await withCheckedContinuation { c in sink.queue.async { c.resume() } }
        defer { Rescue.end(url) }
        try await sink.writer.finish(at: end)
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
