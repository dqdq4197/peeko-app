@testable import PeekoCore
import AppKit
import SwiftUI

/// 이미지 편집기의 소개 영상. 사용자의 설정은 읽지도 쓰지도 않는다.
extension ShowFilm {
    @MainActor struct PhotoHand {
        let e: Editor, w: NSWindow, dir: URL, hand: Hand, W: CGFloat, H: CGFloat, say: (String) -> Void
        /// 도구 막대의 단추. 막대는 창의 가운데에 있다.
        func tool(_ x: CGFloat) -> CGPoint { CGPoint(x: W / 2 + x, y: 23) }
        var dial: CGPoint? {
            func find(_ v: NSView) -> DialView? { v as? DialView ?? v.subviews.lazy.compactMap { find($0) }.first }
            guard let v = w.contentView.flatMap(find) else { return nil }
            let r = v.convert(v.bounds, to: nil); return CGPoint(x: r.midX, y: H - r.midY)
        }
        /// 오른쪽 패널 안의 자리. 패널의 왼쪽 위에서 잰다.
        func panel(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: W - PanelSize.width + x, y: 47 + y) }
        func shot(_ n: String) async { if ProcessInfo.processInfo.arguments.contains("--look"), let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 1) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(n).png"), scale: 1) } }
    }

    static func tilt(_ s: PhotoHand) async {
        let hand = s.hand
        await hand.click(s.tool(205), 1); await hand.wait(1); await s.shot("a")
        guard let d = s.dial else { s.say("다이얼 없음"); return }
        // 눈금을 끌어 조금 지나쳤다가 맞춘다.
        await hand.go(d, 0.9); await hand.wait(0.2); hand.press()
        await hand.go(CGPoint(x: d.x + 62, y: d.y), 1.5, bend: 0); await hand.wait(0.25); await s.shot("b")
        await hand.go(CGPoint(x: d.x + 26, y: d.y), 1, bend: 0); await hand.wait(0.4); hand.lift(); s.say("손으로 \(s.e.drawing.tilt)"); await hand.wait(0.7)
        await hand.click(CGPoint(x: d.x + 148, y: d.y), 0.7); await hand.wait(1)
        await hand.click(CGPoint(x: d.x - 168, y: d.y), 0.9)
        for _ in 0..<100 where s.e.levels { await hand.wait(0.02) }
        await hand.wait(1.3); s.say("알아서 \(s.e.drawing.tilt)"); await s.shot("c")
        await hand.click(CGPoint(x: s.W / 2 + 264, y: s.H - 38), 0.9); await hand.wait(0.5)
        await hand.go(CGPoint(x: s.W * 0.7, y: s.H * 0.8), 0.8); await hand.wait(1.4); await s.shot("d")
    }

    static func tone(_ s: PhotoHand) async {
        let hand = s.hand; hand.hovers = true
        await hand.click(s.tool(271), 1); await hand.wait(0.9); await s.shot("a")
        // 느낌 위에 머물러 미리 본다. 누르지 않고 지나가면 원본으로 돌아온다.
        for (i, p) in [(137.0, 121.0), (137, 198), (217, 198)].enumerated() { await hand.go(s.panel(p.0, p.1), i == 0 ? 0.9 : 0.5); await hand.wait(1.2); s.say("미리 \(s.e.trial != nil)"); await s.shot("b\(i)") }
        await hand.click(s.panel(100, 55), 0.8); await hand.wait(1.4); s.say("알아서 \(s.e.drawing.tone)"); await s.shot("c")
        // 모자란 만큼만 손으로 더한다.
        func slide(_ y: Double, _ v: Double, _ by: Double) async {
            let x = 134 + v * 118
            await hand.go(s.panel(x, y), 0.8); await hand.wait(0.15); hand.press(); await hand.go(s.panel(x + by, y), 1, bend: 0); await hand.wait(0.3); hand.lift(); await hand.wait(0.4)
        }
        await slide(309, s.e.drawing.tone.light, 34); await slide(409, s.e.drawing.tone.highlights, 74); s.say("손으로 \(s.e.drawing.tone)"); await s.shot("d")
        // 누르고 있는 동안 원본을 본다.
        await hand.go(s.panel(232, 55), 0.9); await hand.wait(0.2)
        for k in 0..<2 { hand.press(); await hand.wait(1); await s.shot("e\(k)"); hand.lift(); await hand.wait(0.9) }
        await hand.go(CGPoint(x: s.W * 0.4, y: s.H * 0.86), 0.9); await hand.wait(1.2); await s.shot("f")
    }

    /// 화면에 보이는 이메일을 찾아 한 번에 덮는다.
    static func hide(_ s: PhotoHand) async {
        let hand = s.hand; await s.shot("a")
        await hand.click(s.tool(163), 1); await hand.wait(0.3)
        for _ in 0..<300 where s.e.privacy?.looking == true { await hand.wait(0.02) }
        s.say("찾은 것 \(s.e.privacy?.items.map { "\($0.kind) \($0.rect)" } ?? [])"); await hand.wait(1.2); await s.shot("b")
        await hand.click(CGPoint(x: s.W / 2 + 66, y: s.H - 38), 1); await hand.wait(0.6); s.say("가린 것 \(s.e.drawing.marks.count)"); await s.shot("c")
        await hand.go(CGPoint(x: s.W * 0.55, y: s.H * 0.72), 0.9); await hand.wait(1.5)
    }

    /// 화살표와 글로 눌러야 할 단추를 가리킨다.
    static func mark(_ s: PhotoHand) async {
        let hand = s.hand, W = s.W, H = s.H
        await hand.click(s.tool(-184), 1); await hand.wait(0.3); await s.shot("a")
        await hand.go(CGPoint(x: W * 0.43, y: H * 0.41), 0.8); hand.press(); await hand.go(CGPoint(x: W * 0.328, y: H * 0.312), 0.9, bend: 0); await hand.wait(0.2); hand.lift(); await hand.wait(0.5); await s.shot("b")
        await hand.click(s.tool(-11), 0.9); await hand.wait(0.3); await hand.click(CGPoint(x: W / 2 - 163, y: H - 38), 0.9); await hand.wait(0.4); await hand.click(CGPoint(x: W * 0.36, y: H * 0.45), 0.8); await hand.wait(0.3)
        guard let pen = s.w.firstResponder as? NSTextView else { s.say("글상자 없음"); return }
        for c in "여기만 누르면 됩니다" { pen.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)); await hand.wait(0.09) }
        await hand.wait(0.4); await s.shot("c"); await hand.click(CGPoint(x: W * 0.95, y: H * 0.6), 0.8); await hand.wait(1.6); s.say("표시 \(s.e.drawing.marks.count)"); await s.shot("d")
    }

    static func photo(_ dir: URL, _ frames: URL, _ play: @escaping @MainActor (PhotoHand) async -> Void) async {
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        PictureStore.folder = dir.appendingPathComponent("pictures", isDirectory: true); RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        MovieModel.defaults = nil
        try? FileManager.default.removeItem(at: RawStore.folder)
        let suite = "peeko-film-\(getpid())", store = UserDefaults(suiteName: suite)!; Editor.store = store
        defer { store.removePersistentDomain(forName: suite) }
        guard let (image, _) = Library.loadImage(frames.appendingPathComponent("photo.png")) else { say("사진 없음"); return }
        let e = Editor(image: image, scale: 2, defaults: store), c = CanvasView(editor: e), room = PanelRoom(), bar = TitleBar()
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1400, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.title = "photo"; w.appearance = NSAppearance(named: .darkAqua); room.window = w; room.canvas = c
        bar.attach(w, content: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}, room: room, bar: bar))
        w.setContentSize(CGSize(width: 1400, height: 860)); w.center(); AppWindows.present(w); w.makeFirstResponder(c)
        do {
            try await Task.sleep(for: .seconds(1.2))
            let desk = frames.appendingPathComponent("desk.jpg"), back = FileManager.default.fileExists(atPath: desk.path) ? PictureStore.add(desk) : nil
            try await roll(w, dir, color: 5, dress: back.map { b in { $0.backdrop = Stage.picked; $0.picture = b; $0.blur = 0.55 } }, say, play: { hand, W, H in await play(PhotoHand(e: e, w: w, dir: dir, hand: hand, W: W, H: H, say: say)) }, after: {
                if let i = e.renderer.export(e.drawing) { try Library.writePNG(i, to: dir.appendingPathComponent("result.png"), scale: 2) }
            })
        } catch { say("오류 \(error)") }
    }
}
