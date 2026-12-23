import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @StateObject private var login = LoginItem()

    var body: some View {
        Form {
            Section("시작") {
                Toggle("로그인할 때 Peeko 열기", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                if let note = login.note {
                    HStack {
                        Text(note).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("시스템 설정 열기") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                LabeledContent("시작 안내") { Button("다시 보기", action: WelcomeWindow.show) }
            }
            Section("자동화") {
                Toggle("다른 앱이 peeko:// 주소로 캡처하도록 허용", isOn: $urlAllowed)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }
}

@MainActor
final class LoginItem: ObservableObject {
    @Published var enabled = false
    @Published var note: String?
    init() { refresh() }
    func refresh() {
        let s = SMAppService.mainApp.status
        enabled = s == .enabled || s == .requiresApproval
        note = s == .requiresApproval ? "시스템 설정의 로그인 항목에서 Peeko를 허용해야 합니다." : nil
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
