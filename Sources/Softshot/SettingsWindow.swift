import AppKit
import ServiceManagement
import SwiftUI

/// 일반 창이 하나라도 열려 있으면 Dock에 나타나고, 모두 닫히면 메뉴 막대 앱으로 돌아간다.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []
    static func present(_ window: NSWindow) {
        open.insert(ObjectIdentifier(window))
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    static func closed(_ window: NSWindow) {
        open.remove(ObjectIdentifier(window))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

/// 하나만 여는 보조 창.
@MainActor
final class SingleWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let make: () -> NSWindow
    init(_ make: @escaping () -> NSWindow) { self.make = make }
    func show() {
        if window == nil {
            let w = make()
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        AppWindows.present(window!)
    }
    func windowWillClose(_ n: Notification) {
        guard let w = window else { return }
        window = nil
        AppWindows.closed(w)
    }
}

@MainActor
enum SettingsWindow {
    private static let single = SingleWindow {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Softshot 설정"
        w.contentView = NSHostingView(rootView: SettingsView(shortcuts: .shared))
        return w
    }
    static func show() { single.show() }
}

struct SettingsView: View {
    @ObservedObject var shortcuts: Shortcuts
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("일반", systemImage: "gearshape") }
            ShortcutSettings(shortcuts: shortcuts).tabItem { Label("단축키", systemImage: "keyboard") }
        }
        .padding(14)
        .frame(width: 520, height: 560)
    }
}

private struct GeneralSettings: View {
    @AppStorage(Pref.autoCopy) private var autoCopy = true
    @AppStorage(Pref.loupe) private var loupe = true
    @AppStorage(Pref.systemAudio) private var systemAudio = true
    @AppStorage(Pref.microphone) private var microphone = false
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @StateObject private var login = LoginItem()

    var body: some View {
        Form {
            Section("시작") {
                Toggle("로그인할 때 Softshot 열기", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                if let note = login.note {
                    HStack {
                        Text(note).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("시스템 설정 열기") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }
            Section("캡처") {
                Toggle("캡처 후 자동으로 복사", isOn: $autoCopy)
                Toggle("영역 선택에 돋보기 표시", isOn: $loupe)
            }
            Section("녹화") {
                Toggle("컴퓨터 소리 포함", isOn: $systemAudio)
                if #available(macOS 15, *) { Toggle("마이크 포함", isOn: $microphone) }
            }
            Section("자동화") {
                Toggle("다른 앱이 softshot:// 주소로 캡처하도록 허용", isOn: $urlAllowed)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }
}

@MainActor
private final class LoginItem: ObservableObject {
    @Published var enabled = false
    @Published var note: String?
    init() { refresh() }
    func refresh() {
        let s = SMAppService.mainApp.status
        enabled = s == .enabled || s == .requiresApproval
        note = s == .requiresApproval ? "시스템 설정의 로그인 항목에서 Softshot을 허용해야 합니다." : nil
    }
    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refresh()
        } catch {
            refresh()
            note = "바꾸지 못했습니다: \(error.localizedDescription)"
        }
    }
}

private struct ShortcutSettings: View {
    @ObservedObject var shortcuts: Shortcuts
    @StateObject private var recorder = KeyRecorder()

    var body: some View {
        Form {
            Section {
                ForEach(shortcuts.entries, id: \.id) { e in
                    LabeledContent {
                        HStack(spacing: 6) {
                            if shortcuts.blocked.contains(e.id) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("다른 앱이 쓰고 있어 동작하지 않습니다")
                                    .accessibilityLabel("다른 앱이 쓰고 있음")
                            }
                            Button { recorder.toggle(e.id, shortcuts) } label: {
                                Text(recorder.target == e.id ? "키를 누르세요" : shortcuts.combos[e.id]?.title ?? "없음")
                                    .foregroundStyle(recorder.target == e.id ? Color.accentColor : shortcuts.combos[e.id] == nil ? .secondary : .primary)
                                    .frame(width: 96)
                            }
                            Button { recorder.stop(); _ = shortcuts.set(e.id, nil) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).opacity(shortcuts.combos[e.id] == nil ? 0 : 1)
                                .disabled(shortcuts.combos[e.id] == nil).help("단축키 없애기").accessibilityLabel("\(e.title) 단축키 없애기")
                        }
                    } label: { Text(e.title) }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let m = recorder.message { Text(m).foregroundStyle(.red) }
                    Text("바꿀 단축키를 클릭하고 새 키를 누르세요. Esc는 취소, Delete는 없애기입니다.")
                    Text("⌘⇧3, ⌘⇧4, ⌘⇧5를 쓰려면 먼저 시스템 설정 > 키보드 > 키보드 단축키 > 스크린샷에서 macOS 단축키를 꺼야 합니다.")
                    Button("기본값으로 되돌리기") { recorder.stop(); shortcuts.reset() }.padding(.top, 4)
                }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recorder.stop() }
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
