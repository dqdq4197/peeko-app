import AppKit
import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var shortcuts: Shortcuts
    @ObservedObject var setup = KeySetup.shared
    @StateObject private var recorder = KeyRecorder()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    switch setup.state {
                    case .off: Button("macOS 단축키로 쓰기") { recorder.stop(); setup.accept() }
                    case .manual: Button("키보드 설정 열기", action: KeySetup.openKeyboardSettings); Button("취소") { setup.restore() }
                    case .on: Button("원래대로") { recorder.stop(); setup.restore() }
                    }
                } label: {
                    Text("기본 스크린샷 도구")
                    Text(setup.state == .on ? "⇧⌘3, ⇧⌘4, ⇧⌘5를 Peeko가 씁니다." : setup.state == .manual ? "자동으로 끄지 못했습니다. 키보드 단축키… > 스크린샷에서 직접 끄면 이어집니다."
                         : "macOS의 ⇧⌘3, ⇧⌘4, ⇧⌘5를 끄고 Peeko에 지정합니다. 앱을 지우기 전에는 원래대로 돌려 두세요.")
                }
                if !setup.rivals().isEmpty {
                    Label("\(setup.rivals().joined(separator: ", "))도 켜져 있습니다. 같은 단축키를 쓰면 함께 실행될 수 있습니다.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.secondary)
                }
            } footer: {
                Text("바꿀 단축키를 클릭하고 새 키를 누르세요. Esc는 취소, Delete는 없애기입니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Shortcuts.Group.allCases, id: \.self) { g in
                let list = shortcuts.entries.filter { Shortcuts.group($0.id) == g }
                if !list.isEmpty { Section(g.rawValue) { ForEach(list, id: \.id, content: line) } }
            }
            Section {
                LabeledContent("모든 단축키") { Button("기본값으로 되돌리기") { recorder.stop(); if setup.state != .off { setup.restore() }; shortcuts.reset() } }
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop() }
        .onReceive(clock) { _ in setup.check() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recorder.stop() }
    }
    private func line(_ e: Shortcuts.Entry) -> some View {
        let waiting = recorder.target == e.id
        return LabeledContent {
            HStack(spacing: 6) {
                if shortcuts.blocked.contains(e.id) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("다른 앱이 쓰고 있어 동작하지 않습니다")
                        .accessibilityLabel("다른 앱이 쓰고 있음")
                }
                Button { recorder.toggle(e.id, shortcuts) } label: {
                    Text(waiting ? "키를 누르세요" : shortcuts.combos[e.id]?.title ?? "없음")
                        .foregroundStyle(waiting ? Color.accentColor : shortcuts.combos[e.id] == nil ? .secondary : .primary)
                        .frame(width: 96)
                }
                Button { recorder.stop(); _ = shortcuts.set(e.id, nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).opacity(shortcuts.combos[e.id] == nil ? 0 : 1)
                    .disabled(shortcuts.combos[e.id] == nil).help("단축키 없애기").accessibilityLabel("\(e.title) 단축키 없애기")
            }
        } label: {
            Text(e.title)
            // 목록이 길어도 놓치지 않게 바꾸고 있는 줄에 알린다.
            if waiting, let m = recorder.message { Text(m).foregroundStyle(.red) }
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
        case .needsModifier?: message = "⌘, ⌃, ⌥ 중 하나를 함께 눌러야 합니다."
        case .usedBy(let name)?: message = "\(combo.title)은(는) '\(name)'에서 쓰고 있습니다."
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
