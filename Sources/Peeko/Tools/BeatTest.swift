@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit

/// 멈췄다 이을 때 화면에 나온 장면과 들린 소리의 때를 잰다: open Peeko.app --args --beat-test <폴더> <때를 적은 영상>
/// 영상은 장면 번호를 색(R 1, G 8, B 64)으로, 때를 소리의 높이(400 + 400t Hz)로 적은 것이다. 긴 영상은 둘 다 512장마다 되풀이한다.
@MainActor
enum BeatTest {
    final class Tap: NSObject, SCStreamOutput, @unchecked Sendable {
        struct Shot { let at, media: Double }
        private let lock = NSLock(); private var film: [Shot] = [], sound: [Shot] = [], rest: [Float] = []
        var x = 0, y = 0
        func take() -> (film: [Shot], sound: [Shot]) { lock.withLock { let v = (film, sound); film = []; sound = []; return v } }
        func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
            let at = b.presentationTimeStamp.seconds
            if type == .screen {
                guard let p = b.imageBuffer else { return }
                CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
                let q = CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to: UInt8.self) + y * CVPixelBufferGetBytesPerRow(p) + x * 4
                func level(_ v: UInt8) -> Int { min(7, max(0, Int(((Double(v) - 18) / 31).rounded()))) }
                let n = level(q[2]) + 8 * level(q[1]) + 64 * level(q[0])
                lock.withLock { film.append(Shot(at: at, media: Double(n) / 60)) }
            } else if type == .audio {
                try? b.withAudioBufferList { l, _ in
                    guard let d = l.first, let base = d.mData?.assumingMemoryBound(to: Float.self) else { return }
                    let v = Array(UnsafeBufferPointer(start: base, count: Int(d.mDataByteSize) / 4)), rate = b.formatDescription?.audioStreamBasicDescription?.mSampleRate ?? 48000, w = 480
                    lock.withLock {
                        for i in stride(from: 0, to: v.count - w + 1, by: w) {
                            let s = v[i..<(i + w)], top = s.map(abs).max() ?? 0
                            var ups: [Double] = []
                            for k in (i + 1)..<(i + w) where v[k - 1] < 0 && v[k] >= 0 { ups.append(Double(k) - Double(v[k] / max(1e-12, v[k] - v[k - 1]))) }
                            let hz = ups.count > 1 ? Double(ups.count - 1) * rate / (ups.last! - ups[0]) : 0
                            sound.append(Shot(at: at + Double(i) / rate, media: top > 0.0004 && hz > 0 ? (hz - 400) / 400 : -1))
                        }
                    }
                }
            }
        }
    }
    private static func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    static func live(dir: URL, movie: URL) async {
        var lines: [String] = []
        let env = ProcessInfo.processInfo.environment, out = env["PEEKO_OUT"] ?? "beat.txt"
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent(out), atomically: true, encoding: .utf8) }
        MovieModel.defaults = nil; Listen.silent = true
        MovieEditor.open(movie)
        for _ in 0..<80 where MovieEditor.open[movie] == nil { await nap(50) }
        guard let m = MovieEditor.open[movie]?.model, let w = NSApp.windows.first(where: { $0.title == movie.lastPathComponent }) else { say("FAIL  편집 창"); return }
        await nap(1800); m.player.volume = 0.03
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let sw = content.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { say("FAIL  찍기"); return }
        let c = SCStreamConfiguration(), tap = Tap()
        c.width = Int(w.frame.width); c.height = Int(w.frame.height); c.ignoreShadowsSingleWindow = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 120); c.showsCursor = false; c.pixelFormat = kCVPixelFormatType_32BGRA
        c.capturesAudio = true; c.sampleRate = 48000; c.channelCount = 1; c.excludesCurrentProcessAudio = false; c.colorSpaceName = CGColorSpace.itur_709; c.queueDepth = 8
        tap.x = Int(w.frame.width * 0.4); tap.y = 200
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: sw), configuration: c, delegate: nil)
        do { let q = DispatchQueue(label: "beat"); try stream.addStreamOutput(tap, type: .screen, sampleHandlerQueue: q); try stream.addStreamOutput(tap, type: .audio, sampleHandlerQueue: q); try await stream.startCapture() } catch { say("FAIL  \(error)"); return }
        await nap(500)
        func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
        func space() { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) { NSApp.sendEvent(e) } } }
        var seenAt = -1.0
        var held = m.reel.joined(m.time), waits: [Double] = [], skips: [Double] = [], heard: [Double] = [], lost: [Double] = [], lines0: [Double] = []
        let rounds = Int(env["PEEKO_ROUNDS"] ?? "") ?? 14
        // 긴 영상은 앞에서 끝까지 여러 자리에서 잰다. 색과 소리가 되풀이되는 곳(512장)은 비켜 간다.
        let far = m.duration > 60, turn = 512 / 60.0
        for i in 0..<rounds {
            if far, i % 3 == 0 { let n = (m.duration / turn * Double(i) / Double(rounds)).rounded(.down); m.seek(n * turn + 1.3); await nap(i % 2 == 0 ? 600 : 0); held = m.reel.joined(m.time) }
            _ = tap.take(); let t0 = now(); space()
            var line = -1.0; let was = m.reel.joined(m.time)
            while now() - t0 < [0.55, 0.8, 0.4][i % 3] { if line < 0, m.reel.joined(m.time) > was + 0.004 { line = now() - t0 }; await nap(4) }
            let a = tap.take(), t1 = now(); space(); await nap([700, 1200, 250][i % 3]); let b = tap.take()
            // 화면: 처음 바뀐 때와, 흐른 시간보다 더 나아간 만큼.
            let f = a.film, base = f.first?.media ?? 0, first = f.first { abs($0.media - base) > 0.001 }
            var skip = 0.0; for (p, q) in zip(f, f.dropFirst()) where q.media >= p.media { skip = max(skip, q.media - p.media - (q.at - p.at)) }
            // 멈춘 장면에서 이어지기까지 건너뛴 만큼(첫 장면이 바뀌는 곳만).
            let jump = (first?.media ?? base) - base
            let s = a.sound.filter { $0.at > t0 + 0.004 && $0.media >= -0.05 }, s0 = s.dropFirst().first
            let end = b.film.last?.media ?? 0, tail = b.sound.last { $0.media > 0 }.map { $0.at - t1 } ?? 0
            waits.append(first.map { $0.at - t0 } ?? 9); skips.append(max(jump, skip)); if let s0 { heard.append(s0.at - t0); lost.append(s0.media - base) }; lines0.append(line)
            say(String(format: "%2d 멈춘 곳 %.3f 화면 %.3f | 화면 시작 %+.3f초 첫 걸음 %.3f 도중 건너뜀 %.3f | 소리 시작 %+.3f초 때 %+.3f | 재생선 %+.3f | 멈춘 뒤 화면 %+.3f 소리 꼬리 %.3f", i, held, base, waits.last!, jump, skip, s0.map { $0.at - t0 } ?? -1, (s0?.media ?? 0) - base, line, end - (a.film.last?.media ?? 0), tail))
            if env["PEEKO_RAW"] != nil { say("   화면 " + f.prefix(24).map { String(format: "%.0f:%.3f", ($0.at - t0) * 1000, $0.media) }.joined(separator: " ")); say("   소리 " + a.sound.filter { $0.at > t0 }.prefix(34).map { String(format: "%.0f:%.2f", ($0.at - t0) * 1000, $0.media) }.joined(separator: " ")) }
            held = m.reel.joined(m.time)
        }
        // 멀리 옮긴 뒤에도 멈춘 화면이 그 자리의 장면이다. 색은 512장마다 되풀이된다.
        var astray: [String] = []
        for v in [5.5, 1.2, 9.7, 3.3, 12.4, 7.9, 0.4, 14.1] {
            let u = far ? v * m.duration / 15.8 : v
            m.seek(u); await nap(450); w.contentView?.needsDisplay = true; if let v = tap.take().film.last?.media { seenAt = v }
            let want = m.reel.joined(u).truncatingRemainder(dividingBy: 512 / 60.0); if abs(seenAt - want) > 0.035 { astray.append(String(format: "%.1f초에서 %.2f", want, seenAt)) }
        }
        say("\(astray.isEmpty ? "PASS" : "FAIL")  옮긴 자리의 장면이 보임  \(astray.joined(separator: ", "))")
        func mid(_ v: [Double]) -> String { let s = v.sorted(); return s.isEmpty ? "-" : String(format: "%.3f(최대 %.3f)", s[s.count / 2], s.last!) }
        func half(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        say(half(waits) < 0.1 && waits.max()! < 0.2 ? "PASS  누르면 바로 움직임" : "FAIL  누르면 바로 움직임")
        say(skips.max()! < 0.06 ? "PASS  화면이 건너뛰지 않음" : "FAIL  화면이 건너뛰지 않음")
        say(heard.count == rounds && half(heard) < 0.14 && half(lost) < 0.07 ? "PASS  소리가 이어짐" : "FAIL  소리가 이어짐")
        say("요약 화면 시작 \(mid(waits)) 화면 건너뜀 \(mid(skips)) 소리 시작 \(mid(heard)) 소리 건너뜀 \(mid(lost)) 재생선 \(mid(lines0))")
        try? await stream.stopCapture(); w.close()
    }
}
