import AVFoundation
import VideoToolbox

/// 편집 창이 원본을 쓰는 동안 붙잡아 둔다. 그사이 줄인 파일이 생기면, 다 쓴 뒤에 큰 파일을 지운다.
final class RawHold: @unchecked Sendable {
    private static let lock = NSLock()
    private static var held: [String: Int] = [:]
    private let raw: RawStore.Raw
    init(_ r: RawStore.Raw) { raw = r; Self.lock.withLock { Self.held[r.folder.path, default: 0] += 1 } }
    deinit {
        Self.lock.withLock { let n = Self.held[raw.folder.path, default: 1] - 1; Self.held[raw.folder.path] = n > 0 ? n : nil }
        Self.clear(raw)
    }
    /// 줄인 파일이 온전히 있고 아무도 쓰지 않을 때만 큰 파일을 지운다.
    static func clear(_ r: RawStore.Raw) {
        lock.withLock {
            guard held[r.folder.path] == nil, FileManager.default.fileExists(atPath: r.small.path) else { return }
            try? FileManager.default.removeItem(at: r.wide); try? FileManager.default.removeItem(at: r.tail)
        }
    }
}

/// 넓은 화면의 원본은 크게 받아 두었다가, 녹화가 끝나면 뒤에서 작게 줄인다.
enum RawSlim {
    /// 이만큼 비어 있을 때만 크게 받는다. 화면이 쉬지 않고 바뀌면 1분에 8GB까지 쓴다.
    static let room: Int64 = 40_000_000_000
    /// 녹화하는 동안 이보다 적게 남으면 나머지는 작게 받는다.
    static let least: Int64 = 20_000_000_000

    /// ProRes를 압축하는 장치가 따로 있는지. M1 기본형과 Intel에는 없다.
    static let hasEngine: Bool = {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let all = list as? [[CFString: Any]] else { return false }
        return all.contains { ($0[kVTVideoEncoderList_CodecType] as? NSNumber)?.uint32Value == kCMVideoCodecType_AppleProRes422 && ($0[kVTVideoEncoderList_IsHardwareAccelerated] as? Bool) == true }
    }()

    private actor Line {
        /// 한 번에 하나씩만 줄인다.
        private var last: Task<Void, Never>?
        func add(_ r: RawStore.Raw) {
            let before = last
            last = Task.detached(priority: .utility) { await before?.value; _ = await RawSlim.make(r) }
        }
    }
    private static let line = Line()

    static func shrink(_ r: RawStore.Raw) {
        guard FileManager.default.fileExists(atPath: r.wide.path) else { return }
        Task.detached(priority: .utility) { await line.add(r) }
    }

    /// 도중에 앱이 꺼져 줄이지 못한 것을 이어서 줄이고, 녹화가 끊겨 짝이 없는 큰 파일은 치운다.
    static func resume(now: Date = Date()) {
        let fm = FileManager.default
        for d in (try? fm.contentsOfDirectory(at: RawStore.folder, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: d.lastPathComponent) != nil {
            let r = RawStore.Raw(folder: d)
            func old(_ u: URL) -> Bool { ((try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date).map { now.timeIntervalSince($0) > 600 } ?? false }
            for f in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("part-") && old(f) { try? fm.removeItem(at: f) }
            guard fm.fileExists(atPath: r.wide.path) else { continue }
            if fm.fileExists(atPath: r.small.path) { RawHold.clear(r) }
            else if fm.fileExists(atPath: r.pointer.path) { shrink(r) }
            else if old(r.wide) { RawStore.drop(r) }
        }
    }

    /// 장면과 때를 그대로 옮긴다. 장면 수와 길이가 같을 때만 바꿔 놓고, 아니면 큰 파일을 그대로 쓴다.
    @discardableResult static func make(_ r: RawStore.Raw) async -> Bool {
        let part = r.folder.appendingPathComponent("part-\(UUID().uuidString).mov"), fm = FileManager.default
        let activity = ProcessInfo.processInfo.beginActivity(options: .background, reason: "녹화 원본 줄이기")
        defer { ProcessInfo.processInfo.endActivity(activity); try? fm.removeItem(at: part) }
        do {
            let asset = AVURLAsset(url: r.wide)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
            let size = try await track.load(.naturalSize), writer = try AVAssetWriter(url: part, fileType: .mov)
            let into = AVAssetWriterInput(mediaType: .video, outputSettings: try MovieWriter.fit(.slim, width: Int(size.width), height: Int(size.height), fps: 60) { writer.canApply(outputSettings: $0, forMediaType: .video) })
            into.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: into, sourcePixelBufferAttributes: nil)
            writer.add(into)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)
            var count = 0, end = CMTime.zero
            for a in [asset] + (fm.fileExists(atPath: r.tail.path) ? [AVURLAsset(url: r.tail)] : []) {
            guard let t = try await a.loadTracks(withMediaType: .video).first else { writer.cancelWriting(); return false }
            let reader = try AVAssetReader(asset: a), out = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            out.alwaysCopiesSampleData = false
            reader.add(out)
            guard reader.startReading() else { writer.cancelWriting(); return false }
            while let s = await out.next() {
                // 새로 녹화하는 동안은 압축 장치를 비워 준다.
                while count % 8 == 0, await MainActor.run(body: { Recorder.current != nil }) { try await Task.sleep(for: .milliseconds(500)) }
                guard let b = s.imageBuffer else { continue }
                while !into.isReadyForMoreMediaData { guard writer.status == .writing else { return false }; try await Task.sleep(for: .milliseconds(2)) }
                guard adaptor.append(b, withPresentationTime: end + s.presentationTimeStamp) else { return false }
                count += 1
            }
            guard reader.status == .completed, count > 0 else { writer.cancelWriting(); return false }
            end = end + (try await a.load(.duration))
            }
            into.markAsFinished(); writer.endSession(atSourceTime: end)
            await writer.finishWriting()
            let made = AVURLAsset(url: part)
            guard writer.status == .completed, abs(try await made.load(.duration).seconds - end.seconds) < 0.02, try await frames(made) == count else { return false }
            // 그사이 동영상을 지웠으면 폴더가 없어 여기서 그친다.
            try fm.moveItem(at: part, to: r.small)
            RawHold.clear(r)
            return true
        } catch { NSLog("녹화 원본을 줄이지 못했습니다: %@", error.localizedDescription); return false }
    }
    static func frames(_ a: AVAsset) async throws -> Int {
        guard let t = try await a.loadTracks(withMediaType: .video).first else { return 0 }
        let reader = try AVAssetReader(asset: a), out = AVAssetReaderTrackOutput(track: t, outputSettings: nil)
        reader.add(out); reader.startReading()
        var n = 0
        while let s = await out.next() { n += s.numSamples }
        return n
    }
}
