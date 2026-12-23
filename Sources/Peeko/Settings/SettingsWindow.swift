import AppKit
import ServiceManagement
import SwiftUI

/// 일반 창이 하나라도 열려 있으면 Dock에 나타나고, 모두 닫히면 메뉴 막대 앱으로 돌아간다.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []
    static func present(_ window: NSWindow) {
        open.insert(ObjectIdentifier(window))
        let fresh = NSApp.activationPolicy() != .regular
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if fresh { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { claimMenuBar(window) } }
    }
    /// 메뉴 막대 앱에서 일반 앱으로 바뀌며 나오면 메뉴 막대에 앞 앱의 메뉴가 남는다. 다시 앞으로 불러도 그대로라, Dock에 잠깐 넘겼다가 돌려받는다.
    private static func claimMenuBar(_ window: NSWindow) {
        // 그새 다른 앱으로 옮겨 갔으면 끌어오지 않는다.
        guard window.isVisible, NSApp.isActive, NSWorkspace.shared.menuBarOwningApplication != .current,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let key = NSApp.keyWindow ?? window
        dock.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard window.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            key.makeKeyAndOrderFront(nil)
        }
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
    private let closed: () -> Void
    init(closed: @escaping () -> Void = {}, _ make: @escaping () -> NSWindow) { self.closed = closed; self.make = make }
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
        closed()
    }
}

@MainActor
enum SettingsWindow {
    /// 다시 열면 마지막에 보던 곳에서 시작한다.
    static var last = SettingsPane.general
    static let sizeKey = "settingsSize", least = CGSize(width: 640, height: 380), widest: CGFloat = 900
    /// 지난번에 맞춰 둔 크기. 화면이 작아졌으면 그 안에 들어오게 한다.
    static func size(_ saved: String?, room: CGSize) -> CGSize {
        guard let saved else { return SettingsView.size }
        let s = NSSizeFromString(saved)
        guard s.width > 0, s.height > 0 else { return SettingsView.size }
        return CGSize(width: max(least.width, min(widest, room.width, s.width)), height: max(least.height, min(room.height, s.height)))
    }
    /// 크기를 바꾸면 기억한다.
    private final class Host: NSHostingView<SettingsView> {
        override func setFrameSize(_ n: NSSize) {
            super.setFrameSize(n)
            if window?.isVisible == true { UserDefaults.standard.set(NSStringFromSize(n), forKey: SettingsWindow.sizeKey) }
        }
    }
    private static let single = SingleWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size(UserDefaults.standard.string(forKey: sizeKey), room: NSScreen.main?.visibleFrame.size ?? SettingsView.size)), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Peeko 설정"
        // 왼쪽 메뉴가 창 단추 뒤까지 이어지고, 제목은 오른쪽에 고른 이름으로 나온다.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.collectionBehavior.insert(.fullScreenNone)
        let host = Host(rootView: SettingsView(shortcuts: .shared, pane: last) { last = $0 })
        // 제목 막대만큼 창이 더 커지지 않게 한다.
        host.safeAreaRegions = []
        host.sizingOptions = []
        // 창에 바로 넣으면 SwiftUI가 아래의 크기 제한을 풀어 버린다.
        let back = NSView(frame: CGRect(origin: .zero, size: w.frame.size))
        host.frame = back.bounds; host.autoresizingMask = [.width, .height]
        back.addSubview(host)
        w.contentView = back
        // 너무 넓으면 이름과 값이 멀어져 읽기 어렵다. 전체 화면 대신 화면 높이만큼만 커진다.
        w.contentMinSize = least
        w.contentMaxSize = CGSize(width: widest, height: 10_000)
        return w
    }
    static func show() { single.show() }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, capture, file, record, card, keys
    var id: Self { self }
    var title: String {
        switch self { case .general: "일반"; case .capture: "캡처"; case .file: "파일"; case .record: "녹화"; case .card: "카드"; case .keys: "단축키" }
    }
    var symbol: String {
        switch self { case .general: "gearshape.fill"; case .capture: "camera.viewfinder"; case .file: "doc.fill"; case .record: "record.circle"; case .card: "rectangle.stack.fill"; case .keys: "command" }
    }
    var tint: Color {
        switch self { case .general: .gray; case .capture: .indigo; case .file: .blue; case .record: .red; case .card: .orange; case .keys: Color(red: 0.42, green: 0.45, blue: 0.55) }
    }
}

