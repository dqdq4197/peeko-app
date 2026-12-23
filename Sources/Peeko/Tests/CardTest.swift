import AppKit
import ScreenCaptureKit

/// 카드를 화면 밖 창에 놓고 실제 이벤트 경로로 조작한다.
@MainActor
enum CardTest {
    /// 연결된 모든 화면에 실제 카드를 띄우고, 활성 화면을 바꿔 따라가는지와 밀어서 닫히는지 본다. 결과: cards.txt
    static func screens(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        let c = CGContext(data: nil, width: 440, height: 292, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 440, height: 292))
        let urls = (0..<2).map { dir.appendingPathComponent("card\($0).png") }
        urls.forEach { try? Library.writePNG(c.makeImage()!, to: $0, scale: 2) }
        let q = QuickAccess.shared
        lines.append("INFO  지금 활성 화면 \(ActiveScreen.current()?.localizedName ?? "없음"), 화면 \(NSScreen.screens.count)개")
        guard let start = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
        var now = start
        q.active = { now }
        urls.forEach { q.show($0) }
        await wait(900)
        func placed(_ s: NSScreen) -> Bool { q.frames.count == 2 && q.frames.allSatisfy { s.visibleFrame.contains($0) && abs((q.corner == .left ? $0.minX - s.visibleFrame.minX : s.visibleFrame.maxX - $0.maxX) - q.side) < 1 } }
        check("카드가 마우스가 있는 화면에 나옴", placed(start), "\(q.frames)")
        let other: CardCorner = q.corner == .left ? .right : .left, saved = UserDefaults.standard.string(forKey: Pref.cardCorner)
        for c in [other, q.corner] {
            UserDefaults.standard.set(c.rawValue, forKey: Pref.cardCorner)
            q.cornerChanged(); await wait(1200)
            check("떠 있는 카드가 \(c.title)로 옮겨 감", q.corner == c && placed(start), "\(q.frames.map(\.origin)) 띄움 \(q.side)")
            q.cards[0].onSwipeEnd(.stash, .zero); await wait(600)
            let t = q.tabFrame ?? .zero, v = start.visibleFrame
            check("숨긴 카드 단추: \(c.title)", t.width > 0 && abs((c == .left ? t.minX - v.minX : v.maxX - t.maxX) - q.side) < 1, "\(t)")
            q.show(urls[0]); await wait(900)   // 이미 있는 카드를 부르면 다시 펼친다
            check("다시 펼치기: \(c.title)", placed(start) && q.tabFrame == nil, "")
        }
        if let saved { UserDefaults.standard.set(saved, forKey: Pref.cardCorner) } else { UserDefaults.standard.removeObject(forKey: Pref.cardCorner) }
        for next in NSScreen.screens.filter({ $0 != start }) + [start] {
            now = next
            let here = q.screen == next   // 모니터가 하나면 옮길 곳이 없다
            q.cards[0].setHover(true); q.follow(); let stay = here || q.screen != next
            q.cards[0].setHover(false); q.follow()
            var stray = 0
            for _ in 0..<60 {   // 화면 사이를 가로지르며 보이지 않는지
                await wait(16)
                stray += q.frames.filter { f in !NSScreen.screens.contains { $0.frame.insetBy(dx: -120, dy: -120).contains(f) } }.count
            }
            check("활성 화면으로 이동: \(next.localizedName)", stay && placed(next) && stray == 0, "\(q.frames.map(\.origin))")
        }
        for s in NSScreen.screens {
            now = s; q.follow(); await wait(900)
            if q.frames.count < 2 { urls.forEach { q.show($0) }; await wait(900); if q.screen != s { now = start; q.follow(); now = s; q.follow(); await wait(900) } }
            guard let card = q.cards.last, let w = card.window else { check("밀어서 닫기: \(s.localizedName)", false, "카드 없음"); continue }
            var at = CGPoint(x: w.frame.midX, y: w.frame.midY), t: TimeInterval = 100, dragged = false
            card.pointer = { _ in at }; card.startDrag = { _ in dragged = true }
            func send(_ type: NSEvent.EventType) {
                t += 0.016
                let e = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: t, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type { case .leftMouseDown: card.mouseDown(with: e); case .leftMouseUp: card.mouseUp(with: e); default: card.mouseDragged(with: e) }
            }
            send(.leftMouseDown)
            var crossed = false
            func past() -> Bool { q.corner == .left ? w.frame.midX < s.frame.minX : w.frame.midX > s.frame.maxX }
            for _ in 0..<12 { at.x += q.corner.way * 10; send(.leftMouseDragged); await wait(16); if past() { crossed = NSScreen.screens.contains { $0 != s && $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) } } }
            send(.leftMouseUp)
            for _ in 0..<40 { await wait(16); if w.isVisible, past() { crossed = crossed || NSScreen.screens.contains { $0 != s && $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) } } }
            check("밀어서 닫기: \(s.localizedName)", !dragged && q.cards.count == 1 && !crossed, "파일 끌기 \(dragged), 옆 화면에 보임 \(crossed)")
        }
        // 실제 창을 화면마다 앞에 띄워, 정해 준 값이 아니라 진짜 활성 화면을 따라가는지 본다.
        if q.cards.isEmpty { q.show(urls[0]); await wait(900) }
        q.active = { ActiveScreen.current() }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        for s in NSScreen.screens.reversed() + NSScreen.screens {
            w.setFrameOrigin(CGPoint(x: s.frame.midX - 150, y: s.frame.midY - 100))
            NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
            await wait(2000)   // 같은 앱 안의 이동은 1초마다 확인한다
            check("실제 창을 따라 이동: \(s.localizedName)", ActiveScreen.current() == s && q.screen == s && q.frames.allSatisfy { s.visibleFrame.contains($0) }, "\(q.frames.map(\.origin))")
        }
        w.close()
        q.cards.forEach { $0.onClose() }
        await wait(700)
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("cards.txt"), atomically: true, encoding: .utf8)
    }

    /// 밝은 배경과 어두운 배경에 실제로 띄워 테두리와 그림자를 찍는다: open build/Peeko.app --args --card-test <폴더>
    static func look(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let screen = NSScreen.main else { return }
        let f = screen.visibleFrame, area = CGRect(x: f.midX - 540, y: f.midY - 130, width: 1080, height: 260)
        var panels: [KeyPanel] = []
        for (n, gray) in [0.97, 0.13].enumerated() {
            let half = CGRect(x: area.minX + CGFloat(n) * 540, y: area.minY, width: 540, height: 260)
            let back = KeyPanel.overlay(frame: half, level: .floating)
            back.backgroundColor = NSColor(white: gray, alpha: 1)
            back.orderFrontRegardless(); panels.append(back)
            for (m, shade) in [0.98, 0.16].enumerated() {
                let picture = NSImage(size: CGSize(width: 440, height: 292), flipped: false) { r in
                    NSColor(white: shade, alpha: 1).setFill(); r.fill()
                    NSColor.systemPink.setFill(); CGRect(x: 60, y: 90, width: 180, height: 110).fill()
                    return true
                }
                let card = CardView(url: dir, thumbnail: picture, hint: "", corner: [], bar: [])
                let p = KeyPanel.overlay(frame: CGRect(x: half.minX + 33 + CGFloat(m) * 253, y: half.minY + 57, width: 220, height: 146), level: .floating)
                CardView.softShadow(p)
                p.contentView = card
                p.orderFrontRegardless(); panels.append(p)
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        // 창을 골라 찍으면 그림자가 빠져서 화면 그대로 찍는다. 우리 바탕이 찍는 곳을 모두 덮는다.
        let top = NSScreen.screens[0].frame.maxY
        if #available(macOS 15.2, *), let i = try? await SCScreenshotManager.captureImage(in: CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)) {
            try? Library.writePNG(i, to: dir.appendingPathComponent("cards.png"), scale: 2)
        }
        panels.forEach { $0.close() }
    }
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        _ = NSApplication.shared
        var log: [String] = []
        func action(_ t: String, _ s: String) -> CardView.Action { .init(title: t, symbol: s) { log.append(t) } }
        let card = CardView(url: dir.appendingPathComponent("annotated.png"), thumbnail: NSImage(cgImage: image, size: .zero),
                            hint: "더블클릭해서 편집", corner: [action("닫기", "xmark"), action("고정", "pin.fill")],
                            bar: [action("편집", "pencil"), action("복사", "doc.on.doc.fill"),
                                  action("저장", "square.and.arrow.down.fill"), action("텍스트", "text.viewfinder")])
        card.onOpen = { log.append("open") }
        card.onClose = { log.append("close") }
        card.onPreview = { log.append("preview") }
        card.onSwipeEnd = { r, _ in log.append("\(r)") }
        card.pointer = { $0.locationInWindow }
        card.startDrag = { _ in log.append("drag") }
        let panel = KeyPanel.overlay(frame: CGRect(x: -9000, y: -9000, width: 220, height: 146), level: .normal)
        CardView.softShadow(panel)
        panel.contentView = card
        panel.orderFrontRegardless()
        let names: [NSAppearance.Name] = [.aqua, .darkAqua], before = NSApp.appearance
        let follows = names.allSatisfy { n in
            NSApp.appearance = NSAppearance(named: n)
            return card.buttons.allSatisfy { $0.effectiveAppearance.bestMatch(from: names) == n } && panel.effectiveAppearance.bestMatch(from: names) == .aqua
        }
        NSApp.appearance = before
        check("카드 버튼은 시스템 모양, 그림자는 밝은 모양", follows, "")

        var clock: TimeInterval = 100
        func send(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) {
            clock += 0.016
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: clock, windowNumber: panel.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
        }
        func click(_ p: CGPoint, _ clicks: Int = 1) { send(.leftMouseDown, p, clicks); send(.leftMouseUp, p, clicks) }
        func take() -> [String] { defer { log = [] }; return log }
        let middle = CGPoint(x: 110, y: 73)

        click(middle)
        check("카드 한 번 클릭은 열지 않음", take() == [], "")
        click(middle); click(middle, 2)
        check("카드 더블클릭으로 편집", take() == ["open"], "")
        card.setHover(true)
        click(middle); click(middle, 2)
        check("버튼이 보일 때도 더블클릭 편집", take() == ["open"], "")

        let copy = card.buttons.first { $0.name == "복사" }!
        let spot = CGPoint(x: copy.frame.midX, y: copy.frame.midY)
        check("버튼 위치 판정", card.hitTest(spot) === copy, "")
        copy.performClick(nil)
        check("카드 버튼 실행", take() == ["복사"], "")
        try? await Task.sleep(for: .milliseconds(300))
        if let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds), let c = NSGraphicsContext(bitmapImageRep: rep) {
            card.layer?.render(in: c.cgContext)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("card.png"))
        }
        func gray(_ mode: NSAppearance.Name) -> CGFloat {
            NSApp.appearance = NSAppearance(named: mode)
            return copy.layer?.backgroundColor?.components?.first ?? -1
        }
        let light = gray(.aqua), dark = gray(.darkAqua)
        NSApp.appearance = before
        check("카드 버튼 다크 모드", light > 0.9 && dark < 0.3, "\(light) / \(dark)")
        card.setHover(false)
        check("숨은 버튼은 눌리지 않음", card.hitTest(spot) === card, "")

        send(.leftMouseDown, middle); send(.leftMouseDragged, CGPoint(x: 112, y: 73))
        send(.leftMouseDragged, CGPoint(x: 130, y: 80)); send(.leftMouseUp, CGPoint(x: 130, y: 80), 2)
        check("끌면 파일 드래그", take() == ["drag"], "")
        card.dragEnded(delivered: true, keep: false); card.dragEnded(delivered: true, keep: true); card.dragEnded(delivered: false, keep: false)
        check("놓으면 닫고 ⌥는 유지", take() == ["close"], "")

        func swipe(_ dx: Int, _ dy: Int, every gap: Double = 0.016) {
            for (i, phase) in [1, 2, 2, 4].enumerated() {   // began, changed, changed, ended
                let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(i < 3 ? dy : 0), wheel2: Int32(i < 3 ? dx : 0), wheel3: 0)!
                e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
                clock += gap
                e.timestamp = CGEventTimestamp(clock * 1_000_000_000)
                let n = NSEvent(cgEvent: e)!
                let sign = n.isDirectionInvertedFromDevice ? 1 : -1
                if sign < 0 { e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(i < 3 ? -dy : 0))
                              e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(i < 3 ? -dx : 0)) }
                card.scrollWheel(with: NSEvent(cgEvent: e)!)
            }
        }
        swipe(-30, 0, every: 0.1); swipe(-5, 0); swipe(0, 30); swipe(30, 0)
        let swipes = take()
        check("밀어서 치우기와 숨기기", swipes == ["dismiss", "none", "stash", "none"], "\(swipes)")
        swipe(-12, 0); swipe(-12, 0, every: 0.1)
        let flicks = take()
        check("짧게 튕겨도 치우기", flicks == ["dismiss", "none"], "\(flicks)")

        func push(_ points: [CGPoint]) {
            send(.leftMouseDown, middle); points.forEach { send(.leftMouseDragged, $0) }; send(.leftMouseUp, points.last!)
        }
        push([CGPoint(x: 90, y: 73), CGPoint(x: 50, y: 74), CGPoint(x: 10, y: 74)])
        push([CGPoint(x: 90, y: 73), CGPoint(x: 100, y: 150)])
        card.outerEdge = { 0 }
        push([CGPoint(x: 90, y: 73), CGPoint(x: 10, y: 74)])
        push([CGPoint(x: 90, y: 73), CGPoint(x: -100, y: 74)])
        card.outerEdge = { nil }
        let pushes = take()
        check("마우스로 밀어 치우기", pushes == ["dismiss", "none", "drag", "dismiss", "none", "drag"], "\(pushes)")

        // 오른쪽 구석에서는 모든 방향이 거울처럼 바뀐다.
        card.corner = { .right }
        swipe(30, 0, every: 0.1); swipe(12, 0); swipe(-30, 0); swipe(0, 30)
        let mirrored = take()
        push([CGPoint(x: 130, y: 73), CGPoint(x: 170, y: 74), CGPoint(x: 210, y: 74)])
        push([CGPoint(x: 90, y: 73), CGPoint(x: 50, y: 73)])
        push([CGPoint(x: 130, y: 73), CGPoint(x: 90, y: 73)])
        card.outerEdge = { 220 }
        push([CGPoint(x: 130, y: 73), CGPoint(x: 210, y: 74)])
        push([CGPoint(x: 130, y: 73), CGPoint(x: 320, y: 74)])
        card.outerEdge = { nil }; card.corner = { .left }
        let right = take()
        check("오른쪽 카드는 오른쪽으로 밀어 치우기", mirrored == ["dismiss", "dismiss", "none", "stash"]
              && right == ["dismiss", "drag", "none", "drag", "dismiss", "none", "drag"], "\(mirrored) \(right)")

        // 스프링: 지나침이 작고, 도중에 목표가 바뀌어도 속도가 이어진다.
        var spring = Spring(value: 0, target: 100), peak: CGFloat = 0, frames = 0
        while !spring.settled, frames < 400 { spring.step(1.0 / 120); peak = max(peak, spring.value); frames += 1 }
        check("스프링 멈춤", frames < 120 && peak < 104, "\(frames)프레임, 최대 \(Int(peak))")
        spring = Spring(value: 0, target: 100)
        for _ in 0..<12 { spring.step(1.0 / 120) }
        let v = spring.velocity
        spring.target = 160; spring.step(1.0 / 120)
        check("스프링 속도 이어짐", spring.velocity >= v * 0.7 && spring.velocity > 0, "\(Int(v))→\(Int(spring.velocity))")

        func key(_ code: UInt16) {
            card.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!)
        }
        key(49); key(36); key(53)
        check("카드 키보드", take() == ["preview", "open", "close"], "")
        panel.close()
    }
}
