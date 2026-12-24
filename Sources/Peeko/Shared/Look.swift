import AppKit
import SwiftUI

/// 창의 모양. 고르지 않으면 Mac의 라이트, 다크 설정을 따라간다.
enum Look: String, CaseIterable {
    case system, light, dark
    var title: String { switch self { case .system: "시스템"; case .light: "라이트"; case .dark: "다크" } }
    private var appearance: NSAppearance? { switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) } }

    @MainActor private(set) static var current = Look.system
    /// Mac의 모양이 바뀌었다. 앱의 모양을 따로 골라 두면 앱은 이것을 알 수 없어 직접 듣는다.
    static let systemChanged = Notification.Name("PeekoSystemLookChanged")
    @MainActor private static var ear: NSObjectProtocol?

    @MainActor static func atLaunch(_ defaults: UserDefaults = .standard) {
        ear = DistributedNotificationCenter.default().addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: systemChanged, object: nil)
        }
        Look(rawValue: defaults.string(forKey: Pref.look) ?? "")?.apply(fade: false)
    }
    /// 열려 있는 창이 모두 함께 바뀐다. 색이 툭 바뀌지 않게 겹쳐 넘긴다.
    @MainActor func apply(fade: Bool = true) {
        guard self != Self.current else { return }
        Self.current = self
        if fade, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) {
                let t = CATransition(); t.type = .fade; t.duration = 0.28; t.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                w.contentView?.superview?.layer?.add(t, forKey: "look")
            }
        }
        NSApp.appearance = appearance
    }
    /// 화면 위에 뜨는 카드는 앱의 창이 아니라 바탕화면에 어울려야 하므로 늘 Mac의 모양을 따른다.
    @MainActor static var desktop: NSAppearance {
        guard current != .system else { return NSApp.effectiveAppearance }
        return NSAppearance(named: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
    }
}

/// 그림을 눌러 고르는 칸. 고른 것은 테두리와 굵은 이름으로 보인다.
struct PictureTile<Picture: View>: View {
    let title: String, label: String, on: Bool
    let pick: () -> Void
    /// 고른 칸과 마우스를 올린 칸은 또렷하게 그린다.
    @ViewBuilder let picture: (_ lit: Bool) -> Picture
    @LocalState private var over = false

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                picture(on || over)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(over && !on ? 0.3 : 0.14), lineWidth: 1))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(title).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
                    .transaction { $0.animation = nil }   // 굵기가 바뀌며 글자가 깜빡이지 않게
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.15), value: on)
        .animation(.easeOut(duration: 0.15), value: over)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct LookPicker: View {
    @Binding var choice: String
    var body: some View {
        HStack(spacing: 12) {
            ForEach(Look.allCases, id: \.self) { l in
                PictureTile(title: l.title, label: "모양 \(l.title)", on: l == (Look(rawValue: choice) ?? .system), pick: { choice = l.rawValue }) { _ in MiniWindow(look: l) }
            }
        }
    }
}

/// 작은 편집기 창. '시스템'은 반은 밝고 반은 어둡다.
private struct MiniWindow: View {
    let look: Look
    static let size = CGSize(width: 88, height: 58)
    var body: some View {
        Canvas { g, size in
            if look != .dark { draw(g, size, dark: false) }
            if look != .light {
                var h = g
                if look == .system { h.clip(to: Path(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))) }
                draw(h, size, dark: true)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityHidden(true)
    }
    private func draw(_ g: GraphicsContext, _ size: CGSize, dark: Bool) {
        let sky = dark ? [Color(red: 0.13, green: 0.16, blue: 0.36), Color(red: 0.36, green: 0.22, blue: 0.48)] : [Color(red: 0.55, green: 0.76, blue: 0.98), Color(red: 0.80, green: 0.76, blue: 0.98)]
        g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
        let w = CGRect(x: 12, y: 11, width: size.width - 24, height: size.height - 11), body = Path(roundedRect: CGRect(x: w.minX, y: w.minY, width: w.width, height: w.height + 8), cornerRadius: 5)
        var s = g; s.addFilter(.shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 3, y: 1))
        s.fill(body, with: .color(dark ? Color(white: 0.16) : .white))
        for (i, c) in [Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.26)].enumerated() {
            g.fill(Path(ellipseIn: CGRect(x: w.minX + 5 + CGFloat(i) * 5.5, y: w.minY + 4.5, width: 3.5, height: 3.5)), with: .color(c))
        }
        let ink = dark ? Color.white : .black
        g.fill(Path(roundedRect: CGRect(x: w.minX + 6, y: w.minY + 14, width: w.width - 12, height: 14), cornerRadius: 2.5), with: .color(ink.opacity(dark ? 0.12 : 0.07)))
        g.fill(Path(roundedRect: CGRect(x: w.minX + 6, y: w.minY + 33, width: 22, height: 4), cornerRadius: 2), with: .color(.accentColor))
        g.fill(Path(roundedRect: CGRect(x: w.maxX - 26, y: w.minY + 33, width: 20, height: 4), cornerRadius: 2), with: .color(ink.opacity(0.22)))
    }
}
