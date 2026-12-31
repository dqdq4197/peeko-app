@testable import PeekoCore
import AppKit
import SwiftUI

/// 옵션 막대가 어떤 도구에서도 가장 작은 편집기 창에 들어가는지 잰다. 넘치면 새 기능을 막대에 늘어놓지 말고 칸의 팝업에 넣는다.
@MainActor
enum BarTest {
    static func run(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let e = Editor(image: base, scale: 1), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let red = CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1), zoom = NSHostingView(rootView: ZoomBar(editor: e, canvas: c)).fittingSize.width + 16
        let narrow = size.width - PanelSize.width - 1, gap = BottomBars.gap
        // 배경 패널이 열린 채 표시를 고르면 확대 막대가 비켜 주고, 고르지 않았으면 함께 놓인다.
        let picked = narrow - gap * 2, plain = narrow - zoom - gap * 2, wide = size.width - zoom - gap * 2
        var over: [String] = [], widest = (0, ""), count = 0
        func measure(_ name: String, _ limit: CGFloat) {
            let w = NSHostingView(rootView: OptionBar(editor: e, canvas: c)).fittingSize.width
            count += 1
            if Int(w) > widest.0 { widest = (Int(w), name) }
            if w > limit { over.append("\(name) \(Int(w))>\(Int(limit))") }
        }
        func make(_ t: Tool, _ style: Int, _ y: CGFloat) -> Mark {
            if t == .image { return .image(Insert(image: base, scale: 1), CGRect(x: 0, y: y, width: 1234, height: 1234)) }
            var m = Mark(tool: t, start: P(100, y), end: P(260, y + 60), color: red, width: 4); m.style = style
            if t == .text { m.text = "글"; m.width = 33 }
            if t == .counter { m.number = 9999 }
            if t == .pen { m.points = [P(100, y), P(180, y + 40), P(260, y)] }
            return m
        }
        for t in Tool.allCases where t != .select && t != .crop {
            for v in t.variants.isEmpty ? [0] : t.variants.map(\.value) {
                e.selected = nil; e.drawing = Drawing()
                if t != .image { e.tool = t; e.style = v; measure("\(t) \(v)", plain) }
                let two = [make(t, v, 100), make(t, v, 300)]
                e.drawing.marks = two; e.tool = .select; e.selected = two[0].id; measure("\(t) \(v) 하나", picked)
                e.pick(Set(two.map(\.id))); measure("\(t) \(v) 여럿", picked)
            }
        }
        let shapes = [make(.rect, 0, 100), make(.ellipse, 0, 300)]
        e.drawing.marks = shapes; e.pick(Set(shapes.map(\.id))); measure("도형 섞어서", picked)
        e.selected = nil; e.drawing = Drawing(); e.tool = .crop; measure("자르기", plain)
        e.tool = .select
        e.privacy = PrivacySearch(looking: false, items: Privacy.Kind.allCases.flatMap { k in (0..<12).map { Privacy.Finding(kind: k, rect: CGRect(x: 10 * $0, y: 10, width: 8, height: 8), on: $0 > 0) } })
        measure("개인정보", wide)
        let six = e.privacy!; check("종류가 많으면 뒤의 것은 메뉴로", six.front.count == 4 && six.front + six.rest == six.kinds && six.kinds.count == Privacy.Kind.allCases.count, "\(six.front.count) \(six.rest.count)")
        e.privacy = PrivacySearch(looking: false, items: Privacy.Kind.allCases.sorted { $0.name.count > $1.name.count }.prefix(5).flatMap { k in (0..<12).map { Privacy.Finding(kind: k, rect: CGRect(x: 10 * $0, y: 10, width: 8, height: 8), on: $0 > 0) } })
        measure("개인정보 다섯", wide); check("다섯까지는 모두 보임", e.privacy!.rest.isEmpty, ""); e.privacy = six
        let shown = NSHostingView(rootView: OptionBar(editor: e, canvas: c)); shown.frame.size = shown.fittingSize; EditorTest.snapshot(shown, dir.appendingPathComponent("bar-privacy.png"))
        e.toggleBackdrop(); check("배경을 열면 개인정보 찾기를 마침", e.privacy == nil && e.showsBackdrop, ""); e.showsBackdrop = false
        check("모든 도구의 막대가 가장 작은 창에 들어감", over.isEmpty && count > 40, over.isEmpty ? "\(count)가지, 가장 긴 것 \(widest.1) \(widest.0)pt, 한도 \(Int(picked))·\(Int(plain))" : over.joined(separator: ", "))

        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size)
        func shot(_ n: String) async { host.layoutSubtreeIfNeeded(); await Moment.pass(500); EditorTest.snapshot(host, dir.appendingPathComponent("bar-\(n).png")) }
        let texts = [make(.text, 2, 150), make(.text, 2, 300), make(.text, 2, 420)].map { var m = $0; m.width = 4; m.rim = true; return m }
        e.drawing.marks = texts; e.pick(Set(texts.map(\.id))); await shot("texts")
        e.showsBackdrop = true; await shot("texts-panel"); e.showsBackdrop = false
        let arrow = make(.arrow, 0, 200); e.drawing.marks = [arrow]; e.selected = arrow.id; await shot("arrow")
        let number = make(.counter, 0, 200); e.drawing.marks = [number]; e.selected = number.id; await shot("counter")
        let box = make(.rect, 0, 200); e.drawing.marks = [box]; e.selected = box.id; await shot("rect")
        w.close()

        e.font = 1; e.textSize = 24; e.rim = true; e.shadow = false
        for (n, v) in [("text", AnyView(TextPanel(editor: e))), ("effects", AnyView(EffectsPanel(editor: e, rim: true, shadow: true)))] {
            for dark in [false, true] {
                let panel = NSHostingView(rootView: v.environment(\.colorScheme, dark ? .dark : .light).background(Color(nsColor: .windowBackgroundColor)))
                let pw = NSWindow(contentRect: CGRect(origin: .zero, size: panel.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); pw.contentView = panel
                panel.layoutSubtreeIfNeeded(); await Moment.pass(200)
                EditorTest.snapshot(panel, dir.appendingPathComponent("bar-\(n)\(dark ? "-dark" : "").png")); pw.close()
            }
        }
    }
}
