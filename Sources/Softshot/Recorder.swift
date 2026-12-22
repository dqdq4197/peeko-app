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
    private let url = Library.newURL("mov")
    private var stream: SCStream?
    private var sink: StreamSink?
    private var panels: [KeyPanel] = []
    private var timer: Timer?

    private init(rect: CGRect, screen: NSScreen) { self.rect = rect; self.screen = screen }

    static func start(_ rect: CGRect, on screen: NSScreen) async {
        guard current == nil else { return }
        let r = Recorder(rect: rect, screen: screen)
        current = r
        onChange?()
        do { try await r.begin() } catch {
            r.close()
            HUD.show("녹화를 시작할 수 없습니다: \(error.localizedDescription)")
        }
    }

    private func begin() async throws {
        let systemAudio = UserDefaults.standard.bool(forKey: Pref.systemAudio)
        var microphone = false
        if #available(macOS 15, *), UserDefaults.standard.bool(forKey: Pref.microphone) {
            microphone = await AVCaptureDevice.requestAccess(for: .audio)
            if !microphone { HUD.show("마이크 권한이 없어 마이크 없이 녹화합니다") }
        }
        panels = [makeFrameIndicator(rect, color: .systemRed),
                  makeControlPanel(RecorderPanel(model: self), near: rect, on: screen)]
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
            config.showMouseClicks = true
            config.captureMicrophone = microphone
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
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.paused { self.elapsed += 1 } }
        }
    }

    func togglePause() {
        guard let sink else { return }
        paused.toggle()
        let now = CMClockGetTime(CMClockGetHostTimeClock()), pause = paused
        sink.queue.async { pause ? sink.writer.pause(at: now) : sink.writer.resume(at: now) }
    }

    func stop() async {
        guard let stream, let sink else { return }
        self.stream = nil
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        close()
        try? await stream.stopCapture()
        // 큐에 남은 샘플을 모두 처리한 뒤 마무리한다.
        await withCheckedContinuation { c in sink.queue.async { c.resume() } }
        do {
            try await sink.writer.finish(at: end)
            QuickAccess.shared.show(url)
        } catch { HUD.show("녹화 저장 실패: \(error.localizedDescription)") }
    }

    private func close() {
        timer?.invalidate()
        panels.forEach { $0.close() }
        panels = []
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
            Button("중지") { Task { await model.stop() } }.buttonStyle(.borderedProminent)
        }
        .disabled(!model.ready)
        .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
