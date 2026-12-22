import AVFoundation
import AppKit

/// 실제로 화면 일부를 녹화해 클릭과 키 표시가 영상에 들어가는지, 다시 녹화가 되는지 확인한다.
/// 화면 기록 권한이 필요하므로 앱으로 실행한다: open build/Softshot.app --args --record-test <폴더>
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
        var off = KeyCaption(mode: .off)
        check("키 표시: 끔", off.add(undo, characters: "z", at: 0) == nil, "")
    }

    /// 설정 막대를 실제 화면에 띄워 버튼을 누르고 Return으로 끝낸다. 사용자의 설정은 바꾸지 않는다.
    private static func bar(_ rect: CGRect, on screen: NSScreen, dir: URL, check: (String, Bool, String) -> Void) async {
        async let picked = SelectionOverlay.pick(.record, hint: "점검", initial: rect)
        var found: (NSWindow, SelectionView)?
        for _ in 0..<50 where found == nil {
            try? await Task.sleep(for: .milliseconds(100))
            for w in NSApp.windows { if let v = w.contentView as? SelectionView, !v.selection.isEmpty { found = (w, v) } }
        }
        guard let (window, view) = found, let bar = view.bar else { check("막대가 화면에 나옴", false, ""); return }
        try? await Task.sleep(for: .milliseconds(400))
        check("막대가 화면에 나옴", window.isVisible && window.isKeyWindow && !bar.isHidden && view.recording.width == Int(rect.width), "")
        func click(_ item: RecordBarModel.Item) async {
            let f = view.recording.frames[item] ?? .zero, p = CGPoint(x: bar.frame.minX + f.midX, y: bar.frame.maxY - f.midY)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(200))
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
                try? await Task.sleep(for: .milliseconds(300))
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
        try? await Task.sleep(for: .milliseconds(500))
        let ids = NSApp.windows.filter { $0 is KeyPanel && $0.isVisible && $0.frame.intersects(rect) }.map { CGWindowID($0.windowNumber) }
        Capture.visibleWindows.formUnion(ids)
        if let content = try? await Capture.content() {
            for (i, state) in [AreaMarks.State.waiting, .active, .paused].enumerated() {
                if i == 1 { _ = Countdown.cancel(); _ = await count }
                m.set(state)
                try? await Task.sleep(for: .milliseconds(400))
                if let shot = try? await Capture.image(of: screen, rect: rect.insetBy(dx: -30, dy: -30), content: content) {
                    try? Library.writePNG(shot, to: dir.appendingPathComponent("marks-\(i).png"), scale: 1)
                }
            }
        }
        Capture.visibleWindows.subtract(ids)
        m.close()
    }

    static func run(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        defer { try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record.txt"), atomically: true, encoding: .utf8) }
        let screen = NSScreen.main!, f = screen.visibleFrame
        let rect = CGRect(x: f.midX - 200, y: f.midY - 150, width: 400, height: 300)
        let url = dir.appendingPathComponent("record.mov")
        try? FileManager.default.removeItem(at: url)
        let options = RecordOptions(countdown: 1, clicks: true, keys: .all, dim: true)

        await bar(rect, on: screen, dir: dir, check: check)
        lines.append("INFO  손쉬운 사용 \(KeyAccess.allowed), 입력 모니터링 \(CGPreflightListenEventAccess())")
        await marks(rect, on: screen, dir: dir)
        async let cancelled: Void = Recorder.start(rect, on: screen, options: RecordOptions(countdown: 3), url: url)
        try? await Task.sleep(for: .milliseconds(600))
        SelectionTest.pressEscape()
        await cancelled
        check("Esc로 녹화 시작 취소", Recorder.current == nil && !FileManager.default.fileExists(atPath: url.path), "")
        await Recorder.start(rect, on: screen, options: options, url: url)
        guard let first = Recorder.current, first.ready else { check("녹화 시작", false, ""); return }
        check("카운트다운 뒤 녹화 시작", first.marks?.state == .active, "")
        try? await Task.sleep(for: .seconds(1.5))
        await first.discard(restart: true)
        guard let r = Recorder.current, r !== first, r.ready, let overlay = r.overlay else { check("다시 녹화", false, ""); return }
        try? await Task.sleep(for: .milliseconds(500))
        overlay.down(at: CGPoint(x: rect.minX + 100, y: rect.minY + 200))
        overlay.key(KeyCombo(6, .command), characters: "z")
        try? await Task.sleep(for: .milliseconds(800))
        overlay.up()
        try? await Task.sleep(for: .milliseconds(1200))
        await r.stop()
        do {
            let asset = AVURLAsset(url: url), seconds = try await asset.load(.duration).seconds
            check("다시 녹화한 길이", seconds > 2 && seconds < 4, String(format: "%.2f초", seconds))
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            func frame(_ t: Double) async throws -> CGImage { try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
            let before = try await frame(0.1), during = try await frame(1.0), after = try await frame(seconds - 0.1)
            try? Library.writePNG(during, to: dir.appendingPathComponent("record-frame.png"), scale: 1)
            let k = during.width / 400
            // 고리의 테두리(반지름 20)와 키 상자 안쪽.
            // 녹화가 시작되는 시점이 조금씩 달라서 누르고 있던 동안을 여러 번 본다.
            var held: [[UInt8]] = []
            for t in stride(from: 0.4, through: 1.4, by: 0.1) { held.append(EditorTest.pixel(try await frame(t), 120 * k, 200 * k)) }
            let ring = [before, after].map { EditorTest.pixel($0, 120 * k, 200 * k) }
            func yellow(_ p: [UInt8]) -> Bool { p[0] > 180 && p[1] > 140 && Int(p[2]) < Int(p[0]) - 60 }
            check("영상에 클릭 표시", held.filter(yellow).count >= 4 && !yellow(ring[0]) && !yellow(ring[1]), "\(held.map { Int($0[0]) })")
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
        let clip = dir.appendingPathComponent("record-gif.mov"), gif = dir.appendingPathComponent("record-gif.gif")
        await Recorder.start(rect, on: screen, options: RecordOptions(systemAudio: true, gif: true), url: clip)
        try? await Task.sleep(for: .seconds(1.5))
        await Recorder.current?.stop()
        let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
        check("GIF 녹화", (12...40).contains(frames) && !FileManager.default.fileExists(atPath: clip.path), "\(frames)장")
        check("녹화가 끝나면 정리", Recorder.current == nil && Capture.visibleWindows.isEmpty, "")
    }
}
