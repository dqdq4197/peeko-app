import SwiftUI

/// 자르는 동안의 막대: 크기, 비율, 마치기.
struct CropOptions: View {
    @ObservedObject var editor: Editor
    let done: () -> Void, focus: () -> Void

    var body: some View {
        let r = editor.cropShown, changed = r != editor.paper
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                field(L("너비"), Int(r.width)) { editor.sizeCrop(width: $0) }
                Text("×").foregroundStyle(.white.opacity(0.4))
                field(L("높이"), Int(r.height)) { editor.sizeCrop(height: $0) }
            }
            HStack(spacing: 1) {
                ForEach(Editor.cropRatios.indices, id: \.self) { i in
                    let on = editor.cropRatioIndex == i
                    Button { editor.setCropRatio(i); focus() } label: {
                        Text(on && editor.cropTurned && i > 2 ? Editor.cropRatios[i].split(separator: ":").reversed().joined(separator: ":") : Editor.cropRatios[i])
                            .font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(on ? 1 : 0.65))
                            .padding(.horizontal, 7).frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: on ? 0.22 : 0)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .animation(.easeOut(duration: 0.15), value: editor.cropRatioIndex)
            HStack(spacing: 1) {
                icon("aspectratio", L("틀의 가로세로 바꾸기")) { editor.turnCrop() }.disabled(editor.cropRatioIndex == 2)
                icon("arrow.counterclockwise", L("자르기 전으로")) { editor.resetCrop() }.disabled(!changed)
            }
            Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: 20)
            HStack(spacing: 1) {
                icon("rotate.right", L("오른쪽으로 돌리기  ⌘R\n⌥를 누르면 왼쪽  ⌘L")) { editor.turn(NSEvent.modifierFlags.contains(.option) ? .left : .right) }
                icon("arrow.left.and.right.righttriangle.left.righttriangle.right", L("좌우 뒤집기")) { editor.turn(.across) }
                icon("arrow.up.and.down.righttriangle.up.righttriangle.down", L("상하 뒤집기")) { editor.turn(.down) }
            }
            HStack(spacing: 4) {
                Button { editor.cancelCrop(); focus() } label: { Text("취소").padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0.1)).help("취소  Esc")
                Button(action: done) {
                    Text("자르기").padding(.horizontal, 11).frame(height: 30).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0)).help("자르기  ↩")
            }
        }
    }
    private func field(_ name: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField(name, value: Binding(get: { value }, set: { if $0 != value { set($0) } }), format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden()
            .frame(width: 46, height: 28).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit(focus).onExitCommand { editor.cancelCrop(); focus() }   // 칸에 커서가 있어도 Esc는 취소다.
            .accessibilityLabel(name)
    }
    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button { action(); focus() } label: { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0)).help(name).accessibilityLabel(name)
    }
}
