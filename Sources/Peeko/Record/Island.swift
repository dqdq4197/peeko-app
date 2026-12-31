import AppKit
import SwiftUI

/// 화면 위쪽 가운데에서 녹화 상태와 알림을 보여 준다. 노치가 있으면 노치가 늘어나는 모양, 없으면 메뉴 막대 아래의 알약 모양이다.
@MainActor
final class Island: ObservableObject {
    enum Mode: Equatable { case hidden, compact, open, toast }
    private static var all: [CGDirectDisplayID: Island] = [:]

    static func on(_ screen: NSScreen) -> Island {
        if let i = all[screen.displayID] { return i }
        let i = Island(screen)
        all[screen.displayID] = i
        return i
    }
    static func showing(_ r: Recorder) -> Island? { all.values.first { $0.recorder === r } }
    static func end(_ r: Recorder) { showing(r)?.detach() }

    @Published private(set) var mode = Mode.hidden
    @Published private(set) var text = ""
    /// 사라지는 동안에도 마지막 내용을 보여 주려고 끝난 뒤에도 잠시 들고 있다.
    @Published private(set) var recorder: Recorder?
    private(set) var notch: CGSize?
    private(set) var panel: KeyPanel?
    private var live = false, toasting = false, hovering = false, peeking = false
    private var turn = 0, toastTurn = 0, hoverTurn = 0
    private let id: CGDirectDisplayID
    private var watcher: NSObjectProtocol?
    /// 마우스 자리. 점검할 때만 바꾼다.
    static var mouse: () -> CGPoint = { NSEvent.mouseLocation }
    private var monitors: [Any] = [], inside = false

    private init(_ screen: NSScreen) {
        id = screen.displayID
        notch = Self.notch(of: screen)
        watcher = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.moved() }
        }
    }
    static func notch(of s: NSScreen) -> CGSize? {
        guard s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else { return nil }
        return CGSize(width: r.minX - l.maxX, height: s.safeAreaInsets.top)
    }

    // MARK: 보여 줄 것

    func attach(_ r: Recorder) {
        recorder = r; live = true; peeking = true
        update()
        // 시작할 때 잠깐 펼쳐 버튼이 어디 있는지 알려 준다.
        Moment.after(2.2) { [weak self] in
            guard let self, recorder === r else { return }
            peeking = false
            update()
        }
    }
    private func detach() { live = false; peeking = false; hovering = false; update() }
    func toast(_ s: String) {
        text = s; toasting = true; toastTurn += 1
        update()
        let mine = toastTurn
        Moment.after(s.count > 30 ? 3.5 : 2) { [weak self] in
            guard let self, toastTurn == mine else { return }
            toasting = false
            update()
        }
    }
    /// 살짝 스친 것으로는 닫히지 않게, 벗어난 뒤 조금 기다린다.
    func hover(_ on: Bool) {
        hoverTurn += 1
        let mine = hoverTurn
        Moment.after(on ? 0.06 : 0.3) { [weak self] in
            guard let self, hoverTurn == mine, live || !on else { return }
            hovering = on
            update()
        }
    }

    private func update() {
        let next: Mode = live && hovering ? .open : toasting ? .toast : live ? (peeking ? .open : .compact) : .hidden
        turn += 1
        let mine = turn
        if next != .hidden, panel == nil { open() }
        guard panel != nil else { return }
        mode = next
        watchMouse(live)
        Moment.after(0.6) { [weak self] in
            if let self, turn == mine, next == .hidden { close() }
        }
    }

    // MARK: 크기와 자리

    static let flare: CGFloat = 7
    static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    var textSize: CGSize {
        let r = (text as NSString).boundingRect(with: CGSize(width: 360, height: 60), options: [.usesLineFragmentOrigin], attributes: [.font: Self.font])
        return CGSize(width: ceil(r.width) + 2, height: min(50, ceil(r.height)))
    }
    static let captionFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    /// 창 하나를 녹화할 때 그 이름이 차지하는 폭. 노치 양쪽의 폭을 맞추느라 메뉴를 많이 가리지 않게 줄인다.
    var captionWidth: CGFloat {
        guard let c = recorder?.caption else { return 0 }
        return min(84, ceil((c as NSString).size(withAttributes: [.font: Self.captionFont]).width) + 1) + (notch == nil ? 8 : 0)
    }
    func size(_ m: Mode) -> CGSize {
        if let n = notch {
            switch m {
            case .hidden: return CGSize(width: n.width - 6, height: n.height - 3)
            case .compact: return CGSize(width: n.width + 116 + captionWidth * 2, height: n.height)
            case .open: return CGSize(width: max(320, n.width + 136 + captionWidth * 2), height: n.height + 54)
            case .toast: return CGSize(width: max(n.width + 24, textSize.width + 48), height: n.height + textSize.height + 20)
            }
        }
        switch m {
        case .hidden: return CGSize(width: 70, height: 30)
        case .compact: return CGSize(width: 92 + captionWidth, height: 32)
        case .open: return CGSize(width: 290 + captionWidth, height: 46)
        case .toast: return CGSize(width: textSize.width + 40, height: textSize.height + 20)
        }
    }
    /// 창 크기는 늘 같다. 창까지 함께 바뀌면 모양이 가운데가 아니라 한쪽에서 늘어난다.
    private func place() {
        guard let panel, let s = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
        let w: CGFloat = 480, h: CGFloat = 150, top = notch == nil ? s.visibleFrame.maxY - 2 : s.frame.maxY
        panel.setFrame(CGRect(x: (s.frame.midX - w / 2).rounded(), y: top - h, width: w, height: h), display: true)
    }
    private func open() {
        let p = KeyPanel.overlay(frame: .zero, level: .statusBar)
        let host = FirstMouseHost(rootView: IslandView(island: self))
        host.sizingOptions = []
        host.safeAreaRegions = []   // 노치 자리에도 그린다
        p.contentView = host
        p.ignoresMouseEvents = true
        p.becomesKeyOnlyIfNeeded = true
        p.allowsToolTipsWhenApplicationIsInactive = true
        panel = p
        place()
        p.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
    }
    private func close() { watchMouse(false); panel?.close(); panel = nil; recorder = nil }

    // MARK: 마우스

    /// 투명한 둘레가 뒤의 메뉴나 탭을 가로막지 않도록, 마우스가 검은 모양 안에 있을 때만 클릭을 받는다.
    private func watchMouse(_ on: Bool) {
        if !on {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []; inside = false
            panel?.ignoresMouseEvents = true
            return
        }
        if monitors.isEmpty {
            let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
            if let m = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in MainActor.assumeIsolated { self?.track() } }) { monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] e in MainActor.assumeIsolated { self?.track() }; return e }) { monitors.append(m) }
        }
        track()
    }
    /// 화면에 보이는 검은 모양의 자리.
    var area: CGRect {
        guard let panel else { return .zero }
        let s = size(mode), top = panel.frame.maxY - (notch == nil ? 8 : 0)
        return CGRect(x: panel.frame.midX - s.width / 2, y: top - s.height, width: s.width, height: s.height + (notch == nil ? 0 : 1))
    }
    func track() {
        guard live, area.contains(Self.mouse()) != inside else { return }
        inside.toggle()
        panel?.ignoresMouseEvents = !inside
        hover(inside)
    }
    /// 모니터를 꽂거나 뺐을 때.
    private func moved() {
        guard let s = NSScreen.screens.first(where: { $0.displayID == id }) else { close(); mode = .hidden; Self.all[id] = nil; return }
        notch = Self.notch(of: s)
        place()
        objectWillChange.send()
    }
    deinit { if let watcher { NotificationCenter.default.removeObserver(watcher) } }
}

