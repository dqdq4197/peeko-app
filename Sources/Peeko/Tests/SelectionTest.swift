@testable import PeekoCore
import AppKit
import Carbon.HIToolbox

/// 영역 계산과 선택 화면을 화면 밖 창에서 조작한다.
@MainActor
enum SelectionTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let b = CGRect(x: 0, y: 0, width: 1000, height: 600), r = CGRect(x: 100, y: 100, width: 320, height: 180)
        let wide: CGFloat = 16.0 / 9
        func fits(_ q: CGRect, _ ratio: CGFloat) -> Bool { b.contains(q) && abs(q.width / q.height - ratio) < 0.03 }

        // 어떤 방향으로 끌어도 비율과 화면 안쪽을 지킨다.
        var ok = true
        for a in [CGPoint(x: 500, y: 300), CGPoint(x: 5, y: 590), CGPoint(x: 900, y: 40)] {
            for p in [CGPoint(x: 990, y: 595), CGPoint(x: 2, y: 3), CGPoint(x: 990, y: 3), CGPoint(x: 2, y: 595)] {
                let q = AreaMath.rect(from: a, to: p, ratio: wide, in: b)
                if q.width > 40, !fits(q, wide) { ok = false }
                if !b.contains(q) { ok = false }
            }
        }
        check("비율 고정 그리기", ok, "")
        ok = true
        for x in -1...1 { for y in -1...1 where x != 0 || y != 0 {
            let q = AreaMath.resize(r, .init(x: x, y: y), to: CGPoint(x: x < 0 ? 40 : 700, y: y < 0 ? 40 : 500), ratio: wide, in: b)
            if !fits(q, wide) || q.width <= r.width { ok = false }
        } }
        check("비율 고정 크기 조절", ok, "")
        check("변 하나만 조절", AreaMath.resize(r, .init(x: 1, y: 0), to: CGPoint(x: 500, y: 9), ratio: nil, in: b)
              == CGRect(x: 100, y: 100, width: 400, height: 180), "")
        check("화면 밖으로 못 나감", AreaMath.move(r, by: CGPoint(x: 5000, y: -5000), in: b).origin == CGPoint(x: 680, y: 0), "")

        // 2배 화면의 네 귀퉁이를 다른 색으로 칠하고 돋보기가 읽은 색을 본다.
        let q = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let paint: [(CGPoint, CGColor)] = [(CGPoint(x: 0, y: 0), CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), (CGPoint(x: 200, y: 0), CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)),
                                          (CGPoint(x: 0, y: 100), CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)), (CGPoint(x: 200, y: 100), CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1))]
        for (o, c) in paint { q.setFillColor(c); q.fill(CGRect(origin: o, size: CGSize(width: 200, height: 100))) }
        let loupe = LoupeLayer(image: q.makeImage()!), area = CGRect(x: 0, y: 0, width: 200, height: 100)
        let colors = [CGPoint(x: 0, y: 0), CGPoint(x: 199, y: 1), CGPoint(x: 1, y: 99), CGPoint(x: 101, y: 51)].map { loupe.look(at: $0, in: area); return loupe.color }
        check("돋보기 색과 위치", colors == ["#FF0000", "#00FF00", "#0000FF", "#FFFF00"], "\(colors)")

        guard let screen = NSScreen.main else { return }
        // 아래 자리들은 큰 화면을 전제한다. GitHub의 Mac처럼 작은 화면에서도 같은 크기로 본다.
        let place = CGRect(origin: screen.frame.origin, size: CGSize(width: max(1440, screen.frame.width), height: max(920, screen.frame.height)))
        func make(_ mode: SelectionOverlay.Mode, _ windows: [(id: CGWindowID, frame: CGRect)] = []) -> (KeyPanel, SelectionView, () -> SelectionResult?) {
            let v = SelectionView(screen: screen, image: image, mode: mode, windows: windows, hint: "점검", place: place)
            let p = KeyPanel.overlay(frame: CGRect(origin: CGPoint(x: -20000, y: -20000), size: place.size), level: .normal)
            p.contentView = v
            p.orderFrontRegardless()
            var result: SelectionResult?
            v.onFinish = { result = $0 }
            return (p, v, { result })
        }
        func send(_ p: KeyPanel, _ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ f: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            p.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: f, timestamp: 0, windowNumber: p.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
        }
        func key(_ v: SelectionView, _ code: UInt16, _ f: NSEvent.ModifierFlags = [], up: Bool = false) {
            let e = NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil,
                                     characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!
            if up { v.keyUp(with: e) } else { v.keyDown(with: e) }
        }

        // 바로 캡처: 드래그 중 Space로 옮기고 Shift로 정사각형, 놓으면 끝난다.
        let (p1, v1, r1) = make(.area)
        send(p1, .leftMouseDown, 200, 200); send(p1, .leftMouseDragged, 300, 260)
        key(v1, 49); send(p1, .leftMouseDragged, 350, 280); key(v1, 49, up: true)
        check("Space로 옮기기", v1.selection == CGRect(x: 250, y: 220, width: 100, height: 60), "\(v1.selection)")
        send(p1, .leftMouseDragged, 370, 300, .shift)
        check("Shift 정사각형 선택", v1.selection == CGRect(x: 250, y: 220, width: 120, height: 120), "\(v1.selection)")
        send(p1, .leftMouseUp, 370, 300)
        if case let .area(rect, _, shot)? = r1() {
            let sx = CGFloat(image.width) / place.width
            check("놓으면 바로 캡처", rect.size == CGSize(width: 120, height: 120) && abs(CGFloat(shot.width) - 120 * sx) <= 2, "\(shot.width)px")
        } else { check("놓으면 바로 캡처", false, "") }
        p1.close()
        memory(screen: screen, check: check)
        await twoScreens(image: image, screen: screen, dir: dir, check: check)

        // 조절 모드
        let (p2, v2, r2) = make(.adjust)
        send(p2, .leftMouseDown, 300, 400); send(p2, .leftMouseDragged, 700, 700); send(p2, .leftMouseUp, 700, 700)
        check("조절 모드는 놓아도 유지", r2() == nil && v2.selection == CGRect(x: 300, y: 400, width: 400, height: 300), "")
        send(p2, .leftMouseDown, 700, 700); send(p2, .leftMouseDragged, 740, 720); send(p2, .leftMouseUp, 740, 720)
        send(p2, .leftMouseDown, 500, 500); send(p2, .leftMouseDragged, 510, 490); send(p2, .leftMouseUp, 510, 490)
        check("손잡이와 이동", v2.selection == CGRect(x: 310, y: 390, width: 440, height: 320), "\(v2.selection)")
        key(v2, 124); key(v2, 126, .shift); key(v2, 124, .option)
        check("화살표 키", v2.selection == CGRect(x: 311, y: 400, width: 441, height: 320), "\(v2.selection)")
        v2.options.ratioIndex = 3
        check("비율 버튼", abs(v2.selection.width / v2.selection.height - wide) < 0.02, "\(v2.selection.size)")
        v2.options.delay = 5
        send(p2, .mouseMoved, v2.selection.maxX, v2.selection.maxY)
        v2.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: v2.selection.maxX + 30, y: v2.selection.maxY + 10), modifierFlags: [],
            timestamp: 0, windowNumber: p2.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        let start = Date()
        for i in 0..<200 {
            v2.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: v2.selection.maxX + 30 + CGFloat(i % 9), y: v2.selection.maxY + 10),
                modifierFlags: [], timestamp: 0, windowNumber: p2.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        let cost = Date().timeIntervalSince(start) / 200 * 1000
        check("돋보기 갱신 속도", cost < SelfTest.slack(4), String(format: "%.2fms", cost))
        await Moment.pass(150)
        snapshot(v2, dir.appendingPathComponent("adjust.png"))
        send(p2, .leftMouseDown, v2.selection.midX, v2.selection.midY, clicks: 2)
        if case let .adjusted(action, rect, _, _, delay)? = r2() {
            check("더블클릭 캡처와 타이머 전달", action == .capture && delay == 5 && rect.width == v2.selection.width, "")
        } else { check("더블클릭 캡처와 타이머 전달", false, "") }
        p2.close()

        // 창 위에 올리면 밝히고, 클릭하면 고른다. 드래그는 그대로 영역이다.
        let g = screen.frame.origin, front = CGRect(x: 300, y: 300, width: 500, height: 350), behind = CGRect(x: 150, y: 200, width: 900, height: 600)
        let wins: [(id: CGWindowID, frame: CGRect)] = [(7, front.offsetBy(dx: g.x, dy: g.y)), (8, behind.offsetBy(dx: g.x, dy: g.y))]
        func hoverMove(_ p: KeyPanel, _ v: SelectionView, _ x: CGFloat, _ y: CGFloat) {
            v.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: p.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        func flags(_ v: SelectionView, _ f: NSEvent.ModifierFlags) {
            v.flagsChanged(with: NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!)
        }
        let (p4, v4, r4) = make(.area, wins)
        v4.takesWindow = true
        hoverMove(p4, v4, 400, 400); let one = v4.lit
        hoverMove(p4, v4, 200, 250); let two = v4.lit
        hoverMove(p4, v4, 20, 20)
        check("마우스 아래 창 강조", one == front && two == behind && v4.lit == nil, "")
        hoverMove(p4, v4, 520, 420)
        await Moment.pass(300)
        snapshot(v4, dir.appendingPathComponent("aim.png"))
        flags(v4, .command); let shown = v4.guides
        snapshot(v4, dir.appendingPathComponent("aim-guides.png"))
        flags(v4, [])
        check("⌘를 누른 동안만 긴 줄", shown && !v4.guides, "")
        send(p4, .leftMouseDown, 20, 20); send(p4, .leftMouseUp, 20, 20)
        let empty = r4() == nil
        send(p4, .leftMouseDown, 400, 400); send(p4, .leftMouseDragged, 402, 401); let kept4 = v4.lit == front; send(p4, .leftMouseUp, 402, 401)
        if case let .window(id, _)? = r4() { check("클릭하면 창 캡처", empty && kept4 && id == 7, "") } else { check("클릭하면 창 캡처", false, "\(String(describing: r4()))") }
        p4.close()
        let (p5, v5, r5) = make(.area, wins)
        send(p5, .leftMouseDown, 400, 400); send(p5, .leftMouseDragged, 460, 450)
        let off = v5.lit == nil
        send(p5, .leftMouseUp, 460, 450)
        if case let .area(rect, _, _)? = r5() { check("창 위에서 드래그하면 영역", off && rect.size == CGSize(width: 60, height: 50), "") } else { check("창 위에서 드래그하면 영역", false, "") }
        p5.close()
        let (p6, _, r6) = make(.area, wins)
        send(p6, .leftMouseDown, 400, 400); send(p6, .leftMouseUp, 400, 400)
        if case let .area(rect, _, _)? = r6() { check("스크롤, 텍스트는 창 자리를 고름", rect == wins[0].frame, "") } else { check("스크롤, 텍스트는 창 자리를 고름", false, "") }
        p6.close()
        // ⌃를 누른 채 찍으면 클립보드에만. 창 이벤트로 보내 ⌃클릭이 오른쪽 클릭으로 바뀌지 않는지도 본다.
        let (c1, w1, s1) = make(.area, wins)
        w1.takesWindow = true
        send(c1, .leftMouseDown, 400, 400, .control); send(c1, .leftMouseDragged, 460, 450, .control)
        let byDrag = w1.copies; snapshot(w1, dir.appendingPathComponent("copy-only.png"))
        send(c1, .leftMouseUp, 460, 450, .control)
        if case .area? = s1() { check("⌃ 드래그는 복사만", byDrag && w1.copies, "") } else { check("⌃ 드래그는 복사만", false, "\(String(describing: s1()))") }
        c1.close()
        let (c2, w2, s2) = make(.area, wins)
        w2.takesWindow = true
        hoverMove(c2, w2, 400, 400); flags(w2, .control); let lit = w2.copies
        snapshot(w2, dir.appendingPathComponent("copy-only-hint.png"))
        flags(w2, []); let off2 = !w2.copies
        send(c2, .leftMouseDown, 400, 400, .control); send(c2, .leftMouseUp, 400, 400, .control)
        if case .window? = s2() { check("⌃ 클릭은 창을 복사만", lit && off2 && w2.copies, "") } else { check("⌃ 클릭은 창을 복사만", false, "\(String(describing: s2()))") }
        c2.close()
        let (c3, w3, s3) = make(.area, wins)
        w3.takesWindow = true
        send(c3, .leftMouseDown, 400, 400, .control); send(c3, .leftMouseDragged, 460, 450, .control); send(c3, .leftMouseUp, 460, 450)
        check("놓기 전에 ⌃를 떼면 평소대로", s3() != nil && !w3.copies, "")
        c3.close()
        let (c4, w4, s4) = make(.area, wins)
        send(c4, .leftMouseDown, 400, 400, .control); send(c4, .leftMouseUp, 400, 400, .control)
        check("스크롤, 텍스트에는 복사만이 없음", s4() != nil && !w4.copies, "")
        c4.close()
        let (c5, w5, s5) = make(.adjust, wins)
        send(c5, .leftMouseDown, 400, 400); send(c5, .leftMouseUp, 400, 400)
        flags(w5, .control)
        await Moment.pass(150)
        snapshot(w5, dir.appendingPathComponent("copy-only-adjust.png"))
        if let bar = w5.bar {   // 막대의 캡처 단추도 ⌃를 누른 채 눌린다.
            for x in stride(from: bar.frame.minX + 24, to: bar.frame.midX, by: 12) where s5() == nil {
                let y = bar.frame.minY + bar.frame.height * 0.28
                send(c5, .leftMouseDown, x, y, .control); send(c5, .leftMouseUp, x, y, .control)
                await Moment.pass(15)
            }
        }
        check("조절 막대의 단추도 ⌃를 누른 채 눌림", s5() != nil && w5.copies, "\(String(describing: s5()).prefix(60))")
        c5.close()
        let board = NSPasteboard.withUniqueName()
        try? Library.copyImage(image, scale: 2, to: board)
        let got = board.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
        check("클립보드에 이미지만", got?.pixelsWide == image.width && abs((got?.size.width ?? 0) - CGFloat(image.width) / 2) < 1 && board.string(forType: .fileURL) == nil, "\(board.types?.map(\.rawValue) ?? [])")
        board.releaseGlobally()
        let (p7, v7, r7) = make(.adjust, wins)
        send(p7, .leftMouseDown, 400, 400); send(p7, .leftMouseUp, 400, 400); let picked = v7.selection
        send(p7, .leftMouseDown, 200, 250); send(p7, .leftMouseUp, 200, 250); let cleared = v7.selection.isEmpty
        send(p7, .leftMouseDown, 200, 250); send(p7, .leftMouseUp, 200, 250)
        check("조절 모드: 클릭으로 창에 맞추고, 바깥 클릭은 먼저 지우기", picked == front && cleared && v7.selection == behind && r7() == nil, "")
        p7.close()

        // 녹화 막대
        let sized = AreaMath.sized(r, width: 5000, height: nil, ratio: nil, in: b), wideSized = AreaMath.sized(r, width: nil, height: 270, ratio: wide, in: b)
        check("숫자로 크기 바꾸기", sized == CGRect(x: 0, y: 100, width: 1000, height: 180) && wideSized.height == 270 && fits(wideSized, wide), "\(wideSized)")
        let suite = "peeko.test.\(getpid())", store = UserDefaults.box(suite)
        defer { store.removePersistentDomain(forName: suite) }
        let m = RecordBarModel(defaults: store, microphones: [Microphone(id: "usb", name: "USB 마이크")])
        m.microphone = "usb"; m.systemAudio = true; m.pointer = PointerStyle(mode: .always, shape: .ring, tint: .pink, size: .large); m.keys = .all; m.countdown = 5
        let o = RecordOptions.load(store)
        check("막대 설정이 녹화에 전달", o.microphone == "usb" && o.systemAudio && o.pointer == m.pointer && o.pointer.tint == .pink && o.pointer.mode == .always && o.keys == .all && o.countdown == 5 && !o.dim && !o.gif, "")
        let unplugged = RecordBarModel(defaults: store, microphones: []).microphone
        m.microphone = nil
        check("빠진 마이크와 끄기", unplugged == "" && RecordOptions.load(store).microphone == nil, "")

        let (p3, v3, r3) = make(.record)
        send(p3, .leftMouseDown, 300, 500); send(p3, .leftMouseDragged, 700, 800); send(p3, .leftMouseUp, 700, 800)
        check("녹화 영역은 놓아도 유지", r3() == nil && v3.bar?.isHidden == false && v3.recording.width == 400 && v3.recording.height == 300, "")
        v3.recording.onResize(500, nil)
        check("막대에서 너비 입력", v3.selection == CGRect(x: 250, y: 500, width: 500, height: 300) && v3.recording.width == 500, "\(v3.selection)")
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
        func tree(_ v: NSView) -> String { "\(type(of: v))[" + v.subviews.map(tree).joined(separator: ",") + "]" }
        await Moment.pass(150)   // SwiftUI가 입력 칸을 만들 시간
        let boxes = fields(v3.bar!)
        if let box = boxes.first, p3.makeFirstResponder(box), let editor = box.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText("620", replacementRange: editor.selectedRange())
            editor.insertNewline(nil)
            await Moment.pass(100)
        }
        check("숫자 칸에 입력하고 Return", boxes.count == 2 && v3.selection.width == 620 && p3.firstResponder === v3 && r3() == nil, boxes.count == 2 ? "\(v3.selection.width)" : tree(v3.bar!))
        v3.recording.onResize(500, nil)
        let closed = v3.bar!.frame
        func center(_ i: RecordBarModel.Item) -> CGPoint {
            let b = v3.bar!.frame, f = v3.recording.frames[i] ?? .zero
            return CGPoint(x: b.minX + f.midX, y: b.maxY - f.midY)
        }
        func move(_ p: CGPoint) {
            v3.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: p3.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        move(center(.pointer))
        let tip = v3.tipText
        snapshot(v3, dir.appendingPathComponent("record-bar-tip.png"))
        move(CGPoint(x: 5, y: 5))
        check("아이콘 이름표", tip?.hasPrefix("포인터 강조") == true && v3.tipText == nil, tip ?? "")
        var steady = true, inside = true
        func popupRect() -> CGRect { let h = v3.popup!.frame, f = v3.recording.popupFrame; return CGRect(x: h.minX + f.minX, y: h.maxY - f.maxY, width: f.width, height: f.height) }
        for (d, name) in [(RecordBarModel.Drawer.ratio, "ratio"), (.microphone, "mic"), (.pointer, "pointer"), (.keys, "keys"), (.more, "more")] {
            v3.recording.drawer = d
            await Moment.pass(450)
            if v3.bar!.frame != closed { steady = false }
            let r = popupRect()
            if r.height < 40 || r.minX < closed.minX || r.maxX > closed.maxX || !v3.bounds.contains(r) || r.intersects(closed) || v3.popup!.hitTest(CGPoint(x: r.midX, y: r.midY)) == nil { inside = false }
            snapshot(v3, dir.appendingPathComponent("record-bar-\(name).png"))
        }
        check("팝업을 열어도 막대는 그대로", steady && inside, "\(popupRect())")
        let before = v3.selection
        send(p3, .leftMouseDown, 60, 900); send(p3, .leftMouseUp, 60, 900)
        let outside = v3.recording.drawer == nil && v3.selection == before
        v3.recording.drawer = .keys
        key(v3, 53)
        check("바깥 클릭과 Esc는 팝업만 닫음", outside && v3.recording.drawer == nil && r3() == nil && v3.selection == before, "")
        v3.recording.onFull()
        let full = v3.selection == v3.bounds && v3.recording.isFull && v3.bounds.contains(v3.bar!.frame)
        check("전체 화면에서 틀이 잘리지 않음", v3.bounds.contains(v3.handleBounds) && v3.handleBounds.width > v3.bounds.width - 10, "\(v3.handleBounds)")
        v3.recording.drawer = .more
        await Moment.pass(450)
        check("전체 화면에서는 팝업이 위로", v3.bounds.contains(popupRect()) && popupRect().minY >= v3.bar!.frame.maxY, "\(popupRect())")
        snapshot(v3, dir.appendingPathComponent("record-bar-full.png"))
        v3.recording.drawer = nil
        v3.recording.onFull()
        check("전체 화면과 되돌리기", full && v3.selection == CGRect(x: 250, y: 500, width: 500, height: 300), "")
        v3.recording.onFull()
        send(p3, .leftMouseDown, 400, 700); send(p3, .leftMouseDragged, 600, 900); send(p3, .leftMouseUp, 600, 900)
        check("전체 화면에서 새로 그리기", v3.selection == CGRect(x: 400, y: 700, width: 200, height: 200), "\(v3.selection)")
        key(v3, 36, .option)
        if case let .adjusted(action, rect, _, _, _)? = r3() { check("⌥Return은 GIF 녹화", action == .recordGIF && rect.width == 200, "") } else { check("⌥Return은 GIF 녹화", false, "") }
        p3.close()

        async let done = Countdown.run(1, over: CGRect(x: -20000, y: -20000, width: 200, height: 200))
        let finished = await done
        async let stopped = Countdown.run(3, over: CGRect(x: -20000, y: -20000, width: 200, height: 200))
        await Moment.pass(200)
        let cancelled = Countdown.cancel()
        let result = await stopped
        check("타이머 완료와 취소", finished && cancelled && !result, "")
        async let escaped = Countdown.run(3, over: CGRect(x: -20000, y: -20000, width: 200, height: 200))
        await Moment.pass(200)
        let held = HotKeys.shared.escape != nil
        pressEscape()
        let began = Date(), kept = await escaped
        check("카운트다운 중 Esc로 취소", held && !kept && Date().timeIntervalSince(began) < 0.5 && HotKeys.shared.escape == nil, "")

                let whole = AreaMarks(b, limit: b), edge = AreaMarks(CGRect(x: 0, y: 200, width: 300, height: 200), limit: b)
        check("모서리 표시 자리", whole.panel == nil && edge.outline(gap: 5) == CGRect(x: 2, y: 195, width: 303, height: 210), "\(edge.outline(gap: 5))")
        whole.close(); edge.close()
    }

    /// 등록한 전역 Esc가 눌렸을 때 시스템이 보내는 이벤트를 그대로 보낸다.
    /// 보이는 선택 창에서 영역 하나를 끈다. 창은 여기서만 쥐어, 고른 뒤에 남는지 볼 때 걸리지 않게 한다.
    private static func drag(on screen: NSScreen) async -> Bool {
        var found: NSWindow?
        for _ in 0..<SelfTest.patient(50) where found == nil {
            await Moment.pass(100)
            found = NSApp.windows.first { $0.isVisible && $0.contentView is SelectionView && $0.frame == screen.frame }
        }
        guard let w = found else { return false }
        for (t, p) in [(NSEvent.EventType.leftMouseDown, CGPoint(x: 300, y: 300)), (.leftMouseDragged, CGPoint(x: 450, y: 400)), (.leftMouseDragged, CGPoint(x: 620, y: 500)), (.leftMouseUp, CGPoint(x: 620, y: 500))] {
            w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: .control, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        return true
    }
    /// 찍고 바로 편집, 고정, 저장을 실제 화면에서 끝까지 해 본다. 만든 파일은 지우고 설정은 되돌린다.
    static func next(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        let last = UserDefaults.standard.string(forKey: Pref.lastArea), areas = UserDefaults.standard.dictionary(forKey: Pref.lastAreas), board = NSPasteboard.general.changeCount
        let screen = NSScreen.main!, f = screen.frame
        for next in Actions.Next.allCases {
            let before = Set(NSApp.windows.map(\.windowNumber))
            async let made = Actions.pick(then: next)
            guard await drag(on: screen) else { check("선택 화면: \(next)", false, ""); NSApp.windows.compactMap { $0.contentView as? SelectionView }.forEach { $0.onFinish(nil) }; continue }
            let files = (try? await made) ?? []
            await Moment.pass(600)
            let fresh = NSApp.windows.filter { !before.contains($0.windowNumber) && $0.isVisible }, size = files.first.flatMap(Library.loadImage)
            let right = size.map { CGFloat($0.image.width) / $0.scale == 320 && CGFloat($0.image.height) / $0.scale == 200 } ?? false
            let place = CGRect(x: f.minX + 300, y: f.minY + 300, width: 320, height: 200)
            switch next {
            case .edit: check("찍고 바로 편집", right && files.count == 1 && fresh.contains { $0.title == files[0].lastPathComponent }, "\(files.map(\.lastPathComponent)), \(size?.image.width ?? 0) × \(size?.image.height ?? 0)")
            case .pin: check("찍은 자리에 고정", right && fresh.contains { $0.frame == place }, "\(files.map(\.lastPathComponent)), \(size?.image.width ?? 0) × \(size?.image.height ?? 0), \(fresh.map(\.frame))")
            case .save: check("데스크탑에 저장", right && files.count == 2 && FileManager.default.fileExists(atPath: files.last!.path), "\(files.map(\.lastPathComponent)), \(size?.image.width ?? 0) × \(size?.image.height ?? 0)")
            }
            for u in files { try? FileManager.default.removeItem(at: u) }
        }
        // 화면만 한 그림을 쥔 창이라 닫힌 뒤에 남으면 찍을 때마다 메모리가 쌓인다.
        var left = 1
        for _ in 0..<SelfTest.patient(30) where left > 0 { await Moment.pass(100); left = NSApp.windows.filter { $0.contentView is SelectionView }.count }
        check("고른 뒤에 선택 창을 놓아 줌", left == 0, "\(left)개")
        check("클립보드는 그대로", NSPasteboard.general.changeCount == board, "")
        if let last { UserDefaults.standard.set(last, forKey: Pref.lastArea) } else { UserDefaults.standard.removeObject(forKey: Pref.lastArea) }
        if let areas { UserDefaults.standard.set(areas, forKey: Pref.lastAreas) } else { UserDefaults.standard.removeObject(forKey: Pref.lastAreas) }
        UserDefaults.standard.synchronize()
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("next.txt"), atomically: true, encoding: .utf8)
    }
    static func pressEscape() { press(0) }
    static func pressReturn() { press(HotKeys.enterID) }
    private static func press(_ key: UInt32) {
        var event: EventRef?
        var id = EventHotKeyID(signature: 0x53465348, id: key)
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    private static func snapshot(_ v: NSView, _ url: URL) {
        let c = CGContext(data: nil, width: Int(v.bounds.width), height: Int(v.bounds.height), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        v.layer?.render(in: c)
        if let i = c.makeImage() { try? Library.writePNG(i, to: url, scale: 1) }
    }

    /// 모니터마다 마지막 영역을 따로 꺼내는지 본다. 실제 설정은 건드리지 않는다.
    private static func memory(screen: NSScreen, check: (String, Bool, String) -> Void) {
        let name = "area-test-\(getpid())", d = UserDefaults.box(name)
        defer { d.removePersistentDomain(forName: name) }
        let m = AreaMemory(key: "many", latest: "one", defaults: d)
        let left = AreaMemory.Place(id: "L", frame: CGRect(x: 0, y: 0, width: 1440, height: 900)), right = AreaMemory.Place(id: "R", frame: CGRect(x: 1440, y: 200, width: 800, height: 600))
        let a = CGRect(x: 100, y: 100, width: 320, height: 180), b = CGRect(x: 1500, y: 300, width: 400, height: 300)
        let none = m.recall(on: left) == nil
        d.set(NSStringFromRect(a), forKey: "one")
        check("예전 버전의 마지막 영역 이어받기", none && m.recall(on: left) == a && m.recall(on: right) == nil, "")
        m.save(a, on: left); let fresh = m.recall(on: right) == nil
        m.save(b, on: right)
        check("모니터마다 마지막 영역 따로 기억", fresh && m.recall(on: left) == a && m.recall(on: right) == b && d.string(forKey: "one") == NSStringFromRect(b), "")
        // 배치가 바뀌면 모니터를 따라가고, 해상도가 작아지면 안으로 들어온다.
        let moved = AreaMemory.Place(id: "R", frame: CGRect(x: -800, y: 0, width: 800, height: 600)), tiny = AreaMemory.Place(id: "R", frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let follows = m.recall(on: moved) == CGRect(x: -740, y: 100, width: 400, height: 300), inside = m.recall(on: tiny).map { tiny.frame.contains($0) && abs($0.width / $0.height - 4.0 / 3) < 0.03 } == true
        check("모니터 배치나 해상도가 바뀌어도 화면 안", follows && inside, "\(follows) \(inside)")
        check("모니터 고유 이름", screen.steadyID.count == 36 && screen.steadyID == screen.steadyID, "\(screen.steadyID.count)자")
    }

    /// 크기가 다른 두 모니터를 나란히 놓은 것으로 치고 영역을 끌어 넘긴다. 오른쪽 모니터는 더 작고 조금 위에 있다.
    private static func twoScreens(image: CGImage, screen: NSScreen, dir: URL, check: (String, Bool, String) -> Void) async {
        for mode in [SelectionOverlay.Mode.record, .adjust] {
            let name = mode == .record ? "녹화" : "조절"
            let places = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 200, width: 800, height: 600)]
            var results: [SelectionResult?] = []
            let made = places.map { place -> (KeyPanel, SelectionView) in
                let v = SelectionView(screen: screen, image: image, mode: mode, hint: "점검", place: place)
                let p = KeyPanel.overlay(frame: place.offsetBy(dx: -20000, dy: -20000), level: .normal)
                p.contentView = v; p.orderFrontRegardless()
                v.onFinish = { results.append($0) }
                return (p, v)
            }
            defer { made.forEach { $0.0.close() } }
            let a = made[0].1, b = made[1].1
            func send(_ i: Int, _ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {   // 좌표는 전체 화면 기준
                made[i].0.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x - places[i].minX, y: y - places[i].minY), modifierFlags: [], timestamp: 0,
                                                       windowNumber: made[i].0.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            func ratio(_ v: SelectionView) -> Int { mode == .record ? v.recording.ratioIndex : v.options.ratioIndex }
            a.preset(CGRect(x: 1000, y: 300, width: 320, height: 180))
            SelectionOverlay.link(zip(made, places).map { (view: $0.1, frame: $1) })
            if mode == .record { a.recording.ratioIndex = 3 } else { a.options.ratioIndex = 3; a.options.delay = 5 }

            // 왼쪽 화면의 이벤트만으로 오른쪽 화면까지 간다. 잡은 곳은 영역의 왼쪽에서 1/4, 가운데 높이다.
            send(0, .leftMouseDown, 1080, 390)
            send(0, .leftMouseDragged, 1430, 390); let held = a.selection == CGRect(x: 1120, y: 300, width: 320, height: 180) && b.selection.isEmpty
            send(0, .leftMouseDragged, 1445, 390); let edge = a.selection.isEmpty && b.selection == CGRect(x: 0, y: 100, width: 320, height: 180)
            send(0, .leftMouseDragged, 1840, 500); let inside = b.selection == CGRect(x: 320, y: 210, width: 320, height: 180) && b.bar?.isHidden == true
            check("\(name): 끌어서 다른 모니터로 넘기기", held && edge && inside, "\(held) \(edge) \(inside) \(b.selection)")
            send(0, .leftMouseUp, 1840, 500)
            let kept = ratio(b) == 3 && (mode == .record || b.options.delay == 5)
            check("\(name): 놓으면 그 화면에 막대", a.selection.isEmpty && a.bar?.isHidden == true && b.bar?.isHidden == false && kept && results.isEmpty, "비율 \(ratio(b))")
            await snap(b, dir.appendingPathComponent("two-\(mode == .record ? "record" : "adjust").png"))

            // 넘어간 화면에서 다시 잡아 되돌려 보낸다. 도중에 돌아와도 처음 크기 그대로다.
            send(1, .leftMouseDown, 1840, 500); send(1, .leftMouseDragged, 700, 450); let back = b.selection.isEmpty && a.selection.size == CGSize(width: 320, height: 180)
            send(1, .leftMouseDragged, 1840, 500); let again = a.selection.isEmpty && b.selection == CGRect(x: 320, y: 210, width: 320, height: 180)
            send(1, .leftMouseDragged, 700, 450); send(1, .leftMouseUp, 700, 450)
            check("\(name): 되돌려 보내기", back && again && b.selection.isEmpty && a.selection == CGRect(x: 620, y: 360, width: 320, height: 180), "\(a.selection)")

            // 작은 화면보다 큰 영역은 비율대로 줄고, 넘어갔다 돌아오면 원래 크기다. 어느 화면도 없는 곳에서는 있던 화면에 머문다.
            a.clear(); a.preset(CGRect(x: 100, y: 100, width: 1280, height: 720))
            send(0, .leftMouseDown, 740, 460); send(0, .leftMouseDragged, 1840, 500)
            let shrunk = b.selection == CGRect(x: 0, y: 75, width: 800, height: 450)
            send(0, .leftMouseDragged, 1840, 100); let stay = !b.selection.isEmpty && b.selection.minY == 0
            send(0, .leftMouseDragged, 740, 460); let whole = a.selection == CGRect(x: 100, y: 100, width: 1280, height: 720)
            send(0, .leftMouseUp, 740, 460)
            check("\(name): 작은 모니터에서는 줄어듦", shrunk && stay && whole && b.selection.isEmpty, "\(shrunk) \(stay) \(whole)")

            // 다른 모니터에서 새로 그리면 비율을 이어 쓰고 앞의 영역은 사라진다.
            if mode == .record { b.recording.ratioIndex = 0 } else { b.options.ratioIndex = 0 }
            send(1, .leftMouseDown, 1500, 700); send(1, .leftMouseDragged, 1820, 400); send(1, .leftMouseUp, 1820, 400)
            let r = b.selection
            check("\(name): 새로 그려도 비율 유지", a.selection.isEmpty && ratio(b) == 3 && r.height > 50 && abs(r.width / r.height - 16.0 / 9) < 0.03, "\(r)")

            let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            b.keyDown(with: enter)
            if results.count == 1, case let .adjusted(_, rect, _, _, _)? = results[0] {
                check("\(name): 결과 자리는 둘째 모니터", rect == r.offsetBy(dx: 1440, dy: 200), "\(rect)")
            } else { check("\(name): 결과 자리는 둘째 모니터", false, "") }
        }
    }
    private static func snap(_ v: NSView, _ url: URL) async { await Moment.pass(300); EditorTest.snapshot(v, url) }
}
