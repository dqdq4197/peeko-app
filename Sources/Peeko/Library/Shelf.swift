import AppKit
import Combine
import SwiftUI

/// 한 줄로 늘어선 것 가운데 무엇을 골랐는지. 순서가 바뀌어도 이어지도록 파일로 기억한다.
struct ShelfPick {
    private(set) var order: [URL] = []
    private(set) var picked: Set<URL> = []
    private var start: URL?
    private(set) var lead: URL?
    var list: [URL] { order.filter(picked.contains) }

    /// 처음에는 맨 앞, 곧 방금 찍은 것을 골라 둔다.
    mutating func load(_ urls: [URL]) {
        order = urls; picked.formIntersection(urls)
        if let s = start, !urls.contains(s) { start = nil }
        if let l = lead, !urls.contains(l) { lead = nil }
        if picked.isEmpty, let f = urls.first { only(f) }
    }
    mutating func only(_ u: URL) { picked = [u]; start = u; lead = u }
    /// 마지막 하나는 빼지 않는다. 늘 무언가 골라져 있어야 Return이 헛돌지 않는다.
    mutating func toggle(_ u: URL) {
        if picked.contains(u) { if picked.count > 1 { picked.remove(u); lead = list.last; start = lead } } else { picked.insert(u); start = u; lead = u }
    }
    mutating func extend(to u: URL) {
        guard let s = start, let a = order.firstIndex(of: s), let b = order.firstIndex(of: u) else { only(u); return }
        picked = Set(order[min(a, b)...max(a, b)]); lead = u
    }
    mutating func move(_ d: Int, extending: Bool) {
        guard !order.isEmpty else { return }
        let from = lead.flatMap(order.firstIndex) ?? 0, to = order[min(max(from + d, 0), order.count - 1)]
        if extending { extend(to: to) } else { only(to) }
    }
    mutating func all() { picked = Set(order); start = order.first; lead = order.last }
}

/// 최근 캡처를 화면 아래에 잠깐 올려 두고 바로 꺼내 쓰는 줄. 오래된 것을 찾고 정리하는 일은 캡처 기록 창이 맡는다.
@MainActor
final class Shelf: NSObject, NSWindowDelegate {
    nonisolated static let limit = 12
    static let margin: CGFloat = 14, height: CGFloat = 92
    private static var current: Shelf?
    /// 점검할 때만 바꾼다.
    static var folder: URL?

