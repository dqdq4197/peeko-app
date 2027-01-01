import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @AppStorage(Pref.look) private var look = Look.system.rawValue
    @StateObject private var login = LoginItem()
    @ObservedObject private var updates = Updates.shared
    var updating = Updates.ready
    @ObservedObject var book = UrlBook.shared
    @ObservedObject var tongue = Tongue.shared
    /// 주소로 부르는 동작의 이름.
    var title: (String) -> String? = { Shortcuts.shared.title($0) }
    @Still private var still
    private static let version = "Peeko \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"

    var body: some View {
        Page {
            PageGroup(L("시작")) {
                PageSwitch(L("로그인할 때 Peeko 열기"), isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                if let note = login.note { PageLine(note) { Button("시스템 설정 열기") { SMAppService.openSystemSettingsLoginItems() } } }
                PageLine(L("시작 안내"), note: L("단축키와 권한을 처음부터 다시 봅니다")) { Button("다시 보기", action: WelcomeWindow.show) }
            }
            PageGroup(L("모양과 언어")) {
                PageLine(L("테마"), note: L("Peeko의 창에 적용됩니다. 캡처 카드는 늘 Mac의 모양을 따릅니다")) { LookPicker(choice: $look) }
                TongueLines(tongue: tongue)
            }
            if updating {
                PageGroup(L("업데이트")) {
                    PageSwitch(L("새 버전을 자동으로 확인"), note: L("하루 한 번 GitHub에서 새 버전만 찾고, 캡처나 Mac의 정보는 보내지 않습니다"), isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                    PageLine(updates.pending != nil ? L("새 버전을 받아 두었습니다") : updates.found.map { L("새 버전 \($0)이 있습니다") } ?? L("지금 버전"), note: updates.pending ?? (updates.found == nil ? Self.version : nil)) { if updates.pending == nil { Button(updates.found == nil ? "지금 확인" : "설치…") { updates.check() } } }
                }
            }
            PageGroup(L("자동화")) {
                PageSwitch(L("다른 앱의 요청 받기"), note: book.on ? L("단축어나 Raycast에서 부르는 동작입니다. 처음에는 먼저 묻습니다") : L("단축어나 Raycast에서 불러도 묻지 않고 막습니다"), isOn: Binding(get: { book.on }, set: { book.turn($0) }))
            }
            if book.on, !book.allowed.isEmpty {
                PageGroup(L("묻지 않고 실행하는 동작")) {
                    ForEach(book.allowed, id: \.self) { k in
                        let name = name(k)
                        PageLine(name) { Button("다시 묻기") { book.forget(k) }.accessibilityLabel("\(name) 다시 묻기") }.transition(.opacity)
                    }
                }.transition(.opacity)
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.28), value: book.allowed)
        .animation(still ? nil : .easeOut(duration: 0.28), value: book.on)
        .animation(still ? nil : .easeOut(duration: 0.28), value: tongue.next)
        .onAppear { tongue.refresh() }
        .onChange(of: look) { (Look(rawValue: look) ?? .system).apply() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh(); tongue.refresh() }
    }
    private func name(_ key: String) -> String {
        key == UrlBook.all ? L("모든 동작") : key == UrlBook.stop ? L("녹화 중지") : title(key) ?? key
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
        note = s == .requiresApproval ? L("시스템 설정의 로그인 항목에서 Peeko를 허용해야 합니다.") : nil
    }
    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refresh()
        } catch {
            refresh()
            note = L("바꾸지 못했습니다: \(error.localizedDescription)")
        }
    }
}
