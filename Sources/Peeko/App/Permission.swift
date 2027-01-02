import AppKit
import Security
import SwiftUI

/// 화면 기록 권한이 왜 없는지 가리고, 다시 받는 일을 돕는다.
/// 임시 서명한 앱은 업데이트할 때마다 다른 앱으로 여겨져, 시스템 설정에는 켜져 있는데도 막힌다.
@MainActor
final class PermissionModel: ObservableObject {
    /// 업데이트로 풀림, 직접 끔, 허용한 적 없음, 알 수 없음(기록을 남기기 전 버전에서 옴), 요청하고 다시 열었는데도 막힘
    enum Reason { case updated, off, never, unknown, stuck }
    enum Step: Equatable { case explain, waiting, manual, done }

    /// 밖에 영향을 주는 일. 점검에서는 가짜로 바꾼다.
    struct System {
        var allowed: () -> Bool = { CGPreflightScreenCaptureAccess() }
        var turned: @MainActor () -> Bool = { PermitWatch.shared.turned(.screen) }
        var request: @MainActor () -> Void = { _ = CGRequestScreenCaptureAccess(); SystemSettings.point() }
        var reset: () async -> Bool = { await PermissionModel.resetOwn() }
        var settings: () -> Void = { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
        var relaunch: @MainActor () -> Void = { Reopen.run() }
        var identity: () -> String? = { PermissionModel.identity }
    }

    @Published private(set) var step: Step
    @Published private(set) var reason: Reason
    @Published private(set) var working = false
    /// 켰지만 앱을 다시 열어야 적용되는지.
    @Published private(set) var turned = false
    private let system: System, defaults: UserDefaults

    init(system: System = System(), defaults: UserDefaults = .standard) {
        self.system = system; self.defaults = defaults
        // 요청하고 다시 열었는데도 막혀 있으면, 목록에 켜진 것이 다른 서명의 Peeko에 준 권한이기 쉽다. 또 요청해도 풀리지 않는다.
        reason = defaults.bool(forKey: Pref.permissionPending) ? .stuck : Self.reason(system, defaults)
        step = system.allowed() ? .done : .explain
        if step == .done { remember() }
    }

    static func reason(_ s: System, _ d: UserDefaults) -> Reason {
        guard let last = d.string(forKey: Pref.permissionIdentity) else { return d.bool(forKey: Pref.welcomed) ? .unknown : .never }
        return last == s.identity() ? .off : .updated
    }
    /// 허용된 때의 서명을 적어 둔다. 다음에 막히면 업데이트 때문인지 이것과 견준다.
    static func remember(_ s: System = System(), _ d: UserDefaults = .standard) {
        if let id = s.identity(), d.string(forKey: Pref.permissionIdentity) != id { d.set(id, forKey: Pref.permissionIdentity) }
        for k in [Pref.permissionPending, Pref.permissionNoticed] where d.object(forKey: k) != nil { d.removeObject(forKey: k) }
    }
    private func remember() { Self.remember(system, defaults) }

    enum Launch { case nothing, show, back }
    /// 앱을 켰을 때 할 일. 업데이트로 풀린 것이 분명하면 급히 찍으려는 때가 아니라 미리, 버전마다 한 번만 알린다.
    static func atLaunch(_ s: System = System(), _ d: UserDefaults = .standard) -> Launch {
        let pending = d.bool(forKey: Pref.permissionPending)
        if s.allowed() { remember(s, d); return pending ? .back : .nothing }
        // 창만 보여 준다. 켤 때마다 macOS에 다시 요청하면 권한을 켜 두었어도 확인 창이 끝없이 뜬다.
        if pending { return .show }
        guard reason(s, d) == .updated, let id = s.identity(), d.string(forKey: Pref.permissionNoticed) != id else { return .nothing }
        d.set(id, forKey: Pref.permissionNoticed)
        return .show
    }

    // MARK: 버튼

