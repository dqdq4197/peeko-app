import AppKit
import SwiftUI

/// 권한을 켜는 동안 시스템 설정 옆에 붙어 있는 안내. 누른 줄이 그대로 떨어져 나와 안내가 되고, 켜지면 제자리로 돌아간다.
/// 설정 안에서 무엇을 눌렀는지는 알 수 없으므로, 설정이 열린 것과 권한이 켜진 것에만 반응한다.
@MainActor
final class PermitCard {
    /// 밖을 보고 밖에 하는 일. 점검에서는 가짜로 바꾼다.
    struct World {
        var allowed: (Permit) -> Bool = { $0.allowed }
        /// 켰지만 앱을 다시 열어야 적용되는지.
        var turned: @MainActor (Permit) -> Bool = { PermitWatch.shared.turned($0) }
        var reopen: @MainActor () -> Void = { Reopen.run() }
        var pane: @MainActor () -> CGRect? = { SystemSettings.frame() }
        var front: @MainActor () -> Bool = { SystemSettings.front }
        /// macOS가 권한을 묻는 창이 떠 있는지.
        var asking: @MainActor () -> Bool = { SystemSettings.asking }
        var open: (Permit) -> Void = { NSWorkspace.shared.open($0.settings) }
        /// 뒤에 열린 설정을 앞으로 부른다.
        var raise: @MainActor () -> Void = { SystemSettings.raise() }
        /// 묻는 창이 다른 창에 가려지면 알린다.
        var point: @MainActor () -> Void = { SystemSettings.point() }
        /// 한 번 물어야 목록에 Peeko가 생기는 권한이면 묻고 true.
        var ask: (Permit) -> Bool = { guard $0 == .keys else { return false }; KeyAccess.request(); return true }
        var defaults = UserDefaults.standard
        /// 점검에서는 화면 밖에 띄운다.
        var level = NSWindow.Level.floating
        var area: (CGRect) -> CGRect = { r in
            (NSScreen.screens.max { $0.frame.intersection(r).area < $1.frame.intersection(r).area } ?? NSScreen.main)?.visibleFrame ?? r
        }
    }
    enum Face { case blank, offer, row, guide, done }
    /// 카드가 그리는 것.
    @MainActor final class Look: ObservableObject {
        let permit: Permit
        @Published var face: Face
        @Published var last: Face
        @Published var mix = 1.0
        /// 목록에 없을 때 끌어다 놓을 아이콘을 펼쳤는지.
        @Published var adding = false
        /// 첫 일을 마쳤는지. 다시 여는 일만 남았다.
        @Published fileprivate(set) var turned = false
        /// 권할 때 이름 아래에 적는 까닭.
        var note = L("꺼져 있습니다")
        init(_ p: Permit, _ f: Face) { permit = p; face = f; last = f }
    }
    /// 지금 자리를 비운 줄. 그 줄이 있던 창이 점선으로 자리를 남긴다.
    @MainActor final class Away: ObservableObject { @Published fileprivate(set) var permit: Permit? }

    static var world = World()
    static let away = Away()
    private(set) static var current: PermitCard?
    static let radius: CGFloat = 16, gap: CGFloat = 14, flight = 0.52

    let look: Look, panel: NSPanel
    private let home: () -> CGRect?, then: () -> Void
    private(set) var out = false
    private var watch: Moment.Rhythm?, wing: Frames?, begun = Moment.now, moved = 0.0, checked = 0.0, beat = 0
    private var pane: CGRect?, ending = false, right = true

    // MARK: 부르기

