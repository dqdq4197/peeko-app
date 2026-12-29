@testable import PeekoCore
import AppKit
import SwiftUI

/// 글 모양(비치는 상자, 형광 밑칠, 자판), 명조, 굵기, 맞춤, 끌어서 폭 정하기를 점검한다.
@MainActor
enum TextLookTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let paper = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        paper.setFillColor(CGColor(srgbRed: 0.8, green: 0.88, blue: 0.95, alpha: 1)); paper.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        paper.setFillColor(CGColor(gray: 0.2, alpha: 1)); for y in stride(from: 10, to: 600, by: 40) { paper.fill(CGRect(x: 0, y: y, width: 900, height: 3)) }
        let base = paper.makeImage()!, store = UserDefaults(suiteName: "textlook-\(UUID().uuidString)".box)!
        let e = Editor(image: base, scale: 1, defaults: store), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size)
        func settle(_ ms: Int = 80) async { host.layoutSubtreeIfNeeded(); await Moment.pass(ms) }
        await settle()
        func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: c.convert(p.applying(c.transform), to: nil), modifierFlags: .option, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(_ a: CGPoint, _ b: CGPoint) { c.mouseDown(with: event(.leftMouseDown, a)); c.mouseDragged(with: event(.leftMouseDragged, b)); c.mouseUp(with: event(.leftMouseUp, b)) }
        func type(_ s: String) { c.field?.string = s; c.textDidChange(Notification(name: NSText.didChangeNotification)) }
        func word(_ s: String, _ style: Int, font: Int = 0, align: Int = 0, wrap: CGFloat = 0) -> Mark {
            var m = Mark(tool: .text, start: P(200, 400), end: P(200, 400), color: CGColor(srgbRed: 0.1, green: 0.4, blue: 1, alpha: 1), width: 5, text: s)
            m.style = style; m.font = font; m.align = align; m.wrap = wrap; return m
        }
        func long(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(l)) }

        // 맞춤
        let two = "짧게\n조금 더 긴 줄", left = word(two, 2), mid = word(two, 2, align: 1), right = word(two, 2, align: 2)
        let ends = right.lines.map { $0.at.x + long($0.line) }, mids = mid.lines.map { $0.at.x + long($0.line) / 2 }
        check("왼쪽 맞춤은 전과 같음", left.lines.allSatisfy { $0.at.x == left.start.x }, "")
        check("가운데와 오른쪽 맞춤", abs(mids[0] - mids[1]) < 0.01 && abs(ends[0] - ends[1]) < 0.01 && mid.lines[0].at.x > left.lines[0].at.x + 5, "\(mids) \(ends)")
        check("맞춤을 바꿔도 상자는 그대로", left.textBox == mid.textBox && mid.textBox == right.textBox, "")
        let wide = word("짧게", 0, align: 2, wrap: 300)
        check("정한 폭 안에서 맞춤", abs(wide.lines[0].at.x + long(wide.lines[0].line) - 500) < 0.01, "")

        // 자판
        func caps(_ s: String) -> [String] { word(s, 5).keys.map { ($0.cap ? "[" : "") + $0.text + ($0.cap ? "]" : "") } }
        check("단축키만 자판으로", caps("⌘⇧4 캡처") == ["[⌘]", "[⇧]", "[4]", "캡처"], "\(caps("⌘⇧4 캡처"))")
        check("단축키가 없으면 통째로 자판 하나", caps("Enter") == ["[Enter]"] && caps("확인") == ["[확인]"], "\(caps("Enter"))")
        let rows = word("⌘C 복사\n⌘V 붙이기", 5), narrow = word("⌘C 복사하고 붙이기", 5, wrap: 120), free = word("⌘C 복사하고 붙이기", 5)
        check("자판도 줄이 바뀌고 접힘", Set(rows.keys.map { $0.box.minY }).count == 2 && Set(narrow.keys.map { $0.box.minY }).count > 1 && Set(free.keys.map { $0.box.minY }).count == 1, "")
        check("자판이 자리 안에 있음", [rows, narrow, free].allSatisfy { m in m.keys.allSatisfy { m.textBox.insetBy(dx: -1, dy: -1).contains($0.box) } }, "")
        check("빈 줄이 섞여도 자판이 멀쩡함", word("\n⌘C\n\n", 5).keys.count == 2 && word("  \n ", 5).keys.isEmpty && word("  ", 5).textBox.width.isFinite, "")

        // 모양마다 그려지고, 그린 것이 표시의 자리를 벗어나지 않는다.
        func ink(_ m: Mark) -> CGRect {
            let g = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 3600, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            Renderer.text(m, in: g)
            let p = g.data!.assumingMemoryBound(to: UInt8.self); var x0 = 900, x1 = -1, y0 = 600, y1 = -1
            for y in 0..<600 { for x in 0..<900 where p[y * 3600 + x * 4 + 3] > 8 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, 599 - y); y1 = max(y1, 599 - y) } }
            return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        }
        for (style, _, _) in Tool.text.variants.map({ ($0.value, 0, 0) }) { for font in 0...3 { for align in 0...2 {
            let m = word("⌘C 가나\n다라마바사", style, font: font, align: align), r = ink(m)
            if !(r.width > 40 && m.bounds.insetBy(dx: -2, dy: -2).contains(r)) { check("글이 표시 자리 안에 그려짐 (모양 \(style), 서체 \(font), 맞춤 \(align))", false, "\(r) ⊄ \(m.bounds)") }
        } } }
        check("모든 모양과 서체, 맞춤이 자리 안에 그려짐", true, "")
        var thin = word("굵기", 0, font: 3); let thick = ink(thin); thin.heft = 0
        check("명조가 있고 굵기가 갈림", Mark.font(3, 20).fontName == "AppleMyungjo" && ink(thin).width <= thick.width && thin.plump == 0 && word("굵기", 0, font: 3).plump > 0, Mark.font(3, 20).fontName)

        // 저장했다가 열기
        var d = Drawing(); d.marks = [word(two, 3, font: 3, align: 1, wrap: 200), word("⌘C", 5, align: 2), word("비침", 4)]; d.marks[0].heft = 0
        let back = (try? JSONDecoder().decode(Drawing.self, from: JSONEncoder().encode(d)))?.checked(in: CGRect(x: 0, y: 0, width: 900, height: 600))
        check("프로젝트에 모양, 서체, 굵기, 맞춤이 남음", back.map { b in zip(b.marks, d.marks).allSatisfy { $0.style == $1.style && $0.font == $1.font && $0.align == $1.align && $0.heft == $1.heft && $0.wrap == $1.wrap && $0.text == $1.text && $0.textBox == $1.textBox } && b.marks.count == 3 } == true, "")
        d.marks[0].font = 9; d.marks[0].align = -4; d.marks[0].style = 77
        let odd = d.checked(in: CGRect(x: 0, y: 0, width: 900, height: 600))?.marks[0]
        check("모르는 서체와 맞춤, 모양은 기본으로", odd?.font == 0 && odd?.align == 0 && odd?.style == 0, "")

        // 끌어서 폭 정하기
        e.tool = .text; e.style = 0; e.font = 0; e.bold = true; e.align = 0; e.textSize = 24
        drag(P(200, 400), P(420, 380)); type("끌어 놓은 폭에 맞춰서 이 글이 여러 줄로 접힙니다")
        await settle(); EditorTest.snapshot(host, dir.appendingPathComponent("text-width.png"))
        c.commitText(select: true); e.selected = nil; await settle(); EditorTest.snapshot(host, dir.appendingPathComponent("text-width-done.png"))
        var last = e.drawing.marks.last
        check("끌면 그 폭으로 접힘", abs((last?.wrap ?? 0) - 220) < 1.5 && (last?.lines.count ?? 0) > 1 && abs((last?.start.x ?? 0) - 200) < 1, "\(last?.wrap ?? -1)")
        e.undo(); check("끌어서 쓴 글도 한 번에 취소", e.drawing.marks.isEmpty, "")
        drag(P(420, 400), P(200, 380)); type("왼쪽으로"); c.commitText(select: true); last = e.drawing.marks.last
        check("왼쪽으로 끌어도 같은 자리", abs((last?.start.x ?? 0) - 200) < 1.5 && abs((last?.wrap ?? 0) - 220) < 1.5, "\(last?.start.x ?? -1)")
        e.undo()
        drag(P(200, 400), P(203, 400)); type("클릭"); c.commitText(select: true)
        check("살짝 떨린 클릭은 폭이 없음", e.drawing.marks.last?.wrap == 0, "")
        drag(P(200, 200), P(420, 200)); c.commitText()
        let before = e.drawing.marks.count; drag(P(500, 200), P(500, 200)); type("다음 글"); c.commitText(select: true)
        check("쓰지 않고 닫은 폭이 다음 글에 남지 않음", before == 1 && e.drawing.marks.last?.wrap == 0, "")

        // 고른 글에 굵기와 맞춤 바꾸기
        e.bold = false; e.align = 1; last = e.drawing.marks.last
        check("고른 글의 굵기와 맞춤을 바꿈", last?.heft == 0 && last?.align == 1 && last?.isBold == false, "")
        e.selected = e.drawing.marks.first?.id; let shown = e.bold && e.align == 0; e.selected = last?.id
        check("고른 글의 굵기와 맞춤이 막대에 보임", shown && !e.bold && e.align == 1, "")
        e.selected = nil; e.tool = .rect; e.tool = .text
        check("쓰던 굵기와 맞춤을 기억", !e.bold && e.align == 1 && e.newMark(.zero).heft == 0 && e.newMark(.zero).align == 1, "")
        e.bold = true; e.align = 0

        // 쓰는 동안의 모습이 마친 뒤와 같은 자리다.
        for (style, align, s) in [(3, 0, "형광 밑칠은\n줄마다 따로"), (4, 1, "비치는 상자\n가운데로 맞춘 글"), (2, 2, "오른쪽\n맞춤 상자"), (5, 0, "⌘C 복사")] {
            e.drawing.marks = []; e.style = style; e.align = align
            drag(P(300, 400), P(300, 400)); type(s); await settle()
            let f = c.field!.frame, m = { var m = e.newMark(P(300, 400)); m.text = s; m.style = style == 5 ? 2 : style; return m }(), k = c.transform.a
            let want = (m.textBox.midX + CGFloat(align - 1) * (m.textBox.width / 2 - m.boxPad)) * k + c.transform.tx, got = [f.minX, f.midX, f.maxX][align]
            check("쓰는 자리와 놓이는 자리가 같음 (모양 \(style))", abs(want - got) < 1, "\(want) \(got)")
            EditorTest.snapshot(host, dir.appendingPathComponent("typing-\(style).png"))
            c.commitText(select: true); await settle(); EditorTest.snapshot(host, dir.appendingPathComponent("typed-\(style).png"))
        }
        e.drawing.marks = []; e.style = 3; e.align = 0; drag(P(300, 400), P(300, 400)); await settle(); EditorTest.snapshot(host, dir.appendingPathComponent("typing-empty.png")); c.commitText()
        w.close()
    }
}
