@testable import PeekoCore
import AVFoundation
import AppKit

/// 안내 소리가 실제 녹화의 어느 때에 나는지, 영상에 섞이지 않는지 본다: Peeko --cue-try <폴더>. 소리를 실제로 낸다.
@MainActor
enum CueTry {
    static func run(dir: URL) async {
        setvbuf(stdout, nil, _IONBF, 0)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("INFO  화면 기록 권한 \(CGPreflightScreenCaptureAccess())")
        do { _ = try await Capture.content() } catch { print("INFO  화면 목록을 받지 못함: \(error)") }
        let suite = "peeko-cue-try-\(getpid())"; Cue.defaults = UserDefaults(suiteName: suite)!
        defer { Cue.defaults.removePersistentDomain(forName: suite) }
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        let screen = NSScreen.main!, f = screen.visibleFrame, rect = CGRect(x: f.midX - 150, y: f.midY - 100, width: 300, height: 200)
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func say(_ name: String, _ ok: Bool, _ note: String) { print("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        // 다른 앱의 소리는 담기는지도 함께 본다. 그래야 조용한 것이 소리를 못 담아서가 아님을 안다.
        let other = dir.appendingPathComponent("other.wav"); try? Cue.stop.wav().write(to: other)
        for loud in [true, false] {
            let url = dir.appendingPathComponent("cue-\(loud).mov"); try? FileManager.default.removeItem(at: url)
            var o = RecordOptions(); o.systemAudio = true; o.raw = false
            Recorder.hearsAnyway = !loud
            await Recorder.start(rect, on: screen, options: o, url: url)
            guard let r = Recorder.current, r.ready else { say("녹화 시작", false, ""); return }
            let ready = CACurrentMediaTime(), rang = Cue.log.last
            if loud { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay"); p.arguments = [other.path]; try? p.run() }
            else { say("시작 소리가 잦아든 뒤 녹화", rang?.cue == .start && ready - rang!.at >= Cue.start.quiet, String(format: "%.2f초 뒤", ready - (rang?.at ?? 0))) }
            await nap(1.2)
            r.togglePause(); say("누르면 바로 멈춤", r.paused && Cue.log.last?.cue == .pause, "")
            await nap(0.6)
            if !loud {
                r.togglePause(); let wait = r.paused; await nap(0.1); r.togglePause(); await nap(0.6)
                say("이어지기 전에 다시 누르면 그대로 멈춤", wait && r.paused, "")
            }
            let n = CACurrentMediaTime(); r.togglePause()
            while r.paused, CACurrentMediaTime() - n < 2 { await nap(0.005) }
            let gap = CACurrentMediaTime() - n
            say("마이크를 \(loud ? "안 쓰면 바로" : "쓰면 소리가 잦아든 뒤") 이어짐", loud ? gap < 0.05 : gap >= Cue.resume.quiet && gap < 0.6, String(format: "%.2f초", gap))
            await nap(0.8)
            let end = CACurrentMediaTime(); await r.stop(); await nap(0.9)
            say("끝난 뒤 끝 소리", Cue.log.last?.cue == .stop && Cue.log.last!.at > end, String(format: "%.2f초 뒤", (Cue.log.last?.at ?? 0) - end))
            let top = await peak(url), long = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            say(loud ? "다른 앱의 소리는 담김" : "안내 소리는 영상에 없음", loud ? top > 0.01 : top >= 0 && top < 0.0005, String(format: "가장 큰 소리 %.5f, 길이 %.2f초", top, long))
            try? FileManager.default.removeItem(at: url)
        }
    }
    /// 소리 트랙에서 가장 큰 값. 읽지 못하면 -1.
    private static func peak(_ url: URL) async -> Float {
        let a = AVURLAsset(url: url)
        guard let t = try? await a.loadTracks(withMediaType: .audio).first, let r = try? AVAssetReader(asset: a) else { return -1 }
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
        r.add(o); r.startReading()
        var top: Float = 0
        while let s = o.copyNextSampleBuffer(), let b = s.dataBuffer {
            var d = [Float](repeating: 0, count: b.dataLength / 4)
            CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: d.count * 4, destination: &d); top = max(top, d.map(abs).max() ?? 0)
        }
        return top
    }
}