    /// 예전 권한만 지우고 새로 요청한다.
    func repair() async {
        guard !working else { return }
        working = true
        let ok = await system.reset()
        working = false
        guard ok else { step = .manual; return }
        wait()
        system.request()
    }
    func ask() { wait(); system.request() }
    func openSettings() { wait(); system.settings() }
    func relaunch() { wait(); system.relaunch() }
    func showManual() { step = .manual }
    /// 다시 열려도 이어서 하도록 적어 둔다.
    private func wait() {
        defaults.set(true, forKey: Pref.permissionPending)
        if step != .manual { step = .waiting }
    }
    func tick() {
        guard step != .done, !working else { return }
        if system.allowed() { step = .done; turned = false; remember(); return }
        let t = step == .waiting && system.turned()
        if t != turned { turned = t }
    }
    /// 창을 닫으면 다음에 켤 때 다시 묻지 않는다.
    func closed() { defaults.removeObject(forKey: Pref.permissionPending) }

    // MARK: 시스템

    /// macOS가 권한을 줄 때 앱을 알아보는 기준. 임시 서명이면 파일의 지문이라 업데이트마다 바뀌고, 개발자 서명이면 그대로다.
    nonisolated static let identity: String? = {
        var me: SecCode?, code: SecStaticCode?, need: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &need) == errSecSuccess, let need,
              SecRequirementCopyString(need, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }()
    /// Peeko의 화면 기록 권한만 지운다. 다른 앱과 다른 권한은 건드리지 않는다.
    nonisolated static func resetOwn() async -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", "ScreenCapture", id]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
    }
}

@MainActor
enum PermissionWindow {
    private static var model: PermissionModel?
    static let spot = PermitSpot()
    private static let single = SingleWindow(closed: { if !WelcomeWindow.quitting { model?.closed() }; model = nil; PermitCard.drop(.screen) }) {
        let m = PermissionModel()
        model = m
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: PermissionView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = L("화면 기록 권한")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: PermissionView(model: m, close: { [weak w] in w?.close() }))
        host.sizingOptions = []
        w.contentView = host
        return w
    }
    static var isOpen: Bool { single.isOpen }
    static func show() { single.show() }
    static func atLaunch() {
        switch PermissionModel.atLaunch() {
        case .nothing: break
        case .show: show()
        case .back:
            // 안내 카드가 있던 자리에서 이어 받아 창 안의 줄로 돌아온다.
            if PermitCard.resume(home: { _ in spot.rect }) != nil { show() } else { HUD.show(L("화면 기록 권한이 켜졌습니다. 이제 찍을 수 있습니다")) }
        }
    }
}

