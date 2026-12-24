import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 기능 소개 영상을 찍는다. 진짜 편집 창을 열어 누르고 끌면서 그 창만 녹화한 뒤, Peeko로 배경과 포인터를 입혀 저장한다.
/// 사용자의 포인터는 움직이지 않고, 자료와 설정도 폴더 안에서만 쓴다.
/// open -n -W Peeko.app --args --show-film <폴더> <화면 그림 폴더>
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
    @MainActor private final class Hand {
        let window: NSWindow; var at: CGPoint, spots: [PointerTrack.Spot] = [], presses: [PointerTrack.Press] = [], down = false
        init(_ w: NSWindow, _ p: CGPoint) { window = w; at = p }
        var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
        func send(_ t: NSEvent.EventType) {
            let p = CGPoint(x: at.x, y: window.frame.height - at.y)
            if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        }
        func go(_ p: CGPoint, _ seconds: Double, bend: Double = 18) async {
            let from = at, t0 = now, d = hypot(p.x - from.x, p.y - from.y), nx = d > 0 ? -(p.y - from.y) / d : 0, ny = d > 0 ? (p.x - from.x) / d : 0
            while true {
                let k = min(1, (now - t0) / seconds), e = Zoom.ease(k), a = sin(e * .pi) * min(bend, d * 0.08)
                at = CGPoint(x: from.x + (p.x - from.x) * e + nx * a, y: from.y + (p.y - from.y) * e + ny * a)
                spots.append(.init(t: now, x: at.x, y: at.y, shape: 0)); if down { send(.leftMouseDragged) }
                if k >= 1 { break }
                try? await Task.sleep(for: .milliseconds(7))
            }
        }
        func press() { presses.append(.init(t: now, x: at.x, y: at.y, end: now + 0.1)); down = true; send(.leftMouseDown) }
        func lift() { down = false; send(.leftMouseUp); if !presses.isEmpty { presses[presses.count - 1].end = now } }
        func click(_ p: CGPoint, _ seconds: Double) async { await go(p, seconds); await wait(0.12); press(); await wait(0.09); lift() }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    }

    static func fill(dir: URL, frames: URL) async {
        MovieModel.defaults = nil; MusicStore.folder = dir.appendingPathComponent("music", isDirectory: true)
        PictureStore.folder = dir.appendingPathComponent("pictures", isDirectory: true) // 사용자가 넣어 둔 사진이 찍히지 않게
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        do {
            let url = dir.appendingPathComponent("주문 관리.mov"), size = CGSize(width: 1280, height: 800)
            let clicks = [(2.0, 1155.0, 257.0), (5, 440, 575), (8, 1116, 507), (11, 1255, 75)].map { ClickSpot(t: $0.0, x: $0.1 / 1280, y: $0.2 / 800) }
            try await DemoFilm.make(url, frames: frames, size: size, clicks: clicks); say("녹화 준비")
            MovieEditor.open(url)
            for _ in 0..<80 where MovieEditor.open[url] == nil { try await Task.sleep(for: .milliseconds(50)) }
            guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { say("창 없음"); return }
            w.appearance = NSAppearance(named: .darkAqua); m.changeLook { $0.size = 1.6 }; m.seek(1); m.open(.backdrop); try await Task.sleep(for: .seconds(1))
            w.setContentSize(CGSize(width: 1400, height: 860)); w.center(); try await Task.sleep(for: .seconds(1.2))
            let area = w.frame.size, W = area.width, H = area.height; say("창 \(area)")
            // 창만 찍는다. 뒤의 다른 창이나 바탕화면은 담기지 않는다.
            guard let target = try await Capture.content().windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { say("찍을 창 없음"); return }
            let c = SCStreamConfiguration(); c.width = Int(W * 2); c.height = Int(H * 2); c.showsCursor = false; c.ignoreShadowsSingleWindow = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.queueDepth = 8; c.pixelFormat = kCVPixelFormatType_32BGRA; c.colorSpaceName = CGColorSpace.sRGB
            let raw = try RawStore.make(), cam = Camera(try MovieWriter(url: raw.screen, width: c.width, height: c.height, fps: 60, tracks: [])), stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: c, delegate: nil)
            cam.lights = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2).cropping(to: CGRect(x: 16, y: 16, width: 150, height: 60))
            try stream.addStreamOutput(cam, type: .screen, sampleHandlerQueue: DispatchQueue(label: "show-film")); try await stream.startCapture()
            for _ in 0..<60 where cam.first == nil { try await Task.sleep(for: .milliseconds(30)) }

            let hand = Hand(w, CGPoint(x: W * 0.52, y: H * 0.5)); hand.spots.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, shape: 0))
            await hand.wait(0.7)
            let R = W
            await hand.click(CGPoint(x: R - 76, y: 139), 1); await hand.wait(1.3)
            await hand.click(CGPoint(x: 30, y: H - 48), 0.95); await hand.wait(0.1)
            say("재생 \(m.playing)"); await hand.go(CGPoint(x: 150, y: H - 150), 0.7); // 주문을 눌러 창이 열릴 때까지 본다.
            for _ in 0..<700 where m.playing && m.time < 6.3 { await hand.wait(0.01) }
            m.stopPlaying(); say("멈춘 때 \(m.time), 보이는 곳 \(m.view(m.time))"); await hand.wait(0.5)
            // 끌어서 가려져 있던 오른쪽을 보인다.
            let mid = CGPoint(x: (R - 44 - 272) / 2 + 150, y: H * 0.42); await hand.go(mid, 0.8); await hand.wait(0.15); hand.press(); await hand.go(CGPoint(x: mid.x - 352, y: mid.y + 6), 1.2, bend: 0); await hand.wait(0.15); hand.lift(); await hand.wait(0.7); say("끈 뒤 \(m.view(m.time))")
            await hand.click(CGPoint(x: R - 199, y: 324), 0.9); await hand.wait(1)
            await hand.click(CGPoint(x: 30, y: H - 48), 0.9); await hand.go(CGPoint(x: 150, y: H - 150), 0.6); await hand.wait(2.6)
            let stop = hand.now; try await stream.stopCapture(); try await cam.writer.finish(at: CMTime(seconds: stop, preferredTimescale: 600)); say("장면 \(cam.frames), 끝 창 \(w.frame.size)")
            let t0 = cam.first!.seconds
            m.seek(5.4); try? Library.writePNG(try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2), to: dir.appendingPathComponent("editor.png"), scale: 2)
            try await MovieExport.run(url, to: dir.appendingPathComponent("result.mov"), trim: m.trim, quality: .original, muted: true, zooms: [], pan: m.pan, plan: m.reel.plan, plate: m.plate(), pointer: m.pointerFilm)
            w.close()

            // 찍은 창에 배경과 포인터를 입힌다.
            var track = PointerTrack(width: W, height: H); track.shapes = DemoFilm.track().shapes
            track.spots = hand.spots.map { var s = $0; s.t = max(0, s.t - t0); s.x /= W; s.y /= H; return s }; track.presses = hand.presses.map { var p = $0; p.t -= t0; p.x /= W; p.y /= H; p.end = p.end.map { $0 - t0 }; return p }
            let take = dir.appendingPathComponent("take.mov"); try? FileManager.default.removeItem(at: take); try FileManager.default.copyItem(at: raw.screen, to: take)
            try RawStore.seal(raw, track, to: take)
            guard let s = await MovieModel.load(take) else { say("찍은 것을 열지 못함"); return }
            s.changeStage { $0.backdrop = 5; $0.padding = 0.06; $0.corner = 0.014; $0.shadow = 0.5; $0.ratio = 1.6; $0.fills = false }
            s.changeLook { $0.size = 1.5 }
            let out = dir.appendingPathComponent("film.mov"); try? FileManager.default.removeItem(at: out)
            try await MovieExport.run(take, to: out, trim: s.trim, quality: .original, muted: true, zooms: [], pan: s.pan, plan: s.reel.plan, plate: s.plate(), pointer: s.pointerFilm)
            say("완성 \(s.duration)초, \(s.layout.out.size)"); s.close()
        } catch { say("오류 \(error)") }
    }
}
