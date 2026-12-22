import AppKit
import ScreenCaptureKit

/// 카드를 화면 밖 창에 놓고 실제 이벤트 경로로 조작한다.
@MainActor
enum CardTest {
    /// 밝은 배경과 어두운 배경에 실제로 띄워 테두리와 그림자를 찍는다: open build/Softshot.app --args --card-test <폴더>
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
        card.canPushLeft = { false }
        push([CGPoint(x: 90, y: 73), CGPoint(x: 10, y: 74)])
        let pushes = take()
        check("마우스로 밀어 치우기", pushes == ["dismiss", "none", "drag", "drag"], "\(pushes)")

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
