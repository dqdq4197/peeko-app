import AppKit
import Combine
import Quartz
import SwiftUI

/// Finder처럼 고르고 옮겨 다니는 격자.
final class HistoryGrid: NSCollectionView {
    weak var host: HistoryController?
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with e: NSEvent) {
        let p = indexPathForItem(at: convert(e.locationInWindow, from: nil))
        window?.makeFirstResponder(self)
        if let p, e.modifierFlags.contains(.shift) { host?.extend(to: p); return }
        // 고르지 않은 것을 누르면 바로 그것만 고르고, 여럿 중 하나를 누르면 끌지 않고 뗐을 때 하나만 남긴다.
        let plain = !e.modifierFlags.contains(.command)
        if let p, plain, !selectionIndexPaths.contains(p) { host?.select([p], scroll: false) }
        host?.dragged = false
        super.mouseDown(with: e)
        if let p, plain, host?.dragged == false, selectionIndexPaths != [p] { host?.select([p], scroll: false) }
        if let p, selectionIndexPaths.contains(p) { host?.anchor(p) }
        if let p, e.clickCount == 2 { host?.open([p]) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let p = indexPathForItem(at: convert(e.locationInWindow, from: nil))
        if let p, !selectionIndexPaths.contains(p) { host?.select([p]) }
        return host?.menu(empty: p == nil)
    }
    override func keyDown(with e: NSEvent) { if host?.key(e) != true { super.keyDown(with: e) } }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.type == .keyDown, host?.find(e) == true { return true }
        if window?.firstResponder === self, e.type == .keyDown, host?.command(e) == true { return true }
        return super.performKeyEquivalent(with: e)
    }
    override func selectAll(_ sender: Any?) { super.selectAll(sender); host?.selectionChanged() }
    override func magnify(with e: NSEvent) { if let host { host.resize(to: host.layout.height * (1 + e.magnification)) } }
    override func smartMagnify(with e: NSEvent) { host?.look() }
}

/// 눌렀을 때 할 일을 직접 들고 있는 메뉴 항목.
final class RunItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ symbol: String, key: String = "", _ mask: NSEvent.ModifierFlags = [], _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: key)
        keyEquivalentModifierMask = mask; target = self
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func go() { run() }
}

