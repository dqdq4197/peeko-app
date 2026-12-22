import AppKit
import ScreenCaptureKit

/// 모든 화면에서 실제로 녹화하며 노치와 알약의 모양, 움직임, 버튼을 확인한다: open build/Softshot.app --args --notch-test <폴더>
@MainActor
enum IslandTest {
    /// 설정이 색을 붙잡지 않아 계속 살아 있는 값을 쓴다.
    private static let sky = CGColor(red: 0.45, green: 0.6, blue: 0.8, alpha: 1)
    static func run(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)") }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        for (n, screen) in NSScreen.screens.enumerated() {
            let who = Island.notch(of: screen) == nil ? "알약" : "노치", island = Island.on(screen), f = screen.frame
            /// 우리 창만 담는다. 뒤는 비어 있어 모양이 그대로 보인다.
            @discardableResult func shot(_ name: String) async -> (CGFloat, CGFloat)? {
                guard let p = island.panel, let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                      let d = all.displays.first(where: { $0.displayID == screen.displayID }), let w = all.windows.first(where: { $0.windowID == CGWindowID(p.windowNumber) }) else { return nil }
                let r = CGRect(x: f.midX - 240, y: f.maxY - 150, width: 480, height: 150), c = SCStreamConfiguration()
                c.sourceRect = Capture.sourceRect(r, inScreenFrame: f); c.width = 960; c.height = 300; c.showsCursor = false
                c.backgroundColor = Self.sky
                guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: [w]), configuration: c) else { return nil }
                try? Library.writePNG(i, to: dir.appendingPathComponent("notch\(n)-\(name).png"), scale: 2)
                // 검은 모양의 왼쪽과 오른쪽 끝. 글자가 없는 높이에서 잰다.
                let y = 300 - Int((island.notch == nil ? f.maxY - screen.visibleFrame.maxY + 18 : 16) * 2)
                let dark = stride(from: 0, to: 960, by: 2).filter { EditorTest.pixel(i, $0, y).prefix(3).allSatisfy { $0 < 30 } }
                return dark.isEmpty ? nil : (CGFloat(dark.first!) / 2, CGFloat(dark.last! + 2) / 2)
            }
            func point(_ p: CGPoint) { Island.mouse = { p }; island.track() }
            func click(_ x: CGFloat, _ fromTop: CGFloat) {
                guard let p = island.panel else { return }
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.postEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: p.frame.width / 2 + x, y: p.frame.height - fromTop), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                }
            }
            Island.mouse = { CGPoint(x: f.midX, y: f.midY) }
            island.toast("복사했습니다")
            await wait(120); await shot("toast0")
            await wait(500); await shot("toast1")
            check("\(who): 알림", island.mode == .toast && island.panel?.ignoresMouseEvents == true, "\(island.panel?.frame ?? .zero)")
            island.toast("녹화를 시작할 수 없습니다: 디스플레이를 찾을 수 없어서 두 줄로 길게 나오는 안내 문장입니다")
            await wait(600); await shot("toast2")
            await wait(4100)
            check("\(who): 알림이 사라지면 창도 닫힘", island.panel == nil, "")

            let rect = CGRect(x: f.midX - 150, y: f.midY - 100, width: 300, height: 200), url = dir.appendingPathComponent("notch\(n).mov")
            try? FileManager.default.removeItem(at: url)
            await Recorder.start(rect, on: screen, options: RecordOptions(style: .island), url: url)
            guard let r = Recorder.current, r.ready else { check("\(who): 녹화 시작", false, ""); continue }
            let began = CACurrentMediaTime()
            await wait(200)
            check("\(who): 시작할 때 펼쳐짐", island.mode == .open && r.controls == nil, "")
            await shot("open")
            await wait(2700)
            check("\(who): 잠시 뒤 접힘", island.mode == .compact, "")
            // 접힌 창의 빈 곳은 아래에 있는 창이 받아야 한다.
            let spot = CGPoint(x: island.area.minX + 20, y: island.area.midY), loose = island.panel!.ignoresMouseEvents
            point(CGPoint(x: island.area.minX - 6, y: island.area.minY - 6))
            check("\(who): 빈 곳은 클릭이 통과", loose && island.panel!.ignoresMouseEvents, "")
            await shot("compact")
            point(spot); let took = !island.panel!.ignoresMouseEvents; await wait(90)
            let g = [await shot("grow0"), await shot("grow1")].compactMap { $0 }
            await wait(600)
            check("\(who): 가운데에서 양쪽으로 커짐", g.count == 2 && g.allSatisfy { abs($0.0 + $0.1 - 480) < 6 }, "\(g.map { "\($0.0)~\($0.1)" })")
            check("\(who): 마우스를 올리면 펼쳐짐", took && island.mode == .open, "")
            // 첫 버튼(일시정지)
            let bx: CGFloat = island.notch == nil ? -290 / 2 + 290 - 10 - (32 * 3 + 46 + 12) + 16 : -(34 * 3 + 48 + 30) / 2 + 17
            let by: CGFloat = island.notch.map { $0.height + 24 } ?? 31
            let real = CACurrentMediaTime() - began, told = r.elapsed
            check("\(who): 표시 시간이 실제와 같음", told == Int(real) || told == Int(real + 0.3), String(format: "실제 %.2f초, 표시 %d초", real, told))
            click(bx, by); await wait(350)
            let paused = r.paused, stopped = r.elapsed
            await wait(1300)
            check("\(who): 멈춘 동안 시간도 멈춤", r.elapsed == stopped, "")
            await shot("paused")
            click(bx, by); await wait(300)
            check("\(who): 일시정지와 계속", paused && !r.paused && island.panel?.isKeyWindow == false, "")
            island.toast("알림이 겹쳐도 마우스가 올라와 있으면 그대로"); await wait(100)
            let held = island.mode == .open
            point(CGPoint(x: f.midX, y: f.midY)); await wait(500)
            check("\(who): 녹화 중 알림", held && island.mode == .toast, "")
            await wait(2200)
            check("\(who): 알림 뒤 녹화로 돌아옴", island.mode == .compact, "")
            await r.discard(restart: true)
            check("\(who): 다시 녹화", Recorder.current !== r && Island.showing(Recorder.current!) === island && island.mode == .open, "")
            await wait(300)
            click(bx + (island.notch == nil ? 16 + 4 + 23 : 17 + 10 + 24), by)   // 정지
            await wait(1200)
            check("\(who): 정지하면 저장하고 닫힘", Recorder.current == nil && island.panel == nil && FileManager.default.fileExists(atPath: url.path), "")
        }
        for (n, screen) in NSScreen.screens.enumerated() {
            let f = screen.frame, url = dir.appendingPathComponent("auto\(n).mov"), rect = CGRect(x: f.midX - 150, y: f.midY - 100, width: 300, height: 200)
            try? FileManager.default.removeItem(at: url)
            await Recorder.start(rect, on: screen, options: RecordOptions(style: .auto), url: url)
            guard let r = Recorder.current, r.ready else { check("자동 \(n): 녹화 시작", false, ""); continue }
            await wait(500)
            if Island.notch(of: screen) != nil { check("자동 \(n): 노치 화면은 아일랜드", r.controls == nil && Island.showing(r) != nil, "") } else {
                let c = r.controls?.frame ?? .zero
                check("자동 \(n): 일반 화면은 영역 아래 막대", Island.showing(r) == nil && c.maxY <= rect.minY && f.contains(c) && r.controls?.isMovableByWindowBackground == true, "\(c)")
            }
            await r.stop()
            await wait(700)
        }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("notch.txt"), atomically: true, encoding: .utf8)
    }
}
