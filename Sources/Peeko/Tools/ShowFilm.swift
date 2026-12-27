@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 기능 소개 영상을 찍는다. 진짜 편집 창을 열어 누르고 끌면서 그 창만 녹화한 뒤, Peeko로 배경과 포인터를 입혀 저장한다.
/// 사용자의 포인터는 움직이지 않고, 자료와 설정도 폴더 안에서만 쓴다.
/// PEEKO_TOOLS=1로 빌드한 앱에서만 된다(Package.swift).
/// open -n -W Peeko.app --args --show-film <폴더> <화면 그림 폴더> <fill, zoom, pointer, note, call, tilt, tone, sky, open, snap, hide, mark>. 이미지 편집기는 화면 그림 폴더의 photo.png를 연다.
@MainActor
enum ShowFilm {
    /// 창을 찍어 파일로 남긴다.
    private final class Camera: NSObject, SCStreamOutput, @unchecked Sendable {
        /// 창을 찍는 동안 macOS가 창 단추 자리에 공유 표시를 넣는다. 찍기 전의 단추 그림을 그 자리에 되돌려 놓는다.
        var lights: CGImage?
        private func relight(_ b: CVPixelBuffer) {
            guard let l = lights, CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess else { return }
            defer { CVPixelBufferUnlockBaseAddress(b, []) }
            let h = CVPixelBufferGetHeight(b)
            guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: CVPixelBufferGetWidth(b), height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            c.draw(l, in: CGRect(x: 16, y: h - 16 - l.height, width: l.width, height: l.height))
        }
        let writer: MovieWriter; var stream: SCStream?, first: CMTime?, last = CMTime.zero, frames = 0
        init(_ w: MovieWriter) { writer = w }
        func stream(_ stream: SCStream, didOutputSampleBuffer s: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, let b = s.imageBuffer, let a = (CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let v = a[.status] as? Int, v == SCFrameStatus.complete.rawValue else { return }
            if first == nil { first = s.presentationTimeStamp }
            last = s.presentationTimeStamp; frames += 1; relight(b); writer.appendVideo(b, at: s.presentationTimeStamp)
        }
    }
    /// 창 안에서 포인터가 간 길. 왼쪽 위가 0이다.
    @MainActor final class Hand {
        let window: NSWindow; var at: CGPoint, spots: [PointerTrack.Spot] = [], presses: [PointerTrack.Press] = [], down = false
        /// 단추에 마우스를 올린 모습까지 보인다.
        var hovers = false
        func hover() {
            if let e = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: at.x, y: window.frame.height - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { window.contentView?.mouseMoved(with: e) }
        }
        init(_ w: NSWindow, _ p: CGPoint) { window = w; at = p }
        var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
        /// 무대 위의 여러 창 가운데 손 밑에 있는 창을 누른다.
        var many = false
        private var held: NSWindow?
        func under() -> NSWindow {
            guard many else { return window }
            if down, let held { return held }
            let p = window.convertPoint(toScreen: CGPoint(x: at.x, y: window.frame.height - at.y))
            return (NSApp.windows.filter { $0.className.contains("Popover") } + NSApp.orderedWindows).first { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(p) } ?? window
        }
        func send(_ t: NSEvent.EventType) {
            let window = under(); if t == .leftMouseDown { held = window }
            let p = many ? window.convertPoint(fromScreen: self.window.convertPoint(toScreen: CGPoint(x: at.x, y: self.window.frame.height - at.y))) : CGPoint(x: at.x, y: window.frame.height - at.y)
            if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        }
        func go(_ p: CGPoint, _ seconds: Double, bend: Double = 18) async {
            let from = at, t0 = now, d = hypot(p.x - from.x, p.y - from.y), nx = d > 0 ? -(p.y - from.y) / d : 0, ny = d > 0 ? (p.x - from.x) / d : 0
            while true {
                let k = min(1, (now - t0) / seconds), e = Zoom.ease(k), a = sin(e * .pi) * min(bend, d * 0.08)
                at = CGPoint(x: from.x + (p.x - from.x) * e + nx * a, y: from.y + (p.y - from.y) * e + ny * a)
                spots.append(.init(t: now, x: at.x, y: at.y, shape: 0)); if down { send(.leftMouseDragged) } else if hovers { hover() }
                if k >= 1 { break }
                try? await Task.sleep(for: .milliseconds(7))
            }
        }
        func press() { presses.append(.init(t: now, x: at.x, y: at.y, end: now + 0.1)); send(.leftMouseDown); down = true }
        func lift() { send(.leftMouseUp); down = false; if !presses.isEmpty { presses[presses.count - 1].end = now } }
        func click(_ p: CGPoint, _ seconds: Double) async { await go(p, seconds); await wait(0.12); press(); await wait(0.09); lift() }
        /// 시스템 스위치는 누르면 떼는 신호가 올 때까지 다른 일을 멈추므로, 떼는 신호를 먼저 줄에 넣어 둔다.
        func flip(_ p: CGPoint, _ seconds: Double) async {
            await go(p, seconds); await wait(0.12); presses.append(.init(t: now, x: at.x, y: at.y, end: now + 0.1))
            let hit = under(), p = many ? hit.convertPoint(fromScreen: window.convertPoint(toScreen: CGPoint(x: at.x, y: window.frame.height - at.y))) : CGPoint(x: at.x, y: window.frame.height - at.y)
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.05, windowNumber: hit.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { NSApp.postEvent(up, atStart: false) }
            send(.leftMouseDown)
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    }

