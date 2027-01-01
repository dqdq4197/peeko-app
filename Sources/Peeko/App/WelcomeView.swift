import SwiftUI

/// 왼쪽에는 아이콘과 설명이 머물고, 오른쪽에는 단계마다 해 볼 것이 놓인다. 첫 장면만 창 전체를 쓴다.
struct WelcomeView: View {
    static let size = CGSize(width: 860, height: 540), side: CGFloat = 300
    /// 첫 장면과 그 뒤의 아이콘 자리.
    static let big = CGRect(x: 358, y: 104, width: 144, height: 144), small = CGRect(x: 40, y: 54, width: 68, height: 68)
    /// 여는 모션에서 모서리가 모일 자리.
    static let landing = CGRect(x: big.minX + EyeIcon.frame.minX * u, y: big.minY + EyeIcon.frame.minY * u, width: EyeIcon.frame.width * u, height: EyeIcon.frame.height * u)
    private static let u = big.width / EyeIcon.side

    @ObservedObject var model: WelcomeModel
    @ObservedObject var setup: KeySetup
    let close: () -> Void
    private let spot = WelcomeWindow.spot
    @LocalState private var rivals: [String] = []
    @LocalState private var mouse: CGPoint?
    @LocalState private var blink = false
    /// 권한을 켜고 막 눈을 떴는지.
    @LocalState private var awake = false
    @Still private var still
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var hello: Bool { model.step == .hello }
    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                left.frame(width: Self.side, height: Self.size.height)
                right.frame(width: Self.size.width - Self.side, height: Self.size.height).clipped()
            }.accessibilityHidden(hello)
            hero.opacity(hello ? 1 : 0).allowsHitTesting(hello).accessibilityHidden(!hello)
            icon
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .onContinuousHover { if case let .active(p) = $0 { mouse = p } else { mouse = nil } }
        .animation(still ? .easeOut(duration: 0.15) : .snappy(duration: 0.5), value: model.step)
        .animation(still ? nil : .snappy(duration: 0.3), value: setup.state)
        .animation(still ? nil : .snappy(duration: 0.3), value: model.keys)
        .animation(still ? nil : .snappy(duration: 0.3), value: model.asked)
        .animation(still ? .easeOut(duration: 0.15) : .easeOut(duration: 0.45), value: model.opening)
        .onAppear { rivals = setup.rivals() }
        .onReceive(clock) { _ in model.tick(); rivals = setup.rivals() }
        // 다시 열린 뒤에도 눈을 뜨는 모습은 보여 준다.
        .task(id: [model.allowed, model.step == .permission]) {
            guard model.step == .permission else { awake = false; return }
            guard model.allowed else { return }
            try? await Moment.wait(still ? 0 : 0.5)
            if !Task.isCancelled { withAnimation(still ? nil : .easeOut(duration: 0.8)) { awake = true } }
        }
        .task(id: still) {
            while !still, !Task.isCancelled {
                do { try await Moment.wait(4.6); blink = true; try await Moment.wait(0.13); blink = false } catch { blink = false; return }
            }
        }
    }

    // MARK: 아이콘

    /// 눈을 뜨고 있는지. 열리는 중이거나 권한을 기다리면 감는다.
    private var open: Bool { !model.opening && !blink && (model.step != .permission || awake) }
    private var icon: some View {
        let r = hello ? Self.big : Self.small
        let c = CGPoint(x: r.midX, y: r.midY)
        return EyeIcon(size: Self.big.width, gaze: mouse.map { EyeIcon.gaze(from: c, to: $0) }, open: open, framed: !model.opening)
            .animation(still ? nil : .easeOut(duration: 0.14), value: mouse)
            .animation(still ? nil : .easeOut(duration: blink ? 0.06 : 0.16), value: open)
            .animation(nil, value: model.opening)
            .scaleEffect(r.width / Self.big.width, anchor: .topLeading).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
    }

    // MARK: 첫 장면

    private var hero: some View {
        ZStack(alignment: .top) {
            StageBack()
            VStack(spacing: 0) {
                Text("화면을 보여 주는 가장 쉬운 방법").font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("찍고, 꾸미고, 녹화합니다.").font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 30)
                VStack(spacing: 6) {
                    main(L("해 보기"), on: hello) { model.go(.taste) }
                    link(L("바로 설정하기")) { model.go(.permission) }
                }.frame(width: 190)
            }.padding(.top, 284).opacity(model.opening ? 0 : 1).offset(y: model.opening && !still ? 12 : 0)
        }
    }

    // MARK: 왼쪽

    private struct Say: Equatable { var title: String, note: String }
    private var say: Say {
        switch model.step {
        case .hello: Say(title: "", note: "")
        case .taste:
            switch model.taste.stage {
            case .drag: Say(title: L("끌어서 찍어 보세요"), note: L("오른쪽 화면에서 찍고 싶은 곳을 끌거나, 창을 클릭합니다."))
            case .card: Say(title: L("잘 찍혔어요. 카드를 눌러 보세요"), note: L("찍은 것은 늘 이렇게 구석에 카드로 나옵니다."))
            case .dress: Say(title: L("배경 하나면 바로 보여 줄 만해집니다"), note: L("색에 마우스를 올려 보고, 마음에 드는 것을 고르세요."))
            case .film: Say(title: L("녹화하면 누른 곳으로 다가갑니다"), note: L("오른쪽 화면의 아무 곳이나 눌러 보세요."))
            case .end: Say(title: L("이제 내 화면에서 해 볼까요?"), note: L("찍기, 꾸미기, 녹화하기. 방금 해 본 것이 전부입니다."))
            }
        case .permission:
            if model.allowed { Say(title: L("이제 화면이 보입니다"), note: L("화면 기록 권한이 켜졌습니다.")) }
            else if model.asked { Say(title: L("시스템 설정에서 Peeko를 켜 주세요"), note: L("Peeko가 한 번 다시 열릴 수 있습니다. 그래도 여기서 이어집니다.")) }
            else { Say(title: L("눈을 뜨려면 권한이 필요합니다"), note: L("찍은 것은 이 Mac 밖으로 나가지 않습니다.")) }
        case .keys:
            switch model.keys {
            case .offer: Say(title: L("쓰던 키를 그대로 쓸까요?"), note: L("macOS 대신 Peeko가 이 단축키를 받습니다. 설정에서 언제든 되돌릴 수 있습니다."))
            case .manual: Say(title: L("macOS 단축키를 직접 꺼 주세요"), note: L("자동으로 끄지 못했습니다. 끄면 여기서 바로 알아차립니다."))
            case .press: Say(title: L("눌러서 첫 장을 찍어 보세요"), note: model.canceled ? L("찍지 않고 돌아왔습니다. 다시 해 보거나 건너뛰어도 됩니다.") : L("찍고 싶은 곳을 끌거나 창을 클릭합니다. 이 창은 찍는 동안 비켜 있습니다."))
            case .took: Say(title: L("첫 장을 찍었습니다"), note: L("\(CardCorner.current.title) 카드를 더블클릭하면 꾸밀 수 있고, 끌면 다른 앱에 넣을 수 있습니다."))
            case .set: Say(title: L("이제 기본 스크린샷 도구입니다"), note: L("화면 기록 권한은 처음 캡처할 때 다시 안내합니다."))
            }
        case .done: Say(title: L("이제 메뉴 막대에 있습니다"), note: L("필요할 때 여기서 부르세요."))
        }
    }
    private var left: some View {
        TasteWatch(taste: model.taste) {
            VStack(alignment: .leading, spacing: 0) {
                let s = say
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.title).font(.system(size: 21, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(s.note).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2)
                }
                .fixedSize(horizontal: false, vertical: true).id(s.title + s.note).transition(still ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity))
                if model.step == .taste { steps.padding(.top, 22).transition(.opacity) }
                Spacer(minLength: 0)
                VStack(spacing: 6) { buttons }
                dots.padding(.top, 14)
            }
            .padding(.top, 148).padding(.leading, 40).padding(.trailing, 30).padding(.bottom, 20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(still ? nil : .snappy(duration: 0.3), value: say)
        }
    }
    private var steps: some View {
        let done = model.taste.done
        return VStack(alignment: .leading, spacing: 11) {
            ForEach(Array([L("찍기"), L("꾸미기"), L("녹화하기")].enumerated()), id: \.offset) { i, t in
                HStack(spacing: 8) {
                    Image(systemName: i < done ? "checkmark.circle.fill" : i == done ? "circle.inset.filled" : "circle").font(.system(size: 15))
                        .foregroundStyle(i < done ? Color.green : i == done ? .accentColor : .secondary.opacity(0.6)).contentTransition(.symbolEffect(.replace))
                    Text(t).font(.system(size: 13, weight: i == done ? .semibold : .regular)).foregroundStyle(i == done ? .primary : .secondary)
                }.accessibilityElement(children: .combine).accessibilityValue(i < done ? "해 봄" : "")
            }
        }
    }
    @ViewBuilder private var buttons: some View {
        switch model.step {
        case .hello: EmptyView()
        case .taste:
            switch model.taste.stage {
            case .drag, .card, .film: link(L("건너뛰기")) { model.go(.permission) }
            case .dress:
                main(L("이걸로 하기")) { model.taste.film() }
                link(L("건너뛰기")) { model.go(.permission) }
            case .end: main(L("내 화면에서 쓰기")) { model.go(.permission) }
            }
        case .permission:
            if model.allowed { main(L("계속")) { model.go(.keys) } }
            else {
                main(model.asked ? L("설정 열기…") : L("권한 켜기…"), action: ask)
                if model.asked { second(L("켰다면 Peeko 다시 열기")) { WelcomeWindow.relaunch() } }
                link(L("나중에")) { model.go(.keys) }
            }
        case .keys:
            switch model.keys {
            case .offer:
                main(L("이 키로 쓰기")) { setup.accept() }
                link(L("나중에")) { model.skipKeys() }
            case .manual:
                main(L("키보드 설정 열기"), action: KeySetup.openKeyboardSettings)
                link(L("건너뛰기")) { model.skipKeys() }
            case .press:
                // 단축키를 없앤 사람도 찍어 볼 수 있게 한다.
                if combo == nil { main(L("찍어 보기")) { Task { await model.take() } } }
                link(L("건너뛰기")) { model.go(.done) }
            case .took, .set: main(L("계속")) { model.go(.done) }
            }
        case .done: main(L("완료"), action: close)
        }
    }
    private func ask() { model.ask(); PermitCard.lead(.screen, from: spot.rect, face: .row, open: false, home: { [spot] in spot.rect }) { model.tick() } }
    /// 지나온 단계는 눌러서 돌아간다.
    private var dots: some View {
        let all = WelcomeModel.Step.allCases.dropFirst()
        return HStack(spacing: 0) {
            ForEach(Array(all), id: \.self) { s in
                let on = s == model.step, past = s.rawValue < model.step.rawValue
                Button { model.back(s) } label: {
                    Capsule().fill(on ? Color.accentColor : past ? .accentColor.opacity(0.45) : .primary.opacity(0.15)).frame(width: on ? 18 : 6, height: 6).padding(.horizontal, 3).padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain).allowsHitTesting(past).accessibilityLabel("\(all.count)단계 중 \(s.rawValue)단계").accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(.leading, -3)
    }

    // MARK: 오른쪽

    private var right: some View {
        ZStack {
            StageBack()
            switch model.step {
            case .hello, .taste: TasteView(taste: model.taste).transition(.opacity)
            case .permission: permission.transition(.opacity)
            case .keys: keys.transition(.opacity)
            case .done: WelcomeDone(setup: setup).transition(.opacity)
            }
        }
    }
    /// 눈을 감은 동안 흐리던 화면이, 권한을 켜면 또렷해진다.
    private var permission: some View {
        ZStack(alignment: .top) {
            TasteScene().blur(radius: awake ? 0 : 16).scaleEffect(awake || still ? 1 : 1.05).opacity(awake ? 1 : 0.7).accessibilityHidden(true)
            PermitRow(.screen, spot, on: model.allowed).plate().frame(width: 430).offset(y: awake ? 424 : 206)
            Text("마이크 같은 다른 권한은 그 기능을 처음 쓸 때 묻습니다.").font(.system(size: 12)).foregroundStyle(.secondary).offset(y: 430).opacity(model.allowed ? 0 : 1)
        }.frame(width: Taste.size.width, height: Taste.size.height, alignment: .top)
    }
    private var combo: KeyCombo? { model.keys == .offer || model.keys == .manual ? KeySetup.targets[1].combo : setup.shortcuts.combos["capture-area"] }
    private var keys: some View {
        VStack(spacing: 26) {
            if model.keys == .manual { manual } else {
                let mine = model.keys != .offer
                Text(mine ? "이 키를 누르면 **Peeko**가 찍습니다" : "지금은 이 키를 누르면 **macOS**가 찍습니다").font(.system(size: 15)).foregroundStyle(.secondary)
                    .id(mine).transition(still ? .opacity : .offset(y: 8).combined(with: .opacity))
                if let c = combo { KeyCaps(caps: c.caps, down: model.taking, live: model.keys == .press || model.keys == .took) { if model.keys == .press { Task { await model.take() } } } }
                KeyTicks(setup: setup)
            }
            if !rivals.isEmpty, model.keys != .took {
                Label { Text("\(rivals.joined(separator: ", "))도 켜져 있습니다. 같은 단축키를 쓰면 함께 실행될 수 있으니 그 앱의 단축키를 끄거나 앱을 종료하세요.") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(width: 400)
            }
        }.frame(width: Taste.size.width, height: Taste.size.height)
    }
    private var manual: some View {
        VStack(alignment: .leading, spacing: 11) {
            line(1, L("왼쪽 단추로 키보드 설정을 엽니다."))
            line(2, L("키보드 단축키… 를 누르고 스크린샷을 고릅니다."))
            line(3, L("\(setup.conflicts.map(\.combo.title).joined(separator: ", "))를 끕니다."))
            HStack { ProgressView().controlSize(.small); Text("꺼졌는지 확인하는 중").font(.system(size: 12)).foregroundStyle(.secondary) }.padding(.top, 6)
        }.padding(20).frame(width: 400, alignment: .leading).plate()
    }
    private func line(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 20, height: 20).background(Color.accentColor.opacity(0.14), in: Circle())
            Text(text).font(.system(size: 13))
        }
    }

    // MARK: 단추

    @ViewBuilder private func main(_ title: String, on: Bool = true, action: @escaping () -> Void) -> some View {
        let b = Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 36)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0))
        // 보이지 않는 첫 장면의 단추가 ↩를 가로채지 않게 한다.
        if on { b.keyboardShortcut(.defaultAction) } else { b }
    }
    private func second(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 36)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary))
    }
    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle()) }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary))
    }
}

