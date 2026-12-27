@testable import PeekoCore
import AVFoundation
import AppKit

/// 저장하기 전에 보여 주는 크기가 실제로 저장한 크기와 맞는지, 고치는 동안 틀린 숫자를 보여 주지 않는지 본다.
@MainActor
enum SizeTest {
    /// 앞은 거의 멈춰 있고 뒤로 갈수록 많이 움직이는 영상. 한 곳만 보고 어림하면 크게 틀린다. 소리도 있다.
    private static func film(_ url: URL, _ seconds: Int) async throws {
        let w = 640, h = 400, silent = url.deletingLastPathComponent().appendingPathComponent("size-silent.mov"), wav = url.deletingLastPathComponent().appendingPathComponent("size.caf")
        try? FileManager.default.removeItem(at: silent); try? FileManager.default.removeItem(at: url)
        let writer = try MovieWriter(url: silent, width: w, height: h, fps: 30, tracks: [])
        var seed: UInt64 = 7
        func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        for i in 0..<(seconds * 30) {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for _ in 0..<(4 + i / 12) {
                c.setFillColor(CGColor(srgbRed: random(), green: random(), blue: random(), alpha: 1))
                c.fill(CGRect(x: random() * 600, y: random() * 360, width: 8 + random() * 30, height: 8 + random() * 30))
            }
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        let length = CMTime(value: CMTimeValue(seconds), timescale: 1)
        try await writer.finish(at: length)
        try MusicTest.tone(wav, 440, Double(seconds)) { _ in 0.2 }
        let mix = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: length)
        try mix.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
        try mix.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await AVURLAsset(url: wav).loadTracks(withMediaType: .audio)[0], at: .zero)
        let e = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!
        e.outputURL = url; e.outputFileType = .mov; await e.export()
        if let error = e.error { throw error }
    }
    private static func bytes(_ url: URL) -> Double { Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) }
    private static func scraps() -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("\(MovieModel.scrap)\(getpid())-") }) }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        var t = Trim(duration: 60); t.setEnd(50); t.setStart(10); let s = SizeGuess.spots(t)
        check("재 볼 곳을 구간 안에서 고르게 고름", s.count == 12 && s.allSatisfy { abs($0.length - 1) < 1e-6 && $0.start >= 10 && $0.end <= 50 } && zip(s, s.dropFirst()).allSatisfy { $0.end <= $1.start }
              && abs(s.reduce(0) { $0 + ($1.start + $1.end) / 2 } / 12 - 30) < 0.01, "")
        check("짧은 동영상은 통째로", SizeGuess.spots(Trim(duration: 12)).map(\.length) == [12], "")
        check("어림한 값은 앞의 두 자리만", SizeGuess.about(12_345_678) == "약 " + DiskRoom.text(12_000_000) && SizeGuess.about(0) == "", SizeGuess.about(12_345_678))
        let was = MovieModel.defaults; MovieModel.defaults = nil; Listen.silent = true; defer { MovieModel.defaults = was; Listen.silent = false }
        do { try await real(dir, check) } catch { check("예상 크기", false, "\(error)") }
    }

    private static func real(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("size.mov"), out = dir.appendingPathComponent("size-out.mov"), gif = dir.appendingPathComponent("size-out.gif"), before = scraps()
        try await film(url, 20)
        guard let m = await MovieModel.load(url) else { check("점검용 동영상 열기", false, ""); return }
        defer { m.close() }
        check("고치지 않은 원본은 정확한 크기", m.size(.movie(.original, m.rate(.original))) == DiskRoom.text(Int64(bytes(url))), m.size(.movie(.original, m.rate(.original))) ?? "없음")
        check("재기 전에는 숫자를 보여 주지 않음", m.size(.movie(.small, m.rate(.small))) == "재는 중", m.size(.movie(.small, m.rate(.small))) ?? "없음")
        m.setEnd(18); m.changeStage { $0.backdrop = Stage.autoColor; $0.padding = 0.08 }
        await m.measure()
        for q in MovieExport.Quality.allCases {
            m.quality = q; try await m.render(to: out)
            let k = (m.guess.rates[.movie(q, m.rate(q))] ?? 0) * m.trim.length / bytes(out)
            check("예상 크기가 실제와 맞음: \(q.rawValue)", k > 0.75 && k < 1.33, String(format: "%.2f", k))
        }
        m.quality = .original
        try await m.gifRecipe()(gif); let k = (m.guess.rates[.gif(m.gifRate)] ?? 0) * m.trim.length / bytes(gif)
        check("예상 크기가 실제와 맞음: GIF", k > 0.65 && k < 1.5, String(format: "%.2f", k))
        check("화질 메뉴에 크기가 보임", MovieEditorView.label(.small, m, size: true).contains(" · 약 "), MovieEditorView.label(.small, m, size: true))

        // 이어 만든 표본은 고른 곳을 더한 길이만큼이고 소리도 그만큼 있다.
        try await m.recipe(.tiny, spots: SizeGuess.spots(m.trim))(out) { _ in }
        let a = AVURLAsset(url: out), sees = try await a.loadTracks(withMediaType: .video)[0].load(.timeRange).duration.seconds, hears = try await a.loadTracks(withMediaType: .audio).first?.load(.timeRange).duration.seconds ?? 0
        check("고른 곳만 이어 만듦", abs(sees - 12) < 0.1 && abs(hears - 12) < 0.15, "\(sees) / \(hears)")

        let rate = m.guess.rates[.movie(.small, m.rate(.small))] ?? 0
        m.setEnd(9)
        check("앞뒤를 자르면 바로 따라감", m.size(.movie(.small, m.rate(.small))) == SizeGuess.about(rate * m.trim.length) && abs(m.trim.length - 9) < 0.1, m.size(.movie(.small, m.rate(.small))) ?? "없음")
        m.changeStage { $0.padding = 0.2 }
        check("모양을 바꾸면 다시 잴 때까지 옛 숫자를 감춤", m.size(.movie(.small, m.rate(.small))) == "재는 중" && m.size(.gif(m.gifRate)) == "재는 중", m.size(.movie(.small, m.rate(.small))) ?? "없음")

        let old = m.guess, task = Task { await m.measure() }
        try await Task.sleep(for: .milliseconds(60)); task.cancel(); await task.value
        check("그만두면 숫자를 바꾸지 않음", m.guess.seen[.gif(m.gifRate)] == old.seen[.gif(m.gifRate)], "")
        await m.measure()
        let done = m.guess; await m.measure()
        check("다시 재면 숫자가 돌아오고, 그대로면 또 재지 않음", m.size(.movie(.small, m.rate(.small)))?.hasPrefix("약 ") == true && m.guess == done, m.size(.movie(.small, m.rate(.small))) ?? "없음")
        check("재고 남은 파일이 없음", scraps().subtracting(before).isEmpty, "")
        // 꺼진 앱이 남긴 것만 치우고, 지금 켜져 있는 다른 앱이 쓰는 것은 두어야 한다.
        let gone = Process(); gone.executableURL = URL(fileURLWithPath: "/usr/bin/true"); try gone.run(); gone.waitUntilExit()
        let files = [gone.processIdentifier, getppid()].map { FileManager.default.temporaryDirectory.appendingPathComponent("\(MovieModel.scrap)\($0)-\(UUID().uuidString)") }
        for f in files { try Data([1]).write(to: f) }
        MovieModel.sweepScraps(); let left = files.map { FileManager.default.fileExists(atPath: $0.path) }; try? FileManager.default.removeItem(at: files[1])
        check("꺼진 앱이 남긴 파일만 치움", left == [false, true], "\(left)")
    }
}
