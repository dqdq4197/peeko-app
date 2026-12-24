import AppKit
import SwiftUI

/// 이미지 돌리기와 뒤집기, 점선, 편집기 공유를 점검한다.
@MainActor
enum TurnTest {
    private static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static let ops: [(String, Turn)] = [("오른쪽", .right), ("왼쪽", .left), ("좌우", .across), ("상하", .down)]
    /// 네 귀퉁이와 안쪽이 모두 다른 그림.
    static func picture(_ w: Int, _ h: Int) -> CGImage {
        let c = Renderer.bitmap(w, h)!
        for y in stride(from: 0, to: h, by: 20) { for x in stride(from: 0, to: w, by: 20) {
            let u = CGFloat(x) / CGFloat(w), v = CGFloat(y) / CGFloat(h), n = CGFloat((x / 20 * 7 + y / 20 * 13) % 11)
            c.setFillColor(rgb(0.35 + 0.6 * u, 0.4 + 0.5 * v, n / 14 + 0.2)); c.fill(CGRect(x: x, y: y, width: 20, height: 20))
        } }
        c.setFillColor(rgb(0.1, 0.1, 0.15)); c.fill(CGRect(x: 0, y: h - 60, width: 120, height: 60))
        return c.makeImage()!
    }
    private static func bytes(_ i: CGImage) -> [UInt8] {
        let c = Renderer.bitmap(i.width, i.height)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.bytesPerRow * i.height))
    }
    /// 가장 크게 다른 정도와, 눈에 띄게 다른 화소의 비율(%).
    private static func off(_ a: CGImage?, _ b: CGImage?) -> (most: Int, part: Double) {
        guard let a, let b, a.width == b.width, a.height == b.height else { return (999, 100) }
        let x = bytes(a), y = bytes(b)
        var most = 0, n = 0
        for i in x.indices { let d = abs(Int(x[i]) - Int(y[i])); most = max(most, d); if d > 12 { n += 1 } }
        return (most, Double(n) / Double(x.count) * 100)
    }
    private static func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat = 8, _ change: (inout Mark) -> Void = { _ in }) -> Mark {
        var m = Mark(tool: t, start: a, end: b, color: rgb(0.9, 0.15, 0.2), width: w)
        change(&m)
        return m
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        turning(dir, check)
        editing(dir, check)
        dashes(dir, check)
        await sharing(dir, check)
    }

    // MARK: 돌리기

    private static func turning(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let all = (0..<8).compactMap(Turn.init(rawValue:)), s = CGSize(width: 300, height: 200)
        var wrong = 0
        for a in all { for b in all {
            let one = a.transform(s).concatenating(b.transform(a.size(s))), two = a.then(b).transform(s)
            for p in [P(0, 0), P(300, 0), P(40, 170)] { let q = p.applying(one), r = p.applying(two); if hypot(q.x - r.x, q.y - r.y) > 0.001 { wrong += 1 } }
            if a.then(a.toward(b)) != b { wrong += 1 }
        } }
        check("돌린 상태끼리 더하기", all.count == 8 && wrong == 0, "틀린 것 \(wrong)")
        let base = picture(600, 400), r = Renderer(base)
        let top = EditorTest.pixel(Turn.right.apply(base), 390, 590), was = EditorTest.pixel(base, 10, 390)
        check("오른쪽으로 돌리면 왼쪽 위가 오른쪽 위로", top == was && Turn.right.apply(base).width == 400, "\(top) \(was)")

        // 표시까지 그려서 돌린 것과, 돌린 다음 그린 것이 같아야 한다.
        let insert = Insert(image: picture(240, 160), scale: 1)
        let kinds: [(String, [Mark])] = [
            ("사각형", [mark(.rect, P(80, 60), P(260, 200))]), ("타원 채움", [mark(.ellipse, P(300, 90), P(520, 220)) { $0.filled = true }]),
            ("선", [mark(.line, P(60, 300), P(330, 90))]), ("화살표", [mark(.arrow, P(100, 80), P(420, 300))]),
            ("곡선 화살표", [mark(.arrow, P(100, 80), P(420, 260)) { $0.style = 1; $0.bend = P(0.1, 0.3) }]),
            ("펜", [mark(.pen, P(50, 50), P(50, 50)) { $0.points = [P(50, 50), P(140, 220), P(260, 120), P(420, 330), P(520, 100)] }]),
            ("형광펜 상자", [mark(.highlight, P(100, 100), P(400, 160))]),
            ("형광펜 줄", [mark(.highlight, P(100, 100), P(400, 240)) { $0.style = 2; $0.points = [P(100, 200), P(400, 240), P(100, 100), P(300, 140)] }]),
            ("검게 칠하기", [mark(.pixelate, P(100, 100), P(400, 240)) { $0.style = 2 }]), ("모자이크", [mark(.pixelate, P(80, 80), P(520, 320))]),
            ("스포트라이트", [mark(.spotlight, P(100, 100), P(400, 240))]), ("점선", [mark(.rect, P(80, 60), P(260, 200)) { $0.dash = true }, mark(.ellipse, P(300, 90), P(520, 220)) { $0.dash = true }]),
            ("넣은 이미지", [.image(insert, CGRect(x: 600, y: 0, width: 600, height: 400))]),
            ("넣은 이미지의 일부", [{ var m = Mark.image(insert, CGRect(x: 0, y: -200, width: 600, height: 200)); m.part = CGRect(x: 0.25, y: 0, width: 0.5, height: 0.5); return m }()]),
        ]
        var bad: [String] = []
        for (name, marks) in kinds { for (way, by) in ops {
            var d = Drawing(); d.marks = marks
            let want = r.export(d).map(by.apply), got = r.export(d.turned(by, r)), o = off(want, got)
            // 둥근 끝은 대칭으로 그려도 가장자리 화소가 조금 다르다.
            if o.part > (name == "모자이크" ? 1 : 0.25) { bad.append("\(name) \(way) \(o.most) \(String(format: "%.2f", o.part))") }
        } }
        check("표시가 이미지를 그대로 따라감", bad.isEmpty, bad.joined(separator: ", "))

        var cropped = Drawing(); cropped.marks = [kinds[0].1[0], kinds[12].1[0]]; cropped.cut = CGRect(x: 40, y: 20, width: 500, height: 360); cropped.crop = CGRect(x: 60, y: 40, width: 700, height: 300)
        bad = ops.filter { off(r.export(cropped).map($0.1.apply), r.export(cropped.turned($0.1, r))).part > 0.25 }.map(\.0)
        check("자른 곳도 함께 돌기", bad.isEmpty, bad.joined(separator: ", "))
        var four = cropped
        for _ in 0..<4 { four = four.turned(.right, r) }
        check("네 번 돌리면 처음과 같음", four == cropped && cropped.turned(.across, r).turned(.across, r) == cropped, "\(four.turn)")

        // 글과 번호는 자리만 따라가고 바로 서 있다.
        let box = mark(.text, P(120, 150), .zero, 6) { $0.text = "바로 읽히는 글"; $0.style = 2; $0.tail = P(160, 110) }
        let number = mark(.counter, P(450, 300), .zero) { $0.number = 3; $0.tail = P(-90, -60) }
        var d = Drawing(); d.marks = [box, number]
        for (way, by) in ops {
            let t = by.transform(CGSize(width: 600, height: 400)), n = d.turned(by, r), a = n.marks[0], b = n.marks[1]
            let c = P(box.textBox.midX, box.textBox.midY).applying(t), tip = box.tip.applying(t), q = number.tip.applying(t)
            let ok = hypot(a.textBox.midX - c.x, a.textBox.midY - c.y) < 0.01 && hypot(a.tip.x - tip.x, a.tip.y - tip.y) < 0.01 && hypot(b.tip.x - q.x, b.tip.y - q.y) < 0.01 && a.text == box.text && b.number == 3 && abs(a.textBox.width - box.textBox.width) < 0.01
            check("글과 번호는 바로 서고 가리키던 곳 그대로: \(way)", ok, "\(a.textBox) \(c)")
            if let i = r.export(n) { try? Library.writePNG(i, to: dir.appendingPathComponent("turn-text-\(by.rawValue).png"), scale: 1) }
        }
        var low = Drawing(); low.marks = [mark(.text, P(30, 12), .zero, 6) { $0.text = "아래쪽 끝에 길게 쓴 설명" }]
        let side = low.turned(.right, r), inside = r.contentRect(side).contains(side.marks[0].textBox)
        check("끝에 쓴 글이 밖으로 나가지 않음", inside, "\(side.marks[0].textBox)")

        // 큰 화면도 금방 돌아야 한다.
        let huge = Renderer(picture(5120, 2880)), began = Date()
        var big = Drawing(); big.turn = .right
        _ = huge.base(big)
        let ms = Date().timeIntervalSince(began) * 1000
        check("5K 이미지 돌리기", ms < SelfTest.slack(250), String(format: "%.0f ms", ms))
    }

    // MARK: 편집

    private static func editing(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let suite = "turn-test-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: picture(600, 400), scale: 1, defaults: store)
        e.drawing.marks = [mark(.rect, P(80, 60), P(260, 200))]
        let first = e.drawing
        e.turn(.right)
        let turned = e.drawing, size = e.paper.size
        e.undo(); let back = e.drawing; e.redo()
        check("돌리기는 실행 취소 한 번", size == CGSize(width: 400, height: 600) && back == first && e.drawing == turned, "\(size)")
        e.undo()

        e.tool = .crop
        e.cropDraft = CGRect(x: 100, y: 50, width: 320, height: 180); e.setCropRatio(4)
        let frame = e.cropDraft!, wide = e.cropRatio!
        e.turn(.right)
        let next = e.cropDraft!, want = frame.applying(Turn.right.transform(CGSize(width: 600, height: 400)))
        check("자르는 틀도 같은 곳을 따라감", next == want && abs(e.cropRatio! * wide - 1) < 0.001 && next.width < next.height, "\(frame) → \(next)")
        e.undo()
        check("자르다가 되돌려도 틀은 그대로", e.cropDraft == frame && e.cropRatio == wide && e.drawing.turn == .none, "\(e.cropDraft ?? .zero)")
        e.turn(.right); e.turn(.across); e.cancelCrop()
        check("자르기를 그만두면 돌린 것도 처음으로", e.drawing == first && e.tool == .select && !e.canUndo, "\(e.drawing.turn)")
        e.tool = .crop; e.turn(.left); e.cropDraft = CGRect(x: 40, y: 100, width: 300, height: 300); e.settleCrop()
        check("돌리고 자르기", e.drawing.turn == .left && e.drawing.crop == CGRect(x: 40, y: 100, width: 300, height: 300), "\(e.drawing.crop ?? .zero)")

        // 넣은 이미지 하나만
        e.insert([Insert(image: picture(240, 160), scale: 1)], .over)
        let was = e.selectedMark!.rect
        e.turnSelected(.right)
        let now = e.selectedMark!
        check("넣은 이미지 하나만 돌리기", now.rect.size == CGSize(width: was.height, height: was.width) && now.turn == .right && abs(now.rect.midX - was.midX) <= 0.5 && e.drawing.turn == .left && now.pixels == CGSize(width: 160, height: 240), "\(was) → \(now.rect)")

        let file = dir.appendingPathComponent("turned.peeko")
        do {
            try Project(scale: 1, png: Project.png(e.renderer.base)!, drawing: e.drawing).write(to: file)
            let p = try Project.load(file), raw = try PropertyListDecoder().decode(Project.self, from: Data(contentsOf: file)).version
            check("돌린 채 저장하고 열기", p.drawing.turn == e.drawing.turn && p.drawing.crop == e.drawing.crop && off(Renderer(p.image).export(p.drawing), e.renderer.export(e.drawing)).most == 0 && raw == 2, "번호 \(raw)")
            try Project(scale: 1, png: Project.png(e.renderer.base)!, drawing: first).write(to: file)
            let plain = try PropertyListDecoder().decode(Project.self, from: Data(contentsOf: file)).version
            check("돌리지 않은 파일은 예전 Peeko에서도 열림", plain == 1, "번호 \(plain)")
            try? FileManager.default.removeItem(at: file)
        } catch { check("돌린 채 저장하고 열기", false, "\(error)") }
    }

    // MARK: 점선

    private static func dashes(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        let c = Renderer.bitmap(900, 620)!
        c.setFillColor(rgb(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 620))
        let r = Renderer(c.makeImage()!)
        var d = Drawing()
        d.marks = [mark(.line, P(60, 560), P(840, 560), 10), mark(.rect, P(60, 340), P(400, 500), 10), mark(.ellipse, P(480, 340), P(840, 500), 10),
                   mark(.arrow, P(60, 280), P(400, 200), 8), mark(.arrow, P(480, 200), P(840, 280), 8) { $0.style = 1; $0.bend = P(0, 0.2) }, mark(.arrow, P(60, 80), P(400, 80), 6) { $0.style = 2 },
                   mark(.rect, P(480, 60), P(560, 120), 4), mark(.ellipse, P(600, 60), P(660, 120), 4), mark(.line, P(700, 60), P(715, 60), 10), mark(.arrow, P(740, 60), P(840, 130), 5) { $0.style = 3 }]
        for i in d.marks.indices { d.marks[i].dash = true }
        let image = r.export(d)!
        try? Library.writePNG(image, to: dir.appendingPathComponent("dash.png"), scale: 1)
        func ink(_ x: Int, _ y: Int) -> Bool { EditorTest.pixel(image, x, y)[1] < 128 }
        /// 줄을 따라 잉크가 끊어진 횟수.
        func gaps(_ points: [(Int, Int)]) -> Int { let v = points.map { ink($0.0, $0.1) }; return zip(v, v.dropFirst()).filter { $0 && !$1 }.count }
        let line = gaps((60...840).map { ($0, 560) }), edge = gaps((60...400).map { ($0, 340) })
        check("점선이 끊어지고 양 끝은 선", line >= 14 && ink(61, 560) && ink(839, 560), "사이 \(line)개")
        check("사각형 점선은 모서리가 이어짐", edge >= 5 && [(60, 340), (400, 340), (400, 500), (60, 500), (68, 340), (60, 348)].allSatisfy(ink), "사이 \(edge)개")
        check("짧으면 그냥 선, 날렵한 화살표는 그대로", ink(707, 60) && !d.marks[9].isDashed, "")
        check("사이를 눌러도 잡힘", d.marks[0].hit(P(300, 560), slack: 0) && d.marks[1].hit(P(200, 340), slack: 0, inside: false), "")

        let suite = "dash-test-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: r.base, scale: 1, defaults: store)
        e.tool = .rect; e.dash = true; let box = e.newMark(P(10, 10)).dash
        e.tool = .arrow; let arrow = e.newMark(P(10, 10)).dash
        let again = Editor(image: r.base, scale: 1, defaults: store); again.tool = .rect
        check("점선은 도구마다 기억", box && !arrow && again.dash, "")
        e.drawing.marks = [mark(.rect, P(80, 60), P(260, 200)) { $0.filled = true }]; e.tool = .select; e.selected = e.drawing.marks[0].id
        let before = e.drawing
        e.dash = false; e.dash = true; e.filled = false
        let done = e.drawing.marks[0].isDashed
        e.undo()
        check("채운 것을 점선으로 바꿔도 취소 한 번", done && e.drawing == before && !e.canUndo, "")
        let data = try! JSONEncoder().encode(d.marks[0]), old = try! JSONEncoder().encode(mark(.line, P(0, 0), P(9, 9)))
        check("점선 저장하고 열기", (try? JSONDecoder().decode(Mark.self, from: data))?.dash == true && !String(decoding: old, as: UTF8.self).contains("dash") && (try? JSONDecoder().decode(Mark.self, from: old))?.dash == false, "")
    }

    // MARK: 공유

    private static func sharing(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let suite = "share-test-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let x = Exporter(defaults: store), s = Sharer(exporter: x)
        x.options.format = .jpeg; x.options.percent = 50
        x.open(picture(600, 400), scale: 1, name: "공유 점검")
        var sent: [(Sharer.Way, URL)] = [], closed = 0
        s.perform = { sent.append(($0, $1)) }
        s.send(.mail) { closed += 1 }
        let waits = s.waiting == .mail
        s.send(.airdrop) { closed += 1 }   // 기다리는 동안의 두 번째 누름은 받지 않는다.
        for _ in 0..<SelfTest.patient(200) where sent.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        let i = sent.first.flatMap { CGImageSourceCreateWithURL($0.1 as CFURL, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        check("고른 형식과 크기로 한 번만 보냄", waits && sent.count == 1 && closed == 1 && sent.first?.0 == .mail && sent.first?.1.lastPathComponent == "공유 점검.jpg" && i?.width == 300 && s.waiting == nil, "\(sent.first?.1.lastPathComponent ?? "-") \(i?.width ?? 0)")
        x.options.percent = 100
        s.send(.message) { closed += 1 }; s.cancel()
        try? await Task.sleep(for: .milliseconds(600))
        check("기다리다 닫으면 보내지 않음", sent.count == 1 && closed == 1 && s.waiting == nil, "\(sent.count)")
        for dark in [false, true] {
            let v = NSHostingView(rootView: SharePanel(exporter: x, sharer: s) {}.background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 288, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = v; w.setContentSize(v.fittingSize); v.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(250))
            EditorTest.snapshot(v, dir.appendingPathComponent("share-\(dark ? "dark" : "light").png"))
            w.close()
        }
        if let u = sent.first?.1 { try? FileManager.default.removeItem(at: u) }
    }

    // MARK: 실제 창

    static func live(dir: URL, check: (String, Bool, String) -> Void) async {
        func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        let suite = "turn-live-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Editor(image: picture(1600, 1000), scale: 1, defaults: store), c = CanvasView(editor: e), room = PanelRoom(), bar = TitleBar(), s = Sharer(exporter: e.exporter)
        e.drawing.marks = [mark(.arrow, P(300, 250), P(800, 600), 10) { $0.dash = true }, mark(.text, P(900, 700), .zero, 10) { $0.text = "바로 읽히는 글"; $0.style = 2 }, mark(.counter, P(300, 700), .zero, 10) { $0.number = 1 }]
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; room.window = w; room.canvas = c
        var projects = 0, sent: [(Sharer.Way, URL)] = []
        s.window = w; s.frame = { c.screenFrame }; s.perform = { sent.append(($0, $1)) }
        bar.attach(w, content: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: { projects += 1 },
                                          openExport: { e.exporter.open(e.renderer.export(e.drawing), scale: 1, name: "공유 점검") }, room: room, bar: bar, sharer: s))
        w.center(); AppWindows.present(w); w.makeFirstResponder(c); await nap(600)
        func key(_ s: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            let v = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
            if flags.contains(.command) { _ = w.performKeyEquivalent(with: v) } else { w.sendEvent(v) }
        }
        /// 움직이는 동안 그려진 장면의 수와 걸린 시간.
        func watch(_ name: String, _ shot: String, _ change: () -> Void) async {
            let t = Date(), n = c.drawn
            change()
            for _ in 0..<SelfTest.patient(40) where c.spin == nil { await nap(4) }
            let moved = c.spin != nil
            var k = 0
            while c.spin != nil, Date().timeIntervalSince(t) < 2 { k += 1; if k == 8 { EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-turn-\(shot).png")) }; await nap(8) }
            let time = Date().timeIntervalSince(t)
            check(name, moved && c.drawn - n >= 8 && time < 0.9, String(format: "%d장, %.2f초", c.drawn - n, time))
        }
        await watch("⌘R로 부드럽게 돌기", "right") { key("r", 15, .command) }
        await nap(200); EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-turned.png"))
        check("돌린 뒤 창에 맞춤", e.drawing.turn == .right && c.isFitted, "\(e.drawing.turn)")
        await watch("⌘Z도 반대로 돌기", "undo") { key("z", 6, .command) }
        key("c", 8); await nap(400); e.cropDraft = CGRect(x: 200, y: 150, width: 900, height: 700); await nap(200)
        await watch("자르면서 뒤집기", "flip") { e.turn(.across) }
        await nap(200); EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-turn-crop.png"))
        key("\u{1b}", 53); await nap(500)
        check("Esc로 뒤집은 것까지 취소", e.drawing.turn == .none && e.tool == .select, "\(e.drawing.turn)")
        c.pick(.rect); await nap(400); EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-dash-bar.png"))
        c.pick(.arrow); await nap(400); EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("live-dash-arrow.png"))
        key("S", 1, [.command, .shift]); await nap(100)
        check("⇧⌘S는 팝업을 열지 않아도 들음", projects == 1, "\(projects)")

        /// 창의 왼쪽 위에서 잰 자리를 누른다.
        func click(_ v: NSWindow, _ x: CGFloat, _ y: CGFloat) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: P(x, v.contentView!.convert(P(0, v.contentView!.isFlipped ? y : v.contentView!.bounds.height - y), to: nil).y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        click(w, 868, 23); await nap(800)
        let pop = w.childWindows?.first { $0.isVisible && $0.contentView != nil } ?? NSApp.windows.first { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }
        check("공유 단추로 팝업 열기", pop != nil && e.exporter.result != nil, "\(pop.map { "\($0.frame.size)" } ?? "없음")")
        guard let v = pop?.contentView else { w.close(); return }
        EditorTest.snapshot(v, dir.appendingPathComponent("live-share.png"))
        let small = pop!.frame.height, edge = (pop!.frame.width - 288) / 2; click(pop!, edge + 144, small - 28); await nap(500)
        EditorTest.snapshot(v, dir.appendingPathComponent("live-share-more.png"))
        check("팝업 안에서 형식 펼치기", pop!.frame.height > small + 60, "\(small) → \(pop!.frame.height)")
        e.exporter.options.format = .jpeg
        await nap(300); click(pop!, edge + 46, 212); await nap(900)
        check("누르면 팝업이 닫히고 그 형식으로 보냄", sent.count == 1 && sent.first?.0 == .airdrop && sent.first?.1.pathExtension == "jpg" && !(pop!.isVisible) && w.firstResponder === c, "\(sent.count) \(w.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
        // 시스템 공유 목록은 열어 보기만 하고 아무것도 보내지 않는다.
        s.perform = nil
        let had = Set(NSApp.windows.map(\.windowNumber))
        e.exporter.open(e.renderer.export(e.drawing), scale: 1, name: "공유 점검")
        s.send(.more) {}; await nap(1500)
        let list = NSApp.windows.filter { !had.contains($0.windowNumber) && $0.isVisible }
        let near = list.contains { abs($0.frame.midX - (w.frame.minX + 868)) < 260 && $0.frame.maxY > w.frame.maxY - 120 }
        check("더 보기는 공유 단추 밑에 시스템 목록을 띄움", near, "\(list.map(\.frame)) 단추 \(w.frame.minX + 868)")
        s.closePicker(); await nap(300)
        if let u = sent.first?.1 { try? FileManager.default.removeItem(at: u) }
        w.close()
    }
}
