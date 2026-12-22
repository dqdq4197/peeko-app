import AppKit
import SwiftUI

struct BackdropPanel: View {
    @ObservedObject var editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                swatch("없음", nil) { Image(systemName: "nosign").foregroundStyle(.secondary) }
                ForEach(Drawing.backdrops.indices, id: \.self) { i in
                    swatch(Drawing.backdrops[i].0, i) {
                        LinearGradient(colors: Drawing.backdrops[i].1.map { Color(cgColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                swatch("단색", Drawing.solid) { solid }
            }
            HStack {
                Text("단색")
                Spacer()
                ColorPicker("단색 고르기", selection: Binding(get: { solid }, set: { c in
                    guard let v = NSColor(c).usingColorSpace(.sRGB) else { return }
                    editor.changeBackdrop { $0.solidColor = [v.redComponent, v.greenComponent, v.blueComponent, 1]; $0.backdrop = Drawing.solid }
                }), supportsOpacity: false).labelsHidden()
            }
            Group {
                slider("여백", \.padding, 0...0.3)
                slider("모서리", \.corner, 0...0.12)
                slider("그림자", \.shadow, 0...0.9)
            }.disabled(editor.drawing.backdrop == nil)
        }
        .padding(16).frame(width: 300)
    }
    private var solid: Color {
        let c = editor.drawing.solidColor
        return Color(red: c[0], green: c[1], blue: c[2])
    }
    private func slider(_ name: String, _ key: WritableKeyPath<Drawing, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack {
            Text(name).frame(width: 48, alignment: .leading)
            Slider(value: Binding(get: { editor.drawing[keyPath: key] }, set: { v in editor.changeBackdrop { $0[keyPath: key] = v } }), in: range)
                .accessibilityLabel(name)
        }
    }
    private func swatch(_ name: String, _ value: Int?, @ViewBuilder _ fill: () -> some View) -> some View {
        let on = editor.drawing.backdrop == value
        return Button { editor.changeBackdrop { $0.backdrop = value } } label: {
            ZStack { Color.gray.opacity(0.15); fill() }
                .frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : .gray.opacity(0.35), lineWidth: on ? 3 : 1))
        }.buttonStyle(.plain).help(name).accessibilityLabel("배경 \(name)").accessibilityAddTraits(on ? .isSelected : [])
    }
}
