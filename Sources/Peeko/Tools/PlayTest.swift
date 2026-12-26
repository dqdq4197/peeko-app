@testable import PeekoCore
import AVFoundation
import AppKit

/// 실제 창에서 스페이스바로 재생을 되풀이하며 재생선이 고르게 가는지 본다: open Peeko.app --args --play-test <폴더> <영상>
@MainActor
enum PlayTest {
    struct Beat { let host, time, player: Double, rate: Float }
    static func live(dir: URL, movie: URL) async {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("play.txt"), atomically: true, encoding: .utf8) }
        MovieModel.defaults = nil; Listen.silent = true
        MovieEditor.open(movie)
        for _ in 0..<80 where MovieEditor.open[movie] == nil { await nap(50) }
        guard let m = MovieEditor.open[movie]?.model, let w = NSApp.windows.first(where: { $0.title == movie.lastPathComponent }) else { say("FAIL  편집 창"); return }
        await nap(1200)
        func space() { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) { NSApp.sendEvent(e) } } }
        func round(_ name: String, from: Double?, gap: Int) async {
            if let from { m.seek(from); await nap(gap) }
            let start = m.reel.joined(m.time), t0 = ProcessInfo.processInfo.systemUptime; space(); var beats: [Beat] = []
            while ProcessInfo.processInfo.systemUptime - t0 < 0.9 { beats.append(Beat(host: ProcessInfo.processInfo.systemUptime - t0, time: m.reel.joined(m.time), player: m.player.currentTime().seconds, rate: m.player.rate)); await nap(6) }
            space(); await nap(gap)
            var worst = 0.0, at = 0
            for (i, p) in zip(beats, beats.dropFirst()).enumerated() { let d = (p.1.time - p.0.time) - (p.1.host - p.0.host); if d > worst { worst = d; at = i } }
            // 누른 뒤 실제로 흐른 시간보다 앞선 만큼.
            let ahead = beats.map { $0.time - start - $0.host }.max() ?? 0
            say(String(format: "%@  %@  시작 %.2f  한 번에 +%.3f초  앞섬 %.3f  멈춘 뒤 %+.3f", ahead > 0.06 || worst > 0.1 ? "FAIL" : "PASS", name, start, worst, ahead, m.reel.joined(m.time) - (beats.last?.time ?? 0)))
            if ahead > 0.06 || worst > 0.1 { for b in beats[max(0, at - 3)..<min(beats.count, at + 5)] { say(String(format: "      %.3f  적힌 때 %.3f  재생기 %.3f  빠르기 %.0f", b.host, b.time, b.player, b.rate)) } }
        }
        let end = m.duration
        for i in 0..<6 { await round("이어서", from: nil, gap: [300, 40, 0][i % 3]) }
        for i in 0..<8 { await round("옮긴 직후", from: end * [0.1, 0.35, 0.6, 0.2][i % 4], gap: [0, 30, 120, 400][i % 4]) }
        m.seek(end / 3); await nap(300); m.split(); m.seek(end / 2); await nap(300); m.split(); m.removeClip(m.reel.clips[1].id); await nap(200)
        for i in 0..<6 { await round("자른 영상", from: i % 2 == 0 ? end * 0.25 : nil, gap: [300, 0, 60][i % 3]) }
        while m.canUndo { m.undo() }
        say("끝"); w.close()
    }
    private static func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
}
