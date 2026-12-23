import SwiftUI

/// 흰 테두리와 그림자. 켜 둔 것이 있으면 단추에 파란 점이 붙는다.
struct EffectsPicker: View {
    @ObservedObject var editor: Editor
    let rim: Bool, shadow: Bool, scheme: ColorScheme
    @LocalState private var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let on = (rim && editor.rim ? ["흰 테두리"] : []) + (shadow && editor.shadow ? ["그림자"] : [])
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .medium))
                    .overlay(alignment: .topTrailing) { Circle().fill(Color.accentColor).overlay(Circle().strokeBorder(.white, lineWidth: 1)).frame(width: 8, height: 8).offset(x: 4, y: -2).scaleEffect(on.isEmpty ? 0.01 : 1).opacity(on.isEmpty ? 0 : 1) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.6)).rotationEffect(.degrees(open ? 180 : 0))
            }.frame(width: 44, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0)).help(on.isEmpty ? "효과" : "효과: " + on.joined(separator: ", ")).accessibilityLabel("효과").accessibilityValue(on.isEmpty ? "없음" : on.joined(separator: ", "))
        .animation(still ? nil : .snappy(duration: 0.2), value: open).animation(still ? nil : .snappy(duration: 0.2), value: on)
        .popup($open, .top, editor) { EffectsPanel(editor: editor, rim: rim, shadow: shadow).foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}

struct EffectsPanel: View {
    @ObservedObject var editor: Editor
    @Environment(\.accessibilityReduceMotion) private var still
    let rim: Bool, shadow: Bool
    var body: some View {
        VStack(spacing: 4) {
            if rim { row("흰 테두리", $editor.rim) { Circle().fill(.secondary).padding(2).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.35), radius: 1) } }
            if shadow { row("그림자", $editor.shadow) { RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.96)).padding(1).shadow(color: .black.opacity(0.55), radius: 2, y: 1.5) } }
        }.padding(8).frame(width: 190)
    }
    /// 줄 어디를 눌러도 켜고 끈다.
    private func row(_ name: String, _ on: Binding<Bool>, @ViewBuilder icon: () -> some View) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 9) {
                icon().frame(width: 18, height: 18)
                Text(name).font(.system(size: 13))
                Spacer(minLength: 0)
                // 시스템 스위치는 팝업이 앞 창이 아니면 켜져 있어도 회색이라 직접 그린다.
                Capsule().fill(on.wrappedValue ? Color.accentColor : .primary.opacity(0.18)).frame(width: 30, height: 18)
                    .overlay(alignment: on.wrappedValue ? .trailing : .leading) { Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1).padding(2) }
                    .animation(still ? nil : .snappy(duration: 0.18), value: on.wrappedValue)
            }.padding(.horizontal, 9).frame(height: 34).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityLabel(name).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
}
