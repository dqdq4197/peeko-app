@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit

/// 실제 창의 화면을 찍어 시간 표시와 재생선이 그려진 자리를 잰다: open Peeko.app --args --eye-test <폴더> <영상>
@MainActor
enum EyeTest {
    struct Shot { let at: Double, line: Int, left: Int, right: Int, digit: Int }
    /// 시간 줄 위쪽만 찍는다.
    final class Eye: NSObject, SCStreamOutput, @unchecked Sendable {
        private let lock = NSLock(); private var all: [Shot] = []
        var pill = 0, gap = 0, first: URL?
        func take() -> [Shot] { lock.withLock { let a = all; all = []; return a } }
        func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
            guard let p = b.imageBuffer else { return }
            CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
            let w = CVPixelBufferGetWidth(p), row = CVPixelBufferGetBytesPerRow(p), base = CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to: UInt8.self)
            if let u = first { first = nil; if let i = CIContext().createCGImage(CIImage(cvPixelBuffer: p), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(p), height: CVPixelBufferGetHeight(p))) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: u) } }
            func light(_ y: Int) -> [Bool] { (0..<w).map { base[y * row + $0 * 4 + 1] > 200 } }
            // 알약의 위쪽 가장자리 바로 안은 글자가 없어 하나로 이어진 흰 줄이다. '전체 …'의 글자와 섞이지 않게 가장 긴 것을 고른다.
            func run(_ v: [Bool]) -> (Int, Int) { var best = (0, 0), s = -1; for i in 0...w { if i < w, v[i] { if s < 0 { s = i } } else if s >= 0 { if i - s > best.1 - best.0 { best = (s, i) }; s = -1 } }; return best }
            let top = run(light(pill - 18)), mid = light(pill), line = run(light(gap))
            let digit = top.1 > top.0 ? (top.0..<top.1).first { !mid[$0] } ?? -1 : -1
            lock.withLock { all.append(Shot(at: b.presentationTimeStamp.seconds, line: (line.0 + line.1) / 2, left: top.0, right: top.1, digit: digit)) }
        }
    }
    static func live(dir: URL, movie: URL) async {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("eye.txt"), atomically: true, encoding: .utf8) }
        MovieModel.defaults = nil; Listen.silent = true
        MovieEditor.open(movie)
        for _ in 0..<80 where MovieEditor.open[movie] == nil { await nap(50) }
        guard let m = MovieEditor.open[movie]?.model, let w = NSApp.windows.first(where: { $0.title == movie.lastPathComponent }) else { say("FAIL  편집 창"); return }
        w.appearance = NSAppearance(named: .darkAqua); await nap(1200)
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let sw = content.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { say("FAIL  찍기"); return }
        let c = SCStreamConfiguration(), k = 2.0, top = m.strip.minY - Perch.room - 6
        c.width = Int(w.frame.width * k); c.height = Int(w.frame.height * k); c.ignoreShadowsSingleWindow = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 120); c.showsCursor = false; c.pixelFormat = kCVPixelFormatType_32BGRA
        let eye = Eye(); eye.pill = Int((top + 6 + HeadTime.height / 2) * k); eye.gap = Int((top + 6 + HeadTime.height + 8.5) * k); eye.first = dir.appendingPathComponent("eye.png"); say("창 \(w.frame.size) 줄 \(m.strip) 안쪽 \(w.contentView!.safeAreaRect) \(w.contentView!.frame)")
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: sw), configuration: c, delegate: nil)
        do { try stream.addStreamOutput(eye, type: .screen, sampleHandlerQueue: DispatchQueue(label: "eye")); try await stream.startCapture() } catch { say("FAIL  \(error)"); return }
        await nap(400)
        func space() { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) { NSApp.sendEvent(e) } } }
        /// 누르고, 재생하고, 멈춘다. 재생선에서 숫자까지의 거리가 달라지거나 한 장 사이에 크게 옮겨 가면 튄 것이다.
        func round(_ name: String, play: Int = 700, rest: Int = 500) async {
            // 패널을 열고 닫으면 창의 높이가 바뀌어 줄의 자리도 달라진다.
            // 창이 커졌는데 처음 크기로 찍으면 그림이 줄어들어 자리가 어긋난다.
            if c.width != Int(w.frame.width * k) || c.height != Int(w.frame.height * k) { say("창 크기 \(w.frame.size)"); c.width = Int(w.frame.width * k); c.height = Int(w.frame.height * k); try? await stream.updateConfiguration(c); await nap(300) }
            eye.pill = Int((m.strip.minY - Perch.room + HeadTime.height / 2) * k); eye.gap = Int((m.strip.minY - Perch.room + HeadTime.height + 8.5) * k); await nap(60)
            _ = eye.take(); space(); await nap(play); let a = eye.take(); space(); await nap(rest); let b = eye.take()
            for (what, all) in [("재생", a), ("멈춤", b)] {
                // 패널이 여닫히는 동안에는 줄의 자리가 바뀌어 뱃지를 못 찾는다. 찾은 장만 본다.
                let s = all.filter { $0.digit > 0 && $0.right - $0.left > 70 }
                guard s.count > 1 else { say("  -- \(name) \(what) 못 찾음"); continue }
                let hop = zip(s, s.dropFirst()).map { Double($1.digit - $0.digit) / k }, late = zip(s, s.dropFirst()).map { $1.at - $0.at }.max()!, per = m.ruler(m.stripWidth).per
                let step = zip(s, s.dropFirst()).map { Double($1.line - $0.line) / k }, odd = step.max()! > max(3.5, 0.1 / per) || step.min()! < -5
                say(String(format: "%@ %@ %@ %.2f  장 %d  숫자 %.1f→%.1f  한 장에 %+.1f/%+.1f  가장 늦은 장 %.3f초  폭 %.0f→%.0f", odd ? "FAIL" : "PASS", name, what, m.reel.joined(m.time), s.count, Double(s[0].digit) / k, Double(s.last!.digit) / k, hop.max()!, hop.min()!, late, Double(s[0].right - s[0].left) / k, Double(s.last!.right - s.last!.left) / k))
                if odd { for q in s.prefix(30) { say(String(format: "      %.3f 선 %.1f 알약 %.1f~%.1f 숫자 %.1f", q.at - s[0].at, Double(q.line) / k, Double(q.left) / k, Double(q.right) / k, Double(q.digit) / k)) } }
            }
        }
        let end = m.reel.total, all = m.stripWidth
        m.edit { m.effects = []; m.tune = nil }; await nap(300)
        for _ in 0..<2 { await round("맨 영상") }
        // 줌, 자막, 음악, 효과음을 모두 넣는다. 사용자의 음악 폴더는 쓰지 않는다.
        let real = MusicStore.folder; MusicStore.folder = dir.appendingPathComponent("store", isDirectory: true); defer { MusicStore.folder = real }
        m.edit { m.captions = (0..<8).map { l in Caption(file: nil, words: (0..<4).map { let t = Double(l) * 2.4 + Double($0) * 0.45; return Caption.Word("자막\($0)", t, t + 0.4) }) } }
        m.setZoom(true); m.seek(3); await nap(200); m.insertZoom(); m.seek(9); await nap(200); m.insertZoom()
        let song = dir.appendingPathComponent("song.wav"); try? MusicTest.tone(song, 500, 12) { 0.2 + 0.6 * abs(sin($0 * 3)) }; m.addSound(song, at: nil)
        for i in 0..<5 { m.addEffect(i % 2 == 0 ? Sfx.of("tone-props-doorbell")! : Sfx.of("tone-whoosh-medium-medium")!, at: 1 + Double(i) * 3) }
        await nap(1800); say("줄 \(m.lanes) 효과음 \(m.effects.count) 줌 \(m.zooms.count)")
        eye.pill = Int((m.strip.minY - Perch.room + HeadTime.height / 2) * k); eye.gap = Int((m.strip.minY - Perch.room + HeadTime.height + 8.5) * k); eye.first = dir.appendingPathComponent("eye2.png")
        m.open(nil); m.dropPick(); m.seek(1); await nap(900)
        for _ in 0..<3 { await round("다 넣음") }
        m.addEffect(Sfx.of("tone-props-doorbell")!, at: 5); await nap(60); await round("효과음 넣자마자"); await round("이어서")
        m.seek(4); await nap(300); m.open(.zoom); m.pick(m.zooms[0].id); await nap(500); await round("줌 고른 채"); m.edit { m.setScale(3) }; await round("줌 바꾸자마자"); m.undo(); await round("되돌리자마자")
        m.pickCaption(m.shownCaptions[3].id); m.follow(.note); await nap(500); await round("자막 고른 채"); m.typeCaption(m.shownCaptions[4].id); await nap(300); m.stopPlaying(); m.togglePlay(); await nap(500); m.togglePlay(); await round("자막 고친 뒤")
        m.open(.sound); await nap(400); await round("소리 패널"); m.open(.pointer); await nap(300); await round("포인터 패널"); m.open(nil); m.dropPick(); await nap(400); await round("패널 닫고")
        m.seek(end * 0.88); await nap(400); await round("끝쪽"); await round("끝쪽 이어서")
        m.stretch(to: 6, at: all / 2, all); m.seek(end * 0.4); await nap(700); await round("늘림", play: 1200); await round("늘림 이어서")
        m.slide(m.ruler(all).x(m.reel.joined(m.time)) - all * 0.93, all); await nap(400); await round("늘림 끝쪽", play: 900)
        try? await stream.stopCapture(); say("끝"); w.close()
    }
    /// 재생하고 멈추기를 되풀이하며, 흐른 시간보다 한 번에 가장 많이 앞선 만큼.
    /// 막 떠날 때는 재생기의 때를 읽는 데 0.03초 넘게 걸리기도 한다. 앞의 것을 읽기 전부터 이번 것을 읽은 뒤까지를 흐른 시간으로 봐야 읽느라 걸린 만큼을 튄 것으로 세지 않는다.
    static func leap(_ m: MovieModel, times: Int = 4) async -> Double {
        var worst = 0.0
        for _ in 0..<times {
            m.togglePlay(); var h = CACurrentMediaTime(), t = m.player.currentTime().seconds; let end = h + 0.35
            while h < end { await nap(4); let q = CACurrentMediaTime(), a = m.player.currentTime().seconds, b = CACurrentMediaTime(); worst = max(worst, (a - t) - (b - h)); t = a; h = q }
            m.togglePlay(); await nap(150)
        }
        return worst
    }
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
}
