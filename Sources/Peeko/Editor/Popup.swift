import AppKit
import SwiftUI

/// 편집기의 팝업. 열려 있는 동안 Esc와 바깥 클릭은 팝업만 닫고, 닫히면 쓰던 곳으로 자판을 돌려준다.
@MainActor
final class PopupState {
    private var id: UUID?
    private var shut: () -> Void = {}
    /// 마지막으로 닫힌 때. 이 뒤에 온 클릭이라도 그 전에 눌렸으면 팝업을 닫은 클릭이다.
    private(set) var endedAt: TimeInterval = -1
    /// 캔버스가 자판을 되찾을 때 부른다.
    var ended: () -> Void = {}
    var isOpen: Bool { id != nil }

    func began(_ new: UUID, shut: @escaping () -> Void) { id = new; self.shut = shut }
    /// 다른 팝업이 먼저 열렸으면 그 팝업은 건드리지 않는다.
    func finished(_ old: UUID) {
        guard id == old else { return }
        id = nil; shut = {}; endedAt = ProcessInfo.processInfo.systemUptime
        ended()
    }
    /// 열려 있었으면 닫고 true. 팝업이 달린 막대가 바뀌거나 사라질 때도 불러야 팝업만 남지 않는다.
    @discardableResult func close() -> Bool {
        guard isOpen else { return false }
        shut()
        return true
    }
    func wasClosed(by event: NSEvent) -> Bool { isOpen || event.timestamp > 0 && event.timestamp <= endedAt }
}

private struct PopupWatch: ViewModifier {
    @Binding var open: Bool
    let state: PopupState
    @LocalState private var id = UUID()
    func body(content: Content) -> some View {
        content
            .onChange(of: open) { _, on in if on { state.began(id) { open = false } } else { state.finished(id) } }
            .onDisappear { state.finished(id) }
    }
}
extension View {
    func popup<C: View>(_ open: Binding<Bool>, _ edge: SwiftUI.Edge, _ editor: Editor, @ViewBuilder content: @escaping () -> C) -> some View {
        popup(open, edge, editor.popup, content: content)
    }
    func popup<C: View>(_ open: Binding<Bool>, _ edge: SwiftUI.Edge, _ state: PopupState, @ViewBuilder content: @escaping () -> C) -> some View {
        popover(isPresented: open, arrowEdge: edge, content: content).modifier(PopupWatch(open: open, state: state))
    }
}

extension CanvasView {
    /// 쓰던 글이 있으면 그 칸으로, 없으면 캔버스로. 막대의 입력란을 눌러 닫았으면 그대로 둔다.
    func takeKeys() {
        guard let w = window, !editor.popup.isOpen else { return }
        let to: NSView = field ?? self
        if let r = w.firstResponder, r === to || r is NSText { return }
        w.makeFirstResponder(to)
    }
    /// 닫히는 창이 자판을 놓은 다음에도 한 번 더 맞춘다.
    func watchPopups() {
        editor.popup.ended = { [weak self] in
            DispatchQueue.main.async { self?.takeKeys() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.takeKeys() }
        }
    }
}