/// 맛보기의 단계가 바뀌면 왼쪽 글도 바뀐다.
private struct TasteWatch<Content: View>: View {
    @ObservedObject var taste: Taste
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// 바탕 위에 놓인 흰 판.
private struct Slab: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.background(scheme == .dark ? Color.rgb(0x2B2B2E) : .white, in: shape).overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)).shadow(color: Color.rgb(0x1E1E5A).opacity(scheme == .dark ? 0.4 : 0.16), radius: 16, y: 9)
    }
}
private extension View { func plate() -> some View { modifier(Slab()) } }

/// 큰 자판. 실제로 누른 키가 함께 눌리고, 마우스로 눌러도 된다.
private struct KeyCaps: View {
    let caps: [String], down: Bool, live: Bool
    let press: () -> Void
    @Still private var still
    @LocalState private var held: Set<String> = []
    @LocalState private var monitor: Any?
    private static let names = ["⇧": "shift", "⌘": "command", "⌥": "option", "⌃": "control"]

    var body: some View {
        Button(action: press) {
            HStack(spacing: 16) { ForEach(caps, id: \.self) { k in cap(k, down || held.contains(k)) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(live).accessibilityLabel("영역 캡처 \(caps.joined())")
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
                held = Set(([(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] as [(NSEvent.ModifierFlags, String)]).filter { e.modifierFlags.contains($0.0) }.map(\.1))
                return e
            }
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil; held = [] }
    }
    private func cap(_ k: String, _ on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: 7) {
            Text(k).font(.system(size: k.count > 2 ? 20 : 35, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            if let n = Self.names[k] { Text(verbatim: n).font(.system(size: 11)).opacity(0.65) }
        }
        .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).frame(width: 104, height: 104)
        .background { Surface(on: on, shape: shape) }.offset(y: on && !still ? 6 : 0)
        .animation(still ? nil : .easeOut(duration: 0.09), value: on)
    }
    private struct Surface: View {
        let on: Bool, shape: RoundedRectangle
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            ZStack {
                shape.fill(Color.rgb(scheme == .dark ? 0x17172A : 0xBFC3E4)).offset(y: on ? 1 : 7).shadow(color: .black.opacity(0.16), radius: on ? 3 : 12, y: on ? 2 : 9)
                shape.fill(on ? Color.accentColor : scheme == .dark ? Color.rgb(0x35353C) : .white).overlay(shape.strokeBorder(.primary.opacity(0.1), lineWidth: 1))
            }
        }
    }
}

/// 넘겨받는 단축키 셋. 수락하면 체크가 왼쪽부터 하나씩 붙는다.
private struct KeyTicks: View {
    @ObservedObject var setup: KeySetup
    @Still private var still
    @LocalState private var ticked = 0
    var body: some View {
        // 말이 길어 한 줄에 넉넉히 들어가지 않으면 세로로 놓는다.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { rows }.padding(.horizontal, 30)
            VStack(alignment: .leading, spacing: 8) { rows }
        }
        .onAppear { if setup.state == .on { ticked = KeySetup.targets.count } }
        .task(id: setup.state) {
            guard setup.state == .on else { ticked = 0; return }
            while ticked < KeySetup.targets.count {
                if !still { try? await Moment.wait(ticked == 0 ? 0.18 : 0.13) }
                if Task.isCancelled { return }
                withAnimation(still ? nil : .spring(duration: 0.34, bounce: 0.45)) { ticked += 1 }
            }
        }
    }
    private var rows: some View {
        ForEach(Array(KeySetup.targets.enumerated()), id: \.element.id) { i, t in
            let on = i < ticked && setup.assigned(t)
            HStack(spacing: 5) {
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).transition(still ? .opacity : .scale.combined(with: .opacity)).accessibilityLabel("지정됨") }
                Text(t.combo.title).fontWeight(.medium); Text(t.title).foregroundStyle(.secondary)
            }.font(.system(size: 12)).lineLimit(1).fixedSize().accessibilityElement(children: .combine)
        }
    }
}

