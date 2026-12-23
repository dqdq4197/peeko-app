import AppKit
import SwiftUI

/// 서체와 글자 크기. 단추에는 지금 서체로 쓴 Aa와 크기를 보여 준다.
struct TextPicker: View {
    @ObservedObject var editor: Editor
    let scheme: ColorScheme
    @LocalState private var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Text("Aa").font(.system(size: 13, weight: .bold, design: TextPanel.designs[editor.font]))
                Text("\(editor.textSize)").monospacedDigit().contentTransition(.numericText())
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.6)).rotationEffect(.degrees(open ? 180 : 0))
            }.frame(width: 78, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0.08)).help("서체와 글자 크기  [  ]").accessibilityLabel("\(TextPanel.fonts[editor.font]) 서체, \(editor.textSize) pt")
        .animation(still ? nil : .snappy(duration: 0.2), value: open).animation(still ? nil : .snappy(duration: 0.2), value: editor.textSize)
        .popup($open, .top, editor) { TextPanel(editor: editor) { open = false }.foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}

/// 서체는 견주어 볼 수 있게 골라도 닫지 않고, 크기는 고르면 닫는다.
struct TextPanel: View {
    static let fonts = ["기본", "둥근", "고정폭"], designs: [Font.Design] = [.default, .rounded, .monospaced]
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    var body: some View {
        VStack(spacing: 0) {
            Segments(count: 3, selected: editor.font, tint: .primary, cell: nil, name: { Self.fonts[$0] + " 서체" }, pick: { editor.font = $0 }) { i in
                Text(Self.fonts[i]).font(.system(size: 12, weight: .semibold, design: Self.designs[i]))
            }.frame(width: 204).padding(.top, 12)
            TextSizeList(editor: editor, close: close)
        }
    }
}

struct TextSizeList: View {
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    @LocalState private var typed = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 4), count: 4), spacing: 4) {
                ForEach(Editor.textSizes, id: \.self) { n in
                    let on = n == editor.textSize
                    Button { editor.textSize = n; close() } label: {
                        Text("\(n)").font(.system(size: 13, weight: on ? .bold : .medium)).monospacedDigit().foregroundStyle(on ? .white : .primary)
                            .frame(width: 48, height: 34).background { if on { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor) } }.contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: on ? 0 : 0.06, tint: .primary)).accessibilityLabel("\(n) pt").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 6) {
                Text("직접 입력").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                TextField("크기", text: $typed).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 44).focused($typing)
                    .onSubmit { if let n = Int(typed.trimmingCharacters(in: .whitespaces)) { editor.textSize = n; close() } else { typed = "\(editor.textSize)" } }
                Text("pt").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(width: 204, height: 32)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 1.5).opacity(typing ? 1 : 0))
            .help("8~200 pt")
        }
        .padding(12)
        .onAppear { typed = "\(editor.textSize)"; DispatchQueue.main.async { typing = false } }
        .onChange(of: editor.textSize) { _, n in typed = "\(n)" }
    }
}
