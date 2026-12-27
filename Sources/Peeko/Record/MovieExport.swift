import AVFoundation
import CoreImage

/// 남길 구간. 조각을 이었으면 이은 때로 잰다. 시작과 끝이 뒤집히거나 너무 짧아지지 않게 한다.
struct Trim: Equatable {
    let duration: Double
    private(set) var start = 0.0
    private(set) var end: Double
    private var shortest: Double { min(0.2, duration) }
    init(duration: Double) { self.duration = duration; end = duration }
    var length: Double { end - start }
    var isFull: Bool { start == 0 && end == duration }
    mutating func setStart(_ t: Double) { start = max(0, min(t, end - shortest)) }
    mutating func setEnd(_ t: Double) { end = min(duration, max(t, start + shortest)) }
}

/// 동영상을 자르고 줄여 새 파일로 만든다. 원본은 건드리지 않는다.
enum MovieExport {
    enum Quality: String, CaseIterable, Identifiable {
        case original = "원본 화질", small = "작게", tiny = "아주 작게"
        var id: Self { self }
        var longSide: CGFloat { switch self { case .original: .infinity; case .small: 1920; case .tiny: 1280 } }
        /// 1초에 넣을 수 있는 최대 프레임 수.
        var fps: Int { self == .original ? 120 : 30 }
        func size(_ s: CGSize) -> CGSize {
            let k = min(1, longSide / max(s.width, s.height))
            func even(_ v: CGFloat) -> CGFloat { max(2, (v * k / 2).rounded(.down) * 2) }
            return CGSize(width: even(s.width), height: even(s.height))
        }
        func bitRate(_ s: CGSize, source: Double, weight: Double = 1) -> Int {
            let area = s.width * s.height
            if self == .original { return Int(max(2_000_000, min(40_000_000, area * 6) * weight)) }
            // 이미 용량이 작은 영상이 오히려 커지지 않도록 원본 비트레이트보다 낮게 잡는다.
            let wanted = area * 30 * (self == .small ? 0.07 : 0.05) * weight, cap = source > 0 ? source * min(0.9, (self == .small ? 0.6 : 0.35) * weight) : .infinity
            return Int(max(150_000, min(wanted, cap)))
        }
    }

    /// 여백을 더해 너무 커지면 다른 기기에서 재생하지 못할 수 있다. 원본보다 작아지지는 않게 막는다.
    static func limit(_ out: CGSize, source: CGSize) -> CGSize {
        let k = min(1, max(4096, source.width, source.height) / max(out.width, out.height))
        return k == 1 ? out : CGSize(width: out.width * k, height: out.height * k)
    }

    /// 때마다 원본의 어디를 보여 줄지 정한다. 돌려서 보여 주는 동영상은 눈에 보이는 방향을 원본 방향으로 바꾼다.
    struct Camera: @unchecked Sendable {
        let zooms: [Zoom]; var pan: Pan? = nil; let natural: CGSize, transform: CGAffineTransform, painter: ZoomPainter
        /// 배경이 있으면 화면을 바로 세워 그리므로 원본 방향으로 바꾸지 않는다.
        var plate = false
        var pointer: PointerFilm?
        var face: FaceReader?
        var notes: NoteFilm?
        /// 크기가 다른 영상이 놓인 자리.
        var holes = Holes()
        func hole(_ t: Double) -> CGRect? { holes.all.isEmpty ? nil : holes.at(t, view: view(t)) }
        /// 화면이 멈춰 있어도 새로 그려야 하는지 가린다.
        struct Moment: Equatable { var view: CGRect, scene: PointerShow.Scene?, beat: Int?, note: NoteFilm.Mark? }
        func moment(_ t: Double) -> Moment { Moment(view: view(t), scene: pointer?.scene(t), beat: face?.beat(t, view: (pan?.area ?? .unit).part(view(t))), note: notes?.mark(t)) }
        func mark(_ t: Double) -> (image: CGImage, frame: CGRect)? {
            pointer?.draw(t, view: view(t), card: painter.card, space: ZoomPainter.film)
        }
        /// 얼굴은 줌이 다가간 만큼만 작아진다. 화면을 잘랐다고 작아지지는 않는다.
        func person(_ t: Double) -> CIImage? { face?.layer(t, view: (pan?.area ?? .unit).part(view(t)), card: painter.card) }
        func view(_ t: Double) -> CGRect { zooms.view(t, pan) }
        /// 원본에서 자를 화소 자리. 전부 보여 줄 때는 nil.
        func crop(_ t: Double) -> CGRect? {
            let v = view(t), all = CGRect(origin: .zero, size: natural).applying(transform)
            if plate {
                // 화소에 딱 맞는 자리면 그대로 둔다. 셈에서 생긴 아주 작은 차이로 다시 키우면 글자가 흐려진다.
                func px(_ v: CGFloat) -> CGFloat { abs(v - v.rounded()) < 1e-6 ? v.rounded() : v }
                return CGRect(x: px(v.minX * all.width), y: px(v.minY * all.height), width: px(v.width * all.width), height: px(v.height * all.height))
            }
            guard v != .unit || pointer != nil || face != nil || notes?.mark(t) != nil else { return nil }
            return CGRect(x: all.minX + v.minX * all.width, y: all.minY + v.minY * all.height, width: v.width * all.width, height: v.height * all.height).applying(transform.inverted())
        }
    }

