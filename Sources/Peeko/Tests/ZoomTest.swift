@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 녹화 줌인: 클릭에서 줌 만들기, 움직임, 내보내기, 편집 창의 조작.
@MainActor
enum ZoomTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static let clicks = [ClickSpot(t: 1.2, x: 0.2, y: 0.25), ClickSpot(t: 2.2, x: 0.8, y: 0.7), ClickSpot(t: 6.5, x: 0.02, y: 0.98)]

    /// 네 귀퉁이 색이 다르고 화면은 거의 멈춰 있는 8초짜리 동영상. 새 장면이 드물 때도 줌이 매끄러운지 본다.
    static func movie(_ url: URL, _ w: Int = 640, _ h: Int = 400) async throws {
        let writer = try MovieWriter(url: url, width: w, height: h, fps: 60, tracks: [])
        for i in 0..<9 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            // CG는 아래에서 위로 잰다: 왼쪽 위 빨강, 오른쪽 위 초록, 왼쪽 아래 파랑, 오른쪽 아래 노랑
            for (x, y, r, g, bl) in [(0, 1, 0.9, 0.1, 0.1), (1, 1, 0.1, 0.7, 0.2), (0, 0, 0.1, 0.2, 0.9), (1, 0, 0.95, 0.85, 0.1)] as [(Int, Int, CGFloat, CGFloat, CGFloat)] {
                c.setFillColor(CGColor(srgbRed: r, green: g, blue: bl, alpha: 1)); c.fill(CGRect(x: x * w / 2, y: y * h / 2, width: w / 2, height: h / 2))
            }
            CVPixelBufferUnlockBaseAddress(b!, [])
            try await writer.add(b!, at: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        try await writer.finish(at: CMTime(value: 8, timescale: 1)); try ReelTest.own(url)
    }
    private static func corner(_ p: [UInt8]) -> String { let r = p[0] > 140, g = p[1] > 120, b = p[2] > 140; return r && g ? "노랑" : r ? "빨강" : g ? "초록" : b ? "파랑" : "?" }

    /// 두 곳을 차례로 누르는 움직임. 이동하는 시간, 누르기 전에 기다리는 시간, 부드럽게를 바꿔 가며 화면과 포인터의 어긋남을 잰다.
    private static func pace(_ check: (String, Bool, String) -> Void) {
        let taps = [ClickSpot(t: 1.5, x: 0.25, y: 0.3), ClickSpot(t: 3, x: 0.75, y: 0.7)]
        var worst = 0.0, ahead = 0.0, lost = 0.0, old = 0.0, jump = 0.0, note = "", most = 0.0, steady = true
        for move in [0.2, 0.4, 0.8] { for wait in [0.05, 0.15, 0.5, 0.7] { for smooth in [0, 0.5, 1.0] {
            var t = PointerTrack(width: 1000, height: 600)
            t.shapes = [.init(png: Data(), width: 10, height: 10, hotX: 0, hotY: 0)]
            for i in 0...300 {
                let u = Double(i) / 60; var x = 0.5, y = 0.5
                for c in taps { let k = Zoom.ease((u - (c.t - wait - move)) / move); x += (c.x - x) * k; y += (c.y - y) * k }
                t.spots.append(.init(t: u, x: x, y: y, shape: 0))
            }
            t.presses = taps.map { .init(t: $0.t, x: $0.x, y: $0.y, end: $0.t + 0.08) }
            var look = PointerLook(PointerStyle()); look.smooth = smooth
            let show = PointerShow(track: t, images: [], look: look)
            func at(_ u: Double) -> CGPoint { let p = show.place(u)!; return CGPoint(x: p.x / 1000, y: p.y / 600) }
            let plain = Zoom.auto(taps, duration: 5), began = CACurrentMediaTime(), z = plain.map { $0.paced(taps, at) }
            most = max(most, CACurrentMediaTime() - began)
            // 옮겨 가는 길의 가운데를 지나는 때를 견준다.
            func half(_ f: (Double) -> Double) -> Double { stride(from: 1.7, to: 3.2, by: 1.0 / 240).first { f($0) >= 0.5 } ?? 9 }
            let p = half { at($0).x }, gap = half { z.view($0).midX } - p
            ahead = max(ahead, -gap)
            if gap > worst { worst = gap; note = "이동 \(move) 대기 \(wait) 부드럽게 \(smooth)" }
            old = max(old, abs(half { plain.view($0).midX } - p))
            var out = 0.0, before = z.view(0)
            for u in stride(from: 0.0, to: 4.2, by: 1.0 / 120) {
                let v = z.view(u)
                if !v.insetBy(dx: -0.002, dy: -0.002).contains(at(u)) { out += 1.0 / 120 }
                jump = max(jump, abs(v.midX - before.midX), abs(v.width - before.width)); before = v
            }
            lost = max(lost, out)
            for c in taps { let v = z.view(c.t); steady = steady && v.width < 0.505 && abs(v.midX - c.x) < 0.005 }
        } } }
        check("화면이 보이는 포인터와 함께 옮겨 감", worst < 0.07 && ahead < 0.14 && old > 0.3, String(format: "전 %.0fms → 늦음 %.0fms (%@), 앞섬 %.0fms", old * 1000, worst * 1000, note, ahead * 1000))
        check("옮겨 가는 동안 포인터가 화면 밖으로 나가지 않음", lost < 0.02, String(format: "%.0fms", lost * 1000))
        check("누를 때는 다 도착해 있고 튀지 않음", steady && jump < 0.03, String(format: "%.4f", jump))
        check("맞추는 시간", most < SelfTest.slack(0.02), String(format: "%.1fms", most * 1000))
        // 직접 옮긴 줌은 건드리지 않는다.
        var own = Zoom.auto(taps, duration: 5)[0]; own.shift(0.3)
        check("직접 옮긴 줌은 그대로", own.paced(taps) { _ in CGPoint(x: 0.5, y: 0.5) } == own, "")
        let kept = Zoom.auto(taps, duration: 5)[0].paced(taps) { CGPoint(x: min(0.75, $0 / 4), y: 0.5) }, data = try! JSONEncoder().encode(kept)
        check("맞춘 때는 파일에 적지 않음", kept.stops.contains { $0.way != nil } && !String(decoding: data, as: UTF8.self).contains("way"), "")
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 클릭에서 만들기
        let z = Zoom.auto(clicks, duration: 8)
        check("이어진 클릭은 한 줌, 떨어진 클릭은 따로", z.count == 2 && z[0].stops.count == 2 && z[1].stops.count == 1 && z[1].end == 8, "\(z.map { "\($0.start)~\($0.end)" })")
        check("보이는 곳을 또 누르면 흔들지 않음", Zoom.auto([ClickSpot(t: 1, x: 0.5, y: 0.5), ClickSpot(t: 2, x: 0.55, y: 0.45)], duration: 8).first?.stops.count == 1, "")
        // 누를 때는 이미 다가가 있고, 누른 곳이 화면 안에 있다. 화면 밖은 보이지 않는다.
        let seen = clicks.map { c in z.view(c.t).insetBy(dx: -0.001, dy: -0.001).contains(CGPoint(x: c.x, y: c.y)) }, near = clicks.map { z.view($0.t).width }
        check("누르기 전에 다가가 있음", seen == [true, true, true] && near.allSatisfy { $0 < 0.52 }, "\(near)")
        var out = 0, jump = 0.0, before = z.view(0)
        for i in 1...960 { let v = z.view(Double(i) / 120); if v.minX < -1e-9 || v.minY < -1e-9 || v.maxX > 1 + 1e-9 || v.maxY > 1 + 1e-9 { out += 1 }; jump = max(jump, abs(v.minX - before.minX), abs(v.width - before.width)); before = v }
        check("화면 밖으로 나가지 않고 튀지 않음", out == 0 && jump < 0.02, String(format: "가장 큰 움직임 %.4f", jump))
        check("처음과 끝은 원래 크기", z.view(0) == .unit && z.view(5) == .unit, "")

        pace(check)

        let url = dir.appendingPathComponent("zoom.mov"); try? FileManager.default.removeItem(at: url)
        do { try await movie(url) } catch { check("줌 점검용 동영상", false, "\(error)"); return }
        // 파일에 붙인 정보
        MovieNote.setClicks(clicks, url)
        let copy = dir.appendingPathComponent("zoom-copy.mov"); try? FileManager.default.removeItem(at: copy); try? FileManager.default.copyItem(at: url, to: copy)
        check("클릭 기록이 파일을 따라감", MovieNote.clicks(copy) == clicks && MovieNote.clicks(dir) == [], "")
        MovieNote.setWork(.init(on: true, zooms: [Zoom(start: 3, end: 99, stops: []), z[0]]), copy)
        check("손상된 줌은 버림", MovieNote.work(copy, duration: 8)?.zooms == [z[0]], "")

        // 내보내기
        func colour(_ movie: URL, _ t: Double) async throws -> [String] {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: movie)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            return [(0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9)].map { corner(EditorTest.pixel(i, Int(CGFloat(i.width) * $0.0), Int(CGFloat(i.height) * (1 - $0.1)))) }
        }
        do {
            let made = dir.appendingPathComponent("zoomed.mov"), list = [Zoom(start: 1, end: 4, scale: 2.5, stops: [.init(t: 1, x: 0.1, y: 0.1)]), Zoom(start: 5, end: 7.5, scale: 2.5, stops: [.init(t: 5, x: 0.9, y: 0.9)])]
            let began = Date()
            try await MovieExport.run(url, to: made, trim: Trim(duration: 8), quality: .original, muted: true, zooms: list)
            let took = Date().timeIntervalSince(began), a = try await colour(made, 0.3), b = try await colour(made, 2.5), c = try await colour(made, 6.2), d = try await colour(made, 7.8)
            let all = ["빨강", "초록", "파랑", "노랑"]
            check("내보낸 영상이 그곳을 크게 보여 줌", a == all && b == Array(repeating: "빨강", count: 4) && c == Array(repeating: "노랑", count: 4) && d == all, "\(a) \(b) \(c) \(d)")
            // 화면이 멈춰 있어도 다가가는 동안은 새 장면이 이어진다.
            let asset = AVURLAsset(url: made), track = try await asset.loadTracks(withMediaType: .video)[0], reader = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(o); reader.startReading(); var times: [Double] = []
            while let s = o.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(s) > 0 { times.append(s.presentationTimeStamp.seconds) } }
            let ramp = times.filter { $0 > 1.05 && $0 < 1.7 }.count, idle = times.filter { $0 > 2.05 && $0 < 2.95 }.count, length = try await asset.load(.duration).seconds
            check("멈춘 화면에서도 매끄럽게 다가감", ramp >= 36 && idle <= 2 && abs(length - 8) < 0.05, String(format: "다가갈 때 %d장, 머물 때 %d장, %.2f초, %.2f초 걸림", ramp, idle, length, took))
            var trim = Trim(duration: 8); trim.setStart(2); trim.setEnd(3)
            try await MovieExport.run(url, to: made, trim: trim, quality: .tiny, muted: true, zooms: list)
            check("자르고 줄여도 같은 자리", try await colour(made, 0.4) == Array(repeating: "빨강", count: 4), "")
            let gif = dir.appendingPathComponent("zoomed.gif"); try await GIF.convert(url, to: gif, fps: 12, trim: trim, zooms: list)
            let src = CGImageSourceCreateWithURL(gif as CFURL, nil)!, i = CGImageSourceCreateImageAtIndex(src, 6, nil)!
            check("GIF에도 들어감", CGImageSourceGetCount(src) == 12 && i.width == 640 && corner(EditorTest.pixel(i, 600, 380)) == "빨강", "\(i.width)×\(i.height)")
        } catch { check("줌 내보내기", false, "\(error)") }
        // 옆으로 누운 동영상
        let turned = MovieExport.Camera(zooms: [Zoom(start: 0, end: 4, scale: 2, stops: [.init(t: 0, x: 0, y: 0)])], natural: CGSize(width: 100, height: 60), transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 60, ty: 0), painter: ZoomPainter(size: CGSize(width: 100, height: 60)))
        check("돌려 찍은 동영상도 보이는 방향대로", turned.crop(2).map { abs($0.minX) < 0.01 && abs($0.minY - 30) < 0.01 && abs($0.width - 50) < 0.01 && abs($0.height - 30) < 0.01 } == true, "\(turned.crop(2) ?? .zero)")

        await window(url, dir: dir, check: check)
    }

    /// 실제 화면에 편집 창을 띄워 재생하면서 찍는다: open build/Peeko.app --args --zoom-test <폴더> <동영상>
    static func live(dir: URL, movie: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("zoom.txt"), atomically: true, encoding: .utf8) }
        let url = dir.appendingPathComponent("zoom-live.mov"); try? FileManager.default.removeItem(at: url); try? FileManager.default.copyItem(at: movie, to: url)
        MovieNote.setWork(.init(), url); MovieNote.setClicks([ClickSpot(t: 1.3, x: 0.25, y: 0.33)], url)
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900)
        func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { find($0) }.first }
        guard let s = find(w.contentView!) else { check("미리보기", false, ""); return }
        func shot(_ n: String) async { do { try Library.writePNG(try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2), to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } catch { check("찍기 \(n)", false, error.localizedDescription) } }
        await shot("off"); m.setZoom(true); await nap(400); await shot("on")
        m.seek(0); await nap(500); let wide = s.shown.width
        m.togglePlay(); var seen: [String] = [], widths: [CGFloat] = []
        for _ in 0..<60 { await nap(16); widths.append(s.shown.width) }
        for i in stride(from: 0, to: 60, by: 10) { seen.append(String(format: "%.2f", widths[i])) }
        await SelfTest.until(600) { s.shown.width < 0.56 }; await shot("playing"); let close = s.shown.width
        m.togglePlay(); await nap(300)
        let steps = zip(widths, widths.dropFirst()).map { abs($0 - $1) }
        check("재생하면 미리보기가 부드럽게 다가감", wide == 1 && close < 0.56 && (steps.max() ?? 1) < 0.08, "\(seen), 가장 큰 걸음 \(String(format: "%.3f", steps.max() ?? 0))")
        m.pick(m.zooms.first?.id); await nap(700); await shot("picked")
        // 아래쪽을 줌이 없는 때로 옮기면 저절로 물러난다.
        m.picked = nil; m.seek(0); await nap(700)
        check("멈춘 채 옮겨도 부드럽게 물러남", s.shown.width == 1, "\(s.shown.width)")
        w.close(); check("닫히고 정리됨", MovieEditor.open[url] == nil, "")
    }

    private static func window(_ url: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        guard let m = await MovieModel.load(url) else { check("줌 편집 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        for _ in 0..<SelfTest.patient(40) where m.thumbs.count < 12 { await nap(50) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("zoom-\(n).png")) }
        check("처음에는 꺼져 있음", !m.zoomOn && !m.changed && m.clicks == clicks, "")
        m.setZoom(true); await nap(350); snap("on")
        check("켜면 클릭한 곳에 줌", m.zooms.count == 2 && m.changed && !m.strayed, "")
        m.setZoom(false); let off = !m.changed && m.zooms.count == 2; m.setZoom(true)
        check("꺼도 고친 줌은 남음", off && m.zooms.count == 2, "")

        // 줌 칸을 마우스로: 고르기, 옮기기, 길이, 새로 놓기
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        let laneY = CGFloat(14 + 28 + 12 + 13), span = 900 - 28 - 10 - 24.0
        // 재생 단추의 폭은 시스템이 정하므로 줌 칸의 왼쪽 끝을 접근성 정보 대신 화면에서 찾는다.
        let bits = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: bits)
        let k = CGFloat(bits.pixelsWide) / 900
        func purple(_ x: CGFloat, _ y: CGFloat) -> Bool { let c = bits.colorAt(x: Int(x * k), y: Int((700 - y) * k))?.usingColorSpace(.sRGB); return c.map { $0.blueComponent > $0.greenComponent + 0.18 && $0.redComponent > $0.greenComponent + 0.05 } ?? false }
        var ys: [CGFloat] = []; for y in stride(from: 20.0, to: 110, by: 1) where (0..<900).filter({ purple(CGFloat($0), y) }).count > 200 { ys.append(y) }
        let y = ys.isEmpty ? laneY : ys[ys.count / 2], xs = (64..<900).map { CGFloat($0) }.filter { purple($0, y) } // 왼쪽의 보라색 '줌' 단추는 뺀다
        guard let x1 = xs.last, let x0 = xs.first, xs.count > 200 else { check("줌 칸이 보임", false, "\(ys.count) \(xs.count) \(span)"); w.close(); m.close(); return }
        // 첫 줌의 시작 0.2초, 마지막 줌의 끝 8초로 자를 만든다.
        let at = { (t: Double) in 68 + CGFloat(t / m.duration) * (((m.side == nil ? 900 : 900 - PanelSize.width) - SideRail.width) - JoinButton.room - 26 - 68) }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
            let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            w.sendEvent(e)
        }
        func drag(_ a: CGFloat, _ b: CGFloat) async { mouse(.leftMouseDown, a); await nap(20); for i in 1...8 { mouse(.leftMouseDragged, a + (b - a) * CGFloat(i) / 8); await nap(16) }; mouse(.leftMouseUp, b); await nap(120) }
        mouse(.leftMouseDown, at(2)); await nap(20); mouse(.leftMouseUp, at(2)); await nap(400)
        check("누르면 골라지고 그 장면으로 감", m.picked == m.zooms[0].id && m.zooms[0].held.contains(m.time) && m.canAim, String(format: "%.2f초", m.time)); snap("picked")
        check("고르면 줌 패널이 따라옴", m.side == .zoom, "")
        let was = m.zooms[0], had = m.done.count
        m.beginEdit(); m.aim(to: CGPoint(x: 0.7, y: 0.4)); m.aim(to: CGPoint(x: 2, y: -1)); m.endEdit(); let n = m.paced(m.zooms[0]).stop(at: m.time)
        check("작은 화면에서 옮긴 자리도 영상 안에 머묾", abs(m.zooms[0].stops[n].x - (1 - 0.5 / was.scale)) < 1e-6 && abs(m.zooms[0].stops[n].y - 0.5 / was.scale) < 1e-6 && m.done.count == had + 1, "")
        m.undo(); m.pick(m.zooms[0].id); check("되돌리면 자리도 돌아옴", m.zooms[0].stops == was.stops, "")
        m.toggle(.zoom); await nap(200); m.pick(m.zooms[0].id); check("닫은 패널은 저절로 열리지 않음", m.side == nil && m.picked != nil, "")
        let first = m.zooms[0]
        await drag(at(first.end) - 3, at(first.end + 0.5) - 3)
        check("끝을 당겨 길이 바꾸기", abs(m.zooms[0].end - first.end - 0.5) < 0.12 && m.zooms[0].start == first.start, String(format: "%.2f → %.2f", first.end, m.zooms[0].end))
        await drag(at(2), at(2.6))
        check("가운데를 끌어 옮기기", abs(m.zooms[0].start - 0.8) < 0.12 && abs(m.zooms[0].stops[0].t - first.stops[0].t - (m.zooms[0].start - first.start)) < 0.001, String(format: "%.2f", m.zooms[0].start))
        await drag(at(2), at(7.5))
        check("옆 줌과 겹치지 않음", m.zooms[0].end <= m.zooms[1].start + 0.001, String(format: "%.2f ≤ %.2f", m.zooms[0].end, m.zooms[1].start))
        m.undo(); m.undo(); m.undo()
        guard m.zooms.count == 2 else { check("줌 조작", false, "\(m.zooms.count)"); w.close(); m.close(); return }
        check("끌기 한 번이 취소 한 번", m.zooms[0] == first && m.canRedo, "")
        m.redo(); m.undo()
        m.pick(m.zooms[1].id); m.removePicked(); await nap(300)
        mouse(.leftMouseDown, at(6)); await nap(20); mouse(.leftMouseUp, at(6)); await nap(400)
        guard m.zooms.count == 2 else { check("빈 곳을 누르면 새 줌", false, "\(m.zooms.count)"); w.close(); m.close(); return }
        check("빈 곳을 누르면 새 줌", m.zooms.count == 2 && m.picked == m.zooms[1].id && m.zooms[1].stops[0].x == clicks[2].x, "\(m.zooms.count)")

        // 미리보기를 끌고 벌리기
        guard let s = find(host, MovieStage.Screen.self) else { check("미리보기", false, ""); return }
        m.edit { m.setScale(2.5) }; await nap(300)
        let old = m.zooms[1].stops[0], c = CGPoint(x: s.convert(s.bounds, to: nil).midX, y: s.convert(s.bounds, to: nil).midY)
        func hand(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        s.mouseDown(with: hand(.leftMouseDown, c)); for i in 1...6 { s.mouseDragged(with: hand(.leftMouseDragged, CGPoint(x: c.x - CGFloat(i) * 20, y: c.y - CGFloat(i) * 10))) }; s.mouseUp(with: hand(.leftMouseUp, c))
        let new = m.zooms[1].stops[0]
        check("화면을 끌면 손을 따라옴", new.x > max(old.x, 0.2) && new.y < old.y && !m.playing && m.aimed, String(format: "%.2f,%.2f → %.2f,%.2f", old.x, old.y, new.x, new.y))
        await nap(200); snap("aimed")
        m.picked = nil; m.seek(m.zooms[1].start > 5 ? 4.3 : 4); m.edit { m.zooms.removeFirst() }; await nap(250)
        let count = m.zooms.count, p = CGPoint(x: s.room.minX + s.room.width * 0.75, y: s.room.minY + s.room.height * 0.75)
        s.magnify(0, .began, at: p); for _ in 0..<6 { s.magnify(0.12, .changed, at: p) }; s.magnify(0, .ended, at: p)
        let pinched = m.pickedZoom
        check("벌리면 그 자리에 줌이 생김", m.zooms.count == count + 1 && (pinched?.scale ?? 0) > 1.7 && abs((pinched?.stops[0].x ?? 0) - 0.75) < 0.01 && abs((pinched?.stops[0].y ?? 0) - 0.25) < 0.01, "\(pinched?.scale ?? 0)")
        s.magnify(0, .began, at: p); for _ in 0..<10 { s.magnify(-0.12, .changed, at: p) }; s.magnify(0, .ended, at: p)
        check("다 오므리면 사라짐", m.zooms.count == count && m.picked == nil, "\(m.zooms.count)")
        m.undo(); check("벌리기도 취소 한 번", m.zooms.count == count + 1, "")
        // 미리보기는 재생하면서 줌을 따라간다.
        // 화면 밖 창에는 화면 갱신 신호가 오지 않아 직접 부른다.
        func ticks(_ n: Int) async { for _ in 0..<n { s.tick(); await nap(16) } }
        m.resetZooms(); m.seek(0.1); await ticks(40); let wide = s.shown.width
        m.togglePlay(); await ticks(85); for _ in 0..<SelfTest.patient(1) where s.shown.width >= 0.6 && m.playing { await ticks(15) }; let close = s.shown.width; m.togglePlay()
        check("재생하면 미리보기가 다가감", wide == 1 && close < 0.6, String(format: "%.2f → %.2f", wide, close))
        w.appearance = NSAppearance(named: .darkAqua); m.pick(m.zooms[0].id); await nap(400); snap("dark")
        let kept = m.zooms; w.close(); m.close()
        let again = await MovieModel.load(url)
        check("다시 열어도 그대로", again?.zoomOn == true && again?.zooms == kept, ""); again?.close()
    }
}
