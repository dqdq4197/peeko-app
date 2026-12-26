import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @AppStorage(Pref.look) private var look = Look.system.rawValue
    @StateObject private var login = LoginItem()
    @ObservedObject private var updates = Updates.shared
    var updating = Updates.ready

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
            Section {
                LabeledContent("모양") { LookPicker(choice: $look) }
            } footer: {
                Text("편집기, 설정, 캡처 기록 같은 Peeko의 창에 적용됩니다. 화면 위에 뜨는 캡처 카드는 늘 Mac의 모양을 따릅니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            if updating {
                Section {
                    Toggle("새 버전을 자동으로 확인", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                    LabeledContent(updates.found.map { "새 버전 \($0)이 있습니다" } ?? "업데이트") { Button(updates.found == nil ? "지금 확인" : "설치…") { updates.check() } }
                } footer: {
                    Text("하루에 한 번 GitHub에서 새 버전이 있는지만 봅니다. 캡처한 것이나 Mac의 정보는 보내지 않습니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section {
                Toggle("다른 앱에서 바로 캡처 시작", isOn: $urlAllowed)
            } header: { Text("자동화") } footer: {
                Text("단축어나 Raycast 같은 앱이 peeko://capture-area 같은 주소로 캡처와 녹화를 시작할 수 있습니다. 끄면 시작하기 전에 먼저 묻습니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onChange(of: look) { (Look(rawValue: look) ?? .system).apply() }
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
