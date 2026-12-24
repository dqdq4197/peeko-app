import AppKit

enum PinTest {
    /// 화면에 실제로 띄워 확인한다. 마우스는 움직이지 않는다.
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("pin.png")
        try? Library.writePNG(image, to: url, scale: 2)
        let area = CGRect(x: 0, y: 0, width: 1600, height: 1000), center = CGRect(x: 640, y: 400, width: 320, height: 200), popup = CGRect(x: 670, y: 420, width: 260, height: 350)
        let moved = spot(area, center) { popup.contains($0) }
        check("가려진 자리를 피해 띄움", spot(area, center) { _ in false } == center && moved.map { !$0.intersects(popup) && area.contains($0) } == true && spot(area, center) { _ in true } == nil, "\(moved ?? .zero)")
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

    /// 그 자리에서 핀보다 위에 있는 다른 앱의 창. 마우스를 받지 않는 창은 세지 않는다.
    @MainActor private static func cover(_ p: CGPoint) -> String? {
        let n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
        guard n > 0, let id = CGWindowID(exactly: n), let i = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              (i[kCGWindowLayer as String] as? Int ?? 0) >= NSWindow.Level.floating.rawValue, i[kCGWindowOwnerPID as String] as? Int32 != getpid() else { return nil }
        return i[kCGWindowOwnerName as String] as? String ?? "이름 없는 창"
    }
    /// 가려지지 않는 자리. 가운데에서 가까운 곳부터 찾는다.
    private static func spot(_ area: CGRect, _ center: CGRect, covered: (CGPoint) -> Bool) -> CGRect? {
        var all = [center]
        for x in stride(from: (area.minX + 70).rounded(), through: area.maxX - center.width - 70, by: 60) { for y in stride(from: (area.minY + 50).rounded(), through: area.maxY - center.height - 50, by: 50) { all.append(CGRect(origin: CGPoint(x: x, y: y), size: center.size)) } }
        func far(_ r: CGRect) -> CGFloat { hypot(r.midX - center.midX, r.midY - center.midY) }
        return all.sorted { far($0) < far($1) }.first { r in
            // 점검하면서 조금씩 옮기므로 둘레까지 본다.
            let r = r.insetBy(dx: -60, dy: -40)
            return !(0...6).contains { i in (0...6).contains { j in covered(CGPoint(x: r.minX + r.width * CGFloat(i) / 6, y: r.minY + r.height * CGFloat(j) / 6)) } }
        }
    }

    @MainActor private static func body(_ url: URL, dir: URL, photos: Bool = false, check: (String, Bool, String) -> Void) async {
        // 앱이 창을 하나도 띄우기 전에는 어디를 물어도 창이 없다고 나온다. 화면 밖에 작은 창을 띄워 둔다.
        let first = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false; first.orderFrontRegardless(); defer { first.close() }
        try? await Task.sleep(for: .milliseconds(200))
        // 확인 창처럼 핀보다 위에 놓이는 창이 있으면 비켜서 띄운다. 빈 자리가 없으면 가운데에 띄우고, 가려진 것은 건너뛴다.
        let area = NSScreen.screens[0].visibleFrame, f = NSScreen.screens[0].frame, center = CGRect(x: (f.midX - 160).rounded(), y: (f.midY - 100).rounded(), width: 320, height: 200)
        let free = ProcessInfo.processInfo.environment["PEEKO_PIN_CENTER"] == nil ? spot(area, center) { cover($0) != nil } : nil, place = free ?? center
        func wait(_ ms: Int = 350) async { try? await Task.sleep(for: .milliseconds(ms)) }
        /// 그 자리를 누르면 마우스를 받을 창
        func hit(_ p: CGPoint) -> Int { NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) }
        /// 다른 창에 가려져 있으면 앱이 틀린 것이 아니라 확인할 수 없는 것이다.
        func seen(_ name: String, at p: CGPoint, _ ok: Bool) {
            if let c = cover(p) { print("SKIP  \(name)  다른 창에 가려져 확인하지 못함 (\(c))") } else { check(name, ok, "") }
        }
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
        seen("고정한 이미지가 마우스를 받음", at: middle, hit(middle) == w.windowNumber)
        view.setHover(true); await wait()
        await shot("hover")

        // 단추로 켜고, 같은 자리의 자물쇠로 끈다.
        // 자동 점검에는 이벤트를 나르는 앱이 돌고 있지 않아, 단추 클릭은 --pin-test에서만 확인한다.
        if photos { click(w, lock) } else { pin.through = true }
        await wait()
        let badge = pin.badgeFrame
        check("단추로 클릭 통과 켜기", pin.through && badge == view.lockSpot.offsetBy(dx: place.minX, dy: place.minY), "\(badge.map { "\($0)" } ?? "없음")")
        seen("클릭이 아래 창으로 지나감", at: middle, hit(middle) != w.windowNumber)
        let spot = badge.map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero, b = NSApp.window(withWindowNumber: hit(spot))
        seen("자물쇠는 누를 수 있음", at: spot, b != nil && b !== w && b?.frame == badge)
        w.setFrameOrigin(CGPoint(x: place.minX + 40, y: place.minY - 30)); await wait(100)
        check("자물쇠가 이미지를 따라감", pin.badgeFrame == badge?.offsetBy(dx: 40, dy: -30), "")
        w.setFrameOrigin(place.origin); await wait(100)
        if let b { Capture.visibleWindows.insert(CGWindowID(b.windowNumber)); await shot("through"); Capture.visibleWindows.remove(CGWindowID(b.windowNumber)) }
        if photos, let b { click(b, CGPoint(x: 12, y: 12)) } else { pin.through = false }
        await wait()
        check("자물쇠로 클릭 통과 끄기", !pin.through && pin.badgeFrame == nil, "")
        seen("끄면 다시 마우스를 받음", at: middle, hit(middle) == w.windowNumber)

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