    static func toggle() {
        if let s = current { s.close(); return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let s = Shelf(folder: folder ?? Library.folder, area: screen.visibleFrame)
        guard !s.pick.order.isEmpty else { HUD.show(L("아직 캡처가 없습니다")); return }
        current = s
        s.open()
    }

    let panel: KeyPanel, row = ShelfRow(), foot = ShelfFootModel()
    private(set) var pick = ShelfPick()
    private(set) var closed = false, away = false
    /// 열어 두기. 직접 닫을 때까지 남고, 다시 열면 풀려 있다.
    var held: Bool { foot.held }
    /// 끌어다 놓은 것.
    private(set) var sent: Set<URL> = []
    /// 사용자가 옮겨 둔 자리(아래쪽 가운데).
    private var spot: CGPoint?
    private var grip: CGPoint?
    private(set) var cells: [URL: HistoryCell] = [:]
    private let model: HistoryModel, scroll = ShelfScroll()
    private var area: CGRect
    /// 점검에서는 화면 밖에 띄운다.
    private lazy var real = NSScreen.screens.contains { $0.frame.intersects(area) }
    private var mover: CardMover!, watch: [Any] = [], dragging = false
    /// 점검할 때 실제 클립보드와 편집 창을 건드리지 않게 바꾼다.
    var copier: ([URL]) -> Void = { Library.copyToPasteboard($0); HUD.show($0.count == 1 ? L("복사했습니다") : L("\($0.count)개를 복사했습니다")) }
    var opener: (URL) -> Void = { u in
        if u.pathExtension == "png" { AnnotateWindow.open(u) } else if u.pathExtension == "mov" { MovieEditor.open(u, flat: false) } else { NSWorkspace.shared.open(u) }
    }

    var flat: (URL) -> Void = { MovieEditor.open($0, flat: true) }, revealer: ([URL]) -> Void = { HistoryWindow.reveal($0) }

    init(folder: URL, area: CGRect) {
        self.area = area
        model = HistoryModel(folder: folder, limit: Self.limit)
        panel = KeyPanel.overlay(frame: CGRect(x: area.minX, y: area.minY, width: 480, height: Self.panelHeight), level: .floating)
        super.init()
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        panel.allowsToolTipsWhenApplicationIsInactive = true
        let root = ShelfView(frame: CGRect(origin: .zero, size: panel.frame.size))
        root.host = self; row.host = self
        let back = NSHostingView(rootView: Color.clear.modifier(FloatingSurface(radius: 20)).padding(Self.margin))
        let bar = FirstMouseHost(rootView: ShelfFoot(model: foot, all: { [weak self] in self?.done(); HistoryWindow.show() }, hold: { [weak self] in self?.hold(!(self?.held ?? true)) },
                                                     close: { [weak self] in self?.close() }, move: { [weak self] in self?.grab(NSEvent.mouseLocation, ended: $0) }))
        back.frame = root.bounds; back.autoresizingMask = [.width, .height]
        bar.frame = CGRect(x: Self.margin, y: Self.margin, width: root.bounds.width - Self.margin * 2, height: 36); bar.autoresizingMask = [.width]
        scroll.frame = CGRect(x: Self.margin + 1, y: Self.margin + 36, width: root.bounds.width - Self.margin * 2 - 2, height: Self.rowHeight); scroll.autoresizingMask = [.width]
        scroll.documentView = row
        for v in [back, scroll, bar] { root.addSubview(v) }
        panel.contentView = root
        row.setAccessibilityElement(true); row.setAccessibilityRole(.list); row.setAccessibilityLabel(L("최근 캡처"))
        update()
        watch = [model.$items.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() },
                 model.$roles.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() },
                 model.$facts.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() },
                 NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }]
    }

    // MARK: 배치

    private static let rowHeight = height + HistoryLayout.ring * 2 + HistoryLayout.caption + 14
    private static let panelHeight = margin * 2 + 36 + rowHeight
    /// 화면 아래 가운데나 옮겨 둔 자리. 화면 밖으로 나가지 않는다.
    private var home: CGPoint {
        let s = panel.frame.size, p = spot ?? CGPoint(x: area.midX, y: area.minY + 4)
        return CGPoint(x: min(max(p.x - s.width / 2, area.minX), area.maxX - s.width).rounded(), y: min(max(p.y, area.minY + 4), area.maxY - s.height).rounded())
    }
    private var below: CGPoint { CGPoint(x: home.x, y: home.y - 46) }

    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(d)))
        return s < 60 ? L("방금") : s < 3600 ? L("\(s / 60)분 전") : s < 86400 ? L("\(s / 3600)시간 전") : L("\(s / 86400)일 전")
    }

    private func update() {
        guard !closed else { return }
        let items = model.items
        pick.load(items.map(\.url)); sent.formIntersection(pick.order)
        if items.isEmpty { close(); return }
        for (u, c) in cells where !pick.order.contains(u) { c.view.removeFromSuperview(); cells[u] = nil }
        let side: CGFloat = 10, gap: CGFloat = 2, ring = HistoryLayout.ring * 2
        var widths: [CGFloat] = []
        for i in items {
            let s = (model.facts[i.url] ?? .unknown).pixels
            widths.append(max(60, HistoryLayout.width(ratio: s.width / max(1, s.height), height: Self.height, room: 220)) + ring)
        }
        let total = widths.reduce(0, +) + gap * CGFloat(items.count - 1) + side * 2
        let width = min(max(total + 2, 440) + Self.margin * 2, area.width - 24).rounded()
        if width != panel.frame.width { resize(width) }
        let room = scroll.contentSize.width
        row.frame = CGRect(x: 0, y: 0, width: max(total, room), height: Self.rowHeight)
        // 몇 장 없을 때는 가운데에 모은다.
        var x = side + max(0, (room - total) / 2).rounded()
        for (i, w) in zip(items, widths) {
            let cell = cells[i.url] ?? HistoryCell(), f = cell.face, u = i.url
            f.frame = CGRect(x: x, y: 9, width: w, height: Self.height + ring + HistoryLayout.caption)
            x += w + gap
            f.caption = Self.ago(i.date); f.canTrash = false; f.floats = held; f.sent = sent.contains(u); f.active = foot.key
            cell.show(i, facts: model.facts[u] ?? .unknown, height: Self.height, scale: panel.backingScaleFactor, role: model.roles[u])
            guard cells[u] == nil else { continue }
            f.copy = { [weak self] in self?.copy([u]) }
            f.open = { [weak self] in self?.edit(u) }
            f.look = { [weak self] in self?.set { $0.only(u) }; self?.look() }
            f.more = { [weak self] b in
                guard let self else { return }
                if !self.pick.picked.contains(u) { self.set { $0.only(u) } }
                self.menu().popUp(positioning: nil, at: CGPoint(x: 0, y: b.bounds.height + 4), in: b)
            }
            cells[u] = cell; row.addSubview(f)
        }
        paint()
    }
    /// 놓은 자리나 바뀐 화면에 맞춰 제자리로 간다.
    private func settle() {
        guard !closed, mover != nil else { return }
        let c = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        if let s = NSScreen.screens.first(where: { $0.frame.contains(c) }) { area = s.visibleFrame }
        else if real, !NSScreen.screens.contains(where: { $0.frame.intersects(area) }), let s = NSScreen.main { area = s.visibleFrame }   // 모니터를 뽑은 경우
        if !away { mover.go(to: home, alpha: 1, response: 0.36, damping: 0.9, fade: 20) }
    }
    /// 아래줄을 잡고 옮긴다. 열어 둔 동안에만 된다.
    func grab(_ p: CGPoint, ended: Bool) {
        guard held, !closed, !away else { grip = nil; return }
        let f = panel.frame
        guard let g = grip else { if !ended { grip = CGPoint(x: p.x - f.minX, y: p.y - f.minY) }; return }
        let o = CGPoint(x: p.x - g.x, y: p.y - g.y)
        mover?.follow(o, alpha: 1)
        spot = CGPoint(x: o.x + f.width / 2, y: o.y)
        if ended { grip = nil; settle() }
    }
    func hold(_ on: Bool) {
        foot.held = on
        cells.values.forEach { $0.face.floats = on }
        if on { return }
        // 이미 다른 앱을 쓰고 있으면, 다시 눌러야 닫히는 일이 없게 앞으로 가져온다.
        if !panel.isKeyWindow { panel.makeKey() }
    }
    private func resize(_ width: CGFloat) {
        let old = panel.frame
        panel.setFrame(CGRect(x: old.midX - width / 2, y: old.minY, width: width, height: old.height), display: true)
        // 떠 있는 동안 새 캡처가 들어오면 늘어난 폭에 맞춰 다시 가운데로 간다.
        if mover != nil, !away { mover.follow(home, alpha: 1) }
    }

    func set(_ change: (inout ShelfPick) -> Void) {
        change(&pick); paint()
        if let u = pick.lead, let f = cells[u]?.face.frame { row.scrollToVisible(f.insetBy(dx: -40, dy: 0)) }
    }
    private func paint() {
        for (u, c) in cells { c.isSelected = pick.picked.contains(u) }
        if foot.count != pick.picked.count { foot.count = pick.picked.count }
    }
    func url(at p: CGPoint) -> URL? { cells.first { $0.value.face.frame.contains(p) }?.key }

    // MARK: 열고 닫기

    func open() {
        _ = real
        mover = CardMover(panel, at: below, alpha: 0)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.contentView)
        mover.go(to: home, alpha: 1, response: 0.36, damping: 0.88, fade: 20)
    }
    func close() {
        guard !closed else { return }
        closed = true
        if Self.current === self { Self.current = nil }
        watch = []
        panel.ignoresMouseEvents = true
        guard let mover, !away else { panel.close(); return }
        // 끝날 때까지 자신을 붙들어 둔다.
        mover.go(to: below, alpha: 0, response: 0.34, damping: 1, fade: 24) { self.panel.close() }
    }
    /// 할 일을 마친 뒤. 열어 두었으면 남는다.
    private func done() { if !held { close() } }
    func windowDidBecomeKey(_ n: Notification) { focus(true) }
    private func focus(_ on: Bool) {
        foot.key = on
        cells.values.forEach { $0.face.active = on }
    }
    /// 다른 곳을 누르면 닫는다. 끌고 있거나 크게 보는 동안은 남긴다.
    func windowDidResignKey(_ n: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed, !self.panel.isKeyWindow, !self.dragging, !PreviewWindow.isOpen else { return }
            if self.held { self.focus(false) } else { self.close() }
        }
    }

    // MARK: 끌어 놓기

    func beginDrag(_ e: NSEvent) {
        dragging = true
        row.beginDraggingSession(with: dragItems(), event: e, source: row)
    }
    func dragItems() -> [NSDraggingItem] {
        pick.list.compactMap { u in
            guard let c = cells[u] else { return nil }
            let item = NSDraggingItem(pasteboardWriter: u as NSURL)
            item.setDraggingFrame(row.convert(c.face.thumb.bounds, from: c.face.thumb), contents: c.draggingImageComponents.first?.contents)
            return item
        }
    }
    /// 선반 밖으로 나가면 비켜서, 화면 아래에 있는 입력 칸에도 놓을 수 있게 한다.
    func dragMoved(to p: CGPoint) {
        guard !away, !panel.frame.insetBy(dx: Self.margin, dy: Self.margin).contains(p) else { return }
        away = true
        panel.ignoresMouseEvents = true
        mover?.go(to: CGPoint(x: home.x, y: home.y - (held ? 24 : panel.frame.height)), alpha: 0, response: 0.4, damping: 1, fade: 20)
    }
    /// 놓았으면 닫고, 놓지 못했거나 ⌥를 누르고 놓았거나 열어 두었으면 다시 올라온다.
    func dragEnded(delivered: Bool, keep: Bool) {
        dragging = false
        if delivered, !keep, !held { close(); return }
        guard !closed else { return }
        if delivered { for u in pick.list { sent.insert(u); cells[u]?.face.sent = true } }
        // 놓은 앱에서 바로 이어 쓸 수 있게 키보드를 돌려준다. 이때 선반은 보이지 않는다.
        let back = delivered && held
        if back { panel.orderOut(nil); panel.orderFrontRegardless(); focus(false) }
        away = false
        panel.ignoresMouseEvents = false
        mover?.go(to: home, alpha: 1, response: 0.36, damping: 0.88, fade: 20)
        if !back { panel.makeKey() }
    }

    // MARK: 하는 일

    func copy(_ urls: [URL]) { guard !urls.isEmpty else { return }; copier(urls); done() }
    func edit(_ u: URL) { done(); opener(u) }
    func look() {
        guard let u = pick.lead ?? pick.list.first else { return }
        guard u.pathExtension == "png" else { NSWorkspace.shared.open(u); return }
        PreviewWindow.onClose = { [weak self] in if let self, !self.closed { self.panel.makeKey() } }
        PreviewWindow.toggle(u)
    }
    func menu() -> NSMenu {
        let m = NSMenu(), urls = pick.list
        guard let u = urls.first else { return m }
        m.addItem(RunItem(L("복사"), "doc.on.doc", key: "\r") { [weak self] in self?.copy(urls) })
        if urls.count == 1 {
            let still = u.pathExtension == "png", role = model.roles[u]
            m.addItem(RunItem(still ? L("크게 보기") : L("재생"), still ? "eye" : "play", key: " ") { [weak self] in self?.look() })
            m.addItem(RunItem(role == .film ? L("이어서 편집") : still || u.pathExtension == "mov" ? L("편집") : L("열기"), "pencil") { [weak self] in self?.edit(u) })
            RoleMenu.items(u, role, flat: { [weak self] in self?.done(); self?.flat($0) }, reveal: { [weak self] in self?.done(); self?.revealer($0) }).forEach(m.addItem)
            if still { m.addItem(RunItem(L("화면에 고정"), "pin") { [weak self] in self?.done(); PinWindow.show(u) }) }
        }
        m.addItem(.separator())
        m.addItem(RunItem(L("카드로 꺼내기"), "rectangle.stack.badge.plus") { [weak self] in self?.done(); urls.reversed().forEach { QuickAccess.shared.show($0) } })
        m.addItem(RunItem(L("Finder에서 보기"), "folder") { [weak self] in self?.done(); NSWorkspace.shared.activateFileViewerSelecting(urls) })
        return m
    }

    func key(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if f == .command {
            // 한글 입력 중에도 같은 자리의 키로 알아본다.
            let c = e.charactersIgnoringModifiers?.lowercased() ?? "", plain = !c.isEmpty && c.unicodeScalars.allSatisfy(\.isASCII)
            if plain ? c == "a" : e.keyCode == 0 { set { $0.all() } }
            else if plain ? c == "c" : e.keyCode == 8 { copy(pick.list) }
            else if plain ? c == "w" : e.keyCode == 13 { close() }
            else { return false }
            return true
        }
        guard f.isSubset(of: .shift) else { return false }
        let far = f == .shift
        switch e.keyCode {
        case 123: set { $0.move(-1, extending: far) }
        case 124: set { $0.move(1, extending: far) }
        case 115: set { $0.move(-Self.limit, extending: far) }
        case 119: set { $0.move(Self.limit, extending: far) }
        case 36, 76: copy(pick.list)
        case 49: look()
        case 53: close()
        default: return false
        }
        return true
    }
}

