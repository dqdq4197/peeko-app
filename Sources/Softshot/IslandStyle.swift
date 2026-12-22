import AppKit
import SwiftUI

/// 녹화 상태와 알림을 어디에 보일지.
enum IslandStyle: String, CaseIterable {
    case auto, island, bar
    var title: String { switch self { case .auto: "자동"; case .island: "아일랜드"; case .bar: "막대" } }
    var note: String {
        switch self {
        case .auto: "노치가 있는 화면에서는 아일랜드로, 일반 모니터에서는 녹화 영역 아래의 막대로 보입니다."
        case .island: "화면 위쪽 가운데에 붙어 있고 옮길 수 없습니다. 일반 모니터에서는 알약 모양입니다."
        case .bar: "녹화 영역 아래에 나오고 끌어서 옮길 수 있습니다. 알림은 화면 아래쪽에 나옵니다."
        }
    }
    func usesIsland(notch: Bool) -> Bool { self == .island || (self == .auto && notch) }
    @MainActor func usesIsland(on screen: NSScreen) -> Bool { usesIsland(notch: Island.notch(of: screen) != nil) }

    static func load(_ d: UserDefaults) -> IslandStyle {
        if let s = d.string(forKey: Pref.islandStyle).flatMap(IslandStyle.init) { return s }
        // 켜고 끄기만 있던 때 꺼 둔 사람은 그대로 막대를 쓴다.
        return d.object(forKey: "notch") as? Bool == false ? .bar : .auto
    }
}

/// 고르면 어떻게 보이는지 작은 그림으로 보여 주는 선택 칸.
struct IslandStylePicker: View {
    @Binding var style: IslandStyle
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) { ForEach(IslandStyle.allCases, id: \.self) { choice($0) } }
            Text(style.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading).id(style).transition(.opacity)
        }.padding(.vertical, 4)
    }
    private func choice(_ s: IslandStyle) -> some View {
        let on = s == style
        return Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { style = s } } label: {
            VStack(spacing: 7) {
                IslandPicture(style: s).frame(height: 88).frame(maxWidth: .infinity)
                    .background(.primary.opacity(on ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.accentColor : .primary.opacity(0.08), lineWidth: on ? 2.5 : 1) }
                Text(s.title).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0, tint: .clear))
        .accessibilityLabel(s.title).accessibilityHint(s.note).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct IslandPicture: View {
    let style: IslandStyle
    var body: some View {
        switch style {
        case .auto: HStack(alignment: .bottom, spacing: 8) { Screen(notch: true, island: true, size: CGSize(width: 54, height: 37)); Screen(notch: false, island: false, size: CGSize(width: 54, height: 37)) }
        case .island: Screen(notch: true, island: true, size: CGSize(width: 104, height: 64))
        case .bar: Screen(notch: false, island: false, size: CGSize(width: 104, height: 64))
        }
    }
    private struct Screen: View {
        let notch: Bool, island: Bool, size: CGSize
        private var small: Bool { size.width < 80 }
        private var k: CGFloat { small ? 0.64 : 1 }
        var body: some View {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.98, green: 0.72, blue: 0.74), Color(red: 0.66, green: 0.62, blue: 0.93)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    // 녹화 영역
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.35)).overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.white, style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
                        .frame(width: size.width * 0.5, height: size.height * 0.4).padding(.top, size.height * (island ? 0.36 : 0.2))
                    if island {
                        status(width: 50 * k).padding(.horizontal, 4 * k).frame(height: 11 * k)
                            .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 5 * k, bottomTrailingRadius: 5 * k, style: .continuous))
                    } else {
                        status(width: 34 * k).padding(.horizontal, 4 * k).frame(height: 10 * k).background(.black.opacity(0.85), in: Capsule()).padding(.top, size.height * 0.68)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 5 * k, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 5 * k, style: .continuous).strokeBorder(Color(white: 0.12), lineWidth: 2) }
                if notch {
                    // 노트북의 아래판
                    UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3).fill(Color(white: 0.6)).frame(width: size.width + 10 * k, height: 4 * k)
                } else {
                    // 모니터 받침
                    Rectangle().fill(Color(white: 0.5)).frame(width: 9 * k, height: 5 * k)
                    Capsule().fill(Color(white: 0.6)).frame(width: 28 * k, height: 2.5 * k)
                }
            }.accessibilityHidden(true)
        }
        private func status(width: CGFloat) -> some View {
            HStack(spacing: 0) {
                Circle().fill(.red).frame(width: 4.5 * k, height: 4.5 * k)
                Spacer(minLength: 0)
                Capsule().fill(.white.opacity(0.9)).frame(width: 10 * k, height: 3 * k)
            }.frame(width: width)
        }
    }
}
