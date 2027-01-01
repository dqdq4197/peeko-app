import AppKit
import SwiftUI

/// 설정부터 묻지 않고, 권한만 받아 한 장 찍어 본 뒤에 단축키를 제안한다.
@MainActor
final class WelcomeModel: ObservableObject {
    enum Step: Int, CaseIterable { case hello, permission, shot, keys, done }
    @Published private(set) var step: Step
    @Published private(set) var allowed: Bool
    @Published private(set) var asked = false
    /// 첫 캡처에 성공했는지. 성공했으면 방금 한 일에 이어서 단축키를 묻는다.
    @Published private(set) var shot = false
    @Published private(set) var canceled = false
    let setup: KeySetup
    private let defaults: UserDefaults
    private let permission: () -> Bool, request: () -> Void, capture: () async -> Bool

    init(setup: KeySetup, defaults: UserDefaults = .standard, permission: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() },
         request: @escaping () -> Void = { _ = CGRequestScreenCaptureAccess() }, capture: @escaping () async -> Bool) {
        self.setup = setup; self.defaults = defaults; self.permission = permission; self.request = request; self.capture = capture
        allowed = permission()
        step = Step(rawValue: defaults.integer(forKey: Pref.welcomeStep)) ?? .hello
        // 권한을 켜고 다시 열린 경우에는 물어볼 것이 없다.
        if step == .permission { if allowed { step = .shot } else { asked = true } }
    }
    func go(_ s: Step) {
        step = s == .permission && allowed ? .shot : s
        defaults.set(step.rawValue, forKey: Pref.welcomeStep)   // 권한 때문에 다시 열려도 이어서 한다
    }
    func ask() {
        if asked { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) } else { asked = true; request() }
    }
    func take() async {
        canceled = false
        if await capture() { shot = true; go(.keys) } else { canceled = true }
    }
    func tick() {
        if !allowed, permission() { allowed = true }
        setup.check()
    }
    func finished() {
        if setup.state == .manual { setup.restore() }
        defaults.set(true, forKey: Pref.welcomed)
        defaults.removeObject(forKey: Pref.welcomeStep)
    }
}

/// 처음 열었을 때 한 번 나오는 안내. 설정에서 다시 열 수 있다.
@MainActor
enum WelcomeWindow {
    private static var model: WelcomeModel?
    static let spot = PermitSpot()
    /// 권한 때문에 앱이 다시 열릴 때는 끝난 것으로 치지 않는다.
    static var quitting = false
    private static let single = SingleWindow(closed: { if !quitting { model?.finished() }; model = nil; PermitCard.drop(.screen) }) {
        weak var window: NSWindow?
        let m = WelcomeModel(setup: .shared) {
            // 찍는 동안에는 비켜 있다가, 카드가 자리를 잡으면 돌아온다.
            guard let window else { return false }
            await leave(window)
            let ok = await Actions.firstArea()
            if ok { try? await Moment.wait(0.9) }
            NSApp.activate(ignoringOtherApps: true)
            comeBack(window)
            return ok
        }
        model = m
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: WelcomeView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window = w
        w.title = L("Peeko 시작하기")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: WelcomeView(model: m, setup: m.setup, close: { w.close() }))
        host.sizingOptions = []   // 제목 막대 높이만큼 창이 저절로 커지지 않게 한다
        w.contentView = host
        return w
    }
    static func show() { single.show() }

    private static var still: Bool { Motion.still }
    /// 화면을 찍기 전에 옅어지며 비킨다. 완전히 사라진 뒤에 돌아온다.
    static func leave(_ w: NSWindow) async {
        await NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.16
            c.timingFunction = CAMediaTimingFunction(name: .easeIn)
            w.animator().alphaValue = 0
        }
        w.orderOut(nil)
        try? await Moment.wait(0.08)
    }
    /// 살짝 아래에서 떠오르며 제자리로 돌아온다.
    static func comeBack(_ w: NSWindow) {
        let home = w.frame
        w.alphaValue = 0
        if !still { w.setFrame(home.offsetBy(dx: 0, dy: -14), display: false) }
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0.12 : 0.36
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            w.animator().alphaValue = 1
            if !still { w.animator().setFrame(home, display: true) }
        }
    }
    static func showIfNew() { if !UserDefaults.standard.bool(forKey: Pref.welcomed) { show() } }

    /// 화면 기록 권한은 앱을 다시 열어야 적용된다.
    /// quiet면 다른 앱을 쓰고 있을 때 그 앞으로 나오지 않는다.
    static func relaunch(quiet: Bool = false, failed: @escaping @MainActor () -> Void = {}) {
        // 새 앱이 먼저 켜지므로, 기다릴 것이 있다고 미리 적어 둔다.
        let active = NSApp.isActive
        Comeback.due = true; Comeback.active = active; Comeback.save()
        let c = NSWorkspace.OpenConfiguration()
        c.activates = active || !quiet
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { app, _ in
            DispatchQueue.main.async { if app != nil { NSApp.terminate(nil) } else { Comeback.due = false; Comeback.settings = false; Comeback.active = nil; Comeback.drop(); failed() } }
        }
    }
}

