import AppKit
import ScreenCaptureKit
import SwiftUI

/// 유리 막대, 채워지는 슬라이더, 패널에 맞춰 높아지는 창을 실제 화면에서 확인한다.
@MainActor
enum SurfaceTest {
    private final class Box: ObservableObject { @Published var v: CGFloat = 0.1 }
    private struct Sample: View {
        @ObservedObject var box: Box
        var body: some View { FillSlider(name: "여백", value: $box.v, range: 0...0.3, normal: 0.06).padding(10) }
    }

    static func live(_ window: NSWindow, _ editor: Editor, _ room: PanelRoom, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        // 창 높이. 작은 화면에서는 화면 높이까지만 커지고, 아래에 닿으면 위로 올라간다.
        let tight = CGRect(x: 0, y: 70, width: 1470, height: 850), low = CGRect(x: 100, y: 90, width: 1040, height: 500)
        check("화면을 넘지 않기", PanelRoom.grown(low, to: 1000, in: tight) == CGRect(x: 100, y: 78, width: 1040, height: 834)
              && PanelRoom.grown(low, to: 700, in: tight) == CGRect(x: 100, y: 78, width: 1040, height: 700)
              && PanelRoom.grown(CGRect(x: 0, y: 400, width: 1040, height: 500), to: 700, in: tight) == CGRect(x: 0, y: 200, width: 1040, height: 700)
              && PanelRoom.grown(low, to: 400, in: tight) == nil, "")
        let screen = window.screen!.visibleFrame
        window.setFrame(CGRect(x: screen.midX - 550, y: screen.midY - 260, width: 1100, height: 560), display: true)
        await wait(500)
        let first = window.frame
        editor.toggleBackdrop()
        var heights: [CGFloat] = []
        for _ in 0..<60 { heights.append(window.frame.height); await wait(8) }
        await wait(300)
        let big = window.frame, between = Set(heights.filter { $0 > first.height && $0 < big.height }).count
        check("배경을 열면 창이 높아지기", big.height > first.height + 100 && screen.contains(big) && between >= 5 && zip(heights, heights.dropFirst()).allSatisfy { $1 >= $0 },
              "\(Int(first.height)) → \(Int(big.height)), 화면 \(Int(screen.height)), 중간 \(between)번")
        let gaps = zip(room.steps, room.steps.dropFirst()).map { ($1.at - $0.at) * 1000 }
        check("창이 끊기지 않고 커지기", gaps.count > 10 && gaps.sorted()[gaps.count / 2] < 18, "한 번 \(gaps.map { Int($0) }) ms, 크기 바꾸기 \(room.steps.map { Int($0.cost * 1000) }) ms")
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await wait(400)
            await shot(window.frame, window, dir.appendingPathComponent("glass-panel-\(dark ? "dark" : "light").png"))
        }
        editor.toggleBackdrop()
        await wait(700)
        check("닫으면 원래 높이로", window.frame == first, "\(window.frame) / \(first)")
        editor.toggleBackdrop()
        await wait(700)
        window.setFrameOrigin(CGPoint(x: window.frame.minX - 40, y: window.frame.minY))
        editor.toggleBackdrop()
        await wait(700)
        check("옮긴 창은 옮긴 자리에서 줄기", window.frame.size == first.size && window.frame.minX == first.minX - 40, "\(window.frame)")
        editor.toggleBackdrop()
        await wait(700)
        let mine = CGRect(x: window.frame.minX, y: window.frame.minY + 30, width: 1060, height: window.frame.height - 60)
        window.setFrame(mine, display: true)
        await wait(100)
        editor.toggleBackdrop()
        await wait(700)
        check("직접 바꾼 크기는 그대로", window.frame == mine, "\(window.frame)")
        editor.toggleBackdrop(); await wait(60); editor.toggleBackdrop()
        await wait(800)
        check("빠르게 여닫아도 제자리", window.frame == mine, "\(window.frame)")

        // 옵션 막대와 배율 막대
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            editor.tool = .arrow
            await wait(600)
            await shot(window.frame, window, dir.appendingPathComponent("glass-bar-\(dark ? "dark" : "light").png"))
        }
        window.appearance = nil
        editor.tool = .select

        // 슬라이더를 실제 마우스 이벤트로 끌고 두 번 클릭한다.
        let box = Box(), small = NSWindow(contentRect: CGRect(x: screen.midX - 126, y: screen.midY, width: 252, height: 54), styleMask: [.titled], backing: .buffered, defer: false)
        small.isReleasedWhenClosed = false
        small.contentView = FirstMouseHost(rootView: Sample(box: box))
        small.makeKeyAndOrderFront(nil)
        await wait(200)
        func mouse(_ t: NSEvent.EventType, _ x: CGFloat) {
            small.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: 10 + x, y: 27), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: small.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        mouse(.leftMouseDown, 60); await wait(30); mouse(.leftMouseDragged, 116); await wait(30); mouse(.leftMouseDragged, 174); await wait(30)
        let dragged = box.v
        mouse(.leftMouseUp, 174); await wait(60)
        check("막대 끌기", abs(dragged - 0.225) < 0.003, String(format: "%.3f ", dragged))
        for _ in 0..<2 { mouse(.leftMouseDown, 150); await wait(20); mouse(.leftMouseUp, 150); await wait(40) }
        await wait(400)
        check("두 번 클릭하면 기본값", box.v == 0.06, String(format: "%.3f", box.v))
        small.close()

        // 녹화 막대: 밝은 곳과 어두운 곳, 글자가 많은 곳 위에서 읽히는지 본다.
        let spot = CGRect(x: screen.midX - 380, y: screen.midY - 200, width: 760, height: 400)
        let back = NSWindow(contentRect: spot, styleMask: .borderless, backing: .buffered, defer: false)
        back.isReleasedWhenClosed = false
        back.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            Color.white.overlay(Text(String(repeating: "글자가 많은 흰 문서 ", count: 110)).font(.system(size: 13)).foregroundStyle(.black).padding(8))
            LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
        })
        back.level = .floating
        back.orderFrontRegardless()
        var bars: [NSPanel] = []
        for x in [32, 412] as [CGFloat] {
            let p = KeyPanel(contentRect: CGRect(x: spot.minX + x, y: spot.minY + 30, width: 340, height: 350), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false; p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar
            let m = RecordBarModel()
            m.place(.init(x: 0, width: 336, above: false))
            p.contentView = NSHostingView(rootView: VStack(spacing: 8) { RecordBar(model: m, run: { _ in }, cancel: {}); RecordPopup(model: m).frame(width: 336) })
            p.orderFrontRegardless()
            bars.append(p)
            m.drawer = x < 100 ? .more : .ratio
        }
        await wait(700)
        await shot(spot, back, dir.appendingPathComponent("glass-record.png"))
        bars.forEach { $0.close() }
        back.close()
        window.makeKeyAndOrderFront(nil)
        await wait(200)
    }

    /// 유리는 뷰 그림에 담기지 않아 화면에서 직접 찍는다. 이 앱의 창만 담는다.
    private static func shot(_ rect: CGRect, _ window: NSWindow, _ url: URL) async {
        guard let screen = window.screen, let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = all.displays.first(where: { $0.displayID == id }) else { return }
        let c = SCStreamConfiguration()
        c.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        c.width = Int(rect.width * 2); c.height = Int(rect.height * 2); c.showsCursor = false
        let own = all.windows.filter { $0.owningApplication?.processID == getpid() }
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, including: own), configuration: c) else { return }
        try? Library.writePNG(image, to: url, scale: 2)
    }
}
