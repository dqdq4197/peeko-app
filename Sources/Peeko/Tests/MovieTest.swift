@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

@MainActor
enum MovieTest {
    static func run(movie: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        var t = Trim(duration: 4)
        t.setStart(-3); t.setEnd(1); t.setStart(9)
        check("자르기 범위", abs(t.start - 0.8) < 1e-9 && t.end == 1 && !t.isFull && Trim(duration: 4).isFull, "\(t.start)~\(t.end)")
        let big = CGSize(width: 5120, height: 2880)
        check("줄인 크기", MovieExport.Quality.small.size(big) == CGSize(width: 1920, height: 1080) && MovieExport.Quality.original.size(big) == big
              && MovieExport.Quality.tiny.size(CGSize(width: 301, height: 201)) == CGSize(width: 300, height: 200)
              && MovieExport.Quality.small.bitRate(big, source: 1_000_000) <= 600_000, "")

        func gray(_ url: URL, _ s: Double) async throws -> [UInt8] {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            let i = try await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image
            let small = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 32 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            small.draw(i, in: CGRect(x: 0, y: 0, width: 32, height: 24))
            return Array(UnsafeBufferPointer(start: small.data!.assumingMemoryBound(to: UInt8.self), count: 32 * 24 * 4))
        }
        func differs(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / a.count }
        let out = dir.appendingPathComponent("trimmed.mov")
        do {
            var trim = Trim(duration: 4)
            trim.setStart(1.03); trim.setEnd(2.53)
            try await MovieExport.run(movie, to: out, trim: trim, quality: .original, muted: false)
            let a = AVURLAsset(url: out), seconds = try await a.load(.duration).seconds, sound = try await a.loadTracks(withMediaType: .audio).count
            let same = differs(try await gray(movie, 1.55), try await gray(out, 0.52)), other = differs(try await gray(movie, 1.55), try await gray(out, 0.02))
            check("동영상 자르기", abs(seconds - 1.5) < 0.05 && sound == 1 && same <= 2 && other > same, String(format: "%.3f초, 차이 %d / %d", seconds, same, other))

            // 화면이 멈춰 새 프레임이 없는 구간만 남겨도 마지막 화면이 있어야 한다.
            var still = Trim(duration: 4)
            still.setEnd(3.8); still.setStart(3.2)
            try await MovieExport.run(movie, to: out, trim: still, quality: .tiny, muted: true)
            let b = AVURLAsset(url: out), length = try await b.load(.duration).seconds, silent = try await b.loadTracks(withMediaType: .audio).isEmpty
            let match = differs(try await gray(movie, 3.5), try await gray(out, 0.3))
            check("멈춘 구간 자르기, 소리 빼기", abs(length - 0.6) < 0.05 && silent && match <= 3, String(format: "%.3f초, 차이 %d", length, match))

            let gif = dir.appendingPathComponent("trimmed.gif")
            try await GIF.convert(movie, to: gif, trim: trim)
            let n = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
            check("자른 구간 GIF", n == 22, "\(n)장")

            let task = Task { try await MovieExport.run(movie, to: out, trim: Trim(duration: 4), quality: .small, muted: false) }
            task.cancel()
            let cancelled = (try? await task.value) == nil
            check("내보내기 취소", cancelled && !FileManager.default.fileExists(atPath: out.path), "")
        } catch { check("동영상 자르기", false, "\(error)") }

        guard let model = await MovieModel.load(movie) else { check("동영상 편집 창", false, "열지 못함"); return }
        for _ in 0..<SelfTest.patient(40) where model.thumbs.count < 12 { await Moment.pass(50) }
        let same = try? await model.export()
        check("바꾸지 않은 동영상은 원본 그대로", same == movie && !model.changed, "")
        model.setStart(1); model.setEnd(3); model.seek(2)
        await Moment.pass(300)
        check("동영상 편집 창", model.thumbs.count == 12 && model.trim.length == 2 && model.changed && abs(model.time - 2) < 0.05
              && abs(model.player.currentTime().seconds - 2) < 0.05, "썸네일 \(model.thumbs.count)개, 위치 \(model.time)")
        let host = NSHostingView(rootView: MovieEditorView(model: model))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 760, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        for mode in ["light", "dark"] {
            w.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            await Moment.pass(250)
            EditorTest.snapshot(host, dir.appendingPathComponent("movie-\(mode).png"))
        }
        func film(_ l: CALayer?) -> AVPlayerLayer? { l as? AVPlayerLayer ?? (l?.sublayers ?? []).lazy.compactMap(film).first }
        func playerLayer(_ v: NSView) -> AVPlayerLayer? { film(v.layer) }
        let layer = playerLayer(host)
        check("동영상 미리 보기", layer?.isReadyForDisplay == true && (layer?.videoRect.width ?? 0) > 200, "\(layer?.videoRect ?? .zero)")
        model.setEnd(1.6); model.muted = true
        model.togglePlay()
        // 재생은 컴퓨터의 시계로 흐른다. 얼마 뒤에 한 번 보면 느린 Mac에서는 이미 끝나 있으므로, 끝날 때까지 내내 본다.
        let moving = model.playing
        for _ in 0..<SelfTest.patient(600) where model.playing { await Moment.pass(16) }
        check("재생하면 끝점에서 멈춤", moving && !model.playing && abs(model.player.currentTime().seconds - 1.6) < 0.1, String(format: "%.2f초, 재생 중 %@ → %@", model.player.currentTime().seconds, "\(moving)", "\(model.playing)"))
        w.close()
        model.close()
    }
}