    /// 설정이 열리면 from에서 떨어져 나와 따라간다. 켜지면 home으로 돌아가고 then을 부른다. home이 없으면 그 자리에서 사라진다.
    /// open이 false면 macOS에 물어보라고 한 뒤다. 전에 물은 권한이면 macOS가 다시 묻지 않을 때가 있으므로, 묻는 창이 뜨지 않으면 설정을 바로 연다.
    static func lead(_ p: Permit, from: CGRect? = nil, face: Face = .blank, open: Bool = true, home: @escaping () -> CGRect? = { nil }, then: @escaping () -> Void = {}) {
        current?.close()
        if world.allowed(p) { then(); return }
        current = PermitCard(p, face, from ?? touch, home, then)
        if open { current?.go() } else { current?.wait() }
    }
    /// macOS가 묻는 창을 띄우는지 보고, 띄우지 않으면 설정을 연다.
    /// 설정이 이미 앞에 있었으면 다른 화면일 수 있으므로, 제 화면을 열기 전에는 따라가지 않는다.
    private func wait() {
        held = Self.world.front(); Self.world.point()
        Moment.after(Self.asks) { [weak self] in self?.check() }
    }
    private func check() {
        guard self === Self.current, !ending, !out, !Self.world.allowed(look.permit) else { return }
        if Self.world.asking() {
            // 답할 때까지 기다린다.
            if held { Moment.after(0.4) { [weak self] in self?.check() } }
            return
        }
        guard held || !Self.world.front() else { return }
        held = false; go()
    }
    /// 설정을 열고, 창이 나왔는데도 앞에 오지 않으면 한 번만 앞으로 부른다.
    private func go() { opened = Moment.now; Self.world.open(look.permit) }
    private var opened: Double?
    private var held = false
    /// 묻는 창이 뜨기를 기다리는 때.
    static let asks = 0.8
    /// 거절해 둔 권한이 필요할 때 먼저 권한다. 누르기 전에는 설정을 열지 않는다.
    static func offer(_ p: Permit, note: String = L("꺼져 있습니다"), then: @escaping () -> Void = {}) {
        guard current?.look.permit != p, !world.allowed(p) else { return }
        current?.close()
        let size = size(.offer, p), w = NSApp.keyWindow?.frame ?? world.area(touch)
        let c = PermitCard(p, .offer, CGRect(x: w.midX - size.width / 2, y: w.minY + 40, width: size.width, height: size.height), { nil }, then)
        c.look.note = note; c.sent = false; current = c; c.appear()
    }
    /// 화면을 떠날 때. 돌아갈 곳이 닫혔으면 함께 닫는다.
    static func drop(_ p: Permit) { if let c = current, c.look.permit == p, !c.out { c.close() } }

    /// 권한 때문에 앱이 다시 열렸으면, 있던 자리에서 켜진 모습으로 이어 받는다.
    @discardableResult
    static func resume(home: @escaping (Permit) -> CGRect? = { _ in nil }) -> Permit? {
        let d = world.defaults
        guard let kept = d.dictionary(forKey: Pref.permitSeat), let p = (kept["permit"] as? String).flatMap(Permit.init), let s = kept["frame"] as? String else { return nil }
        d.removeObject(forKey: Pref.permitSeat)
        guard world.allowed(p), Date().timeIntervalSinceReferenceDate - (kept["at"] as? Double ?? 0) < 600 else { return nil }
        let r = NSRectFromString(s), size = size(.done, p)
        let c = PermitCard(p, .done, CGRect(x: r.minX, y: r.maxY - size.height, width: size.width, height: size.height), { home(p) }, {})
        current = c; away.permit = p; c.out = true; c.appear(); c.settle()
        return p
    }
    private static var touch: CGRect { let m = NSEvent.mouseLocation; return CGRect(x: m.x - 60, y: m.y - 16, width: 120, height: 32) }

