import AppKit
import SwiftUI

/// 허용할지 묻는 창들이 함께 쓰는 모양과 움직임.
@MainActor
enum GateLook {
    static let radius: CGFloat = 26
    /// 보조 글자. macOS의 옅은 회색은 작은 글자로 읽기에 흐려 조금 진하게 쓴다.
    static let quiet = Color.primary.opacity(0.66)

    struct Frame: ViewModifier {
        let title: String, solid: Bool
        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: GateLook.radius, style: .continuous)
            content.padding(.init(top: 20, leading: 20, bottom: 18, trailing: 20)).frame(width: 320)
                .background { if solid { Color(nsColor: .windowBackgroundColor) } else { Pane() } }
                .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.08)))
                .accessibilityElement(children: .contain).accessibilityLabel(title)
        }
    }

    /// aside면 이미 떠 있는 창을 가리지 않게 비켜 띄운다.
    static func show(_ view: some View, title: String, hidden: Bool, aside: Bool = false) -> KeyPanel {
        let host = NSHostingView(rootView: view), size = host.fittingSize
        let screen = NSScreen.main ?? NSScreen.screens.first, area = screen?.visibleFrame ?? .zero
        var at = CGRect(x: area.midX - size.width / 2 + (aside ? size.width + 16 : 0), y: area.minY + (area.height - size.height) * 0.62, width: size.width, height: size.height)
        if hidden { at.origin = CGPoint(x: -20000, y: -20000) }
        let p = KeyPanel.overlay(frame: at.offsetBy(dx: 0, dy: -10), level: .modalPanel)
        p.title = title; p.hasShadow = true; p.contentView = host; p.alphaValue = 0
        p.orderFrontRegardless()   // 쓰던 앱의 입력을 빼앗지 않는다. 치던 글자나 엔터로 답하게 되는 일이 없다.
        Motion.move(p, to: at, alpha: 1, seconds: 0.26, curve: Motion.smooth)
        if !hidden { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: title, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
        return p
    }
    static func hide(_ p: KeyPanel, then done: @escaping () -> Void) {
        p.ignoresMouseEvents = true
        Motion.move(p, to: p.frame, alpha: 0, seconds: 0.14, curve: Motion.leave) { p.close(); done() }
    }

    /// 뒤가 은은하게 비치는 바탕. 투명도를 줄였으면 macOS가 단색으로 바꾼다.
    struct Pane: NSViewRepresentable {
        var radius = GateLook.radius
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView(), r = radius
            v.material = .popover; v.blendingMode = .behindWindow; v.state = .active
            let m = NSImage(size: CGSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill(); return true }
            m.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r); m.resizingMode = .stretch; v.maskImage = m
            return v
        }
        func updateNSView(_ v: NSVisualEffectView, context: Context) {}
    }
}

struct GateChoice: ButtonStyle {
    let main: Bool
    func makeBody(configuration c: Configuration) -> some View { GateChoiceFace(main: main, c: c) }
}
private struct GateChoiceFace: View {
    let main: Bool, c: ButtonStyleConfiguration
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(main ? Color.white : .primary)
            .frame(maxWidth: .infinity).frame(height: 32)
            .background(main ? AnyShapeStyle(Color(nsColor: .controlAccentColor)) : AnyShapeStyle(.primary.opacity(c.isPressed ? 0.19 : over ? 0.14 : 0.1)), in: .capsule)
            .brightness(!main ? 0 : c.isPressed ? -0.1 : over ? 0.06 : 0).contentShape(.capsule)
            .onHover { over = $0 }.animation(still ? nil : .easeOut(duration: 0.12), value: over)
    }
}