private final class ShelfView: NSView {
    weak var host: Shelf?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) { if host?.key(e) != true { super.keyDown(with: e) } }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.type == .keyDown, e.modifierFlags.contains(.command), host?.key(e) == true { return true }
        return super.performKeyEquivalent(with: e)
    }
}

/// 위아래로만 구르는 마우스 휠로도 옆으로 넘긴다.
private final class ShelfScroll: NSScrollView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false; hasHorizontalScroller = false; hasVerticalScroller = false
        horizontalScrollElasticity = .automatic; verticalScrollElasticity = .none
    }
    required init?(coder: NSCoder) { nil }
    override func scrollWheel(with e: NSEvent) {
        guard !e.hasPreciseScrollingDeltas, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX), let doc = documentView else { super.scrollWheel(with: e); return }
        let clip = contentView, most = max(0, doc.frame.width - clip.bounds.width)
        clip.scroll(to: CGPoint(x: min(max(clip.bounds.minX - e.scrollingDeltaY * 24, 0), most), y: 0))
        reflectScrolledClipView(clip)
    }
}

/// 누르고, 고르고, 끄는 일을 맡는 줄.
final class ShelfRow: NSView, NSDraggingSource {
    weak var host: Shelf?
    private var down: (event: NSEvent, url: URL)?, narrow = false
    override var isFlipped: Bool { true }

