import AppKit
import SwiftUI

@MainActor
final class AdjustOptions: ObservableObject {
    @Published var ratioIndex = 0 { didSet { onRatio() } }
    @Published var delay = 0
    var onRatio: () -> Void = {}
    var ratio: CGFloat? { AreaMath.ratios[ratioIndex].value }
}

/// 조절 모드에서 선택 영역 아래에 붙는 도구 막대.
struct AdjustBar: View {
    @ObservedObject var options: AdjustOptions
    let run: (AreaAction) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                HStack(spacing: 3) {
                    Image(systemName: "aspectratio").foregroundStyle(.secondary).accessibilityHidden(true)
                    ForEach(AreaMath.ratios.indices, id: \.self) { i in
                        chip(AreaMath.ratios[i].name, options.ratioIndex == i) { options.ratioIndex = i }
                    }
                }
                HStack(spacing: 3) {
                    Image(systemName: "timer").foregroundStyle(.secondary).accessibilityHidden(true)
                    ForEach([0, 3, 5, 10], id: \.self) { s in
                        chip(s == 0 ? "바로" : "\(s)초", options.delay == s) { options.delay = s }
                    }
                }
            }
            HStack(spacing: 8) {
                button("캡처", "camera.fill", true) { run(.capture) }
                button("녹화", "record.circle") { run(.record) }
                button("스크롤", "arrow.up.and.down.square") { run(.scroll) }
                button("텍스트", "text.viewfinder") { run(.text) }
                button("취소", "xmark", action: cancel)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(12)
        .fixedSize()
        .modifier(FloatingSurface(radius: 16, shadow: false))
    }
    private func chip(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).padding(.horizontal, 7).padding(.vertical, 4)
                .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func button(_ title: String, _ symbol: String, _ main: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).padding(.horizontal, 10).padding(.vertical, 7)
                .background(main ? Color.accentColor : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
