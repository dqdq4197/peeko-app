import SwiftUI

/// 창 오른쪽 끝에서 옆 패널을 여는 아이콘 줄. 패널을 닫아도 제자리에 남아 있다.
struct SideRail: View {
    /// 가장 긴 이름이 양옆에 여백을 두고 들어가는 폭.
    static let width: CGFloat = {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        return max(64, MovieModel.Side.allCases.map { ($0.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }.max()! + 14)
    }()
    /// 선 위에 있는 단추의 수. 화면을 꾸미는 것과 시간 줄에 넣는 것을 선으로 나눈다.
    static let first = 3

    /// 단추를 놓는 간격. 자리가 넉넉하면 여유 있게 두고, 창이 낮으면 다 들어갈 만큼만 줄인다.
    struct Rungs: Equatable {
        let cell: CGFloat, gap: CGFloat, top: CGFloat, rule: CGFloat, space: CGFloat, icon: CGFloat, label: CGFloat, count: Int
        /// 0이면 가장 좁게, 1이면 가장 여유 있게.
        private init(ease k: CGFloat, _ n: Int) {
            func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            cell = between(32, 52); gap = between(2, 4); top = between(6, 10); rule = between(7, 13); space = between(1, 4); icon = between(14, 18); label = between(10, 11); count = n
        }
        init(_ height: CGFloat, _ n: Int) {
            let least = Rungs(ease: 0, n).bottom, most = Rungs(ease: 1, n).bottom
            self.init(ease: min(1, max(0, (height - least) / max(1, most - least))), n)
        }
        /// 단추 가운데의 높이.
        func middle(_ i: Int) -> CGFloat { top + CGFloat(i) * (cell + gap) + cell / 2 + (i < SideRail.first ? 0 : rule + gap) }
        /// 마지막 단추 아래까지의 높이. 위와 같은 여백을 남긴다.
        var bottom: CGFloat { middle(count - 1) + cell / 2 + top }
        /// 줄 위쪽에서 y만큼 내려온 곳의 단추. 단추 사이의 틈과 나누는 선도 가까운 단추로 쳐서 이름표가 깜빡이지 않는다.
        func at(_ y: CGFloat) -> Int? {
            guard count > 0, y >= top - gap / 2, y < middle(count - 1) + (cell + gap) / 2 else { return nil }
            return (0..<count).min { abs(middle($0) - y) < abs(middle($1) - y) }
        }
    }
    let model: MovieModel
    /// 점검에서 이름표를 띄워 볼 때 쓴다.
    var preview: MovieModel.Side?
    @LocalState private var pointing = Pointing()
    @Still private var still

    /// 이름표를 띄울 단추. 방금 누른 단추에는 열린 패널을 가리지 않게 다른 단추로 옮길 때까지 띄우지 않는다.
    struct Pointing: Equatable {
        private var over: MovieModel.Side?, pressed: MovieModel.Side?
        var tip: MovieModel.Side? { over == pressed ? nil : over }
        mutating func move(_ s: MovieModel.Side?) { guard s != over else { return }; over = s; if s != pressed { pressed = nil } }
        mutating func press(_ s: MovieModel.Side) { pressed = s }
    }
    var body: some View {
        GeometryReader { g in rail(Rungs(g.size.height, model.sides.count)) }
            .frame(width: Self.width).background(Color(nsColor: .windowBackgroundColor)).overlay(alignment: .leading) { Divider() }
            .accessibilityElement(children: .contain).accessibilityLabel("편집 패널")
    }
    private func rail(_ r: Rungs) -> some View {
        let all = model.sides, tip = preview ?? (model.progress != nil || model.take != nil ? nil : pointing.tip)
        return VStack(spacing: r.gap) {
            ForEach(Array(all.enumerated()), id: \.element) { i, s in
                if i == Self.first { Capsule().fill(.primary.opacity(0.13)).frame(width: 28, height: 1).frame(height: r.rule).accessibilityHidden(true) }
                SideButton(model: model, side: s, rungs: r) { pointing.press(s) }.disabled(model.progress != nil)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, r.top).frame(width: Self.width).frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onContinuousHover { p in
            if case .active(let at) = p { pointing.move(r.at(at.y).map { all[$0] }) } else { pointing.move(nil) }
        }
        .overlay(alignment: .topTrailing) {
            if let tip, let i = all.firstIndex(of: tip) {
                RailTip(model: model, side: tip).frame(height: r.cell).offset(x: -Self.width - 4, y: r.middle(i) - r.cell / 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(still ? .opacity : .opacity.combined(with: .offset(x: 6)))
            }
        }
        // 처음에는 바로 나타나고, 옆 단추로 옮기면 이름표가 따라 미끄러진다.
        .animation(still ? nil : .snappy(duration: 0.16), value: tip)
    }
}

/// 아이콘 옆에 뜨는 설명과 단축키. 이름은 아이콘 아래에 늘 있다.
private struct RailTip: View {
    let model: MovieModel
    let side: MovieModel.Side
    var body: some View {
        HStack(spacing: 7) {
            Text(side.hint)
            // 글의 단축키는 패널을 여는 대신 바로 글을 넣는다.
            if side == .note { Text("넣기").opacity(0.75).padding(.leading, 5) }
            key(String(side.key).uppercased())
            if side == .sound, model.audible {
                Text(model.muted ? "켜기" : "끄기").opacity(0.75).padding(.leading, 5)
                key("M")
            }
        }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).fixedSize().padding(.leading, 11).padding(.trailing, 6).frame(height: 28)
        .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.11)).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).shadow(color: .black.opacity(0.28), radius: 5, y: 2) }
    }
    private func key(_ k: String) -> some View {
        Text(k).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.8)).frame(minWidth: 17, minHeight: 17).background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
    }
}