struct PermissionView: View {
    static let size = CGSize(width: 440, height: 392)
    @ObservedObject var model: PermissionModel
    let close: () -> Void
    @Still private var still
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 26)
            symbol
            VStack(spacing: 6) {
                Text(title).font(.system(size: 19, weight: .bold))
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(.center)
            if model.step == .manual { card.transition(.opacity) } else {
                PermitRow(.screen, PermissionWindow.spot, on: model.step == .done, busy: model.working, note: model.step == .waiting && !model.turned ? L("macOS가 물으면 '시스템 설정 열기'를 누르세요") : nil, action: model.step == .explain ? act : nil)
            }
            Spacer(minLength: 0)
            if let link { Button(link.0, action: link.1).buttonStyle(.link).font(.system(size: 12)) }
            HStack(spacing: 10) { buttons }.frame(height: 36).padding(.bottom, 20)
        }
        .padding(.horizontal, 36)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .animation(still ? .easeOut(duration: 0.12) : .snappy(duration: 0.32), value: model.step)
        .onReceive(clock) { _ in model.tick() }
    }

    /// 권한마다의 그림은 아래 줄에 있다. 위에는 누가 묻는지 보이고, 풀린 까닭이 있을 때만 그것을 알린다.
    private var symbol: some View {
        let lost = model.step == .explain && [.updated, .stuck].contains(model.reason)
        return ZStack {
            if lost {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 30, weight: .semibold)).foregroundStyle(.orange)
                    .frame(width: 74, height: 74).background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 21, style: .continuous)).transition(.opacity)
            } else { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).transition(.opacity) }
        }.frame(height: 80).accessibilityHidden(true)
    }
    private var title: String {
        switch model.step {
        case .done: L("권한이 켜졌습니다")
        case .waiting: model.turned ? L("켰습니다. 다시 열면 됩니다") : L("시스템 설정에서 Peeko를 켜 주세요")
        case .manual: L("목록에서 직접 바꿔 주세요")
        case .explain:
            switch model.reason {
            case .updated: L("업데이트로 권한이 풀렸습니다")
            case .stuck: L("아직 권한이 막혀 있습니다")
            case .off: L("화면 기록 권한이 꺼져 있습니다")
            case .never, .unknown: L("화면 기록 권한이 필요합니다")
            }
        }
    }
    private var detail: String {
        switch model.step {
        case .done: L("이제 바로 찍고 녹화할 수 있습니다.")
        case .waiting: model.turned ? L("macOS는 앱을 다시 열어야 이 권한을 적용합니다.") : L("설정이 열리면 옆에서 안내합니다. 켜고 다시 열면 끝납니다.")
        case .manual: L("예전 권한을 자동으로 지우지 못했습니다.")
        case .explain:
            switch model.reason {
            case .updated: L("시스템 설정에 켜져 있어도 이전 버전에 준 권한입니다.\n한 번만 다시 허용하면 이어서 쓸 수 있습니다.")
            case .stuck: L("켜 두었는데도 막혔다면 예전 Peeko에 준 권한입니다.\n지우고 다시 허용하면 해결됩니다.")
            case .unknown: L("이미 켜 두었다면 이전 버전에 준 권한일 수 있습니다.\n다시 허용하면 해결됩니다.")
            case .off: L("시스템 설정에서 Peeko를 켜면 다시 찍을 수 있습니다.")
            case .never: L("화면을 찍고 녹화하는 데만 씁니다. 네트워크로 보내지 않습니다.")
            }
        }
    }
    private var steps: [String] {
        switch model.step {
        case .manual: [L("화면 기록 목록에서 Peeko를 고르고 −로 지웁니다."), L("+를 눌러 지금 쓰는 Peeko를 다시 넣고 켭니다."), L("아래의 'Peeko 다시 열기'를 누릅니다.")]
        default: []
        }
    }
    /// 막힌 까닭에 맞는 한 가지 일. 누른 줄이 안내가 되어 시스템 설정 옆으로 간다.
    private var act: (String, () -> Void) {
        switch model.reason {
        case .updated, .unknown, .stuck: (L("다시 허용…"), { repair() })
        case .off: (L("설정 열기…"), { model.openSettings(); lead() })
        case .never: (L("허용…"), { model.ask(); lead() })
        }
    }
    private func repair() { Task { await model.repair(); if model.step == .waiting { lead() } } }
    /// 여는 일은 모델이 한다. 켜지면 창도 바로 알게 한다.
    private func lead() { PermitCard.lead(.screen, from: PermissionWindow.spot.rect, face: .row, open: false, home: { PermissionWindow.spot.rect }) { model.tick() } }
    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(steps.enumerated()), id: \.element) { i, t in
                HStack(spacing: 9) {
                    Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 20, height: 20).background(Color.accentColor.opacity(0.14), in: Circle())
                    Text(t).font(.system(size: 13))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    /// 짐작이 틀렸거나 그래도 안 될 때 빠져나갈 길.
    private var link: (String, () -> Void)? {
        switch model.step {
        case .explain where model.reason == .off: (L("이미 켜져 있나요? 다시 허용하기"), { repair() })
        case .explain where model.reason == .stuck: (L("다시 허용해도 안 되나요?"), { model.showManual() })
        case .waiting where !model.turned: (L("목록에 없거나 켜도 안 되나요?"), { model.showManual() })
        default: nil
        }
    }
    @ViewBuilder private var buttons: some View {
        switch model.step {
        case .done: button(L("완료"), main: true, action: close)
        case .waiting, .manual:
            button(L("시스템 설정 열기"), main: false) { model.openSettings(); if model.step == .waiting { lead() } }
            button(L("Peeko 다시 열기"), main: true) { model.relaunch() }
        case .explain:
            button(L("나중에"), main: false, action: close)
        }
    }
    private func button(_ title: String, main: Bool, action: @escaping () -> Void) -> some View {
        let fill: Color = main ? .accentColor : .primary.opacity(0.07)
        return Button(action: action) {
            Text(title).font(.system(size: 13, weight: main ? .semibold : .medium)).foregroundStyle(main ? Color.white : .primary).frame(maxWidth: .infinity).frame(height: 36)
                .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).keyboardShortcut(main ? .defaultAction : title == L("나중에") ? .cancelAction : nil)
    }
}
