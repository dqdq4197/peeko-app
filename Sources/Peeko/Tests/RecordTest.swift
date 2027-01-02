@testable import PeekoCore
import AVFoundation
import AppKit

/// 실제로 화면 일부를 녹화해 클릭과 키 표시가 영상에 들어가는지, 다시 녹화가 되는지 확인한다.
/// 화면 기록 권한이 필요하므로 앱으로 실행한다: open build/Peeko.app --args --record-test <폴더>
@MainActor
enum RecordTest {
    nonisolated static func captions(check: (String, Bool, String) -> Void) {
        let undo = KeyCombo(6, .command)
        var c = KeyCaption(mode: .shortcuts)
        let a = [c.add(undo, characters: "z", at: 0), c.add(undo, characters: "z", at: 0.5), c.add(undo, characters: "z", at: 5), c.add(KeyCombo(0, []), characters: "a", at: 6)]
        check("키 표시: 단축키만", a == ["⌘Z", "⌘Z ×2", "⌘Z", nil], "\(a)")
        var all = KeyCaption(mode: .all)
        let b = [all.add(KeyCombo(0, []), characters: "a", at: 0), all.add(KeyCombo(1, .shift), characters: "S", at: 0.3),
                 all.add(KeyCombo(36, []), characters: "\r", at: 0.6), all.add(KeyCombo(0, []), characters: "a", at: 9)]
        check("키 표시: 모든 키", b == ["a", "aS", "aS↩", "a"], "\(b)")
        // ⇧와 함께 누른 Space, 화살표는 단축키로 보이고, 대문자로 글을 쓰는 중의 빈칸은 글로 남는다.
        let shifted = [RecordOptions.Keys.shortcuts, .all].map { m in
            var k = KeyCaption(mode: m)
            return [k.add(KeyCombo(49, .shift), characters: " ", at: 0), k.add(KeyCombo(49, .shift), characters: " ", at: 0.4), k.add(KeyCombo(124, .shift), characters: "\u{F703}", at: 5), k.add(KeyCombo(48, .shift), characters: "\u{19}", at: 9),
                    k.add(KeyCombo(0, .shift), characters: "A", at: 20), k.add(KeyCombo(49, .shift), characters: " ", at: 20.2), k.add(KeyCombo(11, .shift), characters: "B", at: 20.4), k.add(KeyCombo(49, []), characters: " ", at: 30)]
        }
        check("키 표시: ⇧와 함께 누른 키", shifted == [["⇧Space", "⇧Space ×2", "⇧→", "⇧⇥", nil, nil, nil, nil], ["⇧Space", "⇧Space ×2", "⇧→", "⇧⇥", "A", "A ", "A B", "Space"]], "\(shifted)")
        // 쌍자음이나 기호를 쓰고 ⇧를 늦게 떼도 글이 이어진다.
        var late = KeyCaption(mode: .all)
        let l = [late.add(KeyCombo(12, .shift), characters: "ㅃ", at: 0), late.add(KeyCombo(49, .shift), characters: " ", at: 0.2), late.add(KeyCombo(18, .shift), characters: "!", at: 0.4), late.add(KeyCombo(49, .shift), characters: " ", at: 0.6), late.add(KeyCombo(49, .shift), characters: " ", at: 9)]
        check("키 표시: ⇧를 늦게 떼도 글이 이어짐", l == ["ㅃ", "ㅃ ", "ㅃ !", "ㅃ ! ", "⇧Space"], "\(l)")
        // 입력한 자모를 하나씩 넣었을 때 화면에 남는 글.
        let words = [("ㅇㅏㄴㄴㅕㅇ", "안녕"), ("ㄱㅏㅂㅅㅇㅣ", "값이"), ("ㄷㅏㄹㄱㅏㅅ", "달갓"), ("ㅇㅣㄹㄱㅓ", "일거"), ("ㅇㅣㄹㄱㅇㅓ", "읽어"), ("ㄱㅗㅏㅈㅏ", "과자"),
                     ("ㅇㅢㅅㅏ", "의사"), ("ㅇㅡㅣㅅㅏ", "의사"), ("ㅋㅋㅠㅠ", "ㅋ큐ㅠ"), ("ㅋㅋㅋ", "ㅋㅋㅋ"), ("ㅃㅏㄹㄹㅣ", "빨리"), ("ㅇㅣㅆㄷㅏ", "있다"), ("ㅎㅏㄴhi ㄱㅡㄹ", "한hi 글"), ("ㅇㅏㄴ⌫ㅏ", "안⌫ㅏ")]
        let wrong = words.filter { typed, want in
            var k = KeyCaption(mode: .all), shown: String?
            for (i, ch) in typed.enumerated() { shown = k.add(KeyCombo(ch == " " ? 49 : ch == "⌫" ? 51 : 0, []), characters: ch == " " || ch == "⌫" ? nil : String(ch), at: Double(i) * 0.1) }
            return shown != want
        }
        check("키 표시: 한글 조합", wrong.isEmpty, "\(wrong)")
        var off = KeyCaption(mode: .off)
        check("키 표시: 끔", off.add(undo, characters: "z", at: 0) == nil, "")
    }