    override func mouseDown(with e: NSEvent) {
        guard let host, let u = host.url(at: convert(e.locationInWindow, from: nil)) else { down = nil; return }
        let f = e.modifierFlags
        narrow = false
        if f.contains(.shift) { host.set { $0.extend(to: u) } }
        else if f.contains(.command) { host.set { $0.toggle(u) } }
        else if !host.pick.picked.contains(u) { host.set { $0.only(u) } }
        else { narrow = true }   // 여럿 중 하나를 누르면, 끌지 않고 뗐을 때 하나만 남긴다.
        down = host.pick.picked.contains(u) ? (e, u) : nil
    }
    override func mouseDragged(with e: NSEvent) {
        guard let d = down else { return }
        let a = d.event.locationInWindow, b = e.locationInWindow
        guard hypot(b.x - a.x, b.y - a.y) > 4 else { return }
        down = nil
        host?.beginDrag(d.event)
    }
    override func mouseUp(with e: NSEvent) {
        guard let d = down else { return }
        down = nil
        if narrow { host?.set { $0.only(d.url) } }
        if e.clickCount == 2, e.modifierFlags.isDisjoint(with: [.shift, .command]) { host?.edit(d.url) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let host, let u = host.url(at: convert(e.locationInWindow, from: nil)) else { return nil }
        if !host.pick.picked.contains(u) { host.set { $0.only(u) } }
        return host.menu()
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for s: NSDraggingSession) -> Bool { true }
    func draggingSession(_ s: NSDraggingSession, movedTo p: NSPoint) { host?.dragMoved(to: p) }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        host?.dragEnded(delivered: operation != [], keep: NSEvent.modifierFlags.contains(.option))
    }
}

