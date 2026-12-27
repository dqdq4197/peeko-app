@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 녹화 화면 자르기: 남긴 곳의 셈, 저장과 GIF, 줌·채우기·포인터의 자리, 편집 창의 조작.
@MainActor
enum CropTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func frame(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    private static func gap(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height, let x = Renderer.bitmap(a.width, a.height), let y = Renderer.bitmap(a.width, a.height) else { return 999 }
        let r = CGRect(x: 0, y: 0, width: a.width, height: a.height); x.draw(a, in: r); y.draw(b, in: r)
        let p = x.data!.assumingMemoryBound(to: UInt8.self), q = y.data!.assumingMemoryBound(to: UInt8.self); var sum = 0
        for i in 0..<x.bytesPerRow * a.height { sum += abs(Int(p[i]) - Int(q[i])) }
        return Double(sum) / Double(x.bytesPerRow * a.height)
    }
    private static func near(_ a: CGRect, _ b: CGRect, _ e: CGFloat = 1e-6) -> Bool { max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < e }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let was = RawStore.folder, defaults = MovieModel.defaults; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("crop-originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        defer { RawStore.folder = was; MovieModel.defaults = defaults }
        check("깨진 자리는 버림", MovieModel.checked(CGRect(x: 0.2, y: 0.1, width: .nan, height: 0.4)) == nil && MovieModel.checked(CGRect(x: 2, y: 2, width: 1, height: 1)) == nil && MovieModel.checked(.unit) == nil
              && near(MovieModel.checked(CGRect(x: 0.5, y: 0.5, width: 0.9, height: 0.2)) ?? .zero, CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.2)), "")
        do { try await film(dir, check); try await marks(dir, check); await hands(dir, check) } catch { check("화면 자르기", false, "\(error)") }
    }

    // MARK: 셈과 저장

    private static func film(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("crop.mov"), out = dir.appendingPathComponent("crop-out.mov"), gif = dir.appendingPathComponent("crop.gif"); try? FileManager.default.removeItem(at: url)
        try await ZoomTest.movie(url)
        guard let m = await MovieModel.load(url) else { check("자르기 점검용 동영상", false, ""); return }
        // 네 색이 만나는 곳을 비켜서 남긴다.
        m.putCrop(CGRect(x: 211, y: 90, width: 301, height: 201)); let even = m.cropBox
        m.dragCrop(.init(x: -1, y: 1), even, from: .zero, to: CGPoint(x: 150.4, y: 340.7), square: false); let pulled = m.cropBox
        check("짝수 화소로 맞추고, 끄는 반대쪽 변은 그대로", even == CGRect(x: 211, y: 90, width: 300, height: 200) && pulled.maxX == 511 && pulled.minY == 90 && Int(pulled.width) % 2 == 0 && Int(pulled.height) % 2 == 0 && abs(pulled.minX - 150.4) < 2, "\(even) \(pulled)")
        m.putCrop(even); m.putCrop(CGRect(x: 300, y: 100, width: 20, height: 200)); let small = m.cropBox == even
        m.putCrop(CGRect(x: 0, y: 0, width: 639, height: 399)); check("너무 작게는 안 잘리고, 거의 다 남기면 자르지 않은 것", small && m.crop == nil && !m.changed, "")

        m.reel.dropBefore(2); m.reel.dropAfter(3); m.putCrop(even)
        let still = try await frame(url, 2.5), part = still.cropping(to: CGRect(x: 211, y: 110, width: 300, height: 200))!
        try await m.render(to: out); let made = try await frame(out, 0.5)
        check("남긴 곳만 원래 화소 그대로 저장됨", m.changed && made.width == 300 && made.height == 200 && gap(made, part) < 1.2, "\(made.width)×\(made.height), 평균 차이 \(String(format: "%.2f", gap(made, part)))")
        try await m.gifRecipe()(gif); let g = CGImageSourceCreateWithURL(gif as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 6, nil) }
        check("GIF도 같은 곳만", g.map { $0.width == 300 && $0.height == 200 && gap($0, part) < 6 } == true, "\(g?.width ?? 0)×\(g?.height ?? 0), \(g.map { String(format: "%.2f", gap($0, part)) } ?? "")")
        check("화질마다의 크기도 자른 만큼", m.frame(.original) == CGSize(width: 300, height: 200) && m.size == CGSize(width: 640, height: 400), "")

        // 배경: 이미지 편집기에서 같은 장면을 똑같이 자른 것과 비교한다.
        for (name, s) in [("그라데이션", Stage(backdrop: 5, padding: 0.1, corner: 0.05)), ("흐린 내 화면", Stage(backdrop: Stage.selfBlur, padding: 0.1, corner: 0.05)), ("16:9", Stage(backdrop: 0, corner: 0.08, ratio: 16.0 / 9, align: 8))] {
            m.stage = s; try await m.render(to: out)
            let a = try await frame(out, 0.5); var d = Drawing(); d.stage = s; d.crop = even
            let b = Renderer(still).export(d), e = b.map { abs($0.width - a.width) < 3 && abs($0.height - a.height) < 3 } == true, k = b.flatMap { $0.cropping(to: CGRect(x: 0, y: 0, width: a.width, height: a.height)) }.map { gap(a, $0) } ?? 999
            check("배경도 자른 모양에 맞춤: \(name)", e && k < 2.2, "\(a.width)×\(a.height) / \(b?.width ?? 0)×\(b?.height ?? 0), \(String(format: "%.2f", k))")
        }
        // 줌과 채우기는 남긴 곳 밖을 보여 주지 않는다.
        m.stage = Stage(); m.zooms = [Zoom(start: 2.1, end: 2.9, scale: 2, stops: [.init(t: 2.3, x: 0.99, y: 0.01)])]; m.zoomOn = true
        func inside(_ a: CGRect) -> Bool { stride(from: 0, through: m.reel.total, by: 1.0 / 60).allSatisfy { a.insetBy(dx: -1e-6, dy: -1e-6).contains(m.view($0)) } }
        let a = m.area, v = m.view(m.reel.joined(2.45)); check("줌은 남긴 곳 안에서만", inside(a) && near(m.view(0), a) && v.width < a.width * 0.75 && abs(v.width / v.height - a.width / a.height) < 1e-6, "\(v) / \(a)")
        m.zoomOn = false; m.stage = Stage(ratio: 9.0 / 16, fills: true); let f = m.view(m.reel.joined(2.5)), c = m.layout.card.size
        check("꽉 채울 때도 남긴 곳 안에서만", inside(a) && f.width < a.width && abs(f.width * 640 / (f.height * 400) - c.width / c.height) < 0.01, "\(f) \(c)")
        try await m.render(to: out); let tall = try await frame(out, 0.5); check("채운 비율로 저장됨", abs(Double(tall.width) / Double(tall.height) - 9.0 / 16) < 0.02, "\(tall.width)×\(tall.height)")
        m.close()

        // 돌려서 보여 주는 동영상
        let turned = dir.appendingPathComponent("crop-turned.mov"); try? FileManager.default.removeItem(at: turned)
        let mix = AVMutableComposition(), source = AVURLAsset(url: url), from = try await source.loadTracks(withMediaType: .video)[0], t = mix.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!
        try t.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 4, timescale: 1)), of: from, at: .zero)
        t.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 400, ty: 0)
        let ex = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!; ex.outputURL = turned; ex.outputFileType = .mov; await ex.export(); withExtendedLifetime(source) {}
        guard let q = await MovieModel.load(turned) else { check("돌린 동영상", false, "\(String(describing: ex.error))"); return }
        q.putCrop(CGRect(x: 60, y: 200, width: 200, height: 300)); try await q.render(to: out); let r = try await frame(out, 1.5), w = try await frame(turned, 1.5).cropping(to: CGRect(x: 60, y: 140, width: 200, height: 300))!
        check("돌린 동영상도 눈에 보이는 대로", q.size == CGSize(width: 400, height: 640) && r.width == 200 && r.height == 300 && gap(r, w) < 1.4, "\(q.size) \(r.width)×\(r.height) \(String(format: "%.2f", gap(r, w)))"); q.close()
    }

    // MARK: 포인터와 글

    private static func marks(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = dir.appendingPathComponent("crop-pointer.mov"), out = dir.appendingPathComponent("crop-out.mov"); try await PointerShowTest.made(url, PointerShowTest.track())
        guard let m = await MovieModel.load(url) else { check("포인터 영상", false, ""); return }
        m.changeLook { $0.mode = .off; $0.smooth = 0; $0.size = 1 }
        m.reel.dropBefore(3); m.reel.dropAfter(4)
        // 포인터는 원본의 (384, 240)에 40화소로 놓인다.
        m.putCrop(CGRect(x: 300, y: 60, width: 200, height: 160)); try await m.render(to: out); let i = try await frame(out, 0.5)
        func purple(_ x: Int, _ y: Int) -> Bool { let p = EditorTest.pixel(i, x, y); return p[0] > 180 && p[1] < 90 && p[2] > 180 }
        check("포인터는 가리키던 곳에, 원래 크기로", i.width == 200 && purple(90, 66) && purple(118, 94) && !purple(78, 66) && !purple(130, 66) && !purple(90, 54), "\(EditorTest.pixel(i, 90, 66))")
        var n = Note(start: 3, end: 4, style: .call); n.text = "여기"; n.tip = NoteTip(x: 0.6, y: 0.6); m.notes = [n]
        let v = m.view(m.reel.joined(3.5)), at = n.tip!.point(v, CGSize(width: 200, height: 160)); check("말풍선은 같은 곳을 가리킴", abs(at.x - 84) < 0.6 && abs(at.y - 60) < 0.6, "\(at)")
        m.notes = []; m.putCrop(CGRect(x: 0, y: 200, width: 200, height: 160)); m.stopPlaying(); let far = m.target(3, 4), id = m.addZoom(at: 3.5), z = m.zooms.first { $0.id == id }
        check("새 말풍선과 줌은 남긴 곳에서 시작하고, 잘라 낸 클릭은 세지 않음", m.area.holds(ClickSpot(t: 0, x: far.x, y: far.y)) && z.map { m.area.holds(ClickSpot(t: 0, x: $0.stops[0].x, y: $0.stops[0].y)) } == true && m.stepGaps.allSatisfy { m.area.holds($0.click) }, "\(far) \(z?.stops[0].x ?? -1)")
        check("얼굴은 잘랐다고 작아지지 않음", near(m.area.part(m.area), .unit) && CGRect.unit.part(CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)).width == 0.5, "")
        m.close()
    }

    // MARK: 손

    private static func hands(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("crop-window.mov")
        do { try await PointerShowTest.made(url, PointerShowTest.track(arrow: true)) } catch { check("자르기 창", false, "\(error)"); return }
        guard let m = await MovieModel.load(url) else { check("자르기 창", false, ""); return }
        for _ in 0..<200 where m.thumbs.count < 12 { await nap(20) }
        let host = NSHostingView(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.setFrameOrigin(CGPoint(x: -3000, y: 100)); w.orderFrontRegardless(); await nap(500)
        defer { w.close(); m.close() }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let s = find(host, MovieStage.Screen.self) else { check("자르기 창", false, ""); return }
        func ticks(_ n: Int = 90) async { for _ in 0..<n { s.tick(); await nap(8) } }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("crop-\(n).png")) }
        func key(_ c: String, _ code: UInt16) async { _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(400); await ticks() }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1, _ f: NSEvent.ModifierFlags = []) {
            let e = NSEvent.mouseEvent(with: t, location: s.convert(p, to: nil), modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch t { case .leftMouseDown: s.mouseDown(with: e); case .leftMouseDragged: s.mouseDragged(with: e); default: s.mouseUp(with: e) }
        }
        /// 원본 화소가 화면에서 놓인 곳.
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: s.room.minX + x / 640 * s.room.width, y: s.room.minY + y / 400 * s.room.height) }
        func drag(_ a: CGPoint, _ b: CGPoint, _ f: NSEvent.ModifierFlags = [], held: (() -> Void)? = nil) async {
            mouse(.leftMouseDown, a); for i in 1...6 { let k = CGFloat(i) / 6; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), 1, f); s.tick(); await nap(8) }; held?(); mouse(.leftMouseUp, b); await ticks(10)
        }
        m.seek(3); await ticks(20)
        await key("x", 7); check("X로 자르기를 열면 둘레에 틈을 두고 원본이 다 보임", m.cropping && s.shown == .unit && s.room.minX > 10 && s.cropRect.map { near($0, s.room, 0.1) } == true && !m.changed, "\(s.room) \(s.cropRect ?? .zero)"); snap("open")
        await drag(at(200, 60), at(520, 260)) { snap("held") }
        check("끌어서 남길 곳을 새로 그림", near(m.cropBox, CGRect(x: 200, y: 60, width: 320, height: 200), 3) && m.done.count == 1 && s.shown == .unit, "\(m.cropBox)")
        let r = s.cropRect!; check("틀이 남긴 곳에 놓임", abs(r.minX - at(m.cropBox.minX, 0).x) < 0.5 && abs(r.maxY - at(0, m.cropBox.maxY).y) < 0.5, "\(r)")
        let one = m.cropBox; await drag(CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX + 40, y: r.midY)); check("변을 끌면 그 변만", m.cropBox.minX == one.minX && m.cropBox.height == one.height && m.cropBox.width > one.width + 10, "\(one) → \(m.cropBox)")
        let two = m.cropBox; await drag(at(two.midX, two.midY), at(two.midX - 60, two.midY + 30)); check("안쪽을 끌면 그대로 옮겨짐", m.cropBox.size == two.size && abs(m.cropBox.minX - two.minX + 60) < 3 && abs(m.cropBox.minY - two.minY - 30) < 3, "\(two) → \(m.cropBox)")
        m.setCropRatio(2); let square = m.cropBox; m.setCropRatio(4); let wide = m.cropBox; m.setCropRatio(2)
        check("비율을 바꿔도 점점 작아지지 않음", square.width == square.height && abs(wide.width / wide.height - 16.0 / 9) < 0.03 && m.cropBox == square, "\(square) \(wide) \(m.cropBox)")
        m.setCropRatio(4); let k = s.cropRect.map { _ in m.cropBox }!; await ticks(4); let box = s.cropRect!; await drag(CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.maxX + 30, y: box.maxY + 80))
        check("고른 비율은 끄는 동안에도 지킴", abs(m.cropBox.width / m.cropBox.height - 16.0 / 9) < 0.03 && m.cropBox != k && m.cropBox.minX == k.minX, "\(k) → \(m.cropBox)")
        m.sizeCrop(width: 320); check("숫자로 정하면 비율대로", m.cropBox.size == CGSize(width: 320, height: 180), "\(m.cropBox)")
        m.seek(5); await ticks(6); check("자르는 동안 때를 옮겨도 원본이 다 보임", s.shown == .unit && m.cropping && m.time == 5, "")
        var n = Note(start: 2, end: 6, style: .title); n.text = "제주 여행"; n.x = 0.5; n.y = 0.8; m.notes = [n]; w.appearance = NSAppearance(named: .aqua); await nap(200); await ticks(20); snap("light"); w.appearance = nil
        let final = m.crop!, count = m.done.count
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        let ended = m.cropKey(enter); await nap(400); await ticks()
        check("↩로 닫으면 남긴 곳만 보임", ended && m.side == nil && near(s.shown, final, 0.002) && s.cropRect == nil && abs(s.room.width / s.room.height - 16.0 / 9) < 0.02 && m.done.count == count, "\(s.shown) \(s.room)"); snap("done")
        let t = m.thumb(3, of: 12)!; check("시간 줄의 그림도 남긴 곳만", abs(CGFloat(t.width) / CGFloat(t.height) - 16.0 / 9) < 0.12, "\(t.width)×\(t.height)")
        m.stage = Stage(backdrop: 1, padding: 0.08, corner: 0.04); await ticks(); snap("backdrop"); m.stage = Stage()
        m.keep(); MovieNote.flush(); let again = await MovieModel.load(url); check("다시 열어도 그대로", again?.crop == final, "\(again?.crop ?? .zero)"); again?.readCrop(); check("맞춰 둔 비율을 알아봄", again?.cropRatio == 4, "\(again?.cropRatio ?? -1)"); again?.close()
        await key("x", 7); m.resetCrop(); let whole = m.crop == nil && m.cropRatio == 0; m.undo(); let back = m.crop == final && m.cropRatio == 4; m.redo()
        check("처음으로 되돌리고 취소할 수 있음", whole && back && m.crop == nil, "")
        await drag(at(100, 100), at(300, 380), .shift); check("⇧를 누르고 그리면 정사각형", m.cropBox.width == m.cropBox.height, "\(m.cropBox)")
        await ticks(4); mouse(.leftMouseDown, at(m.cropBox.midX, m.cropBox.midY), 2); mouse(.leftMouseUp, at(m.cropBox.midX, m.cropBox.midY), 2); await nap(300); check("안쪽을 두 번 누르면 마침", m.side == nil && !m.playing, "")
        await key("x", 7); w.appearance = NSAppearance(named: .darkAqua); await nap(300); await ticks(20); snap("dark"); w.appearance = nil
        w.setContentSize(CGSize(width: 720, height: 420)); await nap(300); await ticks(40); snap("small")
    }
}