@MainActor
final class HistoryController: NSViewController, NSCollectionViewDelegate, NSToolbarDelegate, NSSearchFieldDelegate, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    let model: HistoryModel, grid = HistoryGrid(), layout = HistoryLayout()
    private let scroll = NSScrollView(), defaults: UserDefaults
    private var source: NSCollectionViewDiffableDataSource<String, URL>!
    private var items: [URL: HistoryItem] = [:], order: [URL] = [], watch: Set<AnyCancellable> = [], first = true
    private var start: IndexPath?, lead: IndexPath?
    fileprivate(set) var dragged = false
    /// 지운 뒤에 이어서 고를 것.
    private var next: URL?
    private let bar = SelectionBarModel()
    private(set) var barView: NSView!
    private var barBottom: NSLayoutConstraint!, empty: NSHostingView<HistoryEmpty>!
    private let kinds = NSSegmentedControl(labels: HistoryModel.Kind.allCases.map(\.name), trackingMode: .selectOne, target: nil, action: nil)
    let slider = NSSlider(value: Double(HistoryLayout.normal), minValue: Double(HistoryLayout.heights.lowerBound), maxValue: Double(HistoryLayout.heights.upperBound), target: nil, action: nil)

    init(model: HistoryModel, defaults: UserDefaults = .standard) { self.model = model; self.defaults = defaults; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        grid.host = self
        grid.collectionViewLayout = layout
        grid.isSelectable = true; grid.allowsMultipleSelection = true; grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]; grid.delegate = self
        grid.register(HistoryCell.self, forItemWithIdentifier: HistoryCell.id)
        grid.register(HistoryHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: HistoryHeader.id)
        grid.setDraggingSourceOperationMask(.copy, forLocal: false); grid.setDraggingSourceOperationMask([], forLocal: true)
        grid.setAccessibilityLabel(L("캡처 기록"))
        let saved = defaults.double(forKey: Pref.historySize)
        if saved > 0 { layout.height = min(max(CGFloat(saved), HistoryLayout.heights.lowerBound), HistoryLayout.heights.upperBound) }
        layout.ratio = { [weak self] p in
            guard let self, let u = self.source.itemIdentifier(for: p) else { return 1.6 }
            let s = self.facts(u).pixels
            return s.width / max(1, s.height)
        }
        source = NSCollectionViewDiffableDataSource(collectionView: grid) { [weak self] v, p, url in
            let cell = v.makeItem(withIdentifier: HistoryCell.id, for: p) as! HistoryCell
            self?.fill(cell, url)
            return cell
        }
        source.supplementaryViewProvider = { [weak self] v, kind, p in
            let h = v.makeSupplementaryView(ofKind: kind, withIdentifier: HistoryHeader.id, for: p) as! HistoryHeader
            if let s = self?.source.snapshot(), s.sectionIdentifiers.indices.contains(p.section) { let t = s.sectionIdentifiers[p.section]; h.show(t, s.numberOfItems(inSection: t)) }
            return h
        }
        scroll.documentView = grid; scroll.hasVerticalScroller = true; scroll.drawsBackground = true; scroll.backgroundColor = .windowBackgroundColor
        empty = NSHostingView(rootView: HistoryEmpty(all: true))
        barView = NSHostingView(rootView: SelectionBar(model: bar, copy: { [weak self] in self?.copySelected() }, card: { [weak self] in self?.toCards() },
                                                       share: { [weak self] in if let self { self.share(from: self.barView) } }, trash: { [weak self] in self?.trashSelected() }))
        for v in [scroll, empty!, barView!] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        barBottom = barView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: 0)
        NSLayoutConstraint.activate([scroll.topAnchor.constraint(equalTo: root.topAnchor), scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                                     scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     empty.centerXAnchor.constraint(equalTo: root.centerXAnchor), empty.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                                     barView.centerXAnchor.constraint(equalTo: root.centerXAnchor), barBottom])
        barView.alphaValue = 0; barView.isHidden = true; empty.isHidden = true
        root.addSubview(Desks.Anchor(desk))
        view = root
        kinds.selectedSegment = 0; kinds.target = self; kinds.action = #selector(pickKind); kinds.setAccessibilityLabel(L("종류"))
        slider.doubleValue = Double(layout.height); slider.target = self; slider.action = #selector(slide); slider.controlSize = .small; slider.setAccessibilityLabel(L("썸네일 크기"))
        model.$items.combineLatest(model.$kind).dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &watch)
        model.$roles.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &watch)
        model.$facts.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.layout.invalidateLayout(); self?.refresh() }.store(in: &watch)
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: n).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &watch)
        }
        model.$query.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &watch)
        model.$items.receive(on: DispatchQueue.main).sink { [weak self] i in if let self { self.model.text.sync(i, read: self.view.window != nil) } }.store(in: &watch)
        // 읽는 대로 결과에 더하되, 너무 자주 다시 그리지 않는다.
        model.text.$left.dropFirst().throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in
            guard let self, !self.model.query.isEmpty else { return }
            self.update()
        }.store(in: &watch)
        update()
    }
    override func viewDidAppear() { super.viewDidAppear(); view.window?.makeFirstResponder(grid); model.text.sync(model.items) }
    override func viewWillDisappear() { super.viewWillDisappear(); model.text.stop() }

    // MARK: 내용

    func facts(_ u: URL) -> HistoryFacts { model.facts[u] ?? .unknown }
    private var active: Bool { view.window?.isKeyWindow != false || looking }
    private func fill(_ cell: HistoryCell, _ url: URL) {
        guard let item = items[url] else { return }
        let f = cell.face
        cell.show(item, facts: facts(url), height: layout.height, scale: view.window?.backingScaleFactor ?? 2,
                  marks: model.query.isEmpty ? [] : model.text.boxes(url, model.query), role: model.roles[url])
        f.active = active
        f.copy = { [weak self] in self?.copy([url]) }
        f.open = { [weak self] in self?.open(url) }
        f.look = { [weak self] in self?.pick(url); self?.look() }
        f.trash = { [weak self] in self?.pick(url); self?.trashSelected() }
        f.more = { [weak self] b in
            guard let self else { return }
            if !self.selected.contains(url) { self.pick(url) }
            self.menu(empty: false).popUp(positioning: nil, at: CGPoint(x: 0, y: b.bounds.height + 4), in: b)
        }
    }
    func refresh() {
        for case let c as HistoryCell in grid.visibleItems() { if let p = grid.indexPath(for: c), let u = source.itemIdentifier(for: p) { fill(c, u) } }
    }
    func update() {
        let sections = model.sections(), old = items, keep = selected
        items = Dictionary(uniqueKeysWithValues: model.items.map { ($0.url, $0) })
        order = sections.flatMap { $0.items.map(\.url) }
        var s = NSDiffableDataSourceSnapshot<String, URL>()
        for x in sections { s.appendSections([x.title]); s.appendItems(x.items.map(\.url), toSection: x.title) }
        let had = Set(source.snapshot().itemIdentifiers)
        s.reloadItems(order.filter { had.contains($0) && old[$0] != nil && old[$0] != items[$0] })
        let calm = first || view.window?.isVisible != true || Motion.still
        first = false
        source.apply(s, animatingDifferences: !calm)
        // 남아 있는 날짜 줄의 개수도 고친다.
        for p in grid.indexPathsForVisibleSupplementaryElements(ofKind: NSCollectionView.elementKindSectionHeader) where sections.indices.contains(p.section) {
            (grid.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader, at: p) as? HistoryHeader)?.show(sections[p.section].title, sections[p.section].items.count)
        }
        var now = keep.filter(order.contains)
        if now.isEmpty, let n = next, order.contains(n) { now = [n] }
        if !keep.contains(where: { items[$0] != nil && !order.contains($0) }) || now.isEmpty { next = nil }
        select(now.compactMap(source.indexPath), scroll: false)
        let q = model.query, reading = model.text.left > 0
        empty.rootView = HistoryEmpty(all: model.items.isEmpty, query: q.raw, reading: reading); empty.isHidden = !order.isEmpty
        view.window?.subtitle = q.isEmpty ? "" : L("\(order.count)개 찾음") + (reading ? L(", 글자 읽는 중 \(model.text.total - model.text.left)/\(model.text.total)") : "")
        refresh()
    }

    // MARK: 고르기

    var selected: [URL] { grid.selectionIndexPaths.sorted().compactMap(source.itemIdentifier) }
    private func pick(_ u: URL) { if let p = source.indexPath(for: u) { select([p]) } }
    /// 거르거나 찾던 것을 풀고 골라 보여 준다. 여기에 없는 것이면 아무것도 하지 않는다.
    @discardableResult func reveal(_ urls: [URL]) -> Bool {
        let paths = Set(urls.map(\.path)), held = model.items.map(\.url).filter { paths.contains($0.path) }
        guard !held.isEmpty else { return false }
        if !model.query.isEmpty { endSearch() }
        if model.kind != .all { pick(HistoryModel.Kind.all) }
        update(); select(held.compactMap(source.indexPath).sorted())
        return true
    }
    func anchor(_ p: IndexPath) { start = p; lead = p }
    func select(_ list: [IndexPath], scroll: Bool = true) {
        grid.selectionIndexPaths = Set(list)
        if list.count == 1 { anchor(list[0]) } else if list.isEmpty { start = nil; lead = nil }
        if scroll, let p = list.first { reveal(p) }
        selectionChanged()
    }
    /// ⇧: 처음 고른 것부터 여기까지.
    func extend(to p: IndexPath) {
        guard let a = start.flatMap(source.itemIdentifier).flatMap(order.firstIndex), let b = source.itemIdentifier(for: p).flatMap(order.firstIndex) else { select([p]); return }
        let from = start
        select(order[min(a, b)...max(a, b)].compactMap(source.indexPath), scroll: false)
        start = from; lead = p; reveal(p)
    }
    private func reveal(_ p: IndexPath) {
        guard let f = layout.layoutAttributesForItem(at: p)?.frame else { return }
        // 맨 윗줄로 가면 날짜도 보이고, 아래 막대에 가리지 않게 한다.
        grid.scrollToVisible(CGRect(x: 0, y: f.minY - HistoryLayout.header - 12, width: 1, height: f.height + HistoryLayout.header + (selected.count > 1 ? HistoryLayout.bottom : 24)))
    }
    func collectionView(_ v: NSCollectionView, didSelectItemsAt p: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ v: NSCollectionView, didDeselectItemsAt p: Set<IndexPath>) { selectionChanged() }
    func selectionChanged() {
        let n = grid.selectionIndexPaths.count, on = n > 1
        if on { bar.count = n }
        if looking { QLPreviewPanel.shared().reloadData() }
        guard on != (barBottom.constant < 0) else { return }
        barBottom.constant = on ? -18 : 0
        if on { barView.isHidden = false }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = Motion.duration(on ? 0.26 : 0.16); c.timingFunction = on ? Motion.smooth : Motion.leave; c.allowsImplicitAnimation = true
            barView.animator().alphaValue = on ? 1 : 0
            view.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in MainActor.assumeIsolated { if let self, self.barBottom.constant == 0 { self.barView.isHidden = true } } })
    }

    // MARK: 키보드

    func key(_ e: NSEvent) -> Bool {
        let shift = e.modifierFlags.contains(.shift)
        guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch e.keyCode {
        case 123: move(by: -1, shift)
        case 124: move(by: 1, shift)
        case 125, 126:
            guard let l = lead, grid.selectionIndexPaths.contains(l) else { move(by: 0, false); return true }
            if let p = layout.vertical(from: l, down: e.keyCode == 125) { go(p, shift) }
        case 49: look()
        case 36, 76: open(grid.selectionIndexPaths.sorted())
        case 51, 117: trashSelected()
        case 53:
            if !selected.isEmpty { select([]) } else if !model.query.isEmpty { endSearch() } else { return false }
        default: return false
        }
        return true
    }
    private func move(by d: Int, _ shift: Bool) {
        guard let l = lead, grid.selectionIndexPaths.contains(l), let i = source.itemIdentifier(for: l).flatMap(order.firstIndex) else {
            if let f = order.first.flatMap(source.indexPath) { select([f]) }
            return
        }
        if order.indices.contains(i + d), let p = source.indexPath(for: order[i + d]) { go(p, shift) }
    }
    private func go(_ p: IndexPath, _ shift: Bool) { if shift { extend(to: p) } else { select([p]) } }

    func command(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        // 한글 입력 중에도 같은 자리의 키로 알아본다.
        let c = e.charactersIgnoringModifiers?.lowercased() ?? "", ascii = c.unicodeScalars.allSatisfy(\.isASCII)
        func hit(_ s: String, _ code: UInt16) -> Bool { ascii ? c == s : e.keyCode == code }
        if hit("c", 8) { copySelected() }
        else if hit("z", 6) { undo() }
        else if hit("=", 24) || c == "+" { resize(to: layout.height * 1.2) }
        else if hit("-", 27) { resize(to: layout.height / 1.2) }
        else if e.keyCode == 51 { trashSelected() }
        else { return false }
        return true
    }

    // MARK: 하는 일

    func open(_ list: [IndexPath]) { list.compactMap(source.itemIdentifier).forEach(open) }
    private func open(_ u: URL) {
        guard let i = items[u] else { return }
        if looking { QLPreviewPanel.shared().orderOut(nil) }
        if i.isImage { AnnotateWindow.open(u) } else if i.isMovie { MovieEditor.open(u, flat: false) } else { NSWorkspace.shared.open(u) }
    }
    private func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Library.copyToPasteboard(urls); HUD.show(urls.count == 1 ? L("복사했습니다") : L("\(urls.count)개를 복사했습니다"))
    }
    func copySelected() { copy(selected) }
    private var desk: Desk {
        Desk(fieldUndo: true, can: { [weak self] a in
            guard let self else { return false }
            switch a {
            case .copy: return !self.selected.isEmpty
            case .undo: return !self.model.trashed.isEmpty
            case .larger, .smaller: return true
            default: return false
            }
        }, run: { [weak self] a in
            guard let self else { return }
            switch a {
            case .copy: self.copySelected()
            case .undo: self.undo()
            case .larger: self.resize(to: self.layout.height * 1.2)
            case .smaller: self.resize(to: self.layout.height / 1.2)
            default: break
            }
        })
    }
    /// 카드는 한 번에 보이는 수가 정해져 있어 최근 것이 앞에 오도록 거꾸로 꺼낸다.
    private func toCards() { selected.reversed().forEach { QuickAccess.shared.show($0) } }
    private func share(from v: NSView) { NSSharingServicePicker(items: selected).show(relativeTo: v.bounds, of: v, preferredEdge: .minY) }
    func trashSelected() {
        let gone = selected
        guard !gone.isEmpty else { return }
        if gone.count == 1, let i = order.firstIndex(of: gone[0]) { next = order.indices.contains(i + 1) ? order[i + 1] : i > 0 ? order[i - 1] : nil }
        model.trash(gone.compactMap { items[$0] })
    }
    func undo() {
        let back = model.restore()
        guard !back.isEmpty else { return }
        update(); select(back.compactMap(source.indexPath).sorted())
    }

    func menu(empty: Bool) -> NSMenu {
        let m = NSMenu(), urls = selected
        guard !empty, let u = urls.first, let i = items[u] else {
            m.addItem(RunItem(L("모두 선택"), "checkmark.circle", key: "a", .command) { [weak self] in self?.grid.selectAll(nil) })
            m.addItem(RunItem(L("Finder에서 폴더 열기"), "folder") { NSWorkspace.shared.open(Library.folder) })
            return m
        }
        m.addItem(RunItem(L("크게 보기"), "eye", key: " ") { [weak self] in self?.look() })
        if urls.count == 1 {
            let role = model.roles[u]
            m.addItem(RunItem(role == .film ? L("이어서 편집") : i.opens, i.isImage || i.isMovie ? "pencil" : "arrow.up.forward.app", key: "\r") { [weak self] in self?.open(u) })
            RoleMenu.items(u, role, flat: { MovieEditor.open($0, flat: true) }, reveal: { [weak self] in if self?.reveal($0) != true { HistoryWindow.reveal($0) } }).forEach(m.addItem)
            if i.isMovie { m.addItem(RunItem(L("재생"), "play") { NSWorkspace.shared.open(u) }) }
            if i.isImage { m.addItem(RunItem(L("화면에 고정"), "pin") { PinWindow.show(u) }) }
        }
        m.addItem(.separator())
        m.addItem(RunItem(L("복사"), "doc.on.doc", key: "c", .command) { [weak self] in self?.copySelected() })
        m.addItem(RunItem(L("카드로 꺼내기"), "rectangle.stack.badge.plus") { [weak self] in self?.toCards() })
        let share = NSSharingServicePicker(items: urls).standardShareMenuItem
        share.title = L("공유"); m.addItem(share)
        m.addItem(RunItem(L("Finder에서 보기"), "folder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
        m.addItem(.separator())
        m.addItem(RunItem(urls.count == 1 ? L("휴지통으로 옮기기") : L("\(urls.count)개를 휴지통으로 옮기기"), "trash", key: "\u{8}", .command) { [weak self] in self?.trashSelected() })
        return m
    }
    func collectionView(_ v: NSCollectionView, pasteboardWriterForItemAt p: IndexPath) -> NSPasteboardWriting? { source.itemIdentifier(for: p) as NSURL? }

    func collectionView(_ v: NSCollectionView, draggingSession: NSDraggingSession, willBeginAt: NSPoint, forItemsAt: Set<IndexPath>) { dragged = true }

    // MARK: 찾기

    let search = NSSearchToolbarItem(itemIdentifier: .init("search"))
    /// ⌘F
    func find(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, e.charactersIgnoringModifiers?.lowercased() == "f" || e.keyCode == 3 else { return false }
        search.beginSearchInteraction(); return true
    }
    func controlTextDidChange(_ n: Notification) {
        let f = search.searchField, typing = (f.currentEditor() as? NSTextView)?.hasMarkedText() == true
        model.query = TextQuery(f.stringValue, typing: typing)
    }
    func controlTextDidEndEditing(_ n: Notification) { model.query = TextQuery(search.searchField.stringValue) }
    func searchFieldDidEndSearching(_ f: NSSearchField) { model.query = TextQuery(f.stringValue) }
    /// Return이나 ↓로 결과로 내려가고, esc로 찾기를 끝낸다.
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:)):
            guard !order.isEmpty else { return true }
            view.window?.makeFirstResponder(grid)
            if selected.isEmpty { move(by: 0, false) }
        case #selector(NSResponder.cancelOperation(_:)): endSearch()
        default: return false
        }
        return true
    }
    func endSearch() {
        search.searchField.stringValue = ""; model.query = TextQuery("")
        search.endSearchInteraction(); view.window?.makeFirstResponder(grid)
    }

    // MARK: 크기와 도구 막대

    /// 보고 있던 캡처가 제자리에 남도록 크기를 바꾼다.
    func resize(to h: CGFloat) {
        let h = min(max(h, HistoryLayout.heights.lowerBound), HistoryLayout.heights.upperBound), box = grid.visibleRect
        guard h != layout.height else { return }
        let shown = grid.indexPathsForVisibleItems().compactMap { layout.layoutAttributesForItem(at: $0) }.filter { $0.frame.intersects(box) }
        let hold = shown.first { grid.selectionIndexPaths.contains($0.indexPath!) } ?? shown.min { abs($0.frame.midY - box.midY) < abs($1.frame.midY - box.midY) }
        let offset = hold.map { $0.frame.midY - box.minY }
        layout.height = h; slider.doubleValue = Double(h); defaults.set(Double(h), forKey: Pref.historySize)
        grid.layoutSubtreeIfNeeded()
        if box.minY > 1, let p = hold?.indexPath, let offset, let f = layout.layoutAttributesForItem(at: p)?.frame {
            let top = max(0, min(f.midY - offset, layout.collectionViewContentSize.height - box.height))
            scroll.contentView.scroll(to: CGPoint(x: 0, y: top)); scroll.reflectScrolledClipView(scroll.contentView)
        }
        refresh()
    }
    @objc private func slide() { resize(to: CGFloat(slider.doubleValue)) }
    @objc private func pickKind() { pick(HistoryModel.Kind.allCases[max(0, kinds.selectedSegment)]) }
    func pick(_ k: HistoryModel.Kind) {
        model.kind = k; kinds.selectedSegment = HistoryModel.Kind.allCases.firstIndex(of: k) ?? 0
        for i in kindMenu.items { i.state = i.title == k.name ? .on : .off }
        view.window?.makeFirstResponder(grid)
    }
    /// 창이 좁아 도구 막대의 » 안으로 들어갔을 때 쓰는 메뉴.
    let kindMenu = NSMenu()
    private func folded(_ title: String, _ menu: NSMenu) -> NSMenuItem { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = menu; return i }

    private static let kindID = NSToolbarItem.Identifier("kind"), sizeID = NSToolbarItem.Identifier("size")
    func makeToolbar() -> NSToolbar {
        let t = NSToolbar(identifier: "history"); t.delegate = self; t.displayMode = .iconOnly; t.allowsUserCustomization = false
        return t
    }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.kindID, Self.sizeID, search.itemIdentifier] }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == search.itemIdentifier {
            search.searchField.placeholderString = L("그림 속 글자 검색"); search.searchField.delegate = self
            search.preferredWidthForSearchField = 170; search.label = L("검색"); search.resignsFirstResponderWithCancel = true
            return search
        }
        let i = NSToolbarItem(itemIdentifier: id)
        if id == Self.kindID { 
            i.label = L("종류"); i.view = kinds; i.visibilityPriority = .high
            kindMenu.items = HistoryModel.Kind.allCases.map { k in RunItem(k.name, "") { [weak self] in self?.pick(k) } }
            kindMenu.items.first?.state = .on
            i.menuFormRepresentation = folded(L("종류"), kindMenu)
            return i
        }
        guard id == Self.sizeID else { return nil }
        func icon(_ size: CGFloat) -> NSImageView {
            let v = NSImageView(image: NSImage(systemSymbolName: "photo", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: size, weight: .regular))!)
            v.contentTintColor = .secondaryLabelColor; return v
        }
        slider.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let s = NSStackView(views: [icon(9), slider, icon(13)]); s.spacing = 6; s.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        i.label = L("썸네일 크기"); i.toolTip = L("썸네일 크기"); i.view = s; i.visibilityPriority = .low
        let m = NSMenu()
        m.items = [RunItem(L("크게"), "plus.magnifyingglass") { [weak self] in if let self { self.resize(to: self.layout.height * 1.2) } },
                   RunItem(L("작게"), "minus.magnifyingglass") { [weak self] in if let self { self.resize(to: self.layout.height / 1.2) } }]
        i.menuFormRepresentation = folded(L("썸네일 크기"), m)
        return i
    }

    // MARK: 크게 보기

    var looking: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible && QLPreviewPanel.shared().dataSource === self }
    func look() {
        if looking { QLPreviewPanel.shared().orderOut(nil); return }
        if selected.isEmpty { move(by: 0, false) }
        guard !selected.isEmpty else { return }
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self; refresh() }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil; refresh() }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selected.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! { let s = selected; return s.indices.contains(i) ? s[i] as NSURL : nil }
    /// 하나만 보고 있을 때는 방향키로 격자를 옮겨 다닌다.
    func previewPanel(_ panel: QLPreviewPanel!, handle e: NSEvent!) -> Bool {
        guard e.type == .keyDown else { return false }
        if e.modifierFlags.contains(.command) { return command(e) }
        switch e.keyCode {
        case 123, 124, 125, 126: return selected.count == 1 && key(e)
        case 36, 76, 51, 117: return key(e)
        default: return false
        }
    }
    private func cell(_ item: QLPreviewItem?) -> HistoryCell? {
        guard let u = item?.previewItemURL, let p = source.indexPath(for: u), let c = grid.item(at: p) as? HistoryCell, grid.visibleRect.intersects(c.view.frame) else { return nil }
        return c
    }
    /// 썸네일 자리에서 커지고, 닫으면 제자리로 돌아간다.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let t = cell(item)?.face.thumb, let w = t.window else { return .zero }
        return w.convertToScreen(t.convert(t.bounds, to: nil))
    }
    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! { cell(item)?.face.picture }
}

