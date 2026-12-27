import SwiftUI

/// 창 오른쪽 끝에서 옆 패널을 여는 아이콘 줄. 패널을 닫아도 제자리에 남아 있다.
struct SideRail: View {
    static let width: CGFloat = 48, cell: CGFloat = 36, gap: CGFloat = 2, top: CGFloat = 6
    /// 화면을 꾸미는 것과 시간 줄에 넣는 것을 나누는 선. 선이 차지하는 높이와, 선 위에 있는 단추의 수.
    static let rule: CGFloat = 7, first = 3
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
    /// 줄 위쪽에서 y만큼 내려온 곳의 단추. 단추 사이의 틈과 나누는 선도 가까운 단추로 쳐서 이름표가 깜빡이지 않는다.
    static func side(at y: CGFloat, in all: [MovieModel.Side]) -> MovieModel.Side? {
        guard y >= top - gap / 2, !all.isEmpty, y < middle(all.count - 1) + (cell + gap) / 2 else { return nil }
        return all.indices.min { abs(middle($0) - y) < abs(middle($1) - y) }.map { all[$0] }
    }
    /// 단추 가운데의 높이.
    static func middle(_ i: Int) -> CGFloat { top + CGFloat(i) * (cell + gap) + cell / 2 + (i < first ? 0 : rule + gap) }

    var body: some View {
        let all = model.sides, tip = preview ?? (model.progress != nil || model.take != nil ? nil : pointing.tip)
        VStack(spacing: Self.gap) {
            ForEach(Array(all.enumerated()), id: \.element) { i, s in
                if i == Self.first { Capsule().fill(.primary.opacity(0.13)).frame(width: 22, height: 1).frame(height: Self.rule).accessibilityHidden(true) }
                SideButton(model: model, side: s) { pointing.press(s) }.disabled(model.progress != nil)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Self.top).frame(width: Self.width).frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor)).overlay(alignment: .leading) { Divider() }
        .contentShape(Rectangle())
        .onContinuousHover { p in
            if case .active(let at) = p { pointing.move(Self.side(at: at.y, in: all)) } else { pointing.move(nil) }
        }
        .overlay(alignment: .topTrailing) {
            if let tip, let i = all.firstIndex(of: tip) {
                RailTip(model: model, side: tip).frame(height: Self.cell).offset(x: -Self.width - 4, y: Self.middle(i) - Self.cell / 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(still ? .opacity : .opacity.combined(with: .offset(x: 6)))
            }
        }
        // 처음에는 바로 나타나고, 옆 단추로 옮기면 이름표가 따라 미끄러진다.
        .animation(still ? nil : .snappy(duration: 0.16), value: tip)
        .accessibilityElement(children: .contain).accessibilityLabel("편집 패널")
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