    /// 설정 막대를 실제 화면에 띄워 버튼을 누르고 Return으로 끝낸다. 사용자의 설정은 바꾸지 않는다.
    private static func bar(_ rect: CGRect, on screen: NSScreen, dir: URL, check: (String, Bool, String) -> Void) async {
        async let picked = SelectionOverlay.pick(.record, hint: "점검", initial: rect)
        var found: (NSWindow, SelectionView)?
        for _ in 0..<SelfTest.patient(50) where found == nil {
            await Moment.pass(100)
            for w in NSApp.windows { if let v = w.contentView as? SelectionView, !v.selection.isEmpty { found = (w, v) } }
        }
        guard let (window, view) = found, let bar = view.bar else { check("막대가 화면에 나옴", false, ""); return }
        await Moment.pass(400)
        check("막대가 화면에 나옴", window.isVisible && window.isKeyWindow && !bar.isHidden && view.recording.width == Int(rect.width), "")
        func click(_ item: RecordBarModel.Item) async {
            let f = view.recording.frames[item] ?? .zero, p = CGPoint(x: bar.frame.minX + f.midX, y: bar.frame.maxY - f.midY)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                await Moment.pass(60)
            }
            await Moment.pass(200)
        }
        // 팝업이 펼쳐지고 다른 팝업으로 옮겨 가는 장면을 실제 화면에서 이어서 찍는다.
        let id = CGWindowID(window.windowNumber)
        Capture.visibleWindows.insert(id)
        if let content = try? await Capture.content() {
            var shots: [CGImage] = []
            for d in [RecordBarModel.Drawer.more, .microphone] {
                view.recording.drawer = d
                for _ in 0..<6 {
                    guard let shot = try? await Capture.image(of: screen, content: content) else { continue }
                    let k = CGFloat(shot.width) / screen.frame.width
                    let b = CGRect(x: bar.frame.minX - 20, y: bar.frame.minY - 190, width: bar.frame.width + 40, height: bar.frame.height + 210)
                    if let part = shot.cropping(to: CGRect(x: b.minX * k, y: (view.bounds.height - b.maxY) * k, width: b.width * k, height: b.height * k)) { shots.append(part) }
                }
                await Moment.pass(300)
            }
            for (i, shot) in shots.enumerated() { try? Library.writePNG(shot, to: dir.appendingPathComponent(String(format: "bar-%02d.png", i)), scale: 1) }
        }
        Capture.visibleWindows.remove(id)
        view.recording.drawer = nil
        await click(.more)
        let opened = view.recording.drawer == .more
        await click(.more)
        await click(.full)
        let full = view.recording.isFull
        await click(.full)
        check("막대 버튼 클릭", opened && full && !view.recording.isFull, "더 보기 \(opened), 전체 화면 \(full)")
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!, atStart: false)
        if case let .adjusted(action, r, s, _, _)?? = try? await picked { check("Return으로 녹화 시작", action == .record && r == rect && s == screen, "\(r)") }
        else { check("Return으로 녹화 시작", false, "") }
    }

    /// 카운트다운, 녹화 중, 일시정지 때의 모서리 표시를 실제 화면에서 찍는다.
    private static func marks(_ rect: CGRect, on screen: NSScreen, dir: URL) async {
        let m = AreaMarks(rect, limit: screen.frame)
        async let count = Countdown.run(3, over: rect, marks: m)
        await Moment.pass(500)
        let ids = NSApp.windows.filter { $0 is KeyPanel && $0.isVisible && $0.frame.intersects(rect) }.map { CGWindowID($0.windowNumber) }
        Capture.visibleWindows.formUnion(ids)
        if let content = try? await Capture.content() {
            for (i, state) in [AreaMarks.State.waiting, .active, .paused].enumerated() {
                if i == 1 { _ = Countdown.cancel(); _ = await count }
                m.set(state)
                await Moment.pass(400)
                if let shot = try? await Capture.image(of: screen, rect: rect.insetBy(dx: -30, dy: -30), content: content) {
                    try? Library.writePNG(shot, to: dir.appendingPathComponent("marks-\(i).png"), scale: 1)
                }
            }
        }
        Capture.visibleWindows.subtract(ids)
        m.close()
    }

    /// 카운트다운에서 Esc를 누르면 고른 영역 그대로 돌아오고, 한 번 더 누르면 끝난다.
    private static func comeBack(_ rect: CGRect, url: URL, check: (String, Bool, String) -> Void) async {
        var ended = false
        let flow = Task { @MainActor in
            try? await Actions.recordPicked(initial: rect, options: { RecordOptions(countdown: 3) }, url: url)
            ended = true
        }
        func view() async -> (NSWindow, SelectionView)? {
            for _ in 0..<40 {
                await Moment.pass(100)
                for w in NSApp.windows where w.isVisible { if let v = w.contentView as? SelectionView, !v.selection.isEmpty { return (w, v) } }
            }
            return nil
        }
        func key(_ w: NSWindow, _ code: UInt16, _ s: String, held: Bool = false) {
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: held, keyCode: code)!, atStart: false)
        }
        guard let (w1, v1) = await view() else { check("Esc로 앵글 화면 복귀", false, "처음 화면 없음"); flow.cancel(); return }
        v1.recording.ratioIndex = 2
        let area = v1.selection
        key(w1, 36, "\r")
        for _ in 0..<SelfTest.patient(30) where HotKeys.shared.escape == nil { await Moment.pass(100) }
        SelectionTest.pressEscape()
        guard let (w2, v2) = await view() else { check("Esc로 앵글 화면 복귀", false, "돌아온 화면 없음"); return }
        check("Esc로 앵글 화면 복귀", v2.selection == area && v2.recording.ratioIndex == 2 && Recorder.current == nil && !ended, "\(v2.selection)")
        key(w2, 53, "\u{1b}", held: true)
        await Moment.pass(200)
        let stayed = !ended
        key(w2, 53, "\u{1b}")
        for _ in 0..<SelfTest.patient(20) where !ended { await Moment.pass(50) }
        check("한 번 더 누르면 종료", stayed && ended && Recorder.current == nil && !FileManager.default.fileExists(atPath: url.path), "")
        RecordBarModel.lastRatio = 0
    }

    /// 조작 막대를 실제로 눌러 일시정지하고, 폭과 포커스가 그대로인지 본다. 옮겨 둔 자리를 돌려준다.
    private static func controls(_ r: Recorder, on screen: NSScreen, dir: URL, check: (String, Bool, String) -> Void) async -> CGPoint? {
        guard let p = r.controls, let host = p.contentView else { check("조작 막대", false, ""); return nil }
        await Moment.pass(400)
        let id = CGWindowID(p.windowNumber), size = p.frame.size
        Capture.visibleWindows.insert(id)
        let content = try? await Capture.content()
        func shot(_ name: String) async {
            guard let content, let i = try? await Capture.image(of: screen, rect: p.frame.insetBy(dx: -10, dy: -10), content: content) else { return }
            try? Library.writePNG(i, to: dir.appendingPathComponent("controls-\(name).png"), scale: 1)
        }
        func click(_ x: CGFloat) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: size.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        await shot("0")
        click(84)
        await Moment.pass(60)
        for i in 1...4 { await shot("\(i)") }
        await Moment.pass(300)
        await shot("5")
        let paused = r.paused, steady = p.frame.size == size && host.fittingSize == size, quiet = !p.isKeyWindow
        click(84)
        await Moment.pass(300)
        check("일시정지와 계속", paused && !r.paused && steady && quiet, "\(size), 일시정지 \(paused), 폭 유지 \(steady), 포커스 안 뺏음 \(quiet)")
        let hit = host.hitTest(CGPoint(x: size.width - 15, y: size.height / 2))
        check("옮기는 손잡이", hit is HoverSensor.Sensor, "\(hit.map { "\(type(of: $0))" } ?? "없음")")
        Capture.visibleWindows.remove(id)
        p.setFrameOrigin(CGPoint(x: p.frame.minX + 60, y: p.frame.minY - 30))
        return p.frame.origin
    }

    /// 함께 찍은 화면에는 포인터 강조가 없고 누른 키는 있어야 한다.
    private static func clean(_ url: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        guard let raw = RawStore.find(url), let track = RawStore.track(raw) else { check("포인터 없는 원본", false, "없음"); return }
        do {
            let a = AVURLAsset(url: url), b = AVURLAsset(url: raw.screen)
            let (la, lb) = (try await a.load(.duration).seconds, try await b.load(.duration).seconds)
            check("포인터 없는 원본의 길이", abs(la - lb) < 0.02, String(format: "%.3f, %.3f초", la, lb))
            let gen = AVAssetImageGenerator(asset: b)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            func frame(_ t: Double) async throws -> CGImage { try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
            let during = try await frame(1.0), after = try await frame(lb - 0.1), k = during.width / 400
            try? Library.writePNG(during, to: dir.appendingPathComponent("record-clean.png"), scale: 1)
            func warm(_ i: CGImage) -> Int { let p = EditorTest.pixel(i, 110 * k, 200 * k); return (Int(p[0]) + Int(p[1])) / 2 - Int(p[2]) }
            var n = 0
            for y in stride(from: 36, through: 64, by: 2) { for x in 180...220 where abs(Int(EditorTest.pixel(during, x * k, y * k)[0]) - Int(EditorTest.pixel(after, x * k, y * k)[0])) > 80 { n += 1 } }
            check("원본에는 강조가 없고 키 표시는 있음", abs(warm(during) - warm(after)) < 12 && n > 40, "\(warm(during)), \(warm(after)), 달라진 점 \(n)")
            check("포인터 기록", !track.shapes.isEmpty && !track.spots.isEmpty && track.width == 400, "\(track.spots.count)줄, 모양 \(track.shapes.count)")
        } catch { check("포인터 없는 원본", false, "\(error)") }
    }
    /// 지금 포인터가 있는 곳을 녹화해, 두 영상이 다른 자리가 적어 둔 자리와 맞는지 본다. 마우스는 움직이지 않는다.
    private static func real(on main: NSScreen, dir: URL, check: (String, Bool, String) -> Void) async {
        let m = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(m) } ?? main, f = screen.frame
        let rect = CGRect(x: min(max(m.x - 120, f.minX), f.maxX - 240).rounded(), y: min(max(m.y - 90, f.minY), f.maxY - 180).rounded(), width: 240, height: 180)
        let url = dir.appendingPathComponent("record-real.mov")
        try? FileManager.default.removeItem(at: url)
        await Recorder.start(rect, on: screen, options: RecordOptions(), url: url)
        await Moment.pass(1200)
        await Recorder.current?.stop()
        // 모니터를 뽑은 뒤 마우스를 움직이기 전에는 포인터가 없어진 화면 쪽에 남아 있다. 그때는 영상에도 없는 것이 맞다.
        let gone = !screen.frame.contains(m)
        guard let raw = RawStore.find(url), let track = RawStore.track(raw), let s = track.spot(0.6), track.shapes.indices.contains(s.shape) else { check("진짜 포인터 자리", false, "기록 없음"); return }
        func frame(_ u: URL) async -> CGImage? {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            return try? await g.image(at: CMTime(seconds: 0.6, preferredTimescale: 600)).image
        }
        guard let a = await frame(url), let b = await frame(raw.screen) else { check("진짜 포인터 자리", false, "장면 없음"); return }
        try? Library.writePNG(a, to: dir.appendingPathComponent("real-with.png"), scale: 1); try? Library.writePNG(b, to: dir.appendingPathComponent("real-without.png"), scale: 1)
        let k = CGFloat(a.width) / 240
        // 화소는 아래에서 위로 센다.
        var box = CGRect.null
        for y in 0..<180 { for x in 0..<240 {
            let p = EditorTest.pixel(a, Int(CGFloat(x) * k), Int(CGFloat(y) * k)), q = EditorTest.pixel(b, Int(CGFloat(x) * k), Int(CGFloat(y) * k))
            if (0..<3).contains(where: { abs(Int(p[$0]) - Int(q[$0])) > 60 }) { box = box.union(CGRect(x: x, y: 179 - y, width: 1, height: 1)) }
        } }
        let shape = track.shapes[s.shape], want = CGRect(x: s.x * 240 - shape.hotX, y: s.y * 180 - shape.hotY, width: shape.width, height: shape.height)
        if gone { check("화면 밖의 포인터는 담지 않음", box.isNull, "\(m)"); return }
        check("진짜 포인터 자리", !box.isNull && want.insetBy(dx: -2, dy: -2).contains(box) && box.width > 3 && hypot(box.minX - s.x * 240, box.minY - s.y * 180) < 4, "다른 곳 \(box), 기록 \(want)")
    }
    /// 전체 화면을 한 벌만 찍을 때와 두 벌 찍을 때의 부담을 잰다.
    static func load(dir: URL) async {
        var out = ""
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        let screen = NSScreen.main!, win = NSWindow(contentRect: CGRect(x: screen.frame.midX - 500, y: screen.frame.midY - 300, width: 1000, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        // 화면이 쉬지 않고 바뀌게 한다.
        let v = NSView(); v.wantsLayer = true; win.contentView = v; win.isReleasedWhenClosed = false
        for i in 0..<40 {
            let l = CALayer(); l.frame = CGRect(x: CGFloat(i % 8) * 125, y: CGFloat(i / 8) * 120, width: 90, height: 90); l.backgroundColor = NSColor(hue: CGFloat(i) / 40, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor
            let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.toValue = Double.pi * 2; a.duration = 1 + Double(i % 5) * 0.3; a.repeatCount = .infinity; l.add(a, forKey: "a"); v.layer?.addSublayer(l)
        }
        win.orderFrontRegardless(); Capture.visibleWindows.insert(CGWindowID(win.windowNumber))
        func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        let f = screen.frame, small = CGRect(x: f.midX - 600, y: f.midY - 400, width: 1200, height: 800)
        for (area, raw) in [(small, false), (small, true), (f, false), (f, true)] {
            let url = dir.appendingPathComponent("load.mov"); try? FileManager.default.removeItem(at: url)
            var o = RecordOptions(); o.raw = raw
            let t0 = CACurrentMediaTime(); await Recorder.start(area, on: screen, options: o, url: url); let begun = CACurrentMediaTime() - t0
            let c = cpu(); try? await Task.sleep(for: .seconds(8)); let used = (cpu() - c) / 8
            let t = CACurrentMediaTime(); await Recorder.current?.stop(); let end = CACurrentMediaTime() - t
            func frames(_ u: URL) async -> (Int, Double) {
                let a = AVURLAsset(url: u); guard let tr = try? await a.loadTracks(withMediaType: .video).first, let r = try? AVAssetReader(asset: a) else { return (0, 0) }
                let o = AVAssetReaderTrackOutput(track: tr, outputSettings: nil); r.add(o); r.startReading()
                var n = 0, last = 0.0, worst = 0.0
                while let s = o.copyNextSampleBuffer() { let p = s.presentationTimeStamp.seconds; if s.numSamples > 0 { n += 1; worst = max(worst, abs(p - last)); last = p } }
                return (n, worst)
            }
            let size = { (u: URL) in ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0) / 1000 }
            let a = await frames(url)
            out += String(format: "%.0f×%.0f 두 벌 %@: 시작 %.2f초, CPU %.0f%%, 끝내기 %.2f초, %d장(가장 긴 틈 %.3f초), %dKB", area.width, area.height, raw ? "예" : "아니오", begun, used * 100, end, a.0, a.1, size(url))
            if let r = RawStore.find(url) { let b = await frames(r.screen); out += String(format: " | 원본 %d장(틈 %.3f초), %dKB", b.0, b.1, size(r.screen))
                if r.screen == r.wide { let t = CACurrentMediaTime(), ok = await RawSlim.make(r); out += String(format: " → 줄이기 %@ %.1f초, %dKB", ok ? "됨" : "안 됨", CACurrentMediaTime() - t, size(r.screen)) } }
            out += "\n"
        }
        // 녹화하다 저장 공간이 줄어 뒷부분을 작게 이어 받은 때. 앞뒤를 이어도 본 영상과 길이가 같아야 한다.
        for hold in [false, true] {
            let url = dir.appendingPathComponent("load-tail.mov"); try? FileManager.default.removeItem(at: url)
            var o = RecordOptions(); o.raw = true
            await Recorder.start(f, on: screen, options: o, url: url)
            try? await Task.sleep(for: .seconds(2))
            if hold { Recorder.current?.togglePause(); await Moment.pass(700) }
            Recorder.current?.shrinkRest()
            if hold { await Moment.pass(500); Recorder.current?.togglePause() }
            try? await Task.sleep(for: .seconds(2)); await Recorder.current?.stop()
            guard let r = RawStore.find(url) else { out += "이어 받기: 원본 없음\n"; continue }
            let two = FileManager.default.fileExists(atPath: r.tail.path), early = await PointerRaw.load(url) == nil, ok = await RawSlim.make(r)
            func length(_ u: URL) async -> Double { (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0 }
            let a = await length(url), b = await length(r.small), after = await PointerRaw.load(url) != nil, left = (try? FileManager.default.contentsOfDirectory(atPath: r.folder.path))?.sorted() ?? []
            out += String(format: "%@  이어 받기(일시정지 %@): 본 영상 %.3f초, 원본 %.3f초, 나눔 %@, 잇기 전 숨김 %@, 뒤 열림 %@, 남은 파일 %@\n", two && early && ok && after && abs(a - b) < 0.02 && left.count == 2 ? "PASS" : "FAIL", "\(hold)", a, b, "\(two)", "\(early)", "\(after)", left.joined(separator: ", "))
        }
        try? out.write(to: dir.appendingPathComponent("load.txt"), atomically: true, encoding: .utf8)
    }

    static func run(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        defer { try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record.txt"), atomically: true, encoding: .utf8) }
        let screen = NSScreen.main!, f = screen.visibleFrame
        let rect = CGRect(x: f.midX - 200, y: f.midY - 150, width: 400, height: 300)
        let url = dir.appendingPathComponent("record.mov")
        try? FileManager.default.removeItem(at: url)
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        try? FileManager.default.removeItem(at: RawStore.folder)
        let options = RecordOptions(countdown: 1, pointer: PointerStyle(mode: .always, shape: .disc), keys: .all, dim: true)

        await bar(rect, on: screen, dir: dir, check: check)
        lines.append("INFO  손쉬운 사용 \(KeyAccess.allowed), 입력 모니터링 \(CGPreflightListenEventAccess())")
        await marks(rect, on: screen, dir: dir)
        await comeBack(rect, url: url, check: check)
        async let started = Recorder.start(rect, on: screen, options: RecordOptions(countdown: 3), url: url)
        await Moment.pass(600)
        SelectionTest.pressEscape()
        let kept = await started
        check("Esc로 녹화 시작 취소", !kept && Recorder.current == nil && !FileManager.default.fileExists(atPath: url.path), "")
        await Recorder.start(rect, on: screen, options: options, url: url)
        guard let first = Recorder.current, first.ready else { check("녹화 시작", false, ""); return }
        check("카운트다운 뒤 녹화 시작", first.marks?.state == .active, "")
        let origin = await controls(first, on: screen, dir: dir, check: check)
        await first.discard(restart: true)
        check("다시 녹화해도 막대 자리 유지", Recorder.current?.controls?.frame.origin == origin, "\(origin.map { "\($0)" } ?? "없음") → \((Recorder.current?.controls?.frame.origin).map { "\($0)" } ?? "없음")")
        guard let r = Recorder.current, r !== first, r.ready, let overlay = r.overlay else { check("다시 녹화", false, ""); return }
        // 실제 마우스 대신 정해 둔 자리를 따라가게 한다. 오른쪽에 있다가 왼쪽에서 누른다.
        var at = CGPoint(x: rect.minX + 300, y: rect.minY + 200)
        overlay.locate = { at }
        await Moment.pass(500)
        at = CGPoint(x: rect.minX + 100, y: rect.minY + 200)
        overlay.down(at: CGPoint(x: rect.minX + 100, y: rect.minY + 200))
        r.note(CGPoint(x: rect.minX + 100, y: rect.minY + 200), at: ProcessInfo.processInfo.systemUptime)
        overlay.key(KeyCombo(6, .command), characters: "z")
        await Moment.pass(800)
        overlay.up()
        await Moment.pass(200)
        at = CGPoint(x: rect.minX - 50, y: rect.minY + 200)
        await Moment.pass(1000)
        await r.stop()
        do {
            let asset = AVURLAsset(url: url), seconds = try await asset.load(.duration).seconds
            check("다시 녹화한 길이", seconds > 2 && seconds < 4, String(format: "%.2f초", seconds))
            let spots = MovieNote.clicks(url)
            check("누른 때와 자리가 영상에 적힘", spots.count >= 1 && abs(spots[0].x - 0.25) < 0.01 && abs(spots[0].y - 1.0 / 3) < 0.01 && spots[0].t > 0.2 && spots[0].t < 1.2, "\(spots)")
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            func frame(_ t: Double) async throws -> CGImage { try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
            let before = try await frame(0.1), during = try await frame(1.0), after = try await frame(seconds - 0.1)
            try? Library.writePNG(during, to: dir.appendingPathComponent("record-frame.png"), scale: 1)
            let k = during.width / 400
            // 녹화가 시작되는 시점이 조금씩 달라서 누르고 있던 동안을 여러 번 본다.
            var held: [[UInt8]] = []
            for t in stride(from: 0.4, through: 1.4, by: 0.1) { held.append(EditorTest.pixel(try await frame(t), 110 * k, 200 * k)) }
            // 바탕이 무엇이든 노란 쪽으로 옮겨 갔는지 본다.
            func warm(_ p: [UInt8]) -> Int { (Int(p[0]) + Int(p[1])) / 2 - Int(p[2]) }
            let plain = warm(EditorTest.pixel(after, 110 * k, 200 * k))
            check("영상에 클릭 표시", held.filter { warm($0) > plain + 60 }.count >= 4, "\(held.map(warm)) 바탕 \(plain)")
            // 반투명한 창 위에서는 옅게 재인다. 강조가 가장 짙은 때는 짧고 조금씩 달라 촘촘히 본다.
            var early = Int.min
            for t in stride(from: 0.1, through: 0.6, by: 1.0 / 30) { early = max(early, warm(EditorTest.pixel(try await frame(t), 310 * k, 200 * k))) }
            let left = warm(EditorTest.pixel(during, 310 * k, 200 * k)), bare = warm(EditorTest.pixel(after, 310 * k, 200 * k))
            check("포인터를 따라다니고 밖에서는 사라짐", early > bare + 18 && abs(left - bare) < 20, "\(early) → \(left), 바탕 \(bare)")
            // 글자는 밝고 상자는 어두워서, 배경이 무엇이든 표시 전후로 달라진 점이 많아야 한다.
            func changed(_ a: CGImage, _ b: CGImage) -> Int {
                var n = 0
                for y in stride(from: 36, through: 64, by: 2) { for x in stride(from: 180, through: 220, by: 1) {
                    if abs(Int(EditorTest.pixel(a, x * k, y * k)[0]) - Int(EditorTest.pixel(b, x * k, y * k)[0])) > 80 { n += 1 }
                } }
                return n
            }
            let shown = changed(before, during), gone = changed(before, after)
            check("영상에 키 표시", shown > 40 && gone < shown / 4, "달라진 점 \(shown), 사라진 뒤 \(gone)")
        } catch { check("녹화 파일 읽기", false, "\(error)") }
        await clean(url, dir: dir, check: check)
        await real(on: screen, dir: dir, check: check)
        let stored = (try? FileManager.default.contentsOfDirectory(atPath: RawStore.folder.path).filter { UUID(uuidString: $0) != nil }.count) ?? -1
        let clip = dir.appendingPathComponent("record-gif.mov"), gif = dir.appendingPathComponent("record-gif.gif")
        await Recorder.start(rect, on: screen, options: RecordOptions(pointer: PointerStyle(mode: .click, shape: .disc), systemAudio: true, gif: true), url: clip)
        let spot = CGPoint(x: rect.minX + 100, y: rect.minY + 200)
        Recorder.current?.overlay?.locate = { spot }
        await Moment.pass(700)
        Recorder.current?.overlay?.down(at: spot); await Moment.pass(80); Recorder.current?.overlay?.up()
        await Moment.pass(800)
        await Recorder.current?.stop()
        let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
        check("GIF 녹화", (12...40).contains(frames) && !FileManager.default.fileExists(atPath: clip.path), "\(frames)장")
        if let src = CGImageSourceCreateWithURL(gif as CFURL, nil) {
            let tones = (0..<frames).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }.map { i -> Int in
                let k = CGFloat(i.width) / 400, p = EditorTest.pixel(i, Int(108 * k), Int(200 * k)); return (Int(p[0]) + Int(p[1])) / 2 - Int(p[2])
            }
            let base = tones.sorted()[tones.count / 2], lit = tones.filter { $0 > base + 25 }.count
            check("클릭할 때는 누른 순간만 물결", (2...9).contains(lit) && abs((tones.last ?? 99) - base) < 15, "\(tones)")
        }
        // 방금 녹화한 영상을 편집기로 열어 포인터를 바꾼다.
        if let m = await MovieModel.load(url) {
            let base = m.base; m.changeLook { $0.size = 2.5; $0.tint = .pink }
            let out = dir.appendingPathComponent("record-pointer.mov")
            let ok = (try? await MovieExport.run(url, to: out, trim: m.trim, quality: .original, muted: false, pointer: m.pointerFilm)) != nil
            let long = (try? await AVURLAsset(url: out).load(.duration).seconds) ?? 0
            check("녹화한 영상의 포인터를 바꿔 저장", base.mode == .always && base.shape == .disc && base.size == 1 && ok && abs(long - m.duration) < 0.05, "\(long) / \(m.duration)"); m.close()
        } else { check("녹화한 영상의 포인터를 바꿔 저장", false, "") }
        let now = (try? FileManager.default.contentsOfDirectory(atPath: RawStore.folder.path).filter { UUID(uuidString: $0) != nil }.count) ?? -1
        check("버린 녹화와 GIF는 원본을 남기지 않음", stored == 2 && now == 2, "\(stored), \(now)")
        check("녹화가 끝나면 정리", Recorder.current == nil && Capture.visibleWindows.isEmpty, "")
    }
}