    private init(_ p: Permit, _ face: Face, _ at: CGRect, _ home: @escaping () -> CGRect?, _ then: @escaping () -> Void) {
        look = Look(p, face); self.home = home; self.then = then
        panel = Pane(contentRect: at, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.hidesOnDeactivate = false
        panel.level = Self.world.level; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; panel.title = L("\(p.name) 켜기")
        let host = FirstMouseHost(rootView: PermitCardView(look: look, act: { [weak self] in self?.press($0) })); host.sizingOptions = []; panel.contentView = host
        watch = Moment.every(1 / 60) { [weak self] in self?.follow() }
    }
    private final class Pane: NSPanel { override var canBecomeKey: Bool { false } }

    enum Act { case open, close, add, reopen }
    /// 카드의 단추를 누른다.
    func press(_ a: Act) {
        switch a {
        case .open: sent = true; begun = Moment.now; if Self.world.ask(look.permit) { wait() } else { go() }
        case .close: Task { await back(allowed: false) }
        case .reopen: keep(); Self.world.reopen()
        case .add:
            look.adding.toggle()
            fly(to: { [weak self] in self?.seat() ?? .zero }, .guide, 0.26)
        }
    }

    // MARK: 자리

    static func size(_ f: Face, _ p: Permit, adding: Bool = false, turned: Bool = false) -> CGSize {
        switch f {
        case .done: CGSize(width: 184, height: 62)
        case .guide: CGSize(width: p.silent ? 330 : 268, height: 56 + CGFloat(p.steps.count) * 40 + (turned ? 42 : !p.addable ? 0 : adding ? 118 : 24) + (p.aside == nil ? 0 : 40))
        default: CGSize(width: 372, height: 64)
        }
    }
    /// 설정 창의 오른쪽, 왼쪽, 창 안의 아래 순서로 자리가 있는 곳. 권한 목록이 있는 높이에 맞춘다.
    nonisolated static func seat(_ size: CGSize, by pane: CGRect, in area: CGRect) -> CGRect {
        let y = min(max(pane.maxY - 150 - size.height, area.minY + 10), area.maxY - size.height - 10)
        if pane.maxX + gap + size.width <= area.maxX - 8 { return CGRect(origin: CGPoint(x: pane.maxX + gap, y: y), size: size) }
        if pane.minX - gap - size.width >= area.minX + 8 { return CGRect(origin: CGPoint(x: pane.minX - gap - size.width, y: y), size: size) }
        return CGRect(x: min(max(pane.maxX - size.width - 16, area.minX + 8), area.maxX - size.width - 8), y: max(pane.minY + 16, area.minY + 10), width: size.width, height: size.height)
    }
    private func seat(_ f: Face = .guide) -> CGRect {
        let s = Self.size(f, look.permit, adding: look.adding, turned: look.turned)
        guard let pane else { return CGRect(x: panel.frame.minX, y: panel.frame.maxY - s.height, width: s.width, height: s.height) }
        return Self.seat(s, by: pane, in: Self.world.area(pane))
    }

    // MARK: 따라가기

    private func follow() {
        guard !ending else { return }
        beat += 1
        let now = Moment.now
        // 설정 창이 움직일 때만 매 장 보고, 가만히 있으면 가끔 본다.
        guard now - moved < 0.5 || beat % 8 == 0 else { return }
        if now - checked > 0.4 {
            checked = now
            if Self.world.allowed(look.permit) { finish(); return }
            turn(Self.world.turned(look.permit))
        }
        let seen = Self.world.pane()
        guard out else {
            if sent, !held, let seen, Self.world.front() { pane = seen; depart() }
            else if let t = opened, seen != nil, now - t > 1, !Self.world.asking() { opened = nil; Self.world.raise() }
            // 묻는 창에서 거절했거나 다른 일을 하러 갔다.
            else if now - begun > (sent ? 120 : 20) { close() }
            return
        }
        guard let seen else {
            // 켠 뒤에 설정을 닫아도 다시 여는 단추는 남긴다.
            if !look.turned, panel.isVisible, wing == nil { panel.orderOut(nil) }
            pane = nil; return
        }
        let was = pane; pane = seen
        if !panel.isVisible { panel.setFrame(seat(), display: true); panel.orderFrontRegardless(); keep(); return }
        guard was != seen else { return }
        moved = now
        let s = seat(), side = s.minX > seen.minX
        if side != right { right = side; fly(to: { [weak self] in self?.seat() ?? .zero }, .guide, 0.3) }
        else if wing == nil { panel.setFrameOrigin(s.origin); keep() }
    }
    /// 켠 것을 알아챘다. 첫 줄에 체크하고 다시 여는 단추를 꺼낸다.
    private func turn(_ on: Bool) {
        guard look.turned != on else { return }
        look.turned = on; look.adding = false
        guard out else { return }
        if on, !panel.isVisible { panel.orderFrontRegardless() }
        fly(to: { [weak self] in self?.seat() ?? .zero }, .guide, 0.26) { [weak self] in self?.keep() }
        if on { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: L("켜졌습니다. Peeko를 다시 열면 됩니다."), .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
    }
    /// 설정을 열라고 했는지. 권하기만 한 카드는 눌러야 떠난다.
    private(set) var sent = true

    private func depart() {
        out = true; Self.away.permit = look.permit
        right = seat().minX > (pane?.minX ?? 0)
        if !panel.isVisible { panel.alphaValue = 1; panel.orderFrontRegardless() }
        fly(to: { [weak self] in self?.seat() ?? .zero }, .guide, Self.flight) { [weak self] in
            guard let self else { return }
            keep()
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "\(look.permit.name): \(look.permit.steps.joined(separator: ", "))", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
    /// 앱이 다시 열려도 이어 받을 수 있게 자리를 적어 둔다.
    private func keep() {
        Self.world.defaults.set(["permit": look.permit.rawValue, "frame": NSStringFromRect(panel.frame), "at": Date().timeIntervalSinceReferenceDate] as [String: Any], forKey: Pref.permitSeat)
    }

    // MARK: 끝

    private func finish() {
        guard !ending else { return }
        guard out, panel.isVisible else { let t = then; close(); t(); return }
        ending = true
        fly(to: { [weak self] in self?.seat(.done) ?? .zero }, .done, 0.3) { [weak self] in self?.settle() }
    }
    private func settle() {
        ending = true
        Moment.after(0.75) { [weak self] in guard let self, Self.current === self else { return }; Task { await self.back(allowed: true) } }
    }
    /// 제자리로 돌아간다. 돌아갈 곳이 없으면 그 자리에서 옅어진다.
    private func back(allowed: Bool) async {
        guard Self.current === self else { return }
        ending = true
        if out, let h = home() {
            await withCheckedContinuation { c in fly(to: { [home] in home() ?? h }, allowed ? .done : .row, 0.46) { c.resume() } }
        } else {
            await withCheckedContinuation { c in Motion.move(panel, to: panel.frame, alpha: 0, seconds: 0.16, curve: Motion.leave) { c.resume() } }
        }
        guard Self.current === self else { return }
        close()
        if allowed { then() }
    }
    func close() {
        ending = true; watch?.invalidate(); watch = nil; land?(); land = nil; wing?.invalidate(); wing = nil
        Self.world.defaults.removeObject(forKey: Pref.permitSeat)
        panel.orderOut(nil); panel.close()
        if Self.current === self { Self.current = nil; Self.away.permit = nil }
    }

    // MARK: 움직임

    private func appear() {
        begun = Moment.now
        panel.alphaValue = 0; panel.orderFrontRegardless()
        Motion.move(panel, to: panel.frame, alpha: 1, seconds: 0.2, curve: Motion.smooth)
    }
    private var land: (() -> Void)?
    /// 한 덩어리가 모양을 바꾸며 날아간다. 가는 곳이 그사이 움직이면 따라가며 내려앉는다.
    private func fly(to: @escaping () -> CGRect, _ face: Face, _ long: Double, then done: @escaping () -> Void = {}) {
        wing?.invalidate(); wing = nil
        let before = land; land = nil; before?()
        let from = panel.frame, swap = look.face != face
        if swap { look.last = look.face; look.face = face; look.mix = 0 }
        guard !Motion.still, let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else {
            // 날아가지 않고 새 자리에서 나타난다.
            panel.alphaValue = 0; look.mix = 1; panel.setFrame(to(), display: true)
            Motion.move(panel, to: panel.frame, alpha: 1, seconds: 0, curve: Motion.smooth)
            done(); return
        }
        land = done
        let start = Moment.now
        wing = Frames(screen) { [weak self] s in
            guard let self else { return }
            let p = min(1, max(0, (max(s.at, Moment.now) - start) / long)), z = to()
            panel.setFrame(p == 1 ? z : Self.along(from, z, p), display: true); panel.invalidateShadow()
            if swap { look.mix = p == 1 ? 1 : min(1, p / 0.42) }
            guard p == 1 else { return }
            wing?.invalidate(); wing = nil
            let d = land; land = nil; d?()
        }
    }
    /// 빠르게 떠나 부드럽게 내려앉고, 길이 살짝 위로 휜다.
    nonisolated static func along(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        let e = 1 - pow(1 - p, 3) * (1 + 0.72 * p), far = min(22, hypot(b.midX - a.midX, b.midY - a.midY) / 12)
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * e }
        return CGRect(x: m(a.minX, b.minX), y: m(a.minY, b.minY) + sin(.pi * min(1, e)) * far, width: m(a.width, b.width), height: m(a.height, b.height))
    }
}
private extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }

// MARK: 화면

/// 창 안의 한 줄. 카드가 떠나 있으면 자리를 점선으로 남긴다.
struct PermitRow: View {
    let permit: Permit, spot: PermitSpot
    var on = false, busy = false, note: String?, action: (title: String, run: () -> Void)?
    @ObservedObject private var away = PermitCard.away
    @Still private var still
    init(_ p: Permit, _ spot: PermitSpot, on: Bool = false, busy: Bool = false, note: String? = nil, action: (String, () -> Void)? = nil) { permit = p; self.spot = spot; self.on = on; self.busy = busy; self.note = note; self.action = action.map { ($0.0, $0.1) } }
    var body: some View {
        let gone = away.permit == permit, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            PermitRowFace(permit: permit, on: on, note: note, busy: busy, action: action).background(.primary.opacity(0.05), in: shape).opacity(gone ? 0 : 1).disabled(gone).accessibilityHidden(gone)
            Text("시스템 설정에서 마저 해 주세요").font(.system(size: 12.5)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(shape.strokeBorder(.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))).opacity(gone ? 1 : 0).accessibilityHidden(!gone)
        }
        .frame(height: 64).background(PermitMark(spot: spot))
        .animation(gone && !still ? .easeOut(duration: 0.22) : nil, value: gone)
    }
}
struct PermitRowFace: View {
    let permit: Permit
    var on = false, note: String?, busy = false, action: (title: String, run: () -> Void)?
    var body: some View {
        HStack(spacing: 12) {
            PermitBadge(symbol: on ? "checkmark" : permit.symbol, color: on ? .green : .accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(permit.name).font(.system(size: 13.5, weight: .semibold)).minimumScaleFactor(0.75).lineLimit(permit.name.count > 24 ? 2 : 1)
                Text(on ? L("켜짐") : note ?? permit.why).font(.system(size: 12)).foregroundStyle(GateLook.quiet)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let action, !on { Button(action.title, action: action.run).buttonStyle(PermitButton()).keyboardShortcut(.defaultAction).disabled(busy) }
        }.padding(.horizontal, 14).frame(height: 64)
    }
}
/// 카드는 앞 창이 되지 않으므로, 앞 창이 아닐 때 색이 빠지는 macOS의 단추를 쓰지 않는다.
private struct PermitButton: ButtonStyle {
    /// 글 길이가 아니라 카드의 폭을 채운다.
    var wide = false
    func makeBody(configuration c: Configuration) -> some View { Look(c: c, wide: wide) }
    private struct Look: View {
        let c: ButtonStyleConfiguration, wide: Bool
        @LocalState private var over = false
        @Environment(\.isEnabled) private var on
        var body: some View {
            c.label.font(.system(size: 13, weight: .medium)).fixedSize(horizontal: !wide, vertical: true).foregroundStyle(.white).padding(.horizontal, 13).frame(height: 29)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).brightness(c.isPressed ? -0.1 : over ? 0.06 : 0).opacity(on ? 1 : 0.4)
                .contentShape(Rectangle()).onHover { over = $0 }
        }
    }
}
struct PermitBadge: View {
    let symbol: String, color: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(color).frame(width: 36, height: 36)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
    }
}

