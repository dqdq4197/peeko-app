import SwiftUI

/// 함께 고른 표시의 줄과 간격을 맞추는 방법.
enum Align: Int, CaseIterable {
    case left, center, right, top, middle, bottom, across, down

    var name: String { ["왼쪽", "가운데", "오른쪽", "위", "중간", "아래", "가로 간격", "세로 간격"][rawValue] }
    var help: String {
        ["왼쪽 끝을 한 줄로", "좌우 가운데를 한 줄로", "오른쪽 끝을 한 줄로", "위쪽 끝을 한 줄로", "위아래 가운데를 한 줄로", "아래쪽 끝을 한 줄로", "가로 간격을 똑같이", "세로 간격을 똑같이"][rawValue]
    }
    var symbol: String {
        ["align.horizontal.left.fill", "align.horizontal.center.fill", "align.horizontal.right.fill", "align.vertical.top.fill", "align.vertical.center.fill",
         "align.vertical.bottom.fill", "distribute.horizontal.center.fill", "distribute.vertical.center.fill"][rawValue]
    }
    static let lines: [Align] = [.left, .center, .right, .top, .middle, .bottom]
    /// 간격은 셋부터 뜻이 있다.
    static let gaps: [Align] = [.across, .down]

    /// 상자마다 옮길 거리. 줄은 모두를 감싼 상자에 맞추고, 간격은 양 끝을 그대로 둔다.
    func shifts(_ boxes: [CGRect]) -> [CGPoint] {
        let all = boxes.reduce(CGRect.null) { $0.union($1) }
        switch self {
        case .left: return boxes.map { CGPoint(x: all.minX - $0.minX, y: 0) }
        case .center: return boxes.map { CGPoint(x: all.midX - $0.midX, y: 0) }
        case .right: return boxes.map { CGPoint(x: all.maxX - $0.maxX, y: 0) }
        case .top: return boxes.map { CGPoint(x: 0, y: all.maxY - $0.maxY) }
        case .middle: return boxes.map { CGPoint(x: 0, y: all.midY - $0.midY) }
        case .bottom: return boxes.map { CGPoint(x: 0, y: all.minY - $0.minY) }
        case .across: return Self.spread(boxes.map { ($0.minX, $0.maxX) }).map { CGPoint(x: $0, y: 0) }
        // 위에서부터 차례로 놓는다.
        case .down: return Self.spread(boxes.map { (-$0.maxY, -$0.minY) }).map { CGPoint(x: 0, y: -$0) }
        }
    }
    private static func spread(_ spans: [(low: CGFloat, high: CGFloat)]) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: spans.count)
        guard spans.count > 2 else { return out }
        func mid(_ i: Int) -> CGFloat { (spans[i].low + spans[i].high) / 2 }
        let order = spans.indices.sorted { (mid($0), $0) < (mid($1), $1) }, first = order[0], last = order[order.count - 1]
        let long = spans.reduce(0) { $0 + $1.high - $1.low }, gap = (spans[last].high - spans[first].low - long) / CGFloat(spans.count - 1)
        if gap < 0 {   // 겹칠 만큼 좁으면 가운데끼리의 거리를 고르게 한다.
            let step = (mid(last) - mid(first)) / CGFloat(spans.count - 1)
            for (k, i) in order.enumerated() { out[i] = mid(first) + step * CGFloat(k) - mid(i) }
            return out
        }
        var at = spans[first].low
        for i in order { out[i] = at - spans[i].low; at += spans[i].high - spans[i].low + gap }
        return out
    }
}

extension Mark {
    /// 몸통만 옮긴다. 꼬리가 가리키는 곳은 그대로 두고, 몸통이 끝을 덮으면 꼬리를 없앤다.
    mutating func shiftBody(_ d: CGPoint) {
        let had = hasTail
        offset(d.x, d.y)
        guard tail != .zero else { return }
        tail = CGPoint(x: tail.x - d.x, y: tail.y - d.y)
        if had && !hasTail { tail = .zero }
    }
}

extension Editor {
    /// 맞춘 뒤의 표시. 이미 맞아 있으면 없다.
    func aligned(_ how: Align) -> [Mark]? {
        let marks = pickedMarks
        guard marks.count >= (Align.gaps.contains(how) ? 3 : 2) else { return nil }
        var moved = false
        let out = zip(marks, how.shifts(marks.map(\.snapRect))).map { m, d -> Mark in
            // 넣은 이미지는 화소에 맞춘다.
            let d = m.tool == .image ? CGPoint(x: d.x.rounded(), y: d.y.rounded()) : d
            guard hypot(d.x, d.y) > 0.01 else { return m }
            moved = true
            var m = m; m.shiftBody(d); return m
        }
        return moved ? out : nil
    }
    func align(_ how: Align) {
        guard let new = aligned(how) else { return }
        checkpoint()
        var marks = drawing.marks
        for m in new { if let i = marks.firstIndex(where: { $0.id == m.id }) { marks[i] = m } }
        drawing.marks = marks
    }
}

/// 막대의 정렬 단추와 그 팝업.
struct AlignMenu: View {
    @ObservedObject var editor: Editor
    let scheme: ColorScheme
    @LocalState private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: Align.left.symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0)).help("정렬").accessibilityLabel("정렬")
            .popover(isPresented: $open, arrowEdge: .top) { AlignPanel(editor: editor).foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}
/// 줄을 맞춘 뒤 간격까지 이어서 맞출 수 있게 눌러도 닫지 않는다.
struct AlignPanel: View {
    @ObservedObject var editor: Editor
    var body: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(62), spacing: 4), count: 3), spacing: 4) { ForEach(Align.lines, id: \.self, content: button) }
            if editor.group.count > 2 {
                Divider()
                HStack(spacing: 4) { ForEach(Align.gaps, id: \.self, content: button) }
            }
        }
        .padding(10).frame(width: 214)
        .background {
            Group {
                Button("") { editor.undo() }.keyboardShortcut("z", modifiers: .command)
                Button("") { editor.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }.opacity(0).accessibilityHidden(true)
        }
    }
    /// 이미 맞아 있는 방법은 흐리게 두어 눌러도 달라지지 않음을 알린다.
    private func button(_ a: Align) -> some View {
        Button { editor.align(a) } label: {
            VStack(spacing: 4) {
                Image(systemName: a.symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(a.name).font(.system(size: 11))
            }.frame(maxWidth: .infinity).frame(height: 46).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0.05, tint: .primary)).disabled(editor.aligned(a) == nil).help(a.help).accessibilityLabel(a.help)
    }
}
