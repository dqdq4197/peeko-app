import AVFoundation
import CoreImage
import VideoToolbox
import ImageIO
import UniformTypeIdentifiers

/// H.264/AAC QuickTime 기록기. 한 직렬 큐에서만 호출해야 한다.
final class MovieWriter {
    enum Track { case system, microphone }
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audio: [Track: AVAssetWriterInput] = [:]
    private(set) var lastBuffer: CVPixelBuffer?
    private var lastTime = CMTime.invalid
    /// 압축이 밀려 넣지 못한 가장 새로운 장면의 때.
    private var missed: CMTime?
    private(set) var started = false
    private(set) var pausedAt: CMTime?
    private var offset = CMTime.zero
    private(set) var origin = CMTime.zero

    /// 본 영상은 어디서나 열리는 H.264. 함께 찍는 편집용 원본은 우리만 읽으므로 훨씬 빨리 압축되는 HEVC를 쓴다.
    /// 넓은 화면에서는 그 둘이 한 장치를 나눠 쓰느라 모두 느려져, 따로 있는 장치가 압축하는 ProRes로 받아 두었다가 나중에 줄인다.
    /// slim은 그것을 녹화가 끝난 뒤에 줄일 때. 서두르지 않아도 되므로 작은 글자가 흐려지지 않게 더 넉넉히 쓴다.
    enum Kind { case main, copy, wide, slim }
    static func settings(_ kind: Kind, width: Int, height: Int, fps: Int) -> [String: Any] {
        var s: [String: Any] = [AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
        if kind == .wide { s[AVVideoCodecKey] = AVVideoCodecType.proRes422; return s }   // 더 가벼운 Proxy와 LT는 작은 글자가 뭉개진다
        var how: [String: Any] = [
            AVVideoAverageBitRateKey: max(2_000_000, min(kind == .slim ? 80_000_000 : 40_000_000, width * height * fps / 10)), AVVideoExpectedSourceFrameRateKey: fps,
            // 뒤 장면을 기다렸다 압축하면 화면이 쉬지 않고 바뀔 때 장면이 뭉텅이로 빠진다.
            AVVideoAllowFrameReorderingKey: false]
        if kind == .copy { how[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true }
        if kind == .main { how[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        s[AVVideoCodecKey] = kind == .main ? AVVideoCodecType.h264 : .hevc
        s[AVVideoCompressionPropertiesKey] = how
        return s
    }

    /// 이 Mac이 할 수 있는 설정. 할 수 없는 설정을 그대로 넣으면 앱이 꺼지므로 언제나 먼저 묻는다.
    /// 인텔 Mac의 HEVC는 '빠르게'를 모르는 것이 있다. 그것만 빼 보고, 그래도 안 되면 H.264로 받는다.
    static func fit(_ kind: Kind, width: Int, height: Int, fps: Int, _ can: ([String: Any]) -> Bool) throws -> [String: Any] {
        let best = settings(kind, width: width, height: height, fps: fps)
        var calm = best, how = calm[AVVideoCompressionPropertiesKey] as? [String: Any]
        how?[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = nil; calm[AVVideoCompressionPropertiesKey] = how
        guard let s = [best, calm, settings(.main, width: width, height: height, fps: fps)].first(where: can) else { throw CaptureError(L("이 Mac에서는 \(width)×\(height) 영상을 만들 수 없습니다.")) }
        return s
    }

    init(url: URL, width: Int, height: Int, fps: Int, tracks: [Track], kind: Kind = .main) throws {
        let writer = try AVAssetWriter(url: url, fileType: .mov); self.writer = writer
        // 몇 초마다 파일에 매듭을 지어, 앱이 갑자기 꺼져도 그때까지의 영상을 읽을 수 있게 한다.
        writer.initialMovieFragmentInterval = CMTime(value: 1, timescale: 1)
        writer.movieFragmentInterval = CMTime(value: 3, timescale: 1)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: try Self.fit(kind, width: width, height: height, fps: fps) { writer.canApply(outputSettings: $0, forMediaType: .video) })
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
        guard writer.startWriting() else { throw writer.error ?? CaptureError(L("녹화 파일을 만들 수 없습니다.")) }
    }

    /// 디스크가 가득 차는 등 더 쓸 수 없게 된 까닭.
    var failure: Error? { writer.status == .failed ? writer.error ?? CaptureError(L("녹화 파일에 쓸 수 없습니다.")) : nil }

    /// from을 주면 첫 장면을 그 시각에 놓는다. 두 영상의 처음을 맞출 때 쓴다.
    func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime, from: CMTime? = nil) {
        guard pausedAt == nil else { return }
        let t = started ? time - offset : from ?? time - offset
        if !started { writer.startSession(atSourceTime: t); started = true; origin = t }
        guard !lastTime.isValid || t > lastTime else { return }
        lastBuffer = buffer
        if video.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: t) { lastTime = t; missed = nil } else { missed = t }
    }

    /// 이미 있는 그림으로 영상을 만들 때 쓴다. 녹화와 달리 서두를 까닭이 없으므로, 압축이 밀리면 기다려서 한 장도 빠뜨리지 않는다.
    func add(_ buffer: CVPixelBuffer, at time: CMTime, from: CMTime? = nil) async throws {
        guard pausedAt == nil else { return }
        guard await ready(30) else { throw failure ?? CaptureError(L("압축이 밀려 장면을 넣지 못했습니다.")) }
        let was = lastTime
        appendVideo(buffer, at: time, from: from)
        guard lastTime.isValid, !was.isValid || lastTime > was else { throw failure ?? CaptureError(L("장면을 넣지 못했습니다.")) }
    }
    /// 압축기가 다음 장면을 받을 수 있을 때까지 기다린다. 많아야 most초.
    private func ready(_ most: Double) async -> Bool {
        let end = ContinuousClock.now + .seconds(most)
        while !video.isReadyForMoreMediaData {
            guard writer.status == .writing, ContinuousClock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return writer.status == .writing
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

    /// 화면이 멈춰 있어도 마지막 장면을 이어 적어 파일에 매듭이 지어지게 한다. 곧 도착할 장면을 앞지르지 않게 조금 이전 시각을 쓴다.
    func hold(at time: CMTime) {
        guard started, pausedAt == nil, let b = lastBuffer else { return }
        let t = time - CMTime(value: 3, timescale: 10)
        if (t - offset - lastTime).seconds >= 1 { appendVideo(b, at: t) }
    }

    /// 영상의 처음에서 잰 때. 아직 시작하지 않았거나 멈춰 있으면 nil.
    func position(_ time: CMTime) -> Double? { started && pausedAt == nil ? max(0, (time - offset - origin).seconds) : nil }

    func pause(at time: CMTime) { if pausedAt == nil { pausedAt = time } }
    func resume(at time: CMTime) {
        guard let p = pausedAt else { return }
        offset = offset + (time - p)
        pausedAt = nil
    }

    /// 화면이 멈춰 있으면 새 프레임이 오지 않으므로, 마지막 화면을 끝 시각에 한 번 더 넣어 길이를 맞춘다.
    func finish(at time: CMTime) async throws {
        guard started else { writer.cancelWriting(); throw CaptureError(L("녹화된 화면이 없습니다.")) }
        let end = (pausedAt ?? time) - offset
        // 끝나기 직전에 압축이 밀려 빠진 장면을 제자리에 넣는다. 넣지 않으면 그 앞의 옛 화면으로 끝난다.
        if let b = lastBuffer, let m = missed, m < end, await ready(2), adaptor.append(b, withPresentationTime: m) { lastTime = m }
        if let lastBuffer, end > lastTime, await ready(2) {
            adaptor.append(lastBuffer, withPresentationTime: end)
        }
        lastBuffer = nil
        video.markAsFinished()
        audio.values.forEach { $0.markAsFinished() }
        // 마지막 장면이 앞 장면과의 간격만큼 더 늘어나지 않게 끝 시각에서 닫는다. 그 뒤에 온 장면은 잘린다.
        if end > origin { writer.endSession(atSourceTime: end) }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CaptureError(L("녹화를 마무리하지 못했습니다.")) }
    }
}

enum GIF {
    static let fps = Double(Pace.usualGIF)
    /// GIF의 시간은 1/100초 단위라 15장이면 한 장이 딱 떨어지지 않는다. 짧고 긴 것을 섞어 전체 빠르기를 지킨다.
    static func delay(_ i: Int, _ fps: Double) -> Double { ((Double(i + 1) * 100 / fps).rounded() - (Double(i) * 100 / fps).rounded()) / 100 }
    static func count(_ seconds: Double, fps: Double = fps) -> Int { max(1, Int(seconds * fps + 0.001)) }
    /// only를 주면 그 차례의 장면만 담는다. 저장할 크기를 어림할 때 쓴다.
    static func convert(_ movie: URL, to url: URL, fps: Double = GIF.fps, only: [Int]? = nil, maxWidth: CGFloat = 960, trim: Trim? = nil, zooms: [Zoom] = [], pan: Pan? = nil, plan: [Clip] = [], plate: Plate? = nil, pointer: PointerFilm? = nil, face: FaceFilm? = nil, notes: NoteFilm? = nil, signs: SignFilm? = nil, footage: Footage? = nil, holes: Holes = Holes()) async throws {
        try await Task.detached(priority: .userInitiated) {
            var cut: Cut
            if var footage { footage.screens = pointer != nil; cut = try await Reel.open(footage, plan, music: nil) } else { cut = Cut(film: try await Reel.asset(movie, plan, screen: pointer?.screen)) }
            let asset = cut.film
            let full = try await asset.load(.duration).seconds
            let from = trim?.start ?? 0, seconds = trim?.length ?? full
            let count = count(seconds, fps: fps)
            let gen = cut.pictures()
            // 확대할 때는 원본 크기로 읽어야 흐려지지 않는다.
            if zooms.isEmpty, plate == nil { gen.maximumSize = CGSize(width: maxWidth, height: 0) }
            let painter = CIContext()
            let person = try await face?.open(trim ?? Trim(duration: full))
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, only?.count ?? count, nil)
            else { throw CaptureError(L("GIF 파일을 만들 수 없습니다.")) }
            CGImageDestinationSetProperties(dest,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for i in only ?? Array(0..<count) {
                try Task.checkCancellation()
                let t = from + Double(i) / fps
                var image = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                try await person?.reach(t)
                if let plate {
                    guard let c = Renderer.bitmap(Int(plate.size.width), Int(plate.size.height)) else { throw CaptureError(L("배경을 만들지 못했습니다.")) }
                    let v = zooms.view(t, pan), w = plate.card.width / v.width, h = plate.card.height / v.height
                    c.interpolationQuality = .high
                    c.saveGState(); c.clip(to: plate.card)
                    c.draw(image, in: CGRect(x: plate.card.minX - v.minX * w, y: plate.card.minY - (1 - v.maxY) * h, width: w, height: h))
                    let open = holes.at(t, view: v).flatMap { plate.ground?.cut($0) }
                    if let open { c.draw(open, in: CGRect(origin: .zero, size: plate.size)) }
                    signs?.paint(t, view: v, at: plate.card, c)
                    pointer?.paint(t, view: v, card: plate.card, c); person?.paint(t, view: (pan?.area ?? .unit).part(v), card: plate.card, c); notes?.paint(t, view: v, at: plate.card, c)
                    c.restoreGState()
                    if let open { c.saveGState(); c.addRect(CGRect(origin: .zero, size: plate.size)); c.addRect(plate.card); c.clip(using: .evenOdd); c.draw(open, in: CGRect(origin: .zero, size: plate.size)); c.restoreGState() }
                    else { c.draw(plate.image, in: CGRect(origin: .zero, size: plate.size)) }
                    guard let made = c.makeImage() else { throw CaptureError(L("배경을 만들지 못했습니다.")) }
                    image = made
                } else if !zooms.isEmpty {
                    let w = CGFloat(image.width), h = CGFloat(image.height), k = min(1, maxWidth / w), v = zooms.view(t)
                    let size = CGSize(width: (w * k).rounded(), height: (h * k).rounded()), r = CGRect(x: v.minX * w, y: v.minY * h, width: v.width * w, height: v.height * h)
                    guard let made = painter.createCGImage(ZoomPainter.picture(CIImage(cgImage: image), r, to: size), from: CGRect(origin: .zero, size: size)) else { throw CaptureError(L("확대한 화면을 만들지 못했습니다.")) }
                    image = made
                }
                if plate == nil, let signs, !signs.shown(t, view: zooms.view(t), ahead: 1e-3).isEmpty {
                    guard let c = Renderer.bitmap(image.width, image.height) else { throw CaptureError(L("표시를 그리지 못했습니다.")) }
                    let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    c.draw(image, in: all); signs.paint(t, view: zooms.view(t), at: all, c)
                    guard let made = c.makeImage() else { throw CaptureError(L("표시를 그리지 못했습니다.")) }
                    image = made
                }
                if plate == nil, let pointer {
                    guard let c = Renderer.bitmap(image.width, image.height) else { throw CaptureError(L("포인터를 그리지 못했습니다.")) }
                    let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    c.draw(image, in: all); pointer.paint(t, view: zooms.view(t), card: all, c); person?.paint(t, view: zooms.view(t), card: all, c)
                    guard let made = c.makeImage() else { throw CaptureError(L("포인터를 그리지 못했습니다.")) }
                    image = made
                }
                if plate == nil, let notes, notes.mark(t) != nil {
                    guard let c = Renderer.bitmap(image.width, image.height) else { throw CaptureError(L("글을 그리지 못했습니다.")) }
                    let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    c.draw(image, in: all); notes.paint(t, view: zooms.view(t), at: all, c)
                    guard let made = c.makeImage() else { throw CaptureError(L("글을 그리지 못했습니다.")) }
                    image = made
                }
                CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay(i, fps)]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(dest) else { throw CaptureError(L("GIF 저장에 실패했습니다.")) }
        }.value
    }
}