final class SelectionBarModel: ObservableObject { @Published var count = 2 }

/// 두 개 이상 고르면 아래에서 올라오는 막대.
struct SelectionBar: View {
    @ObservedObject var model: SelectionBarModel
    let copy: () -> Void, card: () -> Void, share: () -> Void, trash: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Text("\(model.count)개 선택됨").font(.system(size: 13, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).padding(.trailing, 8)
            Divider().frame(height: 18).padding(.trailing, 4)
            button(L("복사"), "doc.on.doc", copy); button(L("카드로 꺼내기"), "rectangle.stack.badge.plus", card)
            button(L("공유"), "square.and.arrow.up", share); button(L("휴지통"), "trash", trash)
        }
        .padding(.leading, 18).padding(.trailing, 10).frame(height: 44)
        .modifier(FloatingSurface(radius: 22)).fixedSize().padding(12)
        .animation(.snappy(duration: 0.2), value: model.count)
    }
    private func button(_ name: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(name, systemImage: symbol).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle()) }
            .buttonStyle(BarPress())
    }
    private struct BarPress: ButtonStyle {
        @LocalState private var over = false
        func makeBody(configuration c: Configuration) -> some View {
            c.label.background(.white.opacity(c.isPressed ? 0.24 : over ? 0.13 : 0), in: Capsule()).onHover { over = $0 }
        }
    }
}

struct HistoryEmpty: View {
    let all: Bool
    var query = "", reading = false
    var body: some View {
        if all { ContentUnavailableView("아직 캡처한 것이 없습니다", systemImage: "photo.on.rectangle.angled", description: Text("캡처하거나 녹화하면 여기에 모입니다")) }
        else if !query.isEmpty {
            ContentUnavailableView(reading ? "찾는 중입니다" : "‘\(query)’ 검색 결과 없음", systemImage: reading ? "text.viewfinder" : "magnifyingglass",
                                   description: Text(reading ? "그림 속 글자를 읽고 있습니다. 찾으면 바로 나타납니다" : "그림 속 글자와 파일 이름에서 찾았습니다"))
        }
        else { ContentUnavailableView("이 종류의 캡처가 없습니다", systemImage: "line.3.horizontal.decrease.circle") }
    }
}
