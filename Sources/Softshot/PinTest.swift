import AppKit

enum PinTest {
    /// 화면에 실제로 띄워 확인한다. 마우스는 움직이지 않는다.
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("pin.png")
        try? Library.writePNG(image, to: url, scale: 2)
        await body(url, dir: dir, check: check)
    }
    @MainActor static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        let c = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.96, green: 0.95, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
        c.setFillColor(CGColor(srgbRed: 0.35, green: 0.4, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 60, y: 80, width: 360, height: 40)); c.fill(CGRect(x: 60, y: 160, width: 240, height: 40))
        let url = dir.appendingPathComponent("pin.png")
        try? Library.writePNG(c.makeImage()!, to: url, scale: 2)
        await body(url, dir: dir, photos: true) { lines.append("\($1 ? "PASS" : "FAIL")  \($0)  \($2)") }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("pin.txt"), atomically: true, encoding: .utf8)
    }

    @MainActor private static func body(_ url: URL, dir: URL, photos: Bool = false, check: (String, Bool, String) -> Void) async {
        let f = NSScreen.screens[0].frame, place = CGRect(x: f.midX - 160, y: f.midY - 100, width: 320, height: 200)
        func wait(_ ms: Int = 350) async { try? await Task.sleep(for: .milliseconds(ms)) }
        /// 그 자리를 누르면 마우스를 받을 창
        func hit(_ p: CGPoint) -> Int { NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) }
        func click(_ w: NSWindow, _ p: CGPoint) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        func shot(_ name: String) async {
            guard photos, let content = try? await Capture.content(),
                  let i = try? await Capture.image(of: NSScreen.screens[0], rect: place.insetBy(dx: -20, dy: -20), content: content) else { return }
            try? Library.writePNG(i, to: dir.appendingPathComponent("\(name).png"), scale: 1)
        }
        let menu = Capture.visibleWindows
        guard let w = PinWindow.show(url, over: place), let pin = PinWindow.pins.last, let view = w.contentView as? PinView else { check("고정", false, ""); return }
        await wait()
        let middle = CGPoint(x: place.midX, y: place.midY), lock = CGPoint(x: view.lockSpot.midX, y: view.lockSpot.midY)
        check("고정한 이미지가 마우스를 받음", hit(middle) == w.windowNumber, "")
        view.setHover(true); await wait()
        await shot("hover")

        // 단추로 켜고, 같은 자리의 자물쇠로 끈다.
        // 자동 점검에는 이벤트를 나르는 앱이 돌고 있지 않아, 단추 클릭은 --pin-test에서만 확인한다.
        if photos { click(w, lock) } else { pin.through = true }
        await wait()
        let badge = pin.badgeFrame
        check("단추로 클릭 통과 켜기", pin.through && badge == view.lockSpot.offsetBy(dx: place.minX, dy: place.minY), "\(badge.map { "\($0)" } ?? "없음")")
        check("클릭이 아래 창으로 지나감", hit(middle) != w.windowNumber, "")
        let spot = badge.map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero, b = NSApp.window(withWindowNumber: hit(spot))
        check("자물쇠는 누를 수 있음", b != nil && b !== w && b?.frame == badge, "")
        w.setFrameOrigin(CGPoint(x: place.minX + 40, y: place.minY - 30)); await wait(100)
        check("자물쇠가 이미지를 따라감", pin.badgeFrame == badge?.offsetBy(dx: 40, dy: -30), "")
        w.setFrameOrigin(place.origin); await wait(100)
        if let b { Capture.visibleWindows.insert(CGWindowID(b.windowNumber)); await shot("through"); Capture.visibleWindows.remove(CGWindowID(b.windowNumber)) }
        if photos, let b { click(b, CGPoint(x: 12, y: 12)) } else { pin.through = false }
        await wait()
        check("자물쇠로 클릭 통과 끄기", !pin.through && pin.badgeFrame == nil && hit(middle) == w.windowNumber, "")

        // 숨기기
        PinWindow.show(url, over: place.offsetBy(dx: 60, dy: -40))
        pin.opacity = 0.6; pin.through = true
        PinWindow.toggleAll(); await wait(500)
        check("모두 숨기기", PinWindow.allHidden && PinWindow.pins.allSatisfy { !$0.panel.isVisible } && pin.badgeFrame == nil && Capture.visibleWindows == menu, "")
        PinWindow.toggleAll(); await wait(500)
        check("다시 보이면 투명도와 클릭 통과 유지", PinWindow.pins.allSatisfy { $0.panel.isVisible } && abs(w.alphaValue - 0.6) < 0.01 && pin.through && pin.badgeFrame != nil && Capture.visibleWindows.count == menu.count + 2, "\(w.alphaValue)")
        PinWindow.toggleAll(); PinWindow.toggleAll(); await wait(500)
        check("빠르게 두 번 눌러도 보임", PinWindow.pins.allSatisfy { $0.panel.isVisible && !$0.hidden } && abs(w.alphaValue - 0.6) < 0.01, "\(w.alphaValue)")
        PinWindow.setThrough(true)
        check("모두 클릭 통과", PinWindow.allThrough, "")
        PinWindow.closeAll(); await wait(500)
        check("모두 고정 해제", PinWindow.count == 0 && !w.isVisible && Capture.visibleWindows == menu, "")
    }
}
