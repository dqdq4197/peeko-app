import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @AppStorage(Pref.urlAllowed) private var urlAllowed = false
    @AppStorage(Pref.look) private var look = Look.system.rawValue
    @StateObject private var login = LoginItem()
    @ObservedObject private var updates = Updates.shared
    var updating = Updates.ready
    private static let version = "Peeko \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"

    var body: some View {
        Page {
            PageGroup("시작") {
                PageSwitch("로그인할 때 Peeko 열기", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                if let note = login.note { PageLine(note) { Button("시스템 설정 열기") { SMAppService.openSystemSettingsLoginItems() } } }
                PageLine("시작 안내", note: "단축키와 권한을 처음부터 다시 봅니다") { Button("다시 보기", action: WelcomeWindow.show) }
            }
            PageGroup("모양") {
                PageLine("테마", note: "Peeko의 창에 적용됩니다. 캡처 카드는 늘 Mac의 모양을 따릅니다") { LookPicker(choice: $look) }
            }
            if updating {
                PageGroup("업데이트") {
                    PageSwitch("새 버전을 자동으로 확인", note: "하루 한 번 GitHub에서 새 버전만 찾고, 캡처나 Mac의 정보는 보내지 않습니다", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                    PageLine(updates.pending != nil ? "새 버전을 받아 두었습니다" : updates.found.map { "새 버전 \($0)이 있습니다" } ?? "지금 버전", note: updates.pending.map(Updates.promise) ?? (updates.found == nil ? Self.version : nil)) { if updates.pending == nil { Button(updates.found == nil ? "지금 확인" : "설치…") { updates.check() } } }
                }
            }
            PageGroup("자동화") {
                PageSwitch("다른 앱에서 바로 캡처 시작", note: "단축어나 Raycast에서 peeko:// 주소로 찍고 녹화합니다. 끄면 먼저 묻습니다", isOn: $urlAllowed)
            }
        }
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
