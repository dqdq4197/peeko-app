@testable import PeekoCore
import AVFoundation
import CoreImage

/// 저장한 영상의 장면을 하나도 빠뜨리지 않고 차례로 읽어 센다. 때마다 찾아가 한 장씩 뽑는 것보다 훨씬 빠르다.
enum FrameCount {
    /// 장면마다 나온 때와 센 값. end부터는 보지 않는다.
    static func all(_ url: URL, _ end: Double, _ count: @escaping @Sendable (CGImage) -> Int) async throws -> [(t: Double, n: Int)] {
        let asset = AVURLAsset(url: url); guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureError("동영상이 아닙니다.") }
        let tape = try await Tape.pictures(asset, track), context = CIContext(options: [.cacheIntermediates: false]), space = CGColorSpace(name: CGColorSpace.sRGB)!
        return try await withThrowingTaskGroup(of: (t: Double, n: Int).self) { g in
            var out: [(t: Double, n: Int)] = [], busy = 0
            while let s = try await tape.next() {
                let t = s.presentationTimeStamp.seconds; guard t < end else { break }
                guard let b = s.imageBuffer else { continue }
                let i = CIImage(cvPixelBuffer: b); guard let c = context.createCGImage(i, from: i.extent, format: .RGBA8, colorSpace: space) else { continue }
                if busy == 4, let r = try await g.next() { out.append(r); busy -= 1 }
                busy += 1; g.addTask { (t, count(c)) }
            }
            for try await r in g { out.append(r) }
            return out.sorted { $0.t < $1.t }
        }
    }
}
