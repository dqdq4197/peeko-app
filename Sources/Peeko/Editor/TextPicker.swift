import AppKit
import SwiftUI

/// 서체, 굵기, 맞춤, 글자 크기. 단추에는 지금 서체로 쓴 Aa와 크기를 보여 준다.
struct TextPicker: View {
    @ObservedObject var editor: Editor
    let scheme: ColorScheme
    @LocalState private var open = false
    @Still private var still
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Text("Aa").font(TextPanel.face(editor.font, 13, bold: editor.bold))
                Text("\(editor.textSize)").monospacedDigit().contentTransition(.numericText())
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.6)).rotationEffect(.degrees(open ? 180 : 0))
            }.frame(width: 78, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.2 : 0.08)).help("서체, 맞춤, 글자 크기  [  ]").accessibilityLabel("\(TextPanel.fonts[editor.font]) 서체, \(editor.textSize) pt")
        .animation(still ? nil : .snappy(duration: 0.2), value: open).animation(still ? nil : .snappy(duration: 0.2), value: editor.textSize)
        .popup($open, .top, editor) { TextPanel(editor: editor) { open = false }.foregroundStyle(Color.primary).environment(\.colorScheme, scheme) }
    }
}

/// 서체는 견주어 볼 수 있게 골라도 닫지 않고, 크기는 고르면 닫는다.
struct TextPanel: View {
    static let fonts = [L("기본"), L("둥근"), L("고정폭"), L("명조")]
    static func face(_ i: Int, _ size: CGFloat, bold: Bool = true) -> Font { Font(Mark.font(i, size, bold ? nil : 0) as CTFont) }
    @ObservedObject var editor: Editor
    var close: () -> Void = {}
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    let on = editor.font == i
                    Button { editor.font = i } label: {
                        VStack(spacing: 2) {
                            Text("가").font(Self.face(i, 19, bold: editor.bold)).frame(height: 24)
                            Text(Self.fonts[i]).font(.system(size: 10, weight: .medium)).foregroundStyle(on ? Color.accentColor : .secondary)
                        }.frame(width: 48, height: 46)
                            .background(on ? Color.accentColor.opacity(0.13) : .primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityLabel(L("\(Self.fonts[i]) 서체")).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.frame(width: 204).padding(.top, 12)
            HStack(spacing: 8) {
                Segments(count: 2, selected: editor.bold ? 1 : 0, tint: .primary, cell: nil, name: { [L("보통‖굵기"), L("굵게")][$0] }, pick: { editor.bold = $0 == 1 }) { i in Text([L("보통‖굵기"), L("굵게")][i]).font(.system(size: 12, weight: i == 0 ? .regular : .bold)) }
                Segments(count: 3, selected: editor.align, tint: .primary, cell: nil, name: { [L("왼쪽 맞춤"), L("가운데 맞춤"), L("오른쪽 맞춤")][$0] }, pick: { editor.align = $0 }) { i in Image(systemName: ["text.alignleft", "text.aligncenter", "text.alignright"][i]).font(.system(size: 12, weight: .medium)) }
            }.frame(width: 204).padding(.top, 10)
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
