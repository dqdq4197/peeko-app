@testable import PeekoCore
import AppKit
import SwiftUI

enum WindowStyleTest {
    private static func paint(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        return c.makeImage()!
    }
    /// 왼쪽 위를 원점으로 본 화소.
    private static func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> [Int] {
        var b = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: -x, y: y + 1 - i.height, width: i.width, height: i.height))
        return b.map(Int.init)
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let window = paint(400, 240) { c in
            c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 400, height: 240), cornerWidth: 24, cornerHeight: 24, transform: nil)); c.fillPath()
        }
        let paper = paint(300, 300) { $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
        guard let plain = WindowStyle.plain.dress(window, scale: 2, padding: 48, paper: nil), let shade = WindowStyle.shadow.dress(window, scale: 2, padding: 48, paper: nil),
              let wall = WindowStyle.wallpaper.dress(window, scale: 2, padding: 48, paper: paper) else { check("창 둘레", false, ""); return }
        check("창만", plain.width == 400 && pixel(plain, 0, 0)[3] == 0, "")
        let m = Int(WindowStyle.shadowMargin * 2), under = pixel(shade, shade.width / 2, m + 240 + 12), edges = [(shade.width / 2, shade.height - 1), (0, shade.height / 2), (shade.width - 1, shade.height / 2), (shade.width / 2, 0)].map { pixel(shade, $0.0, $0.1)[3] }
        check("그림자가 잘리지 않음", shade.width == 400 + m * 2 && under[3] > 40 && under[0] == 0 && edges.allSatisfy { $0 <= 2 }, "아래 \(under[3]), 가장자리 \(edges)")
        check("바탕화면 위의 창", wall.width == 400 + 192 && wall.height == 240 + 192 && pixel(wall, 1, 1) == [0, 0, 255, 255] && pixel(wall, wall.width / 2, wall.height / 2) == [255, 0, 0, 255]
              && pixel(wall, 97, 97)[2] > 100, "\(pixel(wall, 97, 97))")
        let a = dir.appendingPathComponent("framed.png"), b = dir.appendingPathComponent("bare.png")
        try? Library.writePNG(shade, to: a, scale: 2, framed: true); try? Library.writePNG(plain, to: b, scale: 2)
        check("꾸민 창에는 편집기 배경을 또 입히지 않음", Library.isFramed(a) && !Library.isFramed(b) && Library.loadImage(a)?.scale == 2, "")
        await keys(check: check)
    }
    /// ⇧를 누른 채 창을 고른다.
    @MainActor private static func keys(check: (String, Bool, String) -> Void) async {
        let screen = NSScreen.screens[0], g = screen.frame.origin
        func make(_ style: WindowStyle?) -> (KeyPanel, SelectionView, () -> SelectionResult?) {
            var got: SelectionResult?
            let v = SelectionView(screen: screen, image: paint(200, 100) { _ in }, mode: .area, windows: [(7, CGRect(x: g.x + 300, y: g.y + 300, width: 500, height: 350))], hint: "", loupe: false)
            v.takesWindow = true; v.style = style
            v.onFinish = { got = $0 }
            let p = KeyPanel.overlay(frame: screen.frame.offsetBy(dx: 0, dy: -20000), level: .normal)
            p.contentView = v
            p.orderFrontRegardless()
            return (p, v, { got })
        }
        func send(_ p: KeyPanel, _ t: NSEvent.EventType, _ x: CGFloat, _ f: NSEvent.ModifierFlags) {
            p.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: 400), modifierFlags: f, timestamp: 0, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        let (p1, v1, r1) = make(.plain)
        v1.control([])
        send(p1, .leftMouseDown, 400, .shift); send(p1, .leftMouseUp, 400, .shift)
        var ok = false
        if case .window? = r1() { ok = true }
        check("⇧ 클릭은 둘레를 바꿔 찍음", ok && v1.swaps && WindowStyle.plain.swapped == .wallpaper && WindowStyle.wallpaper.swapped == .shadow, "")
        let (p2, v2, r2) = make(nil)
        v2.control([])
        send(p2, .leftMouseDown, 400, .shift); send(p2, .leftMouseUp, 400, .shift)
        check("편집, 고정에서는 바뀌지 않음", r2() != nil && !v2.swaps, "")
        p1.close(); p2.close()
    }
    /// 실제 창과 실제 바탕화면으로 찍는다.
    @MainActor static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        let screen = NSScreen.main!, d = UserDefaults.standard, old = d.string(forKey: Pref.windowStyle)
        d.set(WindowStyle.wallpaper.rawValue, forKey: Pref.windowStyle)
        let w = NSWindow(contentRect: CGRect(x: screen.frame.midX - 260, y: screen.frame.midY - 130, width: 520, height: 260), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "창 캡처"
        w.contentView = NSHostingView(rootView: Form { Section("창 캡처") { WindowStylePicker() } }.formStyle(.grouped))
        w.orderFrontRegardless()
        await Moment.pass(700)
        for s in WindowStyle.allCases {
            do {
                let i = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), on: screen, style: s)
                try Library.writePNG(i, to: dir.appendingPathComponent("\(s.rawValue).png"), scale: 2)
                lines.append("PASS  \(s.title)  \(i.width) × \(i.height)")
            } catch { lines.append("FAIL  \(s.title)  \(error.localizedDescription)") }
        }
        w.close()
        if let old { d.set(old, forKey: Pref.windowStyle) } else { d.removeObject(forKey: Pref.windowStyle) }
        d.synchronize()
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
    }
}