struct PermitCardView: View {
    @ObservedObject var look: PermitCard.Look
    let act: (PermitCard.Act) -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid
    /// 점검에서 그림으로 남길 때는 뒤가 비치지 않게 한다.
    var plain = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PermitCard.radius, style: .continuous)
        // 날아가는 동안에는 내용이 카드보다 클 수 있다. 위에 얹어 카드의 크기를 밀어내지 않게 한다.
        Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                // 앞의 내용이 흐려진 뒤에 새 내용이 또렷해진다.
                if look.mix < 0.5 { layer(look.last, 1 - look.mix * 2) }
                layer(look.face, look.mix < 1 ? max(0, look.mix * 2 - 1) : 1)
            }
        }
        .background { if solid || plain { Color(nsColor: .windowBackgroundColor) } else { GateLook.Pane(radius: PermitCard.radius) } }
        .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.1)))
    }
    private func layer(_ f: PermitCard.Face, _ k: Double) -> some View {
        content(f).frame(width: PermitCard.size(f, look.permit).width, alignment: .leading).fixedSize().opacity(k).blur(radius: k < 1 ? (1 - k) * 7 : 0).allowsHitTesting(k == 1)
    }
    @ViewBuilder func content(_ f: PermitCard.Face) -> some View {
        switch f {
        case .blank: Color.clear.frame(height: 1)
        case .row: PermitRowFace(permit: look.permit)
        case .offer:
            HStack(spacing: 8) {
                PermitRowFace(permit: look.permit, note: look.note, action: (L("설정 열기…"), { act(.open) })).padding(.trailing, -10)
                cross.padding(.trailing, 12)
            }
        case .guide: guide
        case .done:
            HStack(spacing: 12) { PermitBadge(symbol: "checkmark", color: .green); Text("켜졌습니다").font(.system(size: 13.5, weight: .semibold)) }.padding(.horizontal, 13).frame(height: 62)
        }
    }
    private var cross: some View {
        Button { act(.close) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(GateLook.quiet).frame(width: 22, height: 22).background(.primary.opacity(0.08), in: Circle()).contentShape(Circle()) }
            .buttonStyle(.plain).help("안내 닫기").accessibilityLabel("안내 닫기")
    }
    private var guide: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("\(look.permit.name) 켜기").font(.system(size: 13.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75); Spacer(minLength: 6); cross }.frame(height: 24).padding(.leading, 4).padding(.bottom, 8)
            if look.adding {
                VStack(spacing: 4) {
                    AppTile().frame(width: 48, height: 48)
                    Text("이 아이콘을 목록으로 끌어다 놓으세요").font(.system(size: 11.5)).foregroundStyle(GateLook.quiet)
                }.frame(maxWidth: .infinity).frame(height: 86).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(.bottom, 8)
            }
            let now = look.turned ? 1 : 0
            ForEach(Array(look.permit.steps.enumerated()), id: \.offset) { i, t in
                let here = i == now, past = i < now
                HStack(spacing: 10) {
                    Group { if past { Image(systemName: "checkmark").accessibilityLabel("마침") } else { Text("\(i + 1)") } }.font(.system(size: 11.5, weight: .bold)).foregroundStyle(here || past ? Color.white : GateLook.quiet).frame(width: 21, height: 21)
                        .background(past ? AnyShapeStyle(.green) : here ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.08)), in: Circle())
                    Text(t).font(.system(size: 13, weight: here ? .medium : .regular)).foregroundStyle(here ? Color.primary : GateLook.quiet).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9).frame(height: 38).background(here ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(.bottom, 2)
                .accessibilityElement(children: .combine)
            }
            if let a = look.permit.aside { Text(a).font(.system(size: 11.5)).foregroundStyle(GateLook.quiet).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 9).frame(height: 40, alignment: .center) }
            if look.turned {
                Button { act(.reopen) } label: { Text("Peeko 다시 열기").frame(maxWidth: .infinity) }.buttonStyle(PermitButton(wide: true)).padding(.top, 8)
            } else if look.permit.addable {
                Button(look.adding ? "접기" : "목록에 Peeko가 없나요?") { act(.add) }.buttonStyle(.link).font(.system(size: 11.5)).frame(height: 22).padding(.leading, 9)
            }
        }.padding(12)
    }
}