struct SettingsView: View {
    @ObservedObject var shortcuts: Shortcuts
    @LocalState var pane = SettingsPane.general
    var changed: (SettingsPane) -> Void = { _ in }
    static let side: CGFloat = 180, bar: CGFloat = 52
    /// 처음 크기. 작은 화면에서는 화면에 맞춘다.
    static var size: CGSize { CGSize(width: 720, height: min(600, (NSScreen.main?.visibleFrame.height ?? 800) - 60)) }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) {
                ForEach(SettingsPane.allCases) { p in
                    HStack(spacing: 9) {
                        Image(systemName: p.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).frame(width: 22, height: 22)
                            .background(p.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).accessibilityHidden(true)
                        Text(p.title).font(.system(size: 13))
                    }.padding(.vertical, 3).tag(p)
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            .padding(.top, Self.bar - 10).frame(width: Self.side)
            .background(SidebarBack())
            Divider()
            VStack(spacing: 0) {
                Text(pane.title).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 22).frame(height: Self.bar).accessibilityAddTraits(.isHeader)
                Group {
                    switch pane {
                    case .general: GeneralSettings()
                    case .capture: CaptureSettings()
                    case .file: FileSettings()
                    case .record: RecordSettings()
                    case .card: CardSettings()
                    case .keys: ShortcutSettings(shortcuts: shortcuts)
                    }
                }.contentMargins(.top, 4, for: .scrollContent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onChange(of: pane) { _, p in changed(p) }
    }
}
/// 시스템 설정처럼 뒤가 은은하게 비치는 왼쪽 바탕.
private struct SidebarBack: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

private struct GeneralSettings: View {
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

private struct CaptureSettings: View {
    @AppStorage(Pref.autoCopy) private var autoCopy = true
    @AppStorage(Pref.loupe) private var loupe = true
    var body: some View {
        Form {
            Section("찍을 때") {
                Toggle("캡처 후 자동으로 복사", isOn: $autoCopy)
                Toggle("영역 선택에 돋보기 표시", isOn: $loupe)
            }
            Section {
                WindowStylePicker()
            } header: { Text("창 캡처") } footer: {
                Text("⇧를 누른 채 창을 찍으면 그때만 바탕화면과 투명 배경을 바꿔 찍습니다.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }
}

private struct RecordSettings: View {
    @AppStorage(Pref.systemAudio) private var systemAudio = true
    @AppStorage(Pref.microphone) private var microphone = false
    @AppStorage(Pref.recordCountdown) private var countdown = 3
    @AppStorage(Pref.recordClicks) private var clicks = true
    @AppStorage(Pref.recordKeys) private var keys = RecordOptions.Keys.off.rawValue
    @AppStorage(Pref.recordDim) private var dim = true
    @AppStorage(Pref.recordBar) private var bar = true
    @LocalState private var allowed = KeyAccess.allowed
    @LocalState private var style = IslandStyle.load(.standard)

    var body: some View {
        Form {
            Section("녹화 상태와 알림") {
                IslandStylePicker(style: Binding(get: { style }, set: { style = $0; UserDefaults.standard.set($0.rawValue, forKey: Pref.islandStyle) }))
            }
            Section("시작") {
                Toggle("영역을 고른 뒤 설정 막대 보이기", isOn: $bar)
                Picker("카운트다운", selection: $countdown) {
                    Text("안 함").tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text("\($0)초").tag($0) }
                }
                Toggle("녹화 영역 밖을 어둡게", isOn: $dim)
            }
            Section("소리") {
                Toggle("컴퓨터 소리 포함", isOn: $systemAudio)
                if #available(macOS 15, *) { Toggle("마이크 포함", isOn: $microphone) }
            }
            Section {
                Toggle("클릭한 곳 강조", isOn: $clicks)
                Picker("누른 키 보여 주기", selection: $keys) {
                    Text("안 함").tag(RecordOptions.Keys.off.rawValue)
                    Text("단축키만").tag(RecordOptions.Keys.shortcuts.rawValue)
                    Text("모든 키").tag(RecordOptions.Keys.all.rawValue)
                }
                if keys != RecordOptions.Keys.off.rawValue, !allowed {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("손쉬운 사용 권한이 필요합니다.")
                            Text(KeyAccess.hint).font(.callout)
                        }.foregroundStyle(.secondary)
                        Spacer()
                        Button("권한 요청…", action: KeyAccess.request)
                    }
                }
            } header: { Text("영상에 표시") } footer: {
                Text("'모든 키'를 고르면 입력한 글자가 영상에 그대로 보입니다. 비밀번호 칸은 대부분 자동으로 빠지지만, 비밀번호를 입력할 때는 녹화를 멈추는 것이 안전합니다.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in if allowed != KeyAccess.allowed { allowed.toggle() } }
    }
}

private struct CardSettings: View {
    @AppStorage(Pref.cardCorner) private var corner = CardCorner.left.rawValue
    @AppStorage(Pref.cardSize) private var size = "normal"
    @LocalState private var strip: CardCorner?
    @LocalState private var dock = "bottom"
    @AppStorage(Pref.cardSeconds) private var seconds = 0.0
    @AppStorage(Pref.cardFollows) private var follows = true
    @AppStorage(Pref.cardSaves) private var saves = false

    var body: some View {
        Form {
            Section {
                LabeledContent("카드 위치") { CornerPicker(choice: $corner, strip: strip, dock: dock) }
            } footer: { note("카드는 화면 바깥쪽으로 밀면 닫힙니다. 스테이지 매니저의 앱 목록이 있으면 가리지 않게 비켜 섭니다.") }
            Section {
                Picker("카드 크기", selection: $size) {
                    Text("작게").tag("small"); Text("보통").tag("normal"); Text("크게").tag("large")
                }.pickerStyle(.segmented)
            } footer: { note("다음에 나오는 카드부터 적용됩니다.") }
            Section {
                Toggle("쓰고 있는 모니터로 카드 옮기기", isOn: $follows)
            } footer: { note("다른 모니터의 창을 쓰기 시작하면 카드도 따라갑니다. 카드에 마우스를 올려 둔 동안에는 옮기지 않습니다.") }
            Section {
                Picker("자동으로 닫기", selection: $seconds) {
                    Text("안 함").tag(0.0)
                    ForEach([5.0, 10, 30, 60], id: \.self) { Text("\(Int($0))초 뒤").tag($0) }
                }
                Toggle("닫기 전에 데스크탑에 저장", isOn: $saves).disabled(seconds == 0)
            } footer: { note("카드에 마우스를 올리거나 카드를 숨겨 두면 시간이 멈춥니다. 닫힌 카드는 캡처 기록에 남고, '마지막 카드 다시 보기'로 꺼낼 수 있습니다.") }
        }
        .formStyle(.grouped)
        .onChange(of: seconds) { QuickAccess.shared.updateTimers() }
        .onChange(of: corner) { QuickAccess.shared.cornerChanged() }
        .onAppear(perform: look)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in look() }
    }
    /// 스테이지 매니저나 Dock을 바꾸면 그림도 따라간다.
    private func look() {
        let s = NSScreen.main.flatMap { AppStrip.strip(on: $0)?.corner }, d = AppStrip.dock
        if s != strip { strip = s }
        if d != dock { dock = d }
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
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

private struct ShortcutSettings: View {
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
