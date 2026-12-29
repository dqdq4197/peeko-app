@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 초당 장수를 알아내고, 고른 대로 비디오와 GIF가 만들어지는지 점검한다.
@MainActor
enum PaceTest {
    /// 장면마다 네모가 움직이는 영상. rest 사이에는 장면이 없다. 시각은 실제 녹화처럼 조금씩 흔들린다.
    static func film(_ url: URL, _ rate: Int, _ seconds: Int, rest: ClosedRange<Double>? = nil) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = 480, h = 300, writer = try MovieWriter(url: url, width: w, height: h, fps: rate, tracks: [])
        for i in 0..<(seconds * rate) {
            let t = Double(i) / Double(rate); if let rest, rest.contains(t) { continue }
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 1, alpha: 1)); c.fill(CGRect(x: CGFloat(i * 3 % 440), y: 100, width: 40, height: 40))
            CVPixelBufferUnlockBaseAddress(b!, [])
            let shake = i == 0 ? 0 : Double((i * 7919) % 5 - 2) / 2 * 0.0006
            try await writer.add(b!, at: CMTime(seconds: t + shake, preferredTimescale: 600_000))
        }
        try await writer.finish(at: CMTime(value: CMTimeValue(seconds), timescale: 1))
    }
    /// 실제로 담긴 장면 수.
    static func frames(_ url: URL) async throws -> Int {
        let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: nil)
        r.add(o); r.startReading(); var n = 0
        while let s = o.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s) }
        return n
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        check("화면이 되는 만큼만 고름", Pace.choices(60) == [30, 60] && Pace.choices(120) == [30, 60, 120] && Pace.fit(120, 60) == 60 && Pace.fit(120, 120) == 120 && Pace.fit(30, 60) == 30 && Pace.fit(0, 60) == 30, "")
        check("원본보다 큰 값은 없음", Pace.choices(source: 120) == [120, 60, 30] && Pace.choices(source: 60) == [60, 30] && Pace.choices(source: 30) == [30] && Pace.choices(source: 24) == [24], "")
        check("바짝 붙은 장면에 속지 않음", Pace.pick([0.002] + Array(repeating: 1.0 / 60, count: 40)) == 60 && Pace.pick([1.0 / 60, 1.0 / 60, 1.0 / 60, 4, 3]) == 60 && Pace.pick([]) == nil, "")

        let suite = "peeko.pace.\(getpid())".box, store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let bar = RecordBarModel(defaults: store, microphones: [], cameras: { [] })
        let first = bar.rate == 60 && RecordOptions.load(store).rate == 60; bar.hertz = 120; bar.rate = 120; let fast = bar.rate, kept = RecordOptions.load(store).rate; bar.hertz = 60
        check("녹화 장수를 기억하고, 느린 화면에서는 60장", first && fast == 120 && kept == 120 && bar.rate == 60 && bar.rates == [30, 60], "\(fast) \(kept) \(bar.rate)")
        check("포인터 없는 화면도 같은 장수로", Recorder.cleanWay(1_000_000, engine: true, free: .max, rate: 30).fps == 30 && Recorder.cleanWay(1_000_000, engine: true, free: .max, rate: 120).fps == 120 && Recorder.cleanWay(3_000_000, engine: true, free: .max, rate: 120).fps == 60, "")

        let sum = [10, 15, 20, 25].map { f in (0..<(f * 10)).reduce(0) { $0 + GIF.delay($1, Double(f)) } }
        check("GIF의 전체 빠르기가 맞음", sum.allSatisfy { abs($0 - 10) < 0.001 }, "\(sum)")

        let was = MovieModel.defaults; MovieModel.defaults = store; Listen.silent = true; defer { MovieModel.defaults = was; Listen.silent = false }
        do { try await real(dir, store, check) } catch { check("초당 장수", false, "\(error)") }
    }
    private static func real(_ dir: URL, _ store: UserDefaults, _ check: (String, Bool, String) -> Void) async throws {
        let out = dir.appendingPathComponent("pace-out.mov"), gif = dir.appendingPathComponent("pace-out.gif")
        var found: [Int] = []
        for r in [24, 30, 60, 120] {
            let u = dir.appendingPathComponent("pace-\(r).mov"); try await film(u, r, 3, rest: r == 60 ? 0.5...2.2 : nil)
            guard let m = await MovieModel.load(u) else { check("점검용 동영상 열기", false, "\(r)"); return }
            found.append(m.sourceRate); m.close()
        }
        check("영상의 초당 장수를 알아냄", found == [24, 30, 60, 120], "\(found)")

        guard let m = await MovieModel.load(dir.appendingPathComponent("pace-120.mov")) else { return }
        defer { m.close() }
        check("처음에는 원본 그대로", m.rate(.original) == 120 && m.rate(.small) == 30 && !m.changed, "")
        m.quality = .small; m.pace = 60; let held = m.rate(.small); m.quality = .original
        check("화질을 바꾸면 그 화질에 맞는 장수로", held == 60 && m.rate(.original) == 120 && m.pace == nil, "")
        m.pace = 30; check("장수만 줄여도 고친 것으로 침", m.changed, ""); m.pace = nil
        m.setEnd(2.5); let long = m.trim.length
        for (q, p, want) in [(MovieExport.Quality.original, nil, 120), (.original, 60, 60), (.original, 30, 30), (.small, nil, 30), (.tiny, 60, 60)] as [(MovieExport.Quality, Int?, Int)] {
            m.quality = q; m.pace = p; try await m.render(to: out)
            let n = Double(try await frames(out)) / long, d = try await AVURLAsset(url: out).load(.duration).seconds
            check("저장한 장수가 고른 대로: \(q.rawValue) \(want)장", abs(n - Double(want)) < Double(want) * 0.04 && abs(d - long) < 0.05, String(format: "%.1f장, %.2f초", n, d))
        }
        m.quality = .original
        for f in Pace.gifs {
            m.gifRate = f; try await m.gifRecipe()(gif)
            let s = CGImageSourceCreateWithURL(gif as CFURL, nil)!, n = CGImageSourceGetCount(s)
            let d = (0..<n).reduce(0.0) { $0 + (((CGImageSourceCopyPropertiesAtIndex(s, $1, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0) }
            check("GIF도 고른 대로: \(f)장", n == GIF.count(long, fps: Double(f)) && abs(d - Double(n) / Double(f)) < 0.011, "\(n)장 \(d)초")
        }
        check("GIF 장수를 기억", Pace.loadGIF(store) == 25 && Pace.loadGIF(nil) == 15, "")
        m.gifRate = 15; m.weighing = true; await m.measure()
        check("GIF 장수마다 크기를 견줌", Pace.gifs.allSatisfy { m.size(.gif($0))?.hasPrefix("약 ") == true }, "\(Pace.gifs.map { m.size(.gif($0)) ?? "없음" })")
        m.weighing = false; await m.measure()

        for gif in [false, true] {
            let host = NSHostingView(rootView: SaveChoices(model: m, gif: gif).background(Color(white: 0.97))), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua); w.contentView = host; w.setContentSize(host.fittingSize); await Moment.pass(300)
            EditorTest.snapshot(host, dir.appendingPathComponent(gif ? "pace-gif.png" : "pace-film.png")); w.close()
        }
        let host = NSHostingView(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua); w.contentView = host; w.setContentSize(CGSize(width: 900, height: 640)); await Moment.pass(400)
        EditorTest.snapshot(host, dir.appendingPathComponent("pace-editor.png")); w.close()
    }
}
