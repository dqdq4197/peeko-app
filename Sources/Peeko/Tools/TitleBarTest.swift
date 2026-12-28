@testable import PeekoCore
import AppKit

/// 실제 편집 창을 열어 창 버튼 자리, 빈 곳과 버튼의 클릭, 전체 화면을 본다. 결과: bar.txt와 그림
@MainActor
enum TitleBarTest {
    static func run(dir: URL, movie: URL) async {
        // 도중에 멈추거나 꺼져도 사용자의 설정이 바뀌지 않게 따로 둔 보관함을 쓴다.
        let suite = "peeko-bar-test-\(getpid())"; Editor.store = UserDefaults(suiteName: suite)!; MovieModel.defaults = Editor.store
        await look(dir: dir, movie: movie)
        Editor.store.removePersistentDomain(forName: suite)
    }
    private static func look(dir: URL, movie: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func shot(_ w: NSWindow, _ name: String) async {
            var why = ""
            for _ in 0..<3 {
                do { try Library.writePNG(try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2), to: dir.appendingPathComponent(name + ".png"), scale: 2); return } catch { why = "\(error)"; await wait(250) }
            }
            check("그림 저장: \(name)", false, why)
        }
        func hit(_ w: NSWindow, _ x: CGFloat) -> NSView? {
            let top = w.contentView!.superview!
            return top.hitTest(top.superview?.convert(CGPoint(x: x, y: w.frame.height - 23), from: nil) ?? CGPoint(x: x, y: w.frame.height - 23))
        }
        func click(_ w: NSWindow, _ x: CGFloat, count: Int = 1) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: w.frame.height - 23), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
            }
        }
        func lights(_ w: NSWindow) -> [CGRect] {
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { w.standardWindowButton($0) }.map { $0.convert($0.bounds, to: nil) }
        }
        func aligned(_ w: NSWindow) -> Bool { lights(w).allSatisfy { abs(w.frame.height - $0.midY - 23) <= 1 } && abs(lights(w)[0].minX - 16) <= 1 }
        func canvas(_ v: NSView) -> CanvasView? { v as? CanvasView ?? v.subviews.lazy.compactMap(canvas).first }

        let c = CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<16 { for j in 0..<9 { c.setFillColor(CGColor(srgbRed: 0.5 + CGFloat(i) / 40, green: 0.6 + CGFloat(j) / 30, blue: 0.9, alpha: 1)); c.fill(CGRect(x: i * 100, y: j * 100, width: 98, height: 98)) } }
        let url = dir.appendingPathComponent("막대 점검.png")
        try? Library.writePNG(c.makeImage()!, to: url, scale: 2)
        AnnotateWindow.open(url)
        MovieEditor.open(movie)
        await wait(1500)
        guard let image = NSApp.windows.first(where: { $0.title == url.lastPathComponent }), let film = NSApp.windows.first(where: { $0.title == movie.lastPathComponent }),
              let model = MovieEditor.open[movie]?.model, let editor = canvas(image.contentView!)?.editor else { check("창 열기", false, ""); return }
        for (w, name) in [(image, "이미지"), (film, "동영상")] {
            w.makeKeyAndOrderFront(nil)
            await wait(200)
            check("\(name): 창 버튼이 막대 가운데 줄에", aligned(w) && w.titleVisibility == .hidden && !w.title.isEmpty, "\(lights(w))")
            let old = w.frame
            w.setFrame(old.insetBy(dx: -20, dy: -15), display: true); await wait(100)
            check("\(name): 크기를 바꿔도 그대로", aligned(w), "\(lights(w))")
            w.title = w.title; w.setFrame(old, display: true); await wait(100)
            check("\(name): 빈 곳을 잡으면 창이 움직이고 창 버튼은 눌림", hit(w, 200) is WindowDragArea.Area && lights(w).allSatisfy { hit(w, $0.midX) is NSButton }, "\(hit(w, 200).map { "\(type(of: $0))" } ?? "없음")")
            var kept = true
            for dark in [false, true] {
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); await wait(300)
                kept = kept && aligned(w)
                await shot(w, "\(w === image ? "image" : "movie")-\(dark ? "dark" : "light")")
            }
            w.appearance = nil; await wait(300)
            check("\(name): 라이트/다크가 바뀌어도 그대로", kept && aligned(w), "\(lights(w))")
            click(w, 200, count: 2); await wait(700)
            let grown = w.frame
            check("\(name): 두 번 클릭하면 커지고 버튼은 제자리", grown.width > old.width && aligned(w), "\(old.size) → \(grown.size)")
            click(w, 200, count: 2); await wait(700)
            check("\(name): 다시 두 번 클릭하면 원래 크기", abs(w.frame.width - old.width) < 2, "\(w.frame.size)")
        }
        // 막대 버튼이 제목 줄 자리에서도 눌리는지.
        image.makeKeyAndOrderFront(nil); await wait(200)
        let before = editor.tool
        var picked = Set<String>()
        for x in stride(from: image.frame.width / 2 - 240, to: image.frame.width / 2 + 90, by: 16) { click(image, x); await wait(20); picked.insert("\(editor.tool)") }
        check("도구 버튼이 눌림", picked.count >= 8, "\(before) → \(picked.count)가지")
        // 색 팝업을 실제로 띄우고, 이미지 밖으로 나간 표시를 본다.
        editor.tool = .arrow; await wait(500)
        func press(_ x: CGFloat, _ y: CGFloat) {
            // 막대 밖의 이미지를 누르면 글 입력이 시작되어 마우스를 뗄 때까지 멈춘다.
            let root = image.contentView!, at = root.superview!.convert(CGPoint(x: x, y: y), from: nil), on = root.hitTest(at)
            if on is CanvasView || on is NSTextView { return }
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                image.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: image.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        }
        func popup() -> NSWindow? { image.childWindows?.first { $0.isVisible } }
        for x in stride(from: image.frame.width / 2 - 100, to: image.frame.width / 2 + 260, by: 12) where popup() == nil { press(x, 38); await wait(60) }
        await wait(700)
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); await wait(400)
            if let p = popup() { EditorTest.snapshot(p.contentView!, dir.appendingPathComponent("palette-live-\(dark ? "dark" : "light").png")); await shot(image, "palette-editor-\(dark ? "dark" : "light")") }
        }
        NSApp.appearance = nil
        check("팝업이 열릴 때 입력란에 커서가 없음", !(popup()?.firstResponder is NSTextView), "")
        check("색 팝업이 열림", popup() != nil && NSColorPanel.sharedColorPanelExists == false, "\(popup()?.frame ?? .zero)")
        popup()?.close(); await wait(300)
        editor.tool = .text; await wait(500)
        for x in stride(from: image.frame.width / 2 - 320, to: image.frame.width / 2 + 60, by: 14) where popup() == nil { press(x, 38); await wait(60) }
        await wait(600)
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); await wait(400)
            if let p = popup() { EditorTest.snapshot(p.contentView!, dir.appendingPathComponent("text-size-live-\(dark ? "dark" : "light").png")) }
        }
        NSApp.appearance = nil
        await shot(image, "image-text")
        check("글자 크기 목록이 열림", (240...262).contains(popup()?.frame.width ?? 0), "\(popup()?.frame ?? .zero)")
        popup()?.close(); await wait(300)
        editor.tool = .select
        let was = editor.drawing
        editor.drawing.stage.backdrop = 4; editor.drawing.stage.inset = 0.05
        editor.drawing.marks = [Mark(tool: .arrow, start: CGPoint(x: 900, y: 500), end: CGPoint(x: -420, y: 820), color: CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), width: 14),
                                Mark(tool: .text, start: CGPoint(x: 1250, y: -70), end: .zero, color: CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1), width: 12, text: "배경 위의 글")]
        await wait(700)
        await shot(image, "image-over")
        editor.drawing = was; await wait(300)
        film.makeKeyAndOrderFront(nil); await wait(200)
        if let i = model.sides.firstIndex(of: .sound) {
            let p = CGPoint(x: film.frame.width - SideRail.width / 2, y: film.frame.height - TitleBar.height - 1 - SideRail.Rungs(film.frame.height - TitleBar.height - 1, model.sides.count).middle(i))
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { film.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: film.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        }
        await wait(700); let muted = model.side == .sound
        check("오른쪽 줄의 소리 버튼을 누르면 패널이 열림", muted, "소리 \(model.hasSound)")
        EditorTest.snapshot(film.contentView!, dir.appendingPathComponent("sound-live.png"))
        model.open(nil); await wait(300)

        image.makeKeyAndOrderFront(nil)
        image.toggleFullScreen(nil); await wait(1800)
        let full = image.styleMask.contains(.fullScreen)
        await shot(image, "image-full")
        image.toggleFullScreen(nil)
        for _ in 0..<60 where image.styleMask.contains(.fullScreen) || !aligned(image) { await wait(100) }
        await wait(300)
        check("전체 화면에서 돌아와도 버튼은 제자리", aligned(image), (full ? "" : "macOS가 전체 화면을 거절함, ") + "\(lights(image))")
        await shot(image, "image-back")
        film.close(); image.close()
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("bar.txt"), atomically: true, encoding: .utf8)
    }
}
