import AppKit
import SwiftUI

/// macOS 27 SDK부터 @State는 매크로이고, 그 처리기가 Xcode에만 들어 있다. 명령줄 도구만 있는 Mac에서도
/// 빌드되도록 다른 이름으로 예전부터 있던 프로퍼티 래퍼를 직접 쓴다. 새 화면을 만들 때도 @State 대신 이것을 쓴다.
typealias LocalState = SwiftUI.State

/// 이미지나 화면 위에 떠 있는 막대의 바탕. macOS 26부터는 리퀴드 글래스, 그 전이나 투명도를 줄였을 때는 어두운 단색이다.
struct FloatingSurface: ViewModifier {
    var radius: CGFloat = 13
    var shadow = true
    @Environment(\.accessibilityReduceTransparency) private var solid
    /// 밝은 그림 위에서도 흰 글자가 읽히도록 유리 위에 까는 어둠. 활성 창이 아니면 유리의 물들임이 빠지므로 따로 깐다.
    static let shade = 0.42

    func body(content: Content) -> some View {
        surface(content).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
    @ViewBuilder private func surface(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26, *), !solid {
            content.background(.black.opacity(Self.shade), in: shape).clipShape(shape).glassEffect(.regular, in: shape)
        } else { plain(content, shape) }
        #else
        plain(content, shape)
        #endif
    }
    private func plain(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content.background(Color(white: 0.13).opacity(0.97), in: shape).overlay(shape.strokeBorder(.white.opacity(0.14))).clipShape(shape)
            .shadow(color: .black.opacity(shadow ? 0.28 : 0), radius: 10, y: 3)
    }
}

/// 가까이 있는 유리 막대가 물방울처럼 이어지게 묶는다.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { GlassEffectContainer(spacing: 18, content: content) } else { content() }
        #else
        content()
        #endif
    }
}

/// 줄 전체가 막대인 슬라이더. 이름과 값이 안에 있고, 어디를 잡고 끌어도 된다. 두 번 클릭하면 기본값으로 돌아간다.
struct FillSlider: View {
    static let height: CGFloat = 30
    let name: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var normal: CGFloat?
    /// 숫자로 보이는 값. 없으면 범위의 끝을 100으로 본다.
    var shown: ((CGFloat) -> Int)?
    /// 단위가 붙는 값.
    var text: ((CGFloat) -> String)?
    /// 잡고 놓을 때 알린다.
    var held: ((Bool) -> Void)?
    var tint = Color.accentColor
    /// 가운데가 0인 값. 0에서 어느 쪽으로 얼마나 갔는지 채워 보여 준다.
    var middle = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isEnabled) private var enabled
    @LocalState private var hovering = false
    @LocalState private var dragging = false
    @LocalState private var label: CGFloat = 0
    @LocalState private var lastClick = Date.distantPast

    private func part(_ v: CGFloat) -> CGFloat { min(1, max(0, (v - range.lowerBound) / (range.upperBound - range.lowerBound))) }
    private var number: Int { shown?(value) ?? Int((value / range.upperBound * 100).rounded()) }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, x = part(value) * w, live = hovering || dragging
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(live ? 0.09 : 0.06))
                Rectangle().fill(tint.opacity(live ? 0.32 : 0.24)).frame(width: middle ? abs(x - w / 2) : x).offset(x: middle ? min(x, w / 2) : 0)
                if middle { Rectangle().fill(.primary.opacity(0.14)).frame(width: 1, height: 8).offset(x: w / 2 - 0.5) }
                Capsule().fill(tint).frame(width: 3, height: dragging ? 22 : 16).offset(x: min(max(2, middle ? x - 1.5 : x - 5), w - 5))
                    .opacity(x > 14 && x < label + 20 || x > w - 40 && x < w - 8 ? 0.35 : 1)   // 글자와 겹치면 물러난다
                if let normal, live, abs(normal - value) > 0.0001 {   // 기본값의 자리
                    Circle().fill(.primary.opacity(0.35)).frame(width: 3, height: 3).offset(x: min(max(2, part(normal) * w - 5), w - 5), y: 11)
                }
                HStack {
                    Text(name).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { label = $0 }
                    Spacer()
                    Text(text?(value) ?? "\(number)").monospacedDigit().fontWeight(.semibold).contentTransition(.numericText())
                }.padding(.horizontal, 12)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if !dragging { held?(true) }
                dragging = true
                set(at: d.location.x, w)
            }.onEnded { d in
                dragging = false
                held?(false)
                guard let normal, abs(d.translation.width) < 3 else { return }
                if Date().timeIntervalSince(lastClick) < NSEvent.doubleClickInterval { withAnimation(still ? nil : .snappy(duration: 0.25)) { value = normal } }
                lastClick = Date()
            })
        }
        .frame(height: Self.height).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(enabled ? 1 : 0.4)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(still ? nil : .snappy(duration: 0.16), value: dragging)
        .onContinuousHover { phase in
            switch phase {
            case .active: hovering = enabled; if enabled { NSCursor.resizeLeftRight.set() }
            case .ended: hovering = false; NSCursor.arrow.set()
            }
        }
        .help(normal == nil ? name : "\(name). 두 번 클릭하면 기본값")
        .accessibilityRepresentation { Slider(value: $value, in: range) { Text(name) } }
    }
    /// 기본값 가까이에서는 살짝 붙는다.
    private func set(at x: CGFloat, _ w: CGFloat) {
        var v = range.lowerBound + min(1, max(0, x / max(1, w))) * (range.upperBound - range.lowerBound)
        if let normal, abs(part(v) - part(normal)) < 0.018 {
            if value != normal { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            v = normal
        }
        if v != value { value = v }
    }
}