    /// 찍을 이야기 하나. begin은 찍기 전에 창을 맞추고, play는 손이 할 일이다.
    private struct Story {
        var baked = true, shaky = 0.0, color = 5
        var begin: (MovieModel) -> Void
        /// 찍기 전에 기다려야 하는 준비.
        var ready: (@MainActor (MovieModel) async -> Void)?
        var play: @MainActor (Stagehand) async -> Void
    }
    /// 창의 자리와 자주 하는 동작.
    @MainActor private struct Stagehand {
        let m: MovieModel, dir: URL, hand: Hand, W: CGFloat, H: CGFloat, w: NSWindow, say: (String) -> Void
        /// 글의 오른쪽 아래 모서리. 창의 왼쪽 위에서 잰다.
        var corner: CGPoint? {
            func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { find($0) }.first }
            guard let v = w.contentView.flatMap(find), let r = v.noteSpot else { return nil }
            let k = (r.height / 2 + 4) * 0.293, p = v.convert(CGPoint(x: r.maxX + 4 - k, y: v.isFlipped ? r.maxY + 4 - k : r.minY - 4 + k), to: nil); return CGPoint(x: p.x, y: H - p.y)
        }
        /// 글 상자의 가운데. 창의 왼쪽 위에서 잰다.
        var middle: CGPoint? {
            func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { find($0) }.first }
            guard let v = w.contentView.flatMap(find), let r = v.noteSpot else { return nil }
            let p = v.convert(CGPoint(x: r.midX, y: r.midY), to: nil); return CGPoint(x: p.x, y: H - p.y)
        }
        /// 재생 단추의 가운데. 아래에 줄이 생기면 그만큼 올라간다.
        func playPoint(_ lanes: CGFloat = 0) -> CGPoint { CGPoint(x: 30, y: H - 48 - lanes) }
        func play(until t: Double, lanes: CGFloat = 0) async {
            await hand.click(playPoint(lanes), 0.95); await hand.wait(0.1); say("재생 \(m.playing)")
            await hand.go(CGPoint(x: 150, y: H - 150 - lanes), 0.7); await watch(t)
        }
        func watch(_ t: Double) async { for _ in 0..<1200 where m.playing && m.time < t { await hand.wait(0.01) } }
        func stop() async { m.stopPlaying(); say("멈춘 때 \(m.time)"); await hand.wait(0.5) }
        func drag(_ a: CGPoint, _ b: CGPoint, _ seconds: Double) async {
            await hand.go(a, 0.8); await hand.wait(0.15); hand.press(); await hand.go(b, seconds, bend: 0); await hand.wait(0.15); hand.lift(); await hand.wait(0.6)
        }
        /// 진짜 자판처럼 이 앱의 창에 글쇠를 보낸다.
        func key(_ s: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = []) async {
            for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }; await hand.wait(0.04) }
        }
        /// 한글은 입력기처럼 자모를 모아 가며 쓴다.
        func write(_ text: String) async {
            guard let pen = m.pen else { say("글상자 없음"); return }
            let first = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"), none = NSRange(location: NSNotFound, length: 0)
            for c in text {
                if let v = c.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(v) {
                    let n = Int(v - 0xAC00), open = String(UnicodeScalar(UInt32(0xAC00 + n - n % 28))!)
                    for p in [String(first[n / 588]), open] + (n % 28 > 0 ? [String(c)] : []) { pen.setMarkedText(p, selectedRange: NSRange(location: 1, length: 0), replacementRange: none); await hand.wait(0.045) }
                    pen.insertText(String(c), replacementRange: none)
                } else { pen.insertText(String(c), replacementRange: none); await hand.wait(0.09) }
            }
        }
        func shot(_ dir: URL, _ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 1) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(n).png"), scale: 1) } }
    }

    static func run(_ name: String, dir: URL, frames: URL) async {
        let look = ProcessInfo.processInfo.arguments.contains("--look")
        switch name {
        case "vault", "room", "name", "lost", "found", "send", "take": await ShowVault.run(name, dir, frames)
        case "tilt": await photo(dir, frames, tilt)
        case "tone": await photo(dir, frames, tone)
        case "fill": await shoot(dir, frames, fill)
        case "zoom": await shoot(dir, frames, look ? zoomLook(dir) : zoom)
        case "pointer": await shoot(dir, frames, look ? pointerLook(dir) : pointer)
        case "call": await shoot(dir, frames, call)
        case "voice": await shoot(dir, frames, voice(dir))
        case "caption": await shoot(dir, frames, caption(dir))
        case "sky": await sky(dir, frames)
        case "hide": await photo(dir, frames, hide)
        case "mark": await photo(dir, frames, mark)
        case "open", "snap": await ShowStage.run(name, dir, frames)
        case "note": await shoot(dir, frames, look ? noteLook(dir) : note)
        default: break
        }
    }

    private static var fill: Story {
        Story(baked: false, begin: { $0.changeLook { $0.size = 1.6 }; $0.seek(1); $0.open(.backdrop) }, play: { s in
            let W = s.W, H = s.H, hand = s.hand
            await hand.click(CGPoint(x: W - 76, y: 139), 1); await hand.wait(1.3)
            await s.play(until: 6.3); await s.stop()
            // 끌어서 가려져 있던 오른쪽을 보인다.
            let mid = CGPoint(x: (W - 44 - 272) / 2 + 150, y: H * 0.42); await s.drag(mid, CGPoint(x: mid.x - 352, y: mid.y + 6), 1.2)
            await hand.click(CGPoint(x: W - 199, y: 324), 0.9); await hand.wait(1)
            await s.play(until: 8.9)
        })
    }
    private static func zoomLook(_ dir: URL) -> Story {
        Story(begin: { $0.seek(1); $0.open(.zoom) }, play: { s in
            await s.shot(dir, "a"); s.m.setZoom(true); await s.hand.wait(0.8); await s.shot(dir, "b"); s.m.seek(6); s.m.pick(s.m.zooms.first?.id); await s.hand.wait(0.8); await s.shot(dir, "c")
        })
    }
    private static func pointerLook(_ dir: URL) -> Story {
        Story(shaky: 1, begin: { $0.seek(1); $0.open(.pointer) }, play: { s in
            await s.shot(dir, "a"); s.m.changeLook { $0.size = 2; $0.smooth = 0.8; $0.mode = .always }; await s.hand.wait(0.8); await s.shot(dir, "b")
        })
    }
    /// 스위치 하나로 클릭한 곳마다 다가가고, 칸을 눌러 배율을 고친다.
    private static var zoom: Story {
        Story(color: 0, begin: { $0.seek(1); $0.open(.zoom) }, play: { s in
            let hand = s.hand, lane: CGFloat = 34
            await hand.flip(CGPoint(x: s.W - 83, y: 107), 1); await hand.wait(1.1); s.say("줌 \(s.m.zoomOn)")
            await s.play(until: 6, lanes: lane); await s.stop()
            await hand.click(CGPoint(x: 565, y: s.H - 38), 0.8); await hand.wait(0.7); s.say("고른 줌 \(s.m.pickedZoom?.scale ?? 0)")
            await hand.click(CGPoint(x: s.W - 153, y: 190), 0.9); await hand.wait(1); s.say("바꾼 배율 \(s.m.pickedZoom?.scale ?? 0)")
            await s.play(until: 9.4, lanes: lane)
        })
    }
    /// 작고 떨리는 포인터를 키우고, 고르고, 클릭할 때 표시한다.
    private static var pointer: Story {
        Story(shaky: 1, color: 4, begin: { $0.seek(0.6); $0.open(.pointer) }, play: { s in
            let hand = s.hand
            await s.play(until: 3); await s.stop()
            await s.drag(CGPoint(x: 1108, y: 135), CGPoint(x: 1216, y: 137), 0.9)
            await s.drag(CGPoint(x: 1108, y: 174), CGPoint(x: 1286, y: 175), 0.8); s.say("크기 \(s.m.shownLook.size) 부드럽게 \(s.m.shownLook.smooth)")
            await hand.click(CGPoint(x: 1220, y: 306), 0.7); await hand.wait(0.5)
            await hand.click(CGPoint(x: 1300, y: 357), 0.6); await hand.wait(0.3)
            await hand.click(CGPoint(x: 1219, y: 427), 0.6); await hand.wait(0.5); s.say("강조 \(s.m.shownLook.mode) \(s.m.shownLook.shape) \(s.m.shownLook.tint)")
            await s.play(until: 8.9)
        })
    }

    /// T를 눌러 바로 쓰고, 끌어 옮기고, 칸을 늘린다.
    private static var note: Story {
        Story(color: 2, begin: { $0.seek(3.4); $0.open(.note) }, play: { s in
            let hand = s.hand, lane: CGFloat = 34
            await hand.go(CGPoint(x: 520, y: 640), 0.6); await hand.wait(0.3)
            await s.key("t", 17); await hand.wait(0.8); await s.write("주문을 누르면 자세히 보여요"); await hand.wait(0.4); await s.key("\r", 36); await hand.wait(0.7)
            await s.play(until: 6.6, lanes: lane); await s.stop()
            await s.key("t", 17); await hand.wait(0.6); await s.write("⌘⏎로 바로 보냄 처리"); await hand.wait(0.3); await s.key("\r", 36); await hand.wait(0.8); s.say("글 \(s.m.notes.map(\.text))")
            // 잡아서 위 가운데로 옮긴다.
            let mid = CGPoint(x: (s.W - 44 - 272) / 2, y: 0)
            await s.drag(CGPoint(x: mid.x + 20, y: 655), CGPoint(x: mid.x + 24, y: 108), 1.3); s.say("옮긴 자리 \(s.m.pickedWords.map { "\($0.x) \($0.y)" } ?? "")")
            if let c = s.corner { await s.drag(c, CGPoint(x: c.x + 62, y: c.y + 22), 0.9) }
            await hand.wait(0.3); s.say("크기 \(s.m.pickedWords?.size ?? 0)")
            await s.play(until: 9.6, lanes: lane)
        })
    }
    /// 클릭한 곳마다 번호를 붙이고 Tab으로 이어 쓴 뒤, 하나를 멀리 끌어 선으로 잇는다.
    private static var call: Story {
        Story(color: 3, begin: { $0.seek(0.6); $0.open(.note) }, play: { s in
            let hand = s.hand, lane: CGFloat = 34
            await hand.click(CGPoint(x: s.W - 190, y: 186), 1); await hand.wait(0.8); s.say("번호 \(s.m.steps.count)"); await s.shot(s.dir, "a")
            for (i, t) in ["이번 주로 바꾸고", "보낼 주문을 누르고", "보냄으로 바꾸면", "끝! 창을 닫습니다"].enumerated() {
                await s.write(t); await hand.wait(0.3); if i == 0 { await s.shot(s.dir, "b") }
                if i < 3 { await s.key("\t", 48) } else { await s.key("\r", 36) }
                await hand.wait(0.45)
            }
            s.say("글 \(s.m.notes.map(\.text))"); await s.shot(s.dir, "c")
            await hand.click(CGPoint(x: 440, y: s.H - 38), 0.8); await hand.wait(0.5); s.say("고른 글 \(s.m.pickedWords?.text ?? "없음")"); await s.shot(s.dir, "d")
            if let c = s.middle { await s.drag(c, CGPoint(x: c.x + 330, y: c.y - 215), 1.5); await s.shot(s.dir, "e") }; s.say("자리 \(s.m.pickedWords?.tip.map { "\($0)" } ?? "")")
            await hand.click(CGPoint(x: 245, y: s.H - 38), 0.8); await hand.wait(0.3)
            await s.play(until: 9.6, lanes: lane)
        })
    }
    private static func noteLook(_ dir: URL) -> Story {
        Story(begin: { $0.seek(4.6) }, play: { s in
            await s.key("t", 17); await s.hand.wait(0.8); s.say("쓰기 \(s.m.writing != nil) 글상자 \(s.m.pen != nil)"); await s.shot(dir, "a")
            await s.write("주문을 누르면 ⌘⏎로 완료"); await s.hand.wait(0.3); await s.shot(dir, "b"); await s.key("\r", 36); await s.hand.wait(0.6); s.say("글 \(s.m.notes.map(\.text)) 쓰는 중 \(s.m.writing != nil)"); await s.shot(dir, "c")
            s.m.setNote(.title); await s.hand.wait(0.6); await s.shot(dir, "d"); s.m.setNote(.sub); await s.hand.wait(0.6); await s.shot(dir, "e"); s.m.setNote(.pill)
            await s.key("c", 8, .command); s.m.seek(8.2); await s.key("v", 9, .command); await s.hand.wait(0.6); s.say("붙인 뒤 \(s.m.notes.count)"); await s.shot(dir, "f")
            await s.key("\u{7f}", 51); await s.hand.wait(0.5); s.say("지운 뒤 \(s.m.notes.count)"); s.m.seek(5); await s.key(" ", 49); await s.hand.wait(0.6); s.say("재생 \(s.m.playing)"); await s.shot(dir, "g"); s.m.stopPlaying()
        })
    }

    /// 정한 때에 준비한 말을 흘려 주는 마이크. 소리를 나중에 영상에 맞출 수 있게 언제 말했는지 적는다.
    private final class Script: @unchecked Sendable {
        private let lock = NSLock(), lines: [[Float]]; private var cue: (at: Double, line: Int)?
        init(_ dir: URL) { lines = (1...5).map { i in (try? Data(contentsOf: dir.appendingPathComponent("l\(i).f32")))?.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } ?? [] } }
        func speak(_ line: Int) -> Double { lock.withLock { let t = FakeEar.now; cue = (t, line); return t } }
        func length(_ line: Int) -> Double { Double(lines[line].count) / Polish.rate }
        func sound(_ t: Double) -> Float { lock.withLock { guard let c = cue, t >= c.at else { return 0 }; let i = Int((t - c.at) * Polish.rate); return i < lines[c.line].count ? lines[c.line][i] : 0 } }
    }
    /// 보면서 말하고, 말이 길어지면 장면을 멈추고, 틀린 곳만 다시 말한다.
    private static func voice(_ dir: URL) -> Story {
        let script = Script(dir); MovieModel.ears = { FakeEar { script.sound($0) } }
        return Story(color: 1, begin: { $0.seek(0); $0.open(.sound) }, play: { s in
            let hand = s.hand, m = s.m, lane: CGFloat = 34
            @MainActor func speak(_ i: Int) async { s.say("CUE \(script.speak(i)) \(i + 1)"); await hand.wait(script.length(i)) }
            @MainActor func reach(_ t: Double) async { for _ in 0..<2000 where m.take != nil && (m.take?.length ?? 0) < t { await hand.wait(0.01) } }
            @MainActor func hot() async { for _ in 0..<2000 where m.take?.hot != true { await hand.wait(0.01) } }
            @MainActor func ended() async { for _ in 0..<800 where m.take != nil { await hand.wait(0.01) } }
            /// 들리는 소리를 적는다. 재생기가 가리키는 때와 컴퓨터의 때를 짝지어 둔다.
            @MainActor func hear(_ kind: String) { s.say("PLAY \(kind) \(FakeEar.now) \(m.playhead)"); for v in m.voiceShots { s.say("SHOT \(kind) \(v.at) \(v.skip) \(v.length) \(MusicStore.url(v.file).path)") } }
            await hand.click(CGPoint(x: s.W - 180, y: 111), 1); await hand.go(CGPoint(x: s.W - 330, y: 420), 0.8); s.say("녹음 \(m.take != nil)")
            await hot(); await reach(0.25); await speak(0); await reach(3.1); await s.shot(s.dir, "a"); await speak(1)
            await hand.wait(0.1); await s.key("h", 4); await hand.wait(0.1); await speak(2); await s.shot(s.dir, "b"); await hand.wait(0.1); await s.key("h", 4)
            let again = m.take?.length ?? 0; await hand.wait(0.2); await speak(3); await hand.wait(0.45); await s.key(" ", 49); await ended(); await hand.wait(0.9); await s.shot(s.dir, "c"); s.say("말 \(m.says.count) 길이 \(m.reel.total)")
            // 시간을 잡아 틀린 말 앞으로 끈다.
            @MainActor func x(_ u: Double) -> CGFloat { 14 + PlayButton.width + 10 + m.ruler(m.stripWidth).x(u) }
            let y = s.H - 128, now = m.reel.joined(m.time)
            await s.drag(CGPoint(x: x(now) - 14, y: y), CGPoint(x: x(again) - 14, y: y), 0.9); s.say("재생선 \(m.reel.joined(m.time)) / \(again)"); await s.shot(s.dir, "d")
            await s.key("v", 9); for _ in 0..<500 where m.take?.phase != .leading || m.player.rate == 0 { await hand.wait(0.01) }
            await hand.wait(0.25); hear("lead"); await hand.go(CGPoint(x: s.W - 330, y: 420), 0.7); await s.shot(s.dir, "e")
            await hot(); s.say("STOP lead \(FakeEar.now)"); await hand.wait(0.12); await speak(4); await hand.wait(0.3); await s.key(" ", 49); await ended(); await hand.wait(0.9); s.say("말 \(m.says.count)"); await s.shot(s.dir, "f")
            m.seek(m.reel.source(again - 2.1)); await hand.wait(0.3)
            await hand.click(s.playPoint(lane), 0.9); await hand.wait(0.25); hear("result"); await hand.go(CGPoint(x: 150, y: s.H - 150 - lane), 0.6)
            for _ in 0..<1200 where m.playing && m.reel.joined(m.time) < again + 2.8 { await hand.wait(0.01) }
            s.say("STOP result \(FakeEar.now)"); await s.shot(s.dir, "g")
        })
    }

    /// 입힌 목소리로 자막을 만들고, 모양을 바꾸고, 줄을 합친다. 받아쓰기는 진짜다. dir에 words.wav를 두고 부른다.
    private static func caption(_ dir: URL) -> Story {
        Story(color: 1, begin: { $0.seek(0) }, ready: { m in
            let words = dir.appendingPathComponent("words.wav")
            guard let file = try? MusicStore.add(words, keep: true), let song = try? await Song.load(words) else { return }
            m.songs[file] = song; m.edit { m.reel.hold(at: 7.2, 4.4); m.says = [Say(file: file, at: 0.1, length: song.seconds)] }; m.captionLook = CaptionLook(); m.dropPick(); m.open(.note)
        }, play: { s in
            let hand = s.hand, m = s.m, lanes = Double(CaptionLane.height + SayLane.height) + 16
            @MainActor func hear(_ kind: String) { s.say("PLAY \(kind) \(FakeEar.now) \(m.playhead)"); for v in m.voiceShots { s.say("SHOT \(kind) \(v.at) \(v.skip) \(v.length) \(MusicStore.url(v.file).path)") } }
            @MainActor func run(_ kind: String, _ t: Double) async { await hand.click(s.playPoint(lanes), 0.85); for _ in 0..<200 where m.player.rate == 0 { await hand.wait(0.01) }; await hand.wait(0.12); hear(kind) }
            @MainActor func reach(_ t: Double) async { for _ in 0..<2500 where m.playing && m.playhead < t { await hand.wait(0.01) } }
            @MainActor func halt(_ kind: String) async { m.stopPlaying(); s.say("STOP \(kind) \(FakeEar.now)"); await hand.wait(0.3) }
            await s.shot(dir, "a"); await hand.click(CGPoint(x: s.W - 118, y: 104), 0.8); await hand.wait(0.6); await s.shot(dir, "b")
            await hand.click(CGPoint(x: s.W - 224, y: 190), 0.7); for _ in 0..<1500 where m.scribing != nil { await hand.wait(0.01) }; await hand.wait(1); s.say("줄 \(m.shownCaptions.map(\.text))"); await s.shot(dir, "c")
            m.seek(0); await run("one", 0); await hand.go(CGPoint(x: s.W - 180, y: 496), 0.8); await reach(m.shownCaptions[1].start + 0.1); await hand.click(CGPoint(x: s.W - 180, y: 496), 0.1); await s.shot(dir, "d")
            await hand.go(CGPoint(x: s.W - 97, y: 496), 0.7); await reach(m.shownCaptions[2].start + 0.1); await hand.click(CGPoint(x: s.W - 97, y: 496), 0.1); await reach(m.shownCaptions[3].start - 0.1); await halt("one"); await s.shot(dir, "e"); s.say("모양 \(m.captionLook.style)")
            // 둘로 나뉜 줄을 하나로 합친다.
            await hand.click(CGPoint(x: s.W - 200, y: 304), 0.9); await hand.wait(0.6)
            if let pen = s.w.firstResponder as? LinePen { pen.setSelectedRange(NSRange(location: 0, length: 0)); await hand.wait(0.7); await s.shot(dir, "f"); await s.key("\u{7f}", 51); await hand.wait(1); await s.shot(dir, "g"); await s.key("\u{1b}", 53) } else { s.say("글상자 없음") }
            await hand.wait(0.4); m.dropPick(); s.say("합침 \(m.shownCaptions.count)"); if m.shownCaptions.count > 3 { m.seek(m.reel.source(m.shownCaptions[3].start - 0.15)) }; await hand.wait(0.4)
            await run("two", 0); await hand.go(CGPoint(x: 150, y: s.H - 190 - lanes), 0.7); await reach((m.shownCaptions.last?.end ?? 0) - 0.05); await halt("two"); await s.shot(dir, "h"); await hand.wait(0.5)
        })
    }

    /// 홈페이지의 이야기. 말소리가 든 녹화 하나를 빨리 감기, 줌, 자막, 세로 영상 순서로 다듬는다. 단계가 바뀐 때를 MARK로 적는다.
    /// frames에 screen.mov(화면), take.mov(말소리까지), pointer.json(포인터의 길과 누른 때), desk.jpg(뒤에 깔 사진)를 둔다.
    private struct Path: Decodable { var spots: [[Double]], presses: [[Double]] }
    private static func sky(_ dir: URL, _ frames: URL) async {
        MovieModel.defaults = nil; MovieModel.board = NSPasteboard(name: .init("peeko-film")); MusicStore.folder = dir.appendingPathComponent("music", isDirectory: true)
        PictureStore.folder = dir.appendingPathComponent("pictures", isDirectory: true); RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        do {
            let url = dir.appendingPathComponent("여행 앱 새 기능.mov"), raw = try RawStore.make(), files = FileManager.default
            try? files.removeItem(at: url); try files.copyItem(at: frames.appendingPathComponent("screen.mov"), to: raw.screen); try files.copyItem(at: frames.appendingPathComponent("take.mov"), to: url)
            let path = try JSONDecoder().decode(Path.self, from: Data(contentsOf: frames.appendingPathComponent("pointer.json")))
            var track = PointerTrack(width: 1120, height: 700); track.shapes = DemoFilm.track().shapes
            track.spots = path.spots.map { .init(t: $0[0], x: $0[1], y: $0[2], shape: 0) }
            track.presses = path.presses.map { p in let s = track.spots.last { $0.t <= p[0] }!; return .init(t: p[0], x: s.x, y: s.y, end: p[1]) }
            try RawStore.seal(raw, track, to: url); MovieNote.setClicks(track.presses.map { ClickSpot(t: $0.t, x: $0.x, y: $0.y) }, url)
            MovieEditor.open(url)
            for _ in 0..<80 where MovieEditor.open[url] == nil { try await Task.sleep(for: .milliseconds(50)) }
            guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { say("창 없음"); return }
            w.appearance = NSAppearance(named: .darkAqua); lights(w); m.player.volume = 0; m.seek(3.4); m.changeLook { $0.size = 1.4 }; m.captionLook = CaptionLook(style: .spot, tint: 3); m.open(.zoom)
            w.setContentSize(CGSize(width: 1400, height: 860)); w.center()
            for _ in 0..<400 where m.idle.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            say("멈춘 곳 \(m.idle)"); try await Task.sleep(for: .seconds(1.2))
            let back = PictureStore.add(frames.appendingPathComponent("desk.jpg"))
            try await roll(w, dir, color: 0, dress: { $0.backdrop = Stage.picked; $0.picture = back; $0.blur = 0.55 }, say, play: { hand, W, H in
                await sky(Stagehand(m: m, dir: dir, hand: hand, W: W, H: H, w: w, say: say))
            }, after: {
                @MainActor func save(_ name: String) async throws {
                    let p = m.plate(); try await MovieExport.run(url, to: dir.appendingPathComponent(name), trim: m.trim, quality: .original, muted: true, zooms: m.joinedZooms, pan: m.pan, plan: m.reel.plan, plate: p, pointer: m.pointerFilm, notes: m.noteFilm(card: p?.card.size ?? m.frame(.original), space: ZoomPainter.film))
                }
                try await save("tall.mov"); m.changeStage { $0.ratio = nil; $0.fills = false; $0.backdrop = nil }; try await save("wide.mov"); say("결과 \(m.reel.total)초")
            })
        } catch { say("오류 \(error)") }
    }
    /// 앞에 나온 창이 아니면 창 단추가 회색이라, 앞에 나왔을 때의 색을 얹는다.
    static func lights(_ w: NSWindow) {
        for (kind, rgb) in [(NSWindow.ButtonType.closeButton, (1.0, 0.373, 0.341)), (.miniaturizeButton, (0.996, 0.737, 0.18)), (.zoomButton, (0.157, 0.784, 0.251))] {
            guard let b = w.standardWindowButton(kind) else { continue }
            let d = min(b.bounds.width, b.bounds.height), v = NSView(frame: CGRect(x: (b.bounds.width - d) / 2, y: (b.bounds.height - d) / 2, width: d, height: d))
            v.wantsLayer = true; v.layer?.cornerRadius = d / 2; v.layer?.backgroundColor = CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1); b.addSubview(v)
        }
    }
    private static func sky(_ s: Stagehand) async {
        let hand = s.hand, m = s.m, W = s.W, H = s.H, lanes = 34 + CaptionLane.height + 8
        func mark(_ n: String) { s.say("MARK \(n) \(hand.now)") }
        func rail(_ i: Int) async { await hand.click(CGPoint(x: W - 23, y: 72 + CGFloat(i) * 40), 0.8); await hand.wait(0.7) }
        /// 앞 단계의 자리에서 다시 시작한다. 이 사이는 잘라 낸다.
        func again(_ t: Double) async { m.stopPlaying(); m.dropPick(); m.seek(t); await hand.wait(0.7) }
        func run(_ t: Double, _ lanes: CGFloat) async { await hand.click(s.playPoint(lanes), 0.8); await hand.wait(0.1); await hand.go(CGPoint(x: 120, y: H - 150 - lanes), 0.6); await s.watch(t); s.say("때 \(m.time)") }
        // 1. 찍은 그대로. 길을 찾는 동안 화면이 멈춰 있다.
        mark("raw"); await run(9.4, 0); await s.shot(s.dir, "raw")
        // 2. 기다리던 곳을 빨리
        await again(3.4); mark("hurry"); await s.shot(s.dir, "hurry0")
        await hand.click(CGPoint(x: W - 482, y: H - 110), 1); await hand.wait(1); s.say("빨리 감은 뒤 \(m.reel.total)"); await s.shot(s.dir, "hurry1"); await run(12.6, 0); await s.shot(s.dir, "hurry")
        // 3. 누른 곳으로 다가가기
        await again(3.4); mark("zoom"); await hand.wait(0.3); await s.shot(s.dir, "zoom0"); await hand.flip(CGPoint(x: W - 83, y: 107), 0.8); await hand.wait(0.8); s.say("줌 \(m.zooms.map { "\($0.start)-\($0.end)" })"); await run(15, 34); await s.shot(s.dir, "zoom")
        // 4. 말소리로 자막
        await again(11.2); mark("caption"); await rail(3); await hand.click(CGPoint(x: W - 223, y: 67), 0.7); await hand.wait(0.6); await s.shot(s.dir, "cap1")
        await hand.click(CGPoint(x: W - 185, y: 145), 0.7); for _ in 0..<1500 where m.scribing != nil { await hand.wait(0.01) }; await hand.wait(0.8); s.say("줄 \(m.shownCaptions.map(\.text))"); await s.shot(s.dir, "cap2")
        await run(15.2, lanes); await s.shot(s.dir, "cap3")
        // 5. 세로로
        await again(11.2); mark("tall"); await rail(0); await hand.click(CGPoint(x: W - 84, y: 126), 0.8); await hand.wait(1); await s.shot(s.dir, "tall0"); await run(15.2, lanes); await s.shot(s.dir, "tall")
        m.stopPlaying(); mark("end")
    }

    private static func shoot(_ dir: URL, _ frames: URL, _ story: Story) async {
        MovieModel.defaults = nil; MovieModel.board = NSPasteboard(name: .init("peeko-film")); MusicStore.folder = dir.appendingPathComponent("music", isDirectory: true)
        PictureStore.folder = dir.appendingPathComponent("pictures", isDirectory: true) // 사용자가 넣어 둔 사진이 찍히지 않게
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        do {
            let url = dir.appendingPathComponent("주문 관리.mov"), size = CGSize(width: 1280, height: 800)
            let clicks = [(2.0, 1155.0, 257.0), (5, 440, 575), (8, 1116, 507), (11, 1255, 75)].map { ClickSpot(t: $0.0, x: $0.1 / 1280, y: $0.2 / 800) }
            try await DemoFilm.make(url, frames: frames, size: size, clicks: clicks, baked: story.baked, shaky: story.shaky); say("녹화 준비")
            MovieEditor.open(url)
            for _ in 0..<80 where MovieEditor.open[url] == nil { try await Task.sleep(for: .milliseconds(50)) }
            guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { say("창 없음"); return }
            w.appearance = NSAppearance(named: .darkAqua); story.begin(m); await story.ready?(m); try await Task.sleep(for: .seconds(1))
            w.setContentSize(CGSize(width: 1400, height: 860)); w.center(); try await Task.sleep(for: .seconds(1.2))
            try await roll(w, dir, color: story.color, say, play: { hand, W, H in await story.play(Stagehand(m: m, dir: dir, hand: hand, W: W, H: H, w: w, say: say)) }, after: {
                try await MovieExport.run(url, to: dir.appendingPathComponent("result.mov"), trim: m.trim, quality: .original, muted: true, zooms: m.joinedZooms, pan: m.pan, plan: m.reel.plan, plate: m.plate(), pointer: m.pointerFilm, notes: m.noteFilm(card: m.plate()?.card.size ?? m.frame(.original), space: ZoomPainter.film))
            })
        } catch { say("오류 \(error)") }
    }

    /// 열어 둔 창에서 손이 움직이는 동안 그 창만 찍고, Peeko로 배경과 포인터를 입힌다.
    static func roll(_ w: NSWindow, _ dir: URL, color: Int, chrome: Bool = true, stage: CGRect? = nil, dress: ((inout Stage) -> Void)? = nil, _ say: (String) -> Void, play: @MainActor (Hand, CGFloat, CGFloat) async -> Void, after: @MainActor () async throws -> Void) async throws {
        let area = w.frame.size, W = area.width, H = area.height; say("창 \(area)")
        // 창만 찍는다. 뒤의 다른 창이나 바탕화면은 담기지 않는다.
        guard let target = try await Capture.content().windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { say("찍을 창 없음"); return }
        let c = SCStreamConfiguration(); c.width = Int(W * 2); c.height = Int(H * 2); c.showsCursor = false; c.ignoreShadowsSingleWindow = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.queueDepth = 8; c.pixelFormat = kCVPixelFormatType_32BGRA; c.colorSpaceName = CGColorSpace.sRGB
        var filter = SCContentFilter(desktopIndependentWindow: target)
        // 무대에 올린 창이 여럿이면 이 앱의 창만 골라 무대 자리를 찍는다.
        if let stage { let f = try await ShowVault.filter(); filter = f.0; c.sourceRect = CGRect(x: stage.minX - f.1.minX, y: f.1.maxY - stage.maxY, width: stage.width, height: stage.height) }
        // 찍는 중인 파일이 보관함에 있으면 화면 속 저장 공간이 그만큼 늘어 보인다. 다 찍은 뒤에 옮긴다.
        let shoot = dir.appendingPathComponent("shoot.mov"); try? FileManager.default.removeItem(at: shoot)
        let cam = Camera(try MovieWriter(url: shoot, width: c.width, height: c.height, fps: 60, tracks: [])), stream = SCStream(filter: filter, configuration: c, delegate: nil)
        if chrome { cam.lights = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2).cropping(to: CGRect(x: 16, y: 16, width: 150, height: 60)) }
        try stream.addStreamOutput(cam, type: .screen, sampleHandlerQueue: DispatchQueue(label: "show-film")); try await stream.startCapture()
        for _ in 0..<60 where cam.first == nil { try await Task.sleep(for: .milliseconds(30)) }

        let hand = Hand(w, CGPoint(x: W * 0.52, y: H * 0.5)); hand.spots.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, shape: 0))
        await hand.wait(0.7)
        await play(hand, W, H)
        if ProcessInfo.processInfo.arguments.contains("--look") { try await stream.stopCapture(); say("완성"); return }
        let stop = hand.now; try await stream.stopCapture(); try await cam.writer.finish(at: CMTime(seconds: stop, preferredTimescale: 600)); say("장면 \(cam.frames), 끝 창 \(w.frame.size)")
        let t0 = cam.first!.seconds; say("ZERO \(t0)")
        try await after()
        w.close()
        let raw = try RawStore.make(); try FileManager.default.moveItem(at: shoot, to: raw.screen)

        // 찍은 창에 배경과 포인터를 입힌다.
        var track = PointerTrack(width: W, height: H); track.shapes = DemoFilm.track().shapes
        track.spots = hand.spots.map { var s = $0; s.t = max(0, s.t - t0); s.x /= W; s.y /= H; return s }; track.presses = hand.presses.map { var p = $0; p.t -= t0; p.x /= W; p.y /= H; p.end = p.end.map { $0 - t0 }; return p }
        let take = dir.appendingPathComponent("take.mov"); try? FileManager.default.removeItem(at: take); try FileManager.default.copyItem(at: raw.screen, to: take)
        try RawStore.seal(raw, track, to: take)
        guard let s = await MovieModel.load(take) else { say("찍은 것을 열지 못함"); return }
        s.changeStage { $0.backdrop = color; $0.padding = 0.06; $0.corner = 0.014; $0.shadow = 0.5; $0.ratio = 1.6; $0.fills = false; dress?(&$0) }
        s.changeLook { $0.size = 1.5 }
        let out = dir.appendingPathComponent("film.mov"); try? FileManager.default.removeItem(at: out)
        try await MovieExport.run(take, to: out, trim: s.trim, quality: .original, muted: true, zooms: [], pan: s.pan, plan: s.reel.plan, plate: s.plate(), pointer: s.pointerFilm)
        say("완성 \(s.duration)초, \(s.layout.out.size)"); s.close()
    }
}
