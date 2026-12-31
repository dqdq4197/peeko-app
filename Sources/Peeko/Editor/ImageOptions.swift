import SwiftUI

/// 넣은 이미지를 골랐을 때: 크기, 붙이는 쪽, 빈 곳 채우기.
struct ImageOptions: View {
    @ObservedObject var editor: Editor
    private static let sides: [(Side, String)] = [(.left, "rectangle.lefthalf.filled"), (.right, "rectangle.righthalf.filled"), (.top, "rectangle.tophalf.filled"), (.bottom, "rectangle.bottomhalf.filled")]
    var body: some View {
        let r = editor.selectedMark?.rect ?? .zero
        HStack(spacing: 9) {
            Text("\(String(Int(r.width))) × \(String(Int(r.height)))").font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).padding(.leading, 6)
            HStack(spacing: 1) {
                ForEach(Self.sides, id: \.0) { side, symbol in icon(symbol, side.name) { editor.attachSelected(side) } }
            }.padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 2) {
                icon("1.magnifyingglass", L("원래 크기로")) { editor.resetSelectedSize() }
                icon(editor.drawing.fillsGaps ? "square.dashed.inset.filled" : "square.dashed", editor.drawing.fillsGaps ? L("빈 곳을 투명하게") : L("빈 곳을 바탕색으로")) { editor.fillGaps(!editor.drawing.fillsGaps) }
            }
        }
    }
    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).contentTransition(.symbolEffect(.replace)).frame(width: 32, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).help(name).accessibilityLabel(name)
    }
}