    /// 읽는 곳. 한 번에 한 곳에서만 쓴다.
    private struct Source: @unchecked Sendable { let reader: AVAssetReader; var video: AVAssetReaderOutput?, audio: AVAssetReaderOutput? }
    private final class Job: @unchecked Sendable {
        let writer: AVAssetWriter, videoInput: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        var audioInput: AVAssetWriterInput?
        init(writer: AVAssetWriter, videoInput: AVAssetWriterInput) {
            self.writer = writer; self.videoInput = videoInput
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)
        }
        func wait(_ input: AVAssetWriterInput) async throws {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CaptureError("동영상을 쓰지 못했습니다.") }
                try await Task.sleep(for: .milliseconds(3))
            }
        }
        /// at은 새 파일에서 놓일 때다.
        func copyVideo(_ s: Source, start: CMTime, at: CMTime, length: Double, fps: Int, camera: Camera?, progress: @Sendable (Double) -> Void) async throws {
            var pending: (slot: Int, buffer: CVPixelBuffer)?
            let from = start.seconds, step = max(1, fps / 60)
            func put(_ slot: Int, _ buffer: CVPixelBuffer) async throws {
                try await wait(videoInput)
                var buffer = buffer
                let now = from + Double(slot) / Double(fps)
                if let camera, let r = camera.crop(now) {
                    guard let made = autoreleasepool(invoking: { camera.painter.paint(buffer, r, camera.mark(now), face: camera.person(now), notes: camera.notes.map { n in { n.lay(now, view: camera.view(now), over: $0) } }, hole: camera.hole(now)) }) else { throw CaptureError("확대한 화면을 만들지 못했습니다.") }
                    buffer = made
                }
                let t = at + CMTime(value: CMTimeValue(slot), timescale: CMTimeScale(fps))
                guard adaptor.append(buffer, withPresentationTime: t) else { throw writer.error ?? CaptureError("화면을 쓰지 못했습니다.") }
                progress(min(1, Double(slot) / Double(fps) / length))
            }
            /// 화면이 멈춰 새 장면이 없어도, 다가가거나 돌아오거나 포인터가 움직이는 동안은 사이를 채워야 매끄럽다.
            func fill(_ p: (slot: Int, buffer: CVPixelBuffer), to end: Int) async throws {
                guard let camera else { return }
                var shown = camera.moment(from + Double(p.slot) / Double(fps))
                for slot in stride(from: p.slot + step, to: end, by: step) {
                    let v = camera.moment(from + Double(slot) / Double(fps))
                    if v != shown { try Task.checkCancellation(); try await put(slot, p.buffer); shown = v }
                }
            }
            // 한 칸에 여러 프레임이 오면 마지막 것만 남긴다. 화면이 멈추기 직전의 모습을 잃지 않는다.
            while let sample = await s.video?.next() {
                try Task.checkCancellation()
                guard let buffer = sample.imageBuffer else { continue }
                let slot = max(0, Int(((sample.presentationTimeStamp - start).seconds * Double(fps) + 0.01).rounded(.down)))
                if let p = pending, slot > p.slot { try await put(p.slot, p.buffer); try await fill(p, to: slot) }
                pending = (max(slot, pending?.slot ?? 0), buffer)
            }
            if s.reader.status == .failed { throw s.reader.error ?? CaptureError("동영상을 읽지 못했습니다.") }
            guard let p = pending else { throw CaptureError("고른 구간에 화면이 없습니다.") }
            try await put(p.slot, p.buffer)
            // 끝까지 길이가 유지되도록 마지막 화면을 한 번 더 넣는다.
            let last = Int(length * Double(fps)) - 1
            try await fill(p, to: last)
            if last > p.slot { try await put(last, p.buffer) }
        }
        func copyAudio(_ s: Source, shift: CMTime) async throws {
            guard let audio = s.audio, let audioInput else { return }
            while let sample = await audio.next() {
                try Task.checkCancellation()
                try await wait(audioInput)
                let sample = shift == .zero ? sample : try CMSampleBuffer(copying: sample, withNewTiming: try sample.sampleTimingInfos().map { var t = $0; t.presentationTimeStamp = t.presentationTimeStamp + shift; return t })
                guard audioInput.append(sample) else { throw writer.error ?? CaptureError("소리를 쓰지 못했습니다.") }
            }
        }
    }

    /// spots를 주면 그곳들만 읽어 하나로 이어 만든다. 저장할 크기를 어림할 때 쓴다.
    static func run(_ source: URL, to url: URL, trim: Trim, spots: [Trim] = [], quality: Quality, pace: Pace.Plan? = nil, muted: Bool, levels: [Double] = [], zooms: [Zoom] = [], pan: Pan? = nil, plan: [Clip] = [], plate: Plate? = nil, pointer: PointerFilm? = nil, face: FaceFilm? = nil, notes: NoteFilm? = nil, music: Backing? = nil,
                    footage: Footage? = nil, holes: Holes = Holes(),
                    progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        guard let original = try await AVURLAsset(url: source).loadTracks(withMediaType: .video).first else { throw CaptureError("동영상이 아닙니다.") }
        var (natural, transform, rate) = try await original.load(.naturalSize, .preferredTransform, .estimatedDataRate)
        let cut: Cut
        if var footage { footage.screens = pointer != nil; cut = try await Reel.open(footage, plan, music: muted ? nil : music) } else { cut = Cut(film: try await Reel.asset(source, plan, screen: pointer?.screen, music: muted ? nil : music)) }
        let asset = cut.film, canvas = cut.canvas
        // 하나씩 맞춰 놓은 장면은 이미 바로 서 있다.
        if let canvas { natural = canvas.renderSize; transform = .identity }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureError("동영상이 아닙니다.") }
        // 빨리 감으면 장면이 촘촘해진다. 눈에 보이지 않는 장면까지 담지 않는다.
        let slots = pace?.slots ?? quality.fps, fps = plan.contains { $0.rate > 1 } ? min(60, slots) : slots
        let spots = spots.isEmpty ? [trim] : spots
        @Sendable func when(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 600_000) }
        let start = when(spots[0].start), end = start + when(spots.reduce(0) { $0 + $1.length })
        let size = plate?.size ?? quality.size(natural)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let made: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: quality.bitRate(size, source: Double(rate), weight: pace?.weight ?? 1),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
        guard writer.canApply(outputSettings: made, forMediaType: .video) else { throw CaptureError("이 Mac에서는 \(Int(size.width))×\(Int(size.height)) 영상을 만들 수 없습니다. 크기를 줄여 보세요.") }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: made)
        videoInput.transform = plate == nil ? transform : .identity
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        let bare = zooms.isEmpty && plate == nil && pointer == nil && face == nil && notes == nil
        let camera = Camera(zooms: zooms, pan: pan, natural: natural, transform: transform, painter: ZoomPainter(size: size, plate: plate, transform: transform), plate: plate != nil, pointer: pointer, notes: notes, holes: holes)
        let job = Job(writer: writer, videoInput: videoInput)

        let sounds = muted ? [] : try await asset.loadTracks(withMediaType: .audio)
        if !sounds.isEmpty {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: quality == .original ? 160_000 : 96_000])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            job.audioInput = input
        }
        @Sendable func open(_ t: Trim, sees: Bool, hears: Bool) throws -> Source {
            var s = Source(reader: try AVAssetReader(asset: asset))
            s.reader.timeRange = CMTimeRange(start: when(t.start), end: when(t.end))
            if sees {
                let form = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange], video: AVAssetReaderOutput
                if let canvas { let o = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: form); o.videoComposition = canvas; video = o } else { video = AVAssetReaderTrackOutput(track: track, outputSettings: form) }
                video.alwaysCopiesSampleData = false
                s.reader.add(video); s.video = video
            }
            if hears, !sounds.isEmpty {
                // 컴퓨터 소리와 마이크가 따로 있으면 하나로 섞는다.
                let mix = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
                // 빨리 감아도 목소리 높이는 그대로 둔다.
                mix.audioTimePitchAlgorithm = .spectral
                mix.audioMix = Loudness.mix(sounds, levels, music: music)
                s.reader.add(mix); s.audio = mix
            }
            guard s.reader.startReading() else { throw s.reader.error ?? CaptureError("동영상을 읽을 수 없습니다.") }
            return s
        }
        // 저장할 때는 화면과 소리를 함께 읽는다. 여러 곳을 이을 때는 따로 읽어, 소리가 없는 곳이 있어도 서로 기다리지 않는다.
        let whole = spots.count == 1 ? try open(spots[0], sees: true, hears: true) : nil
        guard writer.startWriting() else { throw writer.error ?? CaptureError("동영상 파일을 만들 수 없습니다.") }
        writer.startSession(atSourceTime: start)
        do {
            try await withThrowingTaskGroup(of: Void.self) { g in
                g.addTask {
                    var at = start
                    for t in spots {
                        let s = try whole ?? open(t, sees: true, hears: false); defer { if whole == nil { s.reader.cancelReading() } }
                        var c = camera; c.face = try await face?.open(t)
                        try await job.copyVideo(s, start: when(t.start), at: at, length: t.length, fps: fps, camera: bare ? nil : c, progress: progress)
                        at = at + when(t.length)
                    }
                    job.videoInput.markAsFinished()
                }
                g.addTask {
                    guard let input = job.audioInput else { return }
                    var at = start
                    for t in spots {
                        let s = try whole ?? open(t, sees: false, hears: true); defer { if whole == nil { s.reader.cancelReading() } }
                        try await job.copyAudio(s, shift: at - when(t.start))
                        at = at + when(t.length)
                    }
                    input.markAsFinished()
                }
                try await g.waitForAll()
            }
            try Task.checkCancellation()
        } catch {
            whole?.reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CaptureError("동영상을 마무리하지 못했습니다.") }
    }
}