@MainActor final class ShelfFootModel: ObservableObject {
    @Published var count = 1
    @Published var held = false
    /// 키보드가 선반에 닿는지. 아니면 키 안내를 감춘다.
    @Published var key = true
}

/// 아래 한 줄. 왼쪽은 쓰는 법이나 고른 수, 오른쪽은 기록 창으로 가는 길과 열어 두기. 열어 두면 닫기 단추와 손잡이가 생긴다.
private struct ShelfFoot: View {
    @ObservedObject var model: ShelfFootModel
    let all: () -> Void, hold: () -> Void, close: () -> Void
    /// 끌어 옮기는 중이면 false, 놓으면 true.
    let move: (Bool) -> Void
    @LocalState private var over = false
    @LocalState private var overPin = false
    @LocalState private var overClose = false
    var body: some View {
        line.overlay(alignment: .bottom) {
            if model.held { Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4).padding(.bottom, 3).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { _ in move(false) }.onEnded { _ in move(true) }, including: model.held ? .all : .subviews)
        .animation(.easeOut(duration: 0.16), value: model.held)
    }
    private var line: some View {
        HStack(spacing: 14) {
            if model.held {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).background(.white.opacity(overClose ? 0.26 : 0.14), in: Circle()).contentShape(Circle()) }
                    .buttonStyle(.plain).onHover { overClose = $0 }.help("선반 닫기").accessibilityLabel("선반 닫기").padding(.leading, -8).padding(.trailing, -4)
            }
            if model.count > 1 { Text("\(model.count)개 선택").fontWeight(.semibold).monospacedDigit() }
            if model.key {
                hint("↩", L("복사"))
                if model.count == 1 { hint("Space", L("크게 보기")) }
            }
            if !model.key || !model.held { Text("끌어서 놓기").foregroundStyle(.white.opacity(0.62)) }
            Spacer(minLength: 0)
            Button(action: all) {
                HStack(spacing: 4) { Text("모두 보기"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(.white.opacity(over ? 0.18 : 0), in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel("캡처 기록 모두 보기").padding(.trailing, -8)
            pin
        }
        .font(.system(size: 12)).foregroundStyle(.white).lineLimit(1)
        .padding(.leading, 18).padding(.trailing, 10).padding(.bottom, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// 오른쪽 끝. 왼쪽 끝의 닫기 단추와 크기와 모양을 맞춘다.
    private var pin: some View {
        Button(action: hold) {
            Image(systemName: model.held ? "pin.fill" : "pin").font(.system(size: 10.5, weight: .bold)).frame(width: 22, height: 22)
                .background(model.held ? Color.accentColor : .white.opacity(overPin ? 0.26 : 0.14), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).onHover { overPin = $0 }.help(model.held ? "열어 두기 끄기" : "직접 닫을 때까지 열어 두기")
        .accessibilityLabel("열어 두기").accessibilityAddTraits(model.held ? .isSelected : [])
    }
    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 5).frame(minWidth: 20, minHeight: 18)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(what).foregroundStyle(.white.opacity(0.62))
        }
    }
}