struct WelcomeView: View {
    static let size = CGSize(width: 480, height: 640)
    @ObservedObject var model: WelcomeModel
    @ObservedObject var setup: KeySetup
    let close: () -> Void
    private let spot = WelcomeWindow.spot
    @StateObject private var login = LoginItem()
    @ObservedObject private var keeper = VaultKeeper.shared
    @LocalState private var rivals: [String] = []
    /// 수락하면 체크가 위에서부터 하나씩 붙는다.
    @LocalState private var ticked = 0
    @Still private var still
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch model.step {
                case .hello: hello.transition(slide)
                case .permission: permission.transition(slide)
                case .shot: shot.transition(slide)
                case .keys: keys.transition(slide)
                case .done: done.transition(slide)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 7) {
                ForEach(0..<WelcomeModel.Step.allCases.count, id: \.self) { i in
                    Capsule().fill(i == model.step.rawValue ? Color.accentColor : .primary.opacity(0.15)).frame(width: i == model.step.rawValue ? 18 : 7, height: 7)
                }
            }.padding(.bottom, 18).accessibilityLabel("\(WelcomeModel.Step.allCases.count)단계 중 \(model.step.rawValue + 1)단계")
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .animation(still ? .easeOut(duration: 0.15) : .snappy(duration: 0.38), value: model.step)
        .animation(still ? nil : .snappy(duration: 0.3), value: setup.state)
        .animation(still ? nil : .snappy(duration: 0.3), value: model.allowed)
        .animation(still ? nil : .snappy(duration: 0.3), value: model.asked)
        .onAppear { rivals = setup.rivals(); if setup.state == .on { ticked = KeySetup.targets.count } }
        .task(id: setup.state) {
            guard setup.state == .on else { ticked = 0; return }
            while ticked < KeySetup.targets.count {
                if !still { try? await Moment.wait(Double(ticked == 0 ? 180 : 130) / 1000) }
                if Task.isCancelled { return }
                withAnimation(still ? nil : .spring(duration: 0.34, bounce: 0.45)) { ticked += 1 }
            }
        }
        .onReceive(clock) { _ in model.tick(); rivals = setup.rivals() }
        .task(id: model.allowed) { if model.step == .permission, model.allowed { try? await Moment.wait(1); if !Task.isCancelled { model.go(.shot) } } }
    }
    private var slide: AnyTransition {
        still ? .opacity : .asymmetric(insertion: .offset(x: 60).combined(with: .opacity), removal: .offset(x: -60).combined(with: .opacity))
    }

    // MARK: 환영

    private var hello: some View {
        page {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            heading(L("Peeko에 오신 것을 환영합니다"), L("화면을 찍고, 꾸미고, 녹화하는 메뉴 막대 앱입니다.\n1분이면 준비가 끝납니다."))
            Spacer(minLength: 0)
        } buttons: { main(L("시작하기")) { model.go(.permission) } }
    }

    // MARK: 첫 캡처

    private var shot: some View {
        page {
            symbol("viewfinder", .accentColor)
            heading(L("먼저 한 장 찍어 볼까요?"), L("이 창은 찍는 동안 잠시 사라집니다."))
            card {
                VStack(alignment: .leading, spacing: 9) {
                    line(1, L("아래 버튼을 누르면 화면이 잠깐 멈춥니다."))
                    line(2, L("찍고 싶은 곳을 드래그하거나 창을 클릭합니다."))
                    line(3, L("화면 \(CardCorner.current.title)에 찍은 이미지가 카드로 나옵니다."))
                }
            }
            if model.canceled { Text("찍지 않고 돌아왔습니다. 다시 해 보거나 건너뛰어도 됩니다.").note() }
        } buttons: {
            second(L("건너뛰기")) { model.go(.keys) }
            main(L("찍어 보기")) { Task { await model.take() } }
        }
    }

    // MARK: 단축키

    private var keys: some View {
        page {
            symbol(setup.state == .on ? "checkmark" : "command", setup.state == .on ? .green : .accentColor)
            if setup.state == .on { heading(L("이제 기본 스크린샷 도구입니다"), L("macOS 대신 Peeko가 이 단축키를 받습니다.")) }
            else if model.shot { heading(L("잘 찍혔어요. 이제 ⇧⌘4로 찍을까요?"), L("\(CardCorner.current.title) 카드를 더블클릭하면 꾸밀 수 있고,\n끌면 다른 앱에 넣을 수 있습니다.")) }
            else { heading(L("기본 스크린샷 도구로 쓸까요?"), L("익숙한 macOS 단축키로 Peeko를 엽니다.")) }
            card {
                if setup.state == .manual {
                    Text("macOS 단축키를 직접 꺼 주세요").font(.system(size: 14, weight: .semibold))
                    Text("자동으로 끄지 못했습니다. 끄면 여기서 바로 알아차립니다.").note()
                    VStack(alignment: .leading, spacing: 9) {
                        line(1, L("아래 버튼으로 키보드 설정을 엽니다."))
                        line(2, L("키보드 단축키… 를 누르고 스크린샷을 고릅니다."))
                        line(3, L("\(setup.conflicts.map(\.combo.title).joined(separator: ", "))를 끕니다."))
                    }.padding(.vertical, 6)
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("꺼졌는지 확인하는 중").note()
                    }
                } else {
                    VStack(spacing: 7) { ForEach(Array(KeySetup.targets.enumerated()), id: \.element.id) { i, t in keyRow(t.title, t.combo, done: i < ticked && setup.assigned(t)) } }
                    Divider().padding(.vertical, 4)
                    Text(setup.state == .on ? "설정 > 단축키의 '원래대로'를 누르면 이전 상태로 돌아갑니다." : "수락하면 macOS의 같은 단축키 세 개를 끄고 Peeko에 지정합니다. 설정에서 언제든 되돌릴 수 있습니다.").note()
                }
            }
            if !rivals.isEmpty {
                Label { Text("\(rivals.joined(separator: ", "))도 켜져 있습니다. 같은 단축키를 쓰면 함께 실행될 수 있으니 그 앱의 단축키를 끄거나 앱을 종료하세요.") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            switch setup.state {
            case .on: main(L("계속")) { model.go(.done) }
            case .off:
                second(L("나중에")) { model.go(.done) }
                main(L("기본 도구로 쓰기")) { setup.accept() }
            case .manual:
                second(L("건너뛰기")) { setup.restore(); model.go(.done) }
                main(L("키보드 설정 열기"), action: KeySetup.openKeyboardSettings)
            }
        }
    }

    // MARK: 권한

    private func ask() { model.ask(); PermitCard.lead(.screen, from: spot.rect, face: .row, open: false, home: { [spot] in spot.rect }) { model.tick() } }
    private var permission: some View {
        page {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92).padding(.vertical, -4).accessibilityHidden(true)
            heading(model.allowed ? L("권한이 켜졌습니다") : L("화면 기록 권한이 필요합니다"), L("화면을 찍고 녹화하는 데만 씁니다. 네트워크로 보내지 않습니다."))
            PermitRow(.screen, spot, on: model.allowed, note: model.asked ? L("켠 뒤 다시 열면 여기서 이어집니다") : nil, action: (model.asked ? L("설정 열기…") : L("허용…"), ask))
            if !model.allowed {
                if model.asked {
                    HStack {
                        Text("켰는데 넘어가지 않나요?").note()
                        Spacer()
                        Button("Peeko 다시 열기") { WelcomeWindow.relaunch() }
                    }.padding(.horizontal, 4)
                }
                Text("누른 키 표시와 마이크 권한은 그 기능을 처음 쓸 때 묻습니다.").note()
            }
        } buttons: {
            if !model.allowed {
                second(L("나중에")) { model.go(.keys) }
            }
        }
    }

    // MARK: 완료

    private var done: some View {
        page {
            symbol("checkmark", .green)
            heading(L("준비가 끝났습니다"), L("메뉴 막대의 카메라 아이콘에서 모든 기능을 쓸 수 있습니다."))
            card {
                VStack(spacing: 7) {
                    ForEach(["capture-area", "capture-fullscreen", "capture-adjust", "record-area"], id: \.self) { id in
                        if let e = setup.shortcuts.entries.first(where: { $0.id == id }), let c = setup.shortcuts.combos[id] { keyRow(e.title, c, done: false) }
                    }
                }
            }
            card {
                Toggle(isOn: Binding(get: { login.enabled }, set: { login.set($0) })) { Text("로그인할 때 Peeko 열기").font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading) }
                    .toggleStyle(.switch).controlSize(.small)
                if let n = login.note { Text(n).note() }
                Divider().padding(.vertical, 4)
                let _ = keeper.version
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("찍은 것을 두는 곳").font(.system(size: 13))
                        Text(Vault.isSet ? VaultSections.name(Vault.chosen) : L("기본 폴더에 두고, 캡처 기록에서 보여 줍니다")).note().lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button("바꾸기…") { keeper.pick() }.disabled(keeper.moving != nil)
                }
            }
            if !model.allowed { Text("화면 기록 권한은 처음 캡처할 때 다시 안내합니다.").note() }
        } buttons: {
            main(L("완료"), action: close)
        }
    }

    // MARK: 부품

    private func page(@ViewBuilder _ content: () -> some View, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(spacing: 14) {
            // 단계가 바뀌어도 그림과 제목이 같은 높이에 있게 한다.
            if model.step == .hello { Spacer(minLength: 34) } else { Color.clear.frame(height: 40) }
            content()
            Spacer(minLength: 0)
            HStack(spacing: 10, content: buttons).frame(height: 36).padding(.bottom, 16)
        }.padding(.horizontal, 44)
    }
    private func heading(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 21, weight: .bold))
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).padding(.bottom, 4)
    }
    private func symbol(_ name: String, _ color: Color) -> some View {
        ZStack {
            Image(systemName: name).font(.system(size: 34, weight: .semibold)).foregroundStyle(color)
                .id(name).transition(still ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
        }
        .frame(width: 84, height: 84).background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 24, style: .continuous)).accessibilityHidden(true)
    }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func line(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 9) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 20, height: 20).background(Color.accentColor.opacity(0.14), in: Circle())
            Text(text).font(.system(size: 13))
        }
    }
    private func keyRow(_ title: String, _ combo: KeyCombo, done: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 13))
            if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).transition(.scale.combined(with: .opacity)).accessibilityLabel("지정됨") }
            Spacer()
            ForEach(combo.caps, id: \.self) { k in
                Text(k).font(.system(size: 12, weight: .medium)).frame(minWidth: 24, minHeight: 24).padding(.horizontal, k.count > 1 ? 5 : 0)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }.frame(height: 26).accessibilityElement(children: .combine)
    }
    private func main(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 36)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0)).keyboardShortcut(.defaultAction)
    }
    private func second(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity).frame(height: 36)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary))
    }
}

private extension Text {
    func note() -> some View { font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
