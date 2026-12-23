import AppKit
import SwiftUI

/// 함께 고른 표시의 줄과 간격 맞추기를 점검한다.
@MainActor
enum AlignTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host
        w.setContentSize(size)
        func shot(_ n: String) async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(450)); EditorTest.snapshot(host, dir.appendingPathComponent("align-\(n).png")) }
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1)
        func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint? = nil, _ change: (inout Mark) -> Void = { _ in }) -> Mark { var m = Mark(tool: t, start: a, end: b ?? a, color: red, width: 4); change(&m); return m }
        func same(_ v: [CGFloat]) -> Bool { v.max()! - v.min()! < 0.02 }
        func set(_ m: [Mark]) { e.selected = nil; e.drawing = Drawing(); e.drawing.marks = m; e.tool = .select; e.pick(Set(m.map(\.id))) }
        var boxes: [CGRect] { e.drawing.marks.map(\.snapRect) }

        check("정렬 그림이 모두 있음", Align.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "")

        // 종류와 크기가 다른 표시
        let mixed = [mark(.rect, P(100, 100), P(220, 160)), mark(.counter, P(330, 260)) { $0.number = 1 }, mark(.text, P(480, 400)) { $0.text = "저장하기"; $0.style = 2 },
                     mark(.arrow, P(700, 420), P(640, 330)), mark(.pen, P(800, 200)) { $0.points = [P(800, 200), P(840, 240), P(870, 190)] }]
        let edge: [(Align, (CGRect) -> CGFloat)] = [(.left, { $0.minX }), (.center, { $0.midX }), (.right, { $0.maxX }), (.top, { $0.maxY }), (.middle, { $0.midY }), (.bottom, { $0.minY })]
        var bad: [String] = []
        for (a, line) in edge {
            set(mixed); let old = boxes, all = old.reduce(CGRect.null) { $0.union($1) }
            e.align(a); let new = boxes
            let still = zip(old, new).allSatisfy { a.rawValue < 3 ? abs($0.minY - $1.minY) < 0.01 : abs($0.minX - $1.minX) < 0.01 }
            let sized = zip(old, new).allSatisfy { abs($0.width - $1.width) < 0.01 && abs($0.height - $1.height) < 0.01 }
            if !same(new.map(line)) || abs(line(new[0]) - line(all)) > 0.02 || !still || !sized || e.aligned(a) != nil { bad.append(a.name) }
            e.undo(); if e.drawing.marks != mixed { bad.append(a.name + " 취소") }
        }
        check("여섯 방향으로 줄 맞추기, 한 번에 취소", bad.isEmpty, bad.joined(separator: " "))

        set(mixed); let ids = e.group; e.align(.left); let kept = e.group == ids; let depth = e.drawing
        e.align(.left); e.undo()
        check("이미 맞으면 취소 단계를 만들지 않음", kept && e.drawing.marks == mixed && depth.marks != mixed, "")

        // 간격: 놓은 차례와 상관없이 자리 순서로
        func gaps(_ r: [CGRect], _ across: Bool) -> [CGFloat] {
            let s = r.sorted { across ? $0.midX < $1.midX : $0.midY < $1.midY }
            return zip(s, s.dropFirst()).map { across ? $1.minX - $0.maxX : $1.minY - $0.maxY }
        }
        set([mixed[3], mixed[0], mixed[4], mixed[2], mixed[1]]); let was = boxes
        e.align(.across); let row = boxes
        let ends = abs(was.map(\.minX).min()! - row.map(\.minX).min()!) < 0.01 && abs(was.map(\.maxX).max()! - row.map(\.maxX).max()!) < 0.01
        check("가로 간격을 똑같이, 양 끝은 그대로", same(gaps(row, true)) && ends && zip(was, row).allSatisfy { abs($0.minY - $1.minY) < 0.01 }, "\(gaps(row, true).map { Int($0) })")
        let list = [60, 150, 190, 420].enumerated().map { i, y in mark(.counter, P(200 + CGFloat(i * 9), CGFloat(y))) { $0.number = 4 - i } }
        set(list); e.align(.down); let col = boxes
        check("세로 간격을 똑같이", same(gaps(col, false)) && abs(col[0].midY - 60) < 0.01 && abs(col[3].midY - 420) < 0.01, "\(gaps(col, false).map { Int($0) })")
        set([mark(.rect, P(100, 100), P(300, 200)), mark(.rect, P(120, 220), P(320, 300)), mark(.rect, P(240, 320), P(440, 400))]); e.align(.across)
        check("겹칠 만큼 좁으면 가운데 사이를 고르게", same([boxes[1].midX - boxes[0].midX, boxes[2].midX - boxes[1].midX]) && boxes[0].minX == 100 && boxes[2].maxX == 440, "")
        set(Array(mixed.prefix(2))); check("둘이면 간격은 맞추지 않음", e.aligned(.across) == nil && e.aligned(.down) == nil && e.aligned(.top) != nil, "")

        // 꼬리는 가리키는 곳을 그대로 둔다.
        let tips = [P(320, 140), P(420, 250), P(560, 430)]
        let tailed = [mark(.counter, P(150, 120)) { $0.point(to: tips[0]) }, mark(.text, P(230, 280)) { $0.text = "여기"; $0.style = 2; $0.point(to: tips[1]) },
                      mark(.text, P(260, 440)) { $0.text = "숨은 꼬리"; $0.style = 2; $0.point(to: tips[2]); $0.style = 0 }]
        set(tailed); e.align(.left)
        let held = zip(e.drawing.marks, tips).allSatisfy { hypot($0.start.x + $0.tail.x - $1.x, $0.start.y + $0.tail.y - $1.y) < 0.02 }
        check("정렬해도 꼬리가 가리키는 곳은 그대로", held && e.drawing.marks[0].hasTail && e.drawing.marks[1].hasTail && same(boxes.map(\.minX)), "")
        set([mark(.counter, P(150, 120)) { $0.point(to: P(300, 122)) }, mark(.counter, P(300, 300))]); e.align(.right)
        check("끝을 덮으면 꼬리를 없앰", e.drawing.marks[0].tail == .zero, "")

        let pic = Mark.image(Insert(image: base, scale: 1), CGRect(x: 400, y: 40, width: 101, height: 61))
        set([mark(.rect, P(100.3, 100.7), P(200.4, 180.2)), pic]); e.align(.middle)
        check("넣은 이미지는 화소에 맞춤", e.drawing.marks[1].rect.minY == e.drawing.marks[1].rect.minY.rounded() && e.drawing.marks[1].rect.size == pic.rect.size, "")

        // 가장 작은 창에서 글 상자만 골라 막대가 가장 넓을 때
        set([mark(.text, P(150, 400)) { $0.text = "열기"; $0.style = 2 }, mark(.text, P(330, 360)) { $0.text = "고르기"; $0.style = 2 }, mark(.text, P(560, 420)) { $0.text = "저장하기"; $0.style = 2 }])
        // 실제 막대를 재어 확대 막대와 겹치지 않는지 본다.
        let bar = NSHostingView(rootView: OptionBar(editor: e, canvas: c)).fittingSize.width, zoom = NSHostingView(rootView: ZoomBar(editor: e, canvas: c)).fittingSize.width + 16
        let x = BottomBars.left(bar, beside: zoom, in: size.width)
        check("가장 넓은 막대도 확대 막대와 겹치지 않음", bar > 700 && zoom > 80 && x >= BottomBars.gap && x + bar + BottomBars.gap <= size.width - zoom + 0.01 && BottomBars.left(300, beside: zoom, in: size.width) == 370, "\(Int(x)) + \(Int(bar)) | \(Int(size.width - zoom))")
        await shot("before"); e.align(.middle); e.align(.across); await shot("after")
        set(mixed); await shot("mixed")

        for dark in [false, true] {
            let panel = NSHostingView(rootView: AlignPanel(editor: e).environment(\.colorScheme, dark ? .dark : .light).background(Color(nsColor: .windowBackgroundColor)))
            let pw = NSWindow(contentRect: CGRect(origin: .zero, size: panel.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); pw.contentView = panel
            if dark { e.align(.left) }
            panel.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(200))
            EditorTest.snapshot(panel, dir.appendingPathComponent("align-panel\(dark ? "-dark" : "").png")); pw.close()
        }
        w.close()
    }
}
