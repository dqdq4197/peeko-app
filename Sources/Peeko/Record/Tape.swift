import AVFoundation

/// 영상이나 소리를 앞에서부터 차례로 읽는다. 파일을 읽는 곳은 모두 이것만 쓴다(Release/clock.sh가 살핀다).
///
/// 읽을 때 지켜야 할 것을 여기 한 곳에 모은다.
/// - macOS의 읽기는 끝날 때까지 스레드를 붙잡으므로 Apart에서 한다.
/// - 조각을 이은 영상을 죽 읽으면 macOS가 이은 곳 앞에서 드물게 깨어나지 못해 영영 멈춘다. 그래서 이은 곳마다 새로 연다.
/// - 읽는 도중에 취소하면 안 되므로, 읽기와 닫기는 한 줄로 차례를 지킨다.
/// - 다 읽은 것과 읽다가 실패한 것을 헷갈리지 않는다. nil은 끝까지 읽었다는 뜻이고, 나머지는 오류로 알린다.
///
/// 한 번에 한 곳에서만 쓴다.
final class Tape: @unchecked Sendable {
    private let asset: AVAsset, trouble: String?, make: () -> AVAssetReaderOutput
    private var rest: [CMTimeRange], now: (reader: AVAssetReader, output: AVAssetReaderOutput)?

    /// trouble은 읽지 못했을 때 macOS의 설명 대신 보여 줄 말.
    private init(_ asset: AVAsset, _ parts: [CMTimeRange], trouble: String? = nil, make: @escaping () -> AVAssetReaderOutput) { self.asset = asset; rest = parts; self.trouble = trouble; self.make = make }
    private func failed(_ e: Error?) -> Error { trouble.map(CaptureError.init) ?? e ?? CaptureError(L("파일을 끝까지 읽지 못했습니다.")) }
    deinit { now?.reader.cancelReading() }

    /// 다음 것. 끝까지 읽었으면 nil.
    func next() async throws -> CMSampleBuffer? {
        while true {
            try Task.checkCancellation()
            if now == nil {
                guard !rest.isEmpty else { return nil }
                now = try open(rest.removeFirst())
            }
            guard let (reader, output) = now else { return nil }
            if let s = await Apart.run({ output.copyNextSampleBuffer() }) { return s }
            guard reader.status == .completed else { throw failed(reader.error) }
            now = nil
        }
    }
    private func open(_ r: CMTimeRange) throws -> (AVAssetReader, AVAssetReaderOutput) {
        let reader = try AVAssetReader(asset: asset), output = make()
        reader.timeRange = r
        guard reader.canAdd(output) else { throw failed(nil) }
        reader.add(output)
        guard reader.startReading() else { throw failed(reader.error) }
        return (reader, output)
    }

    // MARK: 화면

    /// 영상의 장면. canvas가 있으면 그대로 놓아 한 장으로 만든 것을 읽는다.
    static func pictures(_ asset: AVAsset, _ track: AVAssetTrack, _ range: CMTimeRange? = nil, canvas: AVVideoComposition? = nil) async throws -> Tape {
        let (seams, whole) = try await track.load(.segments, .timeRange), form = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        return Tape(asset, parts(range ?? whole, at: seams.map(\.timeMapping.target.start))) {
            let o: AVAssetReaderOutput
            if let canvas { let c = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: form); c.videoComposition = canvas; o = c } else { o = AVAssetReaderTrackOutput(track: track, outputSettings: form) }
            o.alwaysCopiesSampleData = false
            return o
        }
    }
    /// 압축을 풀지 않은 그대로. 장면을 셀 때 쓴다.
    static func packed(_ asset: AVAsset, _ track: AVAssetTrack) -> Tape { Tape(asset, [all]) { AVAssetReaderTrackOutput(track: track, outputSettings: nil) } }

    /// 범위를 이은 곳에서 나눈다.
    static func parts(_ whole: CMTimeRange, at seams: [CMTime]) -> [CMTimeRange] {
        let near = CMTime(value: 1, timescale: 1000)
        var from = whole.start, out: [CMTimeRange] = []
        for s in seams.sorted() where s > from + near && s < whole.end - near { out.append(CMTimeRange(start: from, end: s)); from = s }
        return out + [CMTimeRange(start: from, end: whole.end)]
    }

    // MARK: 소리

    private static let all = CMTimeRange(start: .zero, duration: .positiveInfinity)
    private static func pcm(_ rate: Int, _ channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
         AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    }
    /// 소리 하나를 재거나 받아쓰려고 읽는다.
    static func sound(_ asset: AVAsset, _ track: AVAssetTrack, _ range: CMTimeRange? = nil, rate: Int, channels: Int = 1) -> Tape {
        Tape(asset, [range ?? all], trouble: L("소리를 읽을 수 없는 파일입니다.")) { AVAssetReaderTrackOutput(track: track, outputSettings: pcm(rate, channels)) }
    }
    /// 여러 소리를 하나로 섞는다. 소리는 이은 곳에서 끊으면 딱 소리가 날 수 있어 죽 읽는다.
    static func mixed(_ asset: AVAsset, _ tracks: [AVAssetTrack], _ range: CMTimeRange, mix: AVAudioMix?) -> Tape {
        Tape(asset, [range]) {
            let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcm(48_000, 2))
            // 빨리 감아도 목소리 높이는 그대로 둔다.
            o.audioTimePitchAlgorithm = .spectral; o.audioMix = mix
            return o
        }
    }
    /// 다음 소리의 값들. 끝까지 읽었으면 nil.
    func values() async throws -> [Int16]? {
        while let s = try await next() {
            guard let b = s.dataBuffer else { continue }
            var d = [Int16](repeating: 0, count: b.dataLength / 2)
            CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 2, destination: &d)
            return d
        }
        return nil
    }
}
