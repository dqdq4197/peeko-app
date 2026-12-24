import SwiftUI

/// 오른쪽에서 밀려 나오는 패널. 배경과 포인터가 같은 틀을 쓴다.
struct SidePanel<Extra: View, Content: View>: View {
    let title: String, key: String, close: () -> Void
    /// 스크롤하지 않고 다 보이는 데 필요한 높이를 알린다.
    var needs: (CGFloat) -> Void = { _ in }
    @ViewBuilder let extra: () -> Extra
    @ViewBuilder let content: () -> Content
    @LocalState private var more = false

    var body: some View {
        HStack(spacing: 0) {
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    extra()
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("닫기  \(key)").accessibilityLabel("\(title) 설정 닫기")
                }.padding(.leading, 18).padding(.trailing, 10).frame(height: 40)
                ScrollView {
                    content().padding(.horizontal, 10).padding(.bottom, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { needs($0 + 40) }
                        .onGeometryChange(for: Bool.self) { g in g.frame(in: .scrollView).maxY > (g.bounds(of: .scrollView)?.height ?? .infinity) + 6 } action: { more = $0 }
                }
                // 아래에 더 있으면 흐려져서 알려 준다. 끝까지 내리면 걷힌다.
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [Color(nsColor: .windowBackgroundColor).opacity(0), Color(nsColor: .windowBackgroundColor)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 44).opacity(more ? 1 : 0).animation(.easeOut(duration: 0.18), value: more).allowsHitTesting(false)
                }
            }
        }
        .frame(width: PanelSize.width)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// 패널 머리에 놓는 작은 단추.
struct PanelChip: View {
    let name: String, hint: String, action: () -> Void
    var body: some View {
        Button(action: action) { Text(name).font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0.07, tint: .primary)).help(hint)
    }
}

struct PanelCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8, content: content).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 이름이 붙은 카드. 기본값과 달라지면 되돌리기 버튼이 나온다.
struct PanelSection<Content: View>: View {
    let name: String, reset: (() -> Void)?, content: () -> Content
    init(_ name: String, reset: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) { self.name = name; self.reset = reset; self.content = content }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let reset {
                    Button(action: reset) { Image(systemName: "arrow.counterclockwise").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 20).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("\(name) 기본값으로").accessibilityLabel("\(name) 기본값으로").transition(.opacity)
                }
            }.frame(height: 20).padding(.leading, 8).padding(.trailing, 4)
            .animation(.easeOut(duration: 0.15), value: reset == nil)
            PanelCard(content: content)
        }
    }
}

/// 막대와 높이가 같은 한 줄.
struct PanelRow<Control: View>: View {
    let name: String, note: String?, control: () -> Control
    init(_ name: String, note: String? = nil, @ViewBuilder control: @escaping () -> Control) { self.name = name; self.note = note; self.control = control }
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if let note { Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            control()
        }.padding(.leading, 12).padding(.trailing, 10).frame(minHeight: 34).padding(.vertical, note == nil ? 0 : 3)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