/// 메뉴 막대 어디에 있는지 보여 주고, 남은 설정 둘을 묻는다.
private struct WelcomeDone: View {
    @ObservedObject var setup: KeySetup
    @StateObject private var login = LoginItem()
    @ObservedObject private var keeper = VaultKeeper.shared
    @Environment(\.colorScheme) private var scheme
    @Still private var still
    @LocalState private var shown = false
    var body: some View {
        VStack(spacing: 24) {
            desk
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(isOn: Binding(get: { login.enabled }, set: { login.set($0) })) { Text("로그인할 때 Peeko 열기").font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
                    if let n = login.note { Text(n).font(.system(size: 12)).foregroundStyle(.secondary) }
                }.padding(.vertical, 15)
                Divider()
                let _ = keeper.version
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("찍은 것을 두는 곳").font(.system(size: 13))
                        Text(Vault.isSet ? VaultSections.name(Vault.chosen) : L("기본 폴더에 두고, 캡처 기록에서 보여 줍니다")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button("바꾸기…") { keeper.pick() }.disabled(keeper.moving != nil)
                }.padding(.vertical, 12)
            }.padding(.horizontal, 18).plate()
        }.frame(width: 472)
        .onAppear { withAnimation(still ? nil : .spring(duration: 0.4, bounce: 0.25).delay(0.25)) { shown = true } }
    }
    /// 메뉴 막대와 펼친 메뉴.
    private var desk: some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            LinearGradient(colors: dark ? [Color.rgb(0x3B2D57), Color.rgb(0x1C3B60)] : [Color.rgb(0xDCD0F4), Color.rgb(0xA9CDF7)], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 15) {
                Image(systemName: "camera.viewfinder").foregroundStyle(.white).frame(width: 30, height: 23).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6))
                Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Image(systemName: "switch.2")
            }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 31).frame(maxWidth: .infinity, alignment: .trailing).background(dark ? Color.black.opacity(0.35) : .white.opacity(0.5))
            VStack(spacing: 0) {
                ForEach(["capture-area", "capture-fullscreen", "capture-adjust", "record-area"], id: \.self) { id in
                    if let e = setup.shortcuts.entries.first(where: { $0.id == id }) {
                        HStack { Text(e.title); Spacer(minLength: 12); Text(setup.shortcuts.combos[id]?.title ?? "").foregroundStyle(.secondary) }.font(.system(size: 13)).lineLimit(1).padding(.horizontal, 12).frame(height: 27)
                    }
                }
            }.padding(.vertical, 6).frame(width: 250).background(dark ? Color.rgb(0x2B2B2E) : .white, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.22), radius: 13, y: 7)
                .padding(.top, 36).padding(.trailing, 76).scaleEffect(shown || still ? 1 : 0.8, anchor: UnitPoint(x: 0.6, y: 0.1)).opacity(shown ? 1 : 0)
        }.frame(height: 196).clipShape(shape).shadow(color: Color.rgb(0x1E1E5A).opacity(0.18), radius: 14, y: 8).accessibilityElement(children: .combine)
    }
}
