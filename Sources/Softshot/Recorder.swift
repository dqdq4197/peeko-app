import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// ScreenCaptureKit 스트림을 받아 파일로 넘긴다. writer는 queue에서만 만진다.
private final class StreamSink: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "softshot.recorder")
    let writer: MovieWriter
    var onError: ((Error) -> Void)?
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
        case .audio: writer.appendAudio(sample, track: .system)
        default: writer.appendAudio(sample, track: .microphone)
        }
    }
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
    private var timer: Timer?

    private init(rect: CGRect, screen: NSScreen, options: RecordOptions, custom: URL?) {
        self.rect = rect; self.screen = screen; self.options = options; self.custom = custom
        url = custom ?? Library.newURL("mov")
    }

    static func start(_ rect: CGRect, on screen: NSScreen, options: RecordOptions = .current, url: URL? = nil) async {
        guard current == nil else { return }
        let r = Recorder(rect: rect, screen: screen, options: options, custom: url)
        current = r
        onChange?()
        // 권한 창이 녹화가 시작된 뒤에 뜨지 않도록 카운트다운보다 먼저 묻는다.
        if #available(macOS 15, *), options.microphone != nil, !options.gif { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        r.marks = AreaMarks(rect, limit: screen.frame)
        if options.countdown > 0, !(await Countdown.run(options.countdown, over: rect, marks: r.marks)) {
            r.close()
            HUD.show("녹화를 취소했습니다")
            return
        }
        do { try await r.begin() } catch {
            r.close()
            HUD.show("녹화를 시작할 수 없습니다: \(error.localizedDescription)")
        }
    }

    private func begin() async throws {
        let systemAudio = options.systemAudio && !options.gif
        var microphone = false
        if #available(macOS 15, *), options.microphone != nil, !options.gif {
            microphone = await AVCaptureDevice.requestAccess(for: .audio)
            if !microphone { HUD.show("마이크 권한이 없어 마이크 없이 녹화합니다") }
        }
        panels = [makeControlPanel(RecorderPanel(model: self), near: rect, on: screen)]
        if options.dim, let p = makeDimPanel(around: rect, on: screen) { panels.append(p) }
        var keys = options.keys
        if keys != .off, !KeyAccess.allowed, custom == nil {
            keys = .off
            HUD.show("손쉬운 사용 권한이 없어 키 입력 없이 녹화합니다")
        }
        if options.clicks || keys != .off {
            overlay = RecordOverlay(rect: rect, scale: screen.backingScaleFactor, clicks: options.clicks, keys: keys)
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
        try await stream.startCapture()
        self.stream = stream
        self.sink = sink
        ready = true
        marks?.set(.active)   // 실제로 녹화가 시작된 순간
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.paused { self.elapsed += 1 } }
        }
    }

    func togglePause() {
        guard let sink else { return }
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
        } catch { HUD.show("녹화 저장 실패: \(error.localizedDescription)") }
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
        try? await finish()
        if custom != nil { try? FileManager.default.removeItem(at: url) }
        else if FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            catch { HUD.show("휴지통으로 옮기지 못해 캡처 기록에 남겨 두었습니다") }
        }
        if restart { await Self.start(rect, on: screen, options: options, url: custom) }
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
        try await sink.writer.finish(at: end)
    }

    private func close() {
        timer?.invalidate()
        marks?.close()
        marks = nil
        panels.forEach { $0.close() }
        panels = []
        overlay?.close()
        overlay = nil
        Self.current = nil
        Self.onChange?()
    }
}

private struct RecorderPanel: View {
    @ObservedObject var model: Recorder
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(model.paused ? .orange : .red).frame(width: 10, height: 10)
            Text(String(format: "%02d:%02d", model.elapsed / 60, model.elapsed % 60))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
            Button(model.paused ? "계속" : "일시정지") { model.togglePause() }
            icon("arrow.counterclockwise", "처음부터 다시 녹화") { await model.discard(restart: true) }
            icon("trash", "버리기") { await model.discard(restart: false) }
            Button("중지") { Task { await model.stop() } }.buttonStyle(.borderedProminent)
        }
        .disabled(!model.ready)
        .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    private func icon(_ name: String, _ title: String, _ run: @escaping () async -> Void) -> some View {
        Button { Task { await run() } } label: { Image(systemName: name) }.help(title).accessibilityLabel(title)
    }
}
