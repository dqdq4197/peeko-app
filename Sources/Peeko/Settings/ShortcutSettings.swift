import AppKit
import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var shortcuts: Shortcuts
    @ObservedObject var setup = KeySetup.shared
    @StateObject private var recorder = KeyRecorder()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Page {
            PageGroup(L("기본 스크린샷 도구")) {
                if setup.state == .manual {
                    PageLine(L("macOS 단축키로 쓰기"), note: L("자동으로 끄지 못했습니다. 키보드 단축키… > 스크린샷에서 \(setup.conflicts.map(\.combo.title).joined(separator: ", "))를 끄면 바로 이어집니다")) {
                        Button("키보드 설정 열기", action: KeySetup.openKeyboardSettings); Button("취소") { setup.restore() }
                    }
                } else {
                    PageSwitch(L("macOS 단축키로 쓰기"), note: note, isOn: Binding(get: { setup.state == .on }, set: { recorder.stop(); if $0 { setup.accept() } else { setup.restore() } }))
                }
                if !setup.rivals().isEmpty {
                    PageRow { Label("\(setup.rivals().joined(separator: ", "))도 켜져 있습니다. 같은 단축키를 쓰면 함께 실행될 수 있습니다.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.secondary) }
                }
            }
            PageNote(L("자주 쓰는 것은 처음부터 지정되어 있습니다. 바꾸려면 단축키를 클릭하고 새 키를 누르세요. Esc는 취소, Delete는 없애기입니다."))
            ForEach(Shortcuts.Group.allCases, id: \.self) { g in
                let list = shortcuts.entries.filter { Shortcuts.group($0.id) == g }
                if !list.isEmpty { PageGroup(g.name) { ForEach(list, id: \.id, content: line) } }
            }
            PageGroup(L("되돌리기")) {
                PageLine(L("모든 단축키")) { Button("기본값으로 되돌리기") { recorder.stop(); if setup.state != .off { setup.restore() }; shortcuts.reset() } }
            }
        }
        .onDisappear { recorder.stop() }
        .onReceive(clock) { _ in setup.check() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recorder.stop() }
    }
    private var note: String {
        if setup.state == .on { return setup.holds ? L("⇧⌘3, ⇧⌘4, ⇧⌘5를 macOS 대신 Peeko가 씁니다. Peeko를 지우기 전에는 꺼서 macOS에 돌려주세요") : L("⇧⌘3, ⇧⌘4, ⇧⌘5를 Peeko가 씁니다") }
        return setup.conflicts.isEmpty ? L("macOS가 쓰지 않는 ⇧⌘3, ⇧⌘4, ⇧⌘5를 Peeko에 지정합니다") : L("macOS의 ⇧⌘3, ⇧⌘4, ⇧⌘5를 끄고 Peeko에 지정합니다")
    }
    private func revert(_ e: Shortcuts.Entry) {
        recorder.stop()
        if case .usedBy(let name)? = setup.revert(e.id) { HUD.show(L("기본 단축키를 '\(name)'에서 쓰고 있습니다")) }
    }
    private func line(_ e: Shortcuts.Entry) -> some View {
        let waiting = recorder.target == e.id
        return PageRow(gap: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.system(size: 13))
                    // 목록이 길어도 놓치지 않게 바꾸고 있는 줄에 알린다.
                    if waiting, let m = recorder.message { Text(m).font(.callout).foregroundStyle(.red) }
                }
                Spacer(minLength: 8)
                if shortcuts.blocked.contains(e.id) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("다른 앱이 쓰고 있어 동작하지 않습니다")
                        .accessibilityLabel("다른 앱이 쓰고 있음")
                }
                if setup.changed(e.id), !waiting {
                    Button("기본값으로") { revert(e) }.buttonStyle(.link).font(.system(size: 12)).accessibilityLabel("\(e.title) 단축키를 기본값으로").padding(.trailing, 4)
                }
                Button { recorder.toggle(e.id, shortcuts) } label: {
                    Text(waiting ? L("키를 누르세요") : shortcuts.combos[e.id]?.title ?? L("없음"))
                        .foregroundStyle(waiting ? Color.accentColor : shortcuts.combos[e.id] == nil ? .secondary : .primary)
                        .frame(width: 96)
                }
                Button { recorder.stop(); _ = shortcuts.set(e.id, nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).opacity(shortcuts.combos[e.id] == nil ? 0 : 1)
                    .disabled(shortcuts.combos[e.id] == nil).help("단축키 없애기").accessibilityLabel("\(e.title) 단축키 없애기")
            }
        }
    }
}

/// 설정 창에서 다음에 누르는 키를 받아 단축키로 정한다.
@MainActor
final class KeyRecorder: ObservableObject {
    @Published private(set) var target: String?
    @Published private(set) var message: String?
    private var monitor: Any?
    private weak var shortcuts: Shortcuts?

    func toggle(_ id: String, _ s: Shortcuts) {
        let again = target == id
        stop()
        guard !again else { return }
        message = nil
        target = id
        shortcuts = s
        s.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.take(e) }
            return nil
        }
    }
    func take(_ e: NSEvent) {
        guard let id = target, let s = shortcuts else { return }
        let combo = KeyCombo(Int(e.keyCode), e.modifierFlags)
        if combo.modifiers.isEmpty, e.keyCode == 53 { stop(); return }
        if combo.modifiers.isEmpty, e.keyCode == 51 { stop(); _ = s.set(id, nil); return }
        switch s.set(id, combo) {
        case nil: message = nil; stop()
        case .needsModifier?: message = L("⌘, ⌃, ⌥ 중 하나를 함께 눌러야 합니다.")
        case .usedBy(let name)?: message = L("\(combo.title)은(는) '\(name)'에서 쓰고 있습니다.")
        }
    }
    func stop() {
        guard target != nil else { return }
        target = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcuts?.apply()
    }
}
