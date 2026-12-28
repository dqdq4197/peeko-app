@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 필름 아래의 소리 물결: 크기 읽기, 자르고 빨리 감고 멈춘 조각, 소리 끄기, 이어 붙인 영상.
@MainActor
enum SwellTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    /// 말처럼 끊어지는 소리. 1~3초와 6~9초에만 난다.
    static func talk(_ t: Double) -> Double { (t >= 1 && t < 3) || (t >= 6 && t < 9) ? 0.08 + 0.42 * abs(sin(t * 9) * cos(t * 2.3)) : 0 }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        sums(check)
        do { try await film(dir, check) } catch { check("소리 물결", false, "\(error)") }
        do { try await joined(dir, check) } catch { check("이어 붙인 영상의 소리 물결", false, "\(error)") }
    }
    private static func sums(_ check: (String, Bool, String) -> Void) {
        var all = [Float](repeating: 0.1, count: 100_003); all[70_001] = 0.9; all[12] = 0.5
        let s = Swell(all)
        // 어느 칸수로 물어도 원래 값에서 가장 큰 것을 놓치지 않고, 그 언저리 밖의 것을 끌어오지도 않는다.
        var bad = 0
        for n in [1, 2, 3, 7, 50, 333, 4096, 60_000] {
            for a in stride(from: 0, to: all.count - n, by: max(1, n / 3 + 991)) {
                let got = s.peak(Double(a) * Swell.tick, Double(a + n) * Swell.tick), true0 = all[a..<a + n].max()!, by = max(1, n / 7), near = all[max(0, a - by)..<min(all.count, a + n + by)].max()!
                if got < true0 - 1e-6 || got > near + 1e-6 { bad += 1 }
            }
        }
        check("넓게 물어도 가장 큰 소리를 놓치지 않음", bad == 0, "틀린 곳 \(bad)")
        check("좁게 물으면 칸 사이를 이음", abs(s.peak(0.124, 0.126) - 0.5) < 0.01 && abs(s.peak(0.1299, 0.1301) - 0.3) < 0.01, "\(s.peak(0.124, 0.126)) \(s.peak(0.1299, 0.1301))")
        check("빈 소리와 영상 밖은 0", Swell([]).peak(0, 1) == 0 && s.peak(5000, 5001) == 0 && s.peak(-3, -2) == 0, "")
        check("한 번 튄 소리에 나머지가 납작해지지 않음", s.top < 0.2, "\(s.top)")
    }
    private static func open(_ url: URL) async throws -> MovieModel {
        guard let m = await MovieModel.load(url) else { throw CaptureError("영상을 열지 못했습니다.") }
        for _ in 0..<SelfTest.patient(600) where !m.looked { await nap(20) }
        return m
    }
    private static func host(_ m: MovieModel, _ dark: Bool = false) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1100, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: MovieEditorView(model: m, bar: TitleBar(), room: PanelRoom())); w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.orderFrontRegardless()
        return w
    }
    private static func film(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        _ = try await MusicTest.film(dir, "swell-base.mov")
        let url = dir.appendingPathComponent("swell.mov"), wav = dir.appendingPathComponent("swell.caf"), all = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1))
        try MusicTest.tone(wav, 440, 10) { talk($0) }
        let c = AVMutableComposition()
        try c.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(all, of: try await AVURLAsset(url: dir.appendingPathComponent("swell-base.mov")).loadTracks(withMediaType: .video)[0], at: .zero)
        try c.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(all, of: try await AVURLAsset(url: wav).loadTracks(withMediaType: .audio)[0], at: .zero)
        try? FileManager.default.removeItem(at: url)
        let e = AVAssetExportSession(asset: c, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = url; e.outputFileType = .mov; await e.export()
        if let x = e.error { throw x }; try ReelTest.own(url)

        let a = AVURLAsset(url: url), t = try await a.loadTracks(withMediaType: .audio)[0], read = await Swell.read(a, t), old = await CalmMap.volumes(a, t) ?? []
        // 들리지 않을 만큼 작은 칸은 같은 방법으로 두 번 읽어도 8dB까지 다르다. 들리는 칸과, 찾아낸 자리를 견준다.
        let new: [Double] = read?.volumes ?? []
        func apart(_ a: [Double], over: Double) -> Double { var d = a.isEmpty ? 99 : 0.0; for (x, y) in zip(a, old) where max(x, y) > over { d = max(d, abs(x - y)) }; return d }
        let gap = apart(new, over: -60)
        check("말소리를 찾는 크기는 전과 같음", new.count == old.count && gap < 0.01 && CalmMap.loud(new) == CalmMap.loud(old), "\(new.count) \(old.count) \(gap)")

        let m = try await open(url); defer { m.close() }
        let w = host(m); defer { w.close() }; let v = w.contentView!
        func snap(_ n: String) async { await nap(600); EditorTest.snapshot(v, dir.appendingPathComponent("swell-\(n).png")) }
        func high(_ a: Double, _ b: Double) -> Double { stride(from: a, to: b - 0.05, by: 0.05).map { m.swells.height($0, $0 + 0.05, m.levels) }.max() ?? 0 }
        /// 물결이 실제로 솟아 있는 곳(pt).
        func shape(_ run: Clip, _ per: Double, _ width: CGFloat) -> CGRect {
            let r = CGRect(x: 0, y: 0, width: width, height: FilmWave.height), p = FilmWave.path(m.swells, m.levels, run, per: per, skip: 0, in: r)
            var lo = width, hi: CGFloat = 0, top = r.maxY
            p.cgPath.applyWithBlock { e in if e.pointee.type != .closeSubpath { let q = e.pointee.points[0]; if q.y < r.maxY - 4.5 { lo = min(lo, q.x); hi = max(hi, q.x); top = min(top, q.y) } } }
            return CGRect(x: lo, y: top, width: hi - lo, height: r.maxY - top)
        }
        check("말하는 곳만 솟음", m.waves && high(1, 3) > 0.6 && high(6, 9) > 0.6 && high(3.1, 5.9) < 0.02 && high(9.1, 9.9) < 0.02, String(format: "%.2f %.2f %.3f", high(1, 3), high(6, 9), high(3.1, 5.9)))
        let one = shape(Clip(start: 0, end: 5), 0.01, 500)
        check("솟은 자리가 소리의 때와 맞음", abs(one.minX - 100) < 3 && abs(one.maxX - 300) < 3, "\(one)")
        check("녹음한 그대로면 위로 조금 남음", one.minY > 2.5 && one.minY < 6, "\(one.minY)")
        let fast = shape(Clip(start: 0, end: 5, rate: 2), 0.01, 250)
        check("빨리 감으면 물결도 좁아짐", abs(fast.minX - 50) < 3 && abs(fast.maxX - 150) < 3, "\(fast)")
        let held = FilmWave.path(m.swells, m.levels, Clip(start: 2, end: 2 + Clip.sliver, rate: Clip.sliver / 2), per: 0.01, skip: 0, in: CGRect(x: 0, y: 0, width: 200, height: FilmWave.height))
        check("멈춘 장면은 조용함", held.boundingRect.height < 5, "\(held.boundingRect)")
        // 밀어도 같은 때의 높이는 그대로다.
        func tops(_ skip: CGFloat) -> [CGFloat] { var out: [CGFloat] = []; FilmWave.path(m.swells, m.levels, Clip(start: 0, end: 10), per: 0.01, skip: skip, in: CGRect(x: 0, y: 0, width: 300, height: 18)).cgPath.applyWithBlock { if $0.pointee.type != .closeSubpath { out.append($0.pointee.points[0].y) } }; return Array(out.dropFirst(2)) }
        let still = tops(100), moved = tops(100.3)
        check("옆으로 밀어도 물결이 떨리지 않음", zip(still.dropFirst(), moved).prefix(500).allSatisfy { abs($0 - $1) < 1e-6 }, "")
        await snap("plain")
        m.setLevel(0, 0.4); check("줄이면 낮아짐", high(6, 9) < 0.65 && high(6, 9) > 0.3, "\(high(6, 9))"); await snap("low"); m.undo()
        m.muted = true; check("소리를 끄면 그림만", !m.waves, ""); await snap("muted"); m.muted = false; check("다시 켜면 돌아옴", m.waves && high(1, 3) > 0.6, "")
        m.edit { m.reel.split(4) }; m.edit { m.reel.split(7) }; m.setRate(m.reel.clips[2].id, 2); m.seek(5); m.freeze(); await snap("clips")
        m.stretch(to: 4, at: 300, m.strip.width > 1 ? m.strip.width : 900); await snap("stretched")
        w.appearance = NSAppearance(named: .darkAqua); await snap("dark")
        // 재생하는 동안에는 물결을 다시 그리지 않는다.
        let x = FilmWave(swells: m.swells, levels: m.levels, run: m.reel.runs[0], per: 0.01, skip: 0); m.seek(1)
        check("재생선이 움직여도 다시 그리지 않음", x == FilmWave(swells: m.swells, levels: m.levels, run: m.reel.runs[0], per: 0.01, skip: 0), "")
        // 한 시간짜리를 한 줄에 펼친 물결을 만드는 시간.
        let hour = Swells([.init(at: 0, start: 0, length: 3600, lanes: [(0, Swell((0..<360_000).map { Float($0 % 97) / 97 }))])]), began = CACurrentMediaTime()
        for _ in 0..<20 { _ = FilmWave.path(hour, [1], Clip(start: 0, end: 3600), per: 3.6, skip: 0, in: CGRect(x: 0, y: 0, width: 1000, height: 18)) }
        let took = (CACurrentMediaTime() - began) / 20 * 1000
        check("긴 영상도 한 장 안에 그림", took < 8, String(format: "%.2fms", took))
    }
    private static func joined(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let real = Joined.folder; Joined.folder = dir.appendingPathComponent("swell-joined-\(getpid())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: Joined.folder); Joined.folder = real }
        let c = [CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1), CGColor(red: 0.9, green: 0.6, blue: 0.2, alpha: 1), CGColor(red: 0.3, green: 0.7, blue: 0.4, alpha: 1)]
        let loud = dir.appendingPathComponent("swell-loud.mov"), mute = dir.appendingPathComponent("swell-mute.mov")
        try await JoinTest.movie(loud, 320, 200, c, hz: 500); try await JoinTest.movie(mute, 320, 200, c, hz: nil)
        let none = try await open(mute); check("소리 없는 영상은 그림만", !none.waves && none.swells.height(0, 3, [1]) == 0, "")
        let w0 = host(none); await nap(500); EditorTest.snapshot(w0.contentView!, dir.appendingPathComponent("swell-none.png")); w0.close(); none.close()
        let m = try await open(loud); defer { m.close() }
        m.join([mute]); await m.joinWork?.value; for _ in 0..<SelfTest.patient(600) where m.stock.all.count < 2 || !m.looked { await nap(20) }
        let own = m.swells.height(0.5, 2.5, m.levels), next = m.swells.height(3.5, 5.5, m.levels)
        check("이어 붙인 소리 없는 영상은 비어 있음", m.stock.all.count == 2 && own > 0.4 && next < 0.01 && m.waves, "\(own) \(next)")
        let w = host(m); await nap(600); EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("swell-joined.png")); w.close()
    }
}
