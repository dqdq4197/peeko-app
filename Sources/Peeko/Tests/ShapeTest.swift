@testable import PeekoCore
import AppKit
import SwiftUI

/// 사각형의 둥근 모서리와, 사각형과 타원의 비치는 채우기를 본다.
@MainActor
enum ShapeTest {
    private static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static let blue = CGColor(srgbRed: 0.15, green: 0.5, blue: 1, alpha: 1)

    /// 디자인을 한 장으로 보는 그림.
    static func sheet(_ dir: URL) async {
        let W = 1200, H = 760
        let c = CGContext(data: nil, width: W * 2, height: H * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: 2, y: 2)
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        func say(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium) { (s as NSString).draw(at: P(x, y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]) }
        func box(_ r: CGRect, _ g: CGColor, _ k: CGFloat = 14) { c.setFillColor(g); c.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)); c.fillPath() }
        let ink = NSColor(white: 0.12, alpha: 1), pale = NSColor(white: 0.42, alpha: 1)
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), blue = CGColor(srgbRed: 0.15, green: 0.5, blue: 1, alpha: 1), yellow = CGColor(srgbRed: 1, green: 0.74, blue: 0.1, alpha: 1), green = CGColor(srgbRed: 0.2, green: 0.75, blue: 0.35, alpha: 1)
        var marks: [Mark] = []
        func put(_ t: Tool, _ r: CGRect, _ color: CGColor, _ kind: Int, _ style: Int = 1, _ w: CGFloat = 5) {
            var m = Mark(tool: t, start: P(r.minX * 2, r.minY * 2), end: P(r.maxX * 2, r.maxY * 2), color: color, width: w * 2); m.style = t == .rect ? style : 0
            m.dash = kind == 1; m.sheer = kind == 2; m.filled = kind == 3; marks.append(m)
        }
        for (i, n) in ["테두리만", "점선", "비치게", "꽉 채우기"].enumerated() { say(n, 190 + CGFloat(i) * 250, 706, 18, ink, .semibold) }
        for (j, n) in ["각지게", "둥글게", "타원"].enumerated() {
            let y = 590 - CGFloat(j) * 125; say(n, 45, y + 34, 17, pale)
            for i in 0..<4 { let x = 190 + CGFloat(i) * 250; say("바다 앞 숙소", x + 42, y + 34, 20, ink, .bold); put(j == 2 ? .ellipse : .rect, CGRect(x: x, y: y, width: 200, height: 92), blue, i, j == 1 ? 1 : 0) }
        }
        say("실제로 쓰면", 45, 262, 17, pale)
        box(CGRect(x: 190, y: 30, width: 450, height: 260), CGColor(gray: 0.955, alpha: 1), 18); box(CGRect(x: 680, y: 30, width: 460, height: 260), CGColor(srgbRed: 0.11, green: 0.13, blue: 0.18, alpha: 1), 18)
        say("제주 1박 2일", 220, 236, 22, ink, .bold); say("숙소 128,000원", 220, 190, 17, ink); say("렌터카 54,000원", 220, 156, 17, ink); say("합계 182,000원", 220, 106, 20, ink, .bold)
        box(CGRect(x: 480, y: 58, width: 130, height: 46), CGColor(srgbRed: 0.18, green: 0.42, blue: 1, alpha: 1), 12); say("예약하기", 513, 70, 17, .white, .semibold)
        say("첫째 날", 712, 238, 16, NSColor(white: 0.7, alpha: 1)); say("해안 도로 산책", 712, 196, 21, .white, .bold); say("시장에서 저녁", 712, 142, 18, .white); say("숙소 도착", 712, 96, 18, .white)
        put(.rect, CGRect(x: 470, y: 47, width: 150, height: 68), red, 0, 1, 4); put(.rect, CGRect(x: 208, y: 96, width: 180, height: 44), yellow, 2, 1, 3)
        put(.rect, CGRect(x: 698, y: 184, width: 190, height: 50), green, 2, 1, 3); put(.ellipse, CGRect(x: 694, y: 84, width: 122, height: 46), yellow, 2, 1, 3)
        NSGraphicsContext.restoreGraphicsState()
        let e = Editor(image: c.makeImage()!, scale: 2, defaults: nil), v = CanvasView(editor: e)
        e.drawing.marks = marks; e.tool = .rect; e.style = 1; e.sheer = true
        e.color = Color(red: 0.15, green: 0.5, blue: 1)
        let size = CGSize(width: 1260, height: 930), w = NSWindow(contentRect: CGRect(origin: P(-20000, -20000), size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: v, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded(); await Moment.pass(600)
        EditorTest.snapshot(host, dir.appendingPathComponent("shape-sheet.png"))
        e.tool = .ellipse; e.filled = false; e.sheer = true; await Moment.pass(600)
        EditorTest.snapshot(host, dir.appendingPathComponent("shape-oval.png")); w.close()
    }
    /// 글 모양 시안.
    static func words(_ dir: URL) async {
        let look = Editor(image: CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!, scale: 1, defaults: nil)
        look.tool = .text; look.font = 3
        let pane = NSHostingView(rootView: TextPanel(editor: look).background(Color(white: 0.97))), pw = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 230, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: .aqua); pw.contentView = pane; let ps = pane.fittingSize; pw.setContentSize(ps); await Moment.pass(300)
        let file = dir.appendingPathComponent("text-pane.png"); EditorTest.snapshot(pane, file); pw.close()
        let W = 1240, H = 860
        let c = CGContext(data: nil, width: W * 2, height: H * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: 2, y: 2); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        func say(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium) { (s as NSString).draw(at: P(x, y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]) }
        func box(_ r: CGRect, _ g: CGColor, _ k: CGFloat = 16) { c.setFillColor(g); c.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)); c.fillPath() }
        let ink = NSColor(white: 0.12, alpha: 1), pale = NSColor(white: 0.42, alpha: 1)
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), yellow = CGColor(srgbRed: 1, green: 0.84, blue: 0.1, alpha: 1), dark = CGColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1)
        var marks: [Mark] = []
        func put(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ style: Int, _ color: CGColor, font: Int = 0, _ change: (inout Mark) -> Void = { _ in }) {
            var m = Mark(tool: .text, start: P(x * 2, y * 2), end: P(x * 2, y * 2), color: color, width: size * 2 / 6, text: s); m.style = style; m.font = font; change(&m); marks.append(m)
        }
        for (i, n) in ["글자만", "외곽선", "상자", "비치는 상자  새로", "형광 밑칠  새로", "자판 모양  새로"].enumerated() {
            let x = 50 + CGFloat(i % 3) * 270, y = 800 - CGFloat(i / 3) * 140; say(n, x, y, 15, i > 2 ? .systemBlue : pale, .semibold)
        }
        box(CGRect(x: 310, y: 728, width: 184, height: 60), CGColor(srgbRed: 0.45, green: 0.62, blue: 0.78, alpha: 1), 12)
        put("여기를 눌러요", 50, 748, 28, 0, red); put("여기를 눌러요", 322, 748, 28, 1, red); put("여기를 눌러요", 602, 748, 28, 2, red)
        put("여기를 눌러요", 62, 608, 28, 4, blue); put("이번 주말은\n바다로 떠나요", 328, 616, 28, 3, yellow); put("⌘⇧4 캡처", 592, 604, 28, 5, dark)
        say("서체", 50, 520, 15, pale, .semibold)
        for i in 0..<4 { put("바다 여행 24", 50 + CGFloat(i) * 184, 474, 23, 0, dark, font: i); say(["기본", "둥근", "고정폭", "명조"][i], 50 + CGFloat(i) * 184, 442, 13, pale) }
        say("굵기", 50, 396, 15, pale, .semibold); put("보통 굵기", 50, 354, 24, 0, dark) { $0.heft = 0 }; put("굵게", 190, 354, 24, 0, dark)
        say("맞춤", 320, 396, 15, pale, .semibold)
        for i in 0..<3 { put("첫째 날\n해안 도로 산책", 332 + CGFloat(i) * 184, 358, 20, 2, i == 1 ? blue : dark) { $0.align = i } }
        say("Aa를 누르면", 940, 800, 15, pale, .semibold)
        if let i = NSImage(contentsOf: file) { c.setShadow(offset: CGSize(width: 0, height: -4), blur: 30, color: CGColor(gray: 0, alpha: 0.3)); box(CGRect(x: 940, y: 785 - ps.height * 1.1, width: ps.width * 1.1, height: ps.height * 1.1), CGColor(gray: 0.97, alpha: 1)); c.setShadow(offset: .zero, blur: 0, color: nil); i.draw(in: CGRect(x: 940, y: 785 - ps.height * 1.1, width: ps.width * 1.1, height: ps.height * 1.1).insetBy(dx: 2, dy: 6)) }
        say("실제로 쓰면", 50, 286, 15, pale, .semibold)
        box(CGRect(x: 50, y: 30, width: 560, height: 240), CGColor(gray: 0.95, alpha: 1)); box(CGRect(x: 640, y: 30, width: 550, height: 240), CGColor(srgbRed: 0.11, green: 0.13, blue: 0.18, alpha: 1))
        say("제주 1박 2일", 80, 222, 22, ink, .bold); say("숙소 128,000원", 80, 182, 16, ink); say("렌터카 54,000원", 80, 152, 16, ink)
        box(CGRect(x: 80, y: 62, width: 130, height: 46), CGColor(srgbRed: 0.18, green: 0.42, blue: 1, alpha: 1), 12); say("예약하기", 113, 74, 17, .white, .semibold)
        put("오늘까지 할인!", 262, 224, 22, 3, yellow); put("여기서 바로 예약해요", 300, 82, 19, 4, blue) { $0.tail = P(-168, 4) }
        say("첫째 날", 672, 226, 15, NSColor(white: 0.7, alpha: 1)); say("해안 도로 산책", 672, 190, 21, .white, .bold); say("시장에서 저녁", 672, 150, 17, .white)
        put("⌘F 로 찾기", 900, 190, 22, 5, CGColor(gray: 1, alpha: 1)); put("일정은 끌어서\n바꿀 수 있어요", 900, 118, 19, 4, yellow) { $0.align = 1 }
        put("느긋하게 걷기", 672, 82, 24, 0, yellow, font: 3)
        NSGraphicsContext.restoreGraphicsState()
        let e = Editor(image: c.makeImage()!, scale: 2, defaults: nil), v = CanvasView(editor: e)
        e.drawing.marks = marks; e.tool = .text; e.style = 4; e.color = Color(red: 0.15, green: 0.5, blue: 1)
        let size = CGSize(width: 1300, height: 1030), w = NSWindow(contentRect: CGRect(origin: P(-20000, -20000), size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: v, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); host.layoutSubtreeIfNeeded(); await Moment.pass(600)
        EditorTest.snapshot(host, dir.appendingPathComponent("text-sheet.png")); w.close()
    }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        await sheet(dir); await words(dir)
        func mark(_ t: Tool, _ r: CGRect, _ style: Int = 0, width: CGFloat = 10, _ change: (inout Mark) -> Void = { _ in }) -> Mark {
            var m = Mark(tool: t, start: r.origin, end: P(r.maxX, r.maxY), color: blue, width: width); m.style = style; change(&m); return m
        }
        func ink(_ m: Mark, _ back: CGFloat = 1) -> (Int, Int) -> [Int] {
            let c = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 2400, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(gray: back, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            let e = Editor(image: c.makeImage()!, scale: 1, defaults: nil); e.drawing.marks = [m]
            c.draw(e.renderer.export(e.drawing)!, in: CGRect(x: 0, y: 0, width: 600, height: 400))
            let d = Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: 400 * 2400))
            return { x, y in (0..<3).map { Int(d[(399 - y) * 2400 + x * 4 + $0]) } }
        }
        let r = CGRect(x: 100, y: 80, width: 300, height: 200), white = [255, 255, 255]

        // 네 모서리만 비고 변은 그대로다.
        let sharp = ink(mark(.rect, r)), soft = ink(mark(.rect, r, 1)), ends = [(100, 80), (399, 80), (100, 279), (399, 279)]
        check("둥근 모서리", ends.allSatisfy { sharp($0.0, $0.1) != white && soft($0.0, $0.1) == white } && soft(250, 80) == sharp(250, 80) && soft(100, 180) == sharp(100, 180), "\(soft(100, 80))")
        let full = ink(mark(.rect, r, 1) { $0.filled = true })
        check("채운 사각형도 둥글게", ends.allSatisfy { full($0.0, $0.1) == white } && full(250, 180) == sharp(250, 80), "\(full(250, 180))")
        let thin = mark(.rect, r, 1, width: 4).corner, thick = mark(.rect, r, 1, width: 10).corner, small = mark(.rect, CGRect(x: 0, y: 0, width: 200, height: 24), 1).corner
        check("둥근 정도는 굵기를 따르되 작은 사각형은 알약이 되지 않기", thin < thick && small < 9 && mark(.rect, r).corner == 0 && mark(.ellipse, r, 1).corner == 0, "\(thin) \(thick) \(small)")
        var sizes = true   // 끄는 동안 지나는 어떤 크기에서도 그려진다.
        for w in [0, 0.5, 1, 3, 40, 900] as [CGFloat] { for h in [0, 0.5, 2, 30, 700] as [CGFloat] { for k in 0..<4 {
            let m = mark(.rect, CGRect(x: 10, y: 10, width: w, height: h), 1) { $0.dash = k == 1; $0.sheer = k == 2; $0.filled = k == 3 }
            _ = ink(m); if m.corner * 2 > min(w, h) + 0.001 { sizes = false }
        } } }
        check("아주 작은 사각형도 둥글게", sizes, "")

        // 비치는 채우기
        for t in [Tool.rect, .ellipse] {
            let m = mark(t, r, 1) { $0.sheer = true }, light = ink(m), dark = ink(m, 0.1), edge = light(250, 80), a = light(250, 180), b = dark(250, 180)
            check("\(t == .rect ? "사각형" : "타원") 비치게", a[0] > 190 && a[0] < 230 && a[2] > 250 && b[0] < 40 && b[2] > 60 && edge == sharp(250, 80) && light(20, 20) == white, "\(a) \(b) \(edge)")
        }
        // 안쪽을 두 번 칠하거나 테두리 옆에 틈이 생기지 않는다.
        let glass = ink(mark(.rect, r, 1) { $0.sheer = true }), row = (108...392).map { glass($0, 180) }
        check("비치는 곳은 고르게", Set(row).count == 1, "\(Set(row).count)")
        let both = ink(mark(.rect, r, 1) { $0.sheer = true; $0.dash = true })
        check("비치게 채우면 점선이 아니다", (130...370).allSatisfy { both($0, 80) == sharp(250, 80) }, "")
        // 점선은 돌려도 좌우와 위아래가 같다.
        let dots = ink(mark(.rect, r, 1) { $0.dash = true }), on = (120..<380).map { dots($0, 80) != white }
        check("둥근 점선은 토막마다 고르게", on.contains(true) && on.contains(false) && (105..<395).allSatisfy { x in let a = dots(x, 80), b = dots(499 - x, 279); return abs(a[0] - b[0]) < 40 }, "")

        // 저장하고 열기
        let m = mark(.rect, r, 1) { $0.sheer = true }, data = try! JSONEncoder().encode(m), back = try! JSONDecoder().decode(Mark.self, from: data)
        var o = try! JSONSerialization.jsonObject(with: data) as! [String: Any]; o["sheer"] = nil
        let old = try! JSONDecoder().decode(Mark.self, from: JSONSerialization.data(withJSONObject: o))
        check("둥글고 비치는 사각형 저장하고 열기", back.sheer && back.style == 1 && !old.sheer, "")

        // 비치는 곳 위에도 그릴 수 있게 테두리로 잡고, 상자로 고를 때는 칠한 곳에 닿으면 고른다.
        let inside = CGRect(x: 230, y: 160, width: 20, height: 20)
        check("비치는 사각형 고르기", !m.hit(P(250, 180), inside: false) && m.hit(P(250, 180)) && m.hit(P(250, 80), inside: false) && m.touches(inside) && !mark(.rect, r, 1).touches(inside), "")

        // 배율이 적히지 않은 큰 이미지에서는 표시가 이미지에 맞춰 커진다. 캡처한 것과 보통 크기, 길게 이은 것은 그대로다.
        let screens: [(Int, Int, CGFloat, CGFloat)] = [(3840, 2400, 1, 2), (2400, 3840, 1, 2), (3840, 2400, 2, 2), (1600, 1000, 1, 1), (1200, 20000, 1, 1), (5760, 3600, 1, 3)]
        let wrong = screens.filter { abs(Editor.unit($0.0, $0.1, scale: $0.2) - $0.3) > 1e-9 }
        let wide = Editor(image: CGContext(data: nil, width: 3840, height: 2400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!, scale: 1, defaults: nil)
        wide.tool = .arrow; let bold = wide.newMark(P(10, 10)); wide.drawing.marks = [bold]; wide.thickness = 9; wide.selected = bold.id
        check("큰 이미지에서는 표시도 굵게", wrong.isEmpty && bold.width == 8 && wide.thickness == 4 && wide.scale == 1, "\(wrong) \(bold.width) \(wide.thickness)")

        // 막대에서 고르기
        let c = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let name = "peeko.shape.\(UUID().uuidString)", box = UserDefaults.box(name)
        defer { box.removePersistentDomain(forName: name) }
        let e = Editor(image: c.makeImage()!, scale: 1, defaults: box)
        e.tool = .rect; e.pickFill(1); e.style = 1
        e.tool = .ellipse; e.pickFill(2); let oval = e.newMark(P(10, 10))
        e.tool = .rect; let next = e.newMark(P(10, 10)), shown = e.fillKind
        check("사각형과 타원의 채우기", oval.sheer && !oval.isDashed && oval.style == 0 && next.sheer && !next.isDashed && next.style == 1 && shown == 2, "\(shown)")
        let again = Editor(image: c.makeImage()!, scale: 1, defaults: box); again.tool = .rect
        check("다음에 열어도 둥글고 비치게", again.sheer && again.style == 1, "")
        e.drawing.marks = [mark(.rect, r)]; e.selected = e.drawing.marks[0].id
        let first = e.drawing.marks[0]; var kinds: [Int] = [], undone = true
        for k in [2, 1, 3, 2, 0] { let was = e.drawing.marks; e.pickFill(k); kinds.append(e.fillKind); let now = e.drawing.marks; e.undo(); undone = undone && e.drawing.marks == was; e.redo(); undone = undone && e.drawing.marks == now }
        check("고른 사각형의 채우기를 바꾸고 한 번에 되돌리기", kinds == [2, 1, 3, 2, 0] && undone && e.drawing.marks[0].rect == first.rect, "\(kinds) \(undone)")
    }
}
