import SwiftUI

/// 오른쪽에서 밀려 나오는 패널. 편집 창의 모든 설정이 같은 틀을 쓴다.
/// 상자를 겹치지 않고 여백과 가는 선으로 나눈다. 이름은 왼쪽, 조절은 오른쪽에 둔다.
/// 고른 것은 어디서나 그림이면 파란 테두리, 글자면 밝은 회색 칸, 켜고 끄는 것이면 파란 스위치다.
struct SidePanel<Extra: View, Content: View>: View {
    let title: String, key: String
    /// 고른 것의 길이처럼 제목 옆에 흐리게 붙는 말.
    var aside: String?
    /// 제목 자리에 놓는 탭.
    var tabs: AnyView?
    /// 기본값과 달라졌을 때만 준다.
    var reset: (() -> Void)?
    let close: () -> Void
    /// 스크롤하지 않고 다 보이는 데 필요한 높이를 알린다.
    var needs: (CGFloat) -> Void = { _ in }
    /// 다른 화면으로 넘어가면 맨 위부터 보인다.
    var page = ""
    @ViewBuilder let extra: () -> Extra
    @ViewBuilder let content: () -> Content
    @LocalState private var more = false
    static var inset: CGFloat { PanelSize.inset }

    var body: some View {
        HStack(spacing: 0) {
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if let tabs { tabs } else {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        if let aside { Text(aside).font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary).padding(.leading, 2).contentTransition(.numericText()) }
                    }
                    Spacer(minLength: 0)
                    extra()
                    if let reset {
                        PanelIcon(symbol: "arrow.counterclockwise", name: L("처음 모습으로"), run: reset).transition(.opacity)
                    }
                    PanelIcon(symbol: "xmark", name: L("\(title) 설정 닫기"), hint: key.isEmpty ? L("닫기") : L("닫기  \(key)"), run: close)
                }.padding(.leading, tabs == nil ? Self.inset : Self.inset - 4).padding(.trailing, 10).frame(height: 40)
                    .animation(.easeOut(duration: 0.15), value: reset == nil)
                ScrollView {
                    content().padding(.horizontal, Self.inset).padding(.bottom, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { needs($0 + 40) }
                        .onGeometryChange(for: Bool.self) { g in g.frame(in: .scrollView).maxY > (g.bounds(of: .scrollView)?.height ?? .infinity) + 6 } action: { more = $0 }
                }
                .id(page)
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

/// 패널 머리의 그림 단추.
struct PanelIcon: View {
    let symbol: String, name: String
    var hint: String?
    let run: () -> Void
    var body: some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(hint ?? name).accessibilityLabel(name)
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

/// 관심사가 바뀌는 곳을 나누는 가는 선.
struct PanelRule: View {
    var body: some View { Divider().padding(.horizontal, -PanelSize.inset).padding(.vertical, 2) }
}

/// 이름이 붙은 묶음. 이름이 없어도 알 수 있는 곳에는 쓰지 않는다. 기본값과 달라지면 되돌리기 버튼이 나온다.
struct PanelSection<Content: View>: View {
    let name: String, reset: (() -> Void)?, content: () -> Content
    init(_ name: String, reset: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) { self.name = name; self.reset = reset; self.content = content }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let reset {
                    Button(action: reset) { Image(systemName: "arrow.counterclockwise").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 20).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("\(name) 기본값으로").accessibilityLabel("\(name) 기본값으로").transition(.opacity)
                }
            }.frame(height: 20).padding(.trailing, -6)
            .animation(.easeOut(duration: 0.15), value: reset == nil)
            VStack(alignment: .leading, spacing: 8, content: content).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 이름은 왼쪽, 조절은 오른쪽인 한 줄.
struct PanelRow<Control: View>: View {
    let name: String, note: String?, help: PanelHelp?, control: () -> Control
    init(_ name: String, note: String? = nil, help: PanelHelp? = nil, @ViewBuilder control: @escaping () -> Control) { self.name = name; self.note = note; self.help = help; self.control = control }
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) { Text(name).lineLimit(1); help }
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).transition(.opacity) }
            }
            Spacer(minLength: 0)
            control()
        }.frame(minHeight: 30)
    }
}

/// 이름만으로는 무슨 일이 일어나는지 알기 어려운 설정에 붙는 물음표. 잠깐 올려 두면 열리고, 누르면 열린 채로 남는다.
struct PanelHelp: View {
    let name: String, text: String
    var popup: PopupState?
    /// 글 아래에 놓는 보기나 들어 보기.
    var show: AnyView?
    /// 닫힐 때 들려주던 소리를 멈춘다.
    var ended: () -> Void = {}
    @LocalState private var open = false
    @LocalState private var pinned = false
    @LocalState private var over = false
    @LocalState private var inside = false
    @LocalState private var wait: Task<Void, Never>?
    var body: some View {
        Button { wait?.cancel(); if open, pinned { open = false } else { pinned = true; open = true } } label: {
            Text("?").font(.system(size: 9, weight: .bold)).foregroundStyle(open ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)).frame(width: 13, height: 13)
                .background(open ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(over ? 0.2 : 0.11)), in: Circle())
                // 보이는 것보다 넓게 잡힌다.
                .padding(7).contentShape(Rectangle()).padding(-7)
        }
        .buttonStyle(.plain).onHover { over = $0; settle() }.animation(.easeOut(duration: 0.12), value: over)
        .accessibilityLabel("\(name) 설명").accessibilityHint(text)
        .popup($open, .leading, popup ?? PopupState()) {
            card.onHover { inside = $0; settle() }
        }
        .onChange(of: open) { _, on in if !on { pinned = false; inside = false; ended() } }
        .onDisappear { wait?.cancel() }
    }
    var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 13, weight: .semibold))
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let show { show.padding(.top, 6) }
        }.frame(width: 216, alignment: .leading).padding(14)
    }
    /// 지나가는 것만으로 열리지 않고, 설명 쪽으로 옮겨 가는 동안에는 닫히지 않는다.
    private func settle() {
        wait?.cancel()
        let want = over || inside
        guard want != open, !pinned else { return }
        wait = Task { try? await Moment.wait(Double(want ? 350 : 220) / 1000); if !Task.isCancelled { open = want } }
    }
}
