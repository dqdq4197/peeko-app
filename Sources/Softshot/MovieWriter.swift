import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// H.264/AAC QuickTime 기록기. 한 직렬 큐에서만 호출해야 한다.
final class MovieWriter {
    enum Track { case system, microphone }
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audio: [Track: AVAssetWriterInput] = [:]
    private var lastBuffer: CVPixelBuffer?
    private var lastTime = CMTime.invalid
    private var started = false
    private var pausedAt: CMTime?
    private var offset = CMTime.zero

    init(url: URL, width: Int, height: Int, fps: Int, tracks: [Track]) throws {
        writer = try AVAssetWriter(url: url, fileType: .mov)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, min(40_000_000, width * height * fps / 10)),
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        for t in tracks {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: t == .system ? 2 : 1, AVEncoderBitRateKey: t == .system ? 160_000 : 96_000])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio[t] = input
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError("녹화 파일을 만들 수 없습니다.") }
    }

    func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard pausedAt == nil else { return }
        let t = time - offset
        if !started { writer.startSession(atSourceTime: t); started = true }
        guard !lastTime.isValid || t > lastTime else { return }
        lastBuffer = buffer
        if video.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: t) { lastTime = t }
    }

    func appendAudio(_ sample: CMSampleBuffer, track: Track) {
        guard started, pausedAt == nil, let input = audio[track], input.isReadyForMoreMediaData else { return }
        guard offset > .zero else { input.append(sample); return }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return }
        timing.presentationTimeStamp = timing.presentationTimeStamp - offset
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &copy)
        if let copy { input.append(copy) }
    }

    func pause(at time: CMTime) { if pausedAt == nil { pausedAt = time } }
    func resume(at time: CMTime) {
        guard let p = pausedAt else { return }
        offset = offset + (time - p)
        pausedAt = nil
    }

    /// 화면이 멈춰 있으면 새 프레임이 오지 않으므로, 마지막 화면을 끝 시각에 한 번 더 넣어 길이를 맞춘다.
    func finish(at time: CMTime) async throws {
        guard started else { writer.cancelWriting(); throw CaptureError("녹화된 화면이 없습니다.") }
        let end = (pausedAt ?? time) - offset
        if let lastBuffer, end > lastTime, video.isReadyForMoreMediaData {
            adaptor.append(lastBuffer, withPresentationTime: end)
        }
        lastBuffer = nil
        video.markAsFinished()
        audio.values.forEach { $0.markAsFinished() }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CaptureError("녹화를 마무리하지 못했습니다.") }
    }
}

enum GIF {
    static func convert(_ movie: URL, to url: URL, fps: Double = 12, maxWidth: CGFloat = 960, trim: Trim? = nil) async throws {
        try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: movie)
            let full = try await asset.load(.duration).seconds
            let from = trim?.start ?? 0, seconds = trim?.length ?? full
            let count = max(1, Int(seconds * fps + 0.001))
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxWidth, height: 0)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil)
            else { throw CaptureError("GIF 파일을 만들 수 없습니다.") }
            CGImageDestinationSetProperties(dest,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
            for i in 0..<count {
                try Task.checkCancellation()
                let image = try await gen.image(at: CMTime(seconds: from + Double(i) / fps, preferredTimescale: 600)).image
                CGImageDestinationAddImage(dest, image, frame)
            }
            guard CGImageDestinationFinalize(dest) else { throw CaptureError("GIF 저장에 실패했습니다.") }
        }.value
    }
}