/// 위쪽이 화면에 붙어 바깥으로 살짝 퍼지고 아래쪽은 둥근 노치 모양. flare가 0이고 pill이면 알약이다.
struct IslandShape: Shape {
    var radius: CGFloat, flare: CGFloat
    let pill: Bool
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(radius, flare) }
        set { radius = newValue.first; flare = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        if pill { return Path(roundedRect: r, cornerRadius: min(radius, r.height / 2), style: .continuous) }
        let c = min(radius, r.height / 2), f = max(0, flare)
        var p = Path()
        p.move(to: CGPoint(x: r.minX - f, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + f), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - c), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX + f, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct IslandView: View {
    @ObservedObject var island: Island
    @Still private var still

    var body: some View {
        let mode = island.mode, pill = island.notch == nil, size = island.size(mode)
        let shape = IslandShape(radius: mode == .hidden || mode == .compact ? (pill ? 16 : 10) : (pill ? 20 : 18), flare: mode == .hidden ? 0 : Island.flare, pill: pill)
        ZStack(alignment: .top) {
            shape.fill(.black).overlay { if pill { shape.stroke(.white.opacity(0.16), lineWidth: 1) } }
                .shadow(color: .black.opacity(mode == .compact || mode == .hidden ? 0 : 0.35), radius: 8, y: 3)
            if mode == .toast {
                Text(island.text).font(Font(Island.font)).multilineTextAlignment(.center).lineLimit(3)
                    .frame(width: island.textSize.width).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, (island.notch?.height ?? 0) + (pill ? 10 : 7)).id(island.text).transition(Self.swap)
            } else if let r = island.recorder {
                IslandRecorder(model: r, open: mode == .open, notch: island.notch, wide: island.captionWidth).frame(width: size.width, height: size.height, alignment: .top).clipShape(shape)
                    .opacity(mode == .hidden ? 0 : 1).transition(Self.swap)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .scaleEffect(pill && mode == .hidden && !still ? 0.8 : 1, anchor: .top)
        .opacity(pill && mode == .hidden || still && mode == .hidden ? 0 : 1)
        .padding(.top, pill ? 8 : 0)
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: mode == .hidden || mode == .compact ? 0.92 : 0.76), value: mode)
        .animation(still ? nil : .spring(response: 0.36, dampingFraction: 0.85), value: island.text)
        .animation(still ? nil : .spring(response: 0.36, dampingFraction: 0.85), value: island.captionWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
    /// 모양이 먼저 자리를 만든 뒤 내용이 나온다.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.08)))
}

/// 녹화 시간과 버튼. 접혀 있을 때는 점과 시간만 보인다.
private struct IslandRecorder: View {
    @ObservedObject var model: Recorder
    let open: Bool, notch: CGSize?, wide: CGFloat

    var body: some View {
        Group {
            if let n = notch {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        HStack(spacing: 7) {
                            dot
                            if model.caption != nil { caption(wide) } else if open { Text(model.paused ? "멈춤" : "녹화").font(.system(size: 12, weight: .semibold)).fixedSize().transition(.opacity) }
                        }
                        Spacer(minLength: n.width)
                        time
                    }.padding(.horizontal, open ? 18 : 13).frame(height: n.height)
                    if open { buttons(34, spacing: 10).frame(height: 48).transition(Self.appear) }
                }
            } else {
                HStack(spacing: 0) {
                    HStack(spacing: 8) { dot; if model.caption != nil { caption(wide - 8) }; time }.padding(.leading, open ? 6 : 0)
                    if open { Spacer(minLength: 0); buttons(32, spacing: 4).transition(Self.appear) }
                }.padding(.horizontal, open ? 10 : 0).frame(height: open ? 46 : 32)
            }
        }
        .disabled(!model.ready).opacity(model.ready ? 1 : 0.6)
        .animation(.easeOut(duration: 0.2), value: model.ready)
        .animation(.snappy(duration: 0.22), value: model.paused)
        .animation(.snappy(duration: 0.22), value: model.away)
    }
    private func caption(_ w: CGFloat) -> some View {
        Text(model.caption ?? "").font(Font(Island.captionFont)).lineLimit(1).truncationMode(.tail).frame(width: max(0, w), alignment: .leading).contentTransition(.opacity)
    }
    private static let appear = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.08)), removal: .opacity.animation(.easeOut(duration: 0.07)))

    private var dot: some View {
        Image(systemName: model.paused ? "pause.fill" : "circle.fill").font(.system(size: model.paused ? 10 : 9))
            .foregroundStyle(model.paused || model.away ? .orange : Color(red: 1, green: 0.27, blue: 0.23)).frame(width: 11)
            .contentTransition(.symbolEffect(.replace)).accessibilityLabel(model.paused ? "일시정지됨" : model.away ? "창이 숨어 있음" : "녹화 중")
    }
    private var time: some View {
        Text(String(format: "%02d:%02d", model.elapsed / 60, model.elapsed % 60)).font(.system(size: 13, weight: .semibold).monospacedDigit()).fixedSize()
            .foregroundStyle(.white.opacity(model.paused ? 0.55 : 1)).contentTransition(.numericText()).animation(.snappy(duration: 0.25), value: model.elapsed)
            .geometryGroup()   // 숫자가 바뀌는 순간에도 자리는 점과 함께 움직인다
    }
    private func buttons(_ side: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            button(model.paused ? "play.fill" : "pause.fill", model.paused ? L("계속 녹화") : L("일시정지"), side) { model.togglePause() }
            Button { Task { await model.stop() } } label: {
                RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 11, height: 11).frame(width: side + 14, height: side - 2)
                    .background(Color(red: 0.87, green: 0.23, blue: 0.21), in: Capsule()).contentShape(Rectangle())
            }.buttonStyle(BarButtonStyle(fill: 0)).help("녹화 끝내고 저장").accessibilityLabel("녹화 끝내고 저장")
            button("arrow.counterclockwise", L("처음부터 다시 녹화"), side) { Task { await model.discard(restart: true) } }
            button("trash", L("녹화 버리기"), side) { Task { await model.discard(restart: false) } }
        }
    }
    private func button(_ symbol: String, _ title: String, _ side: CGFloat, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(0.9)).frame(width: side, height: side - 2).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0)).help(title).accessibilityLabel(title)
    }
}