/// 시스템 설정의 목록으로 끌어다 놓는 Peeko.
struct AppTile: NSViewRepresentable {
    final class Tile: NSImageView, NSDraggingSource {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) {}
        override func mouseDragged(with e: NSEvent) {
            let i = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL); i.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [i], event: e, source: self)
        }
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .outsideApplication ? [.copy, .link, .generic] : [] }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Tile {
        let v = Tile(); v.image = NSApp.applicationIconImage; v.imageScaling = .scaleProportionallyUpOrDown; v.isEditable = false; v.unregisterDraggedTypes()
        v.setAccessibilityLabel(L("Peeko 앱")); return v
    }
    func updateNSView(_ v: Tile, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView: Tile, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: CGSize(width: 48, height: 48)) }
}

/// 카드가 떠나고 돌아올 자리.
@MainActor final class PermitSpot {
    fileprivate weak var view: NSView?
    /// 화면에서의 자리. 창이 닫혔으면 nil.
    var rect: CGRect? { guard let v = view, let w = v.window, w.isVisible, !w.isMiniaturized else { return nil }; return w.convertToScreen(v.convert(v.bounds, to: nil)) }
}
struct PermitMark: NSViewRepresentable {
    let spot: PermitSpot
    func makeNSView(context: Context) -> NSView { let v = NSView(); spot.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { spot.view = v }
}
