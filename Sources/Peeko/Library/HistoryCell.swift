import AppKit

/// 썸네일 한 칸. 고르면 테두리가 생기고, 마우스를 올리면 바로 쓰는 단추가 나온다.
final class HistoryCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("HistoryCell")
    private var task: Task<Void, Never>?
    private var showing = ""
    var face: HistoryCellView { view as! HistoryCellView }

    override func loadView() { view = HistoryCellView() }
    override var isSelected: Bool { didSet { face.selected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { face.lit = highlightState == .forSelection } }
    override func prepareForReuse() { super.prepareForReuse(); task?.cancel(); showing = ""; face.reset() }

    func show(_ item: HistoryItem, facts: HistoryFacts, height: CGFloat, scale: CGFloat, marks: [CGRect] = [], role: Role? = nil) {
        face.role = role
        face.marks = marks
        face.show(item, facts: facts)
        let aspect = facts.pixels.width / max(1, facts.pixels.height)
        let side = Thumbnails.size(for: max(height, min(height * 2.6, height * aspect)) * scale), key = "\(item.url.path)|\(item.changed)|\(side)"
        guard key != showing else { return }
        showing = key; task?.cancel()
        if let hit = Thumbnails.ready(item.url, version: item.changed, side: side) { face.picture = hit; return }
        task = Task { [weak self] in
            let image = await Thumbnails.load(item.url, version: item.changed, side: side)
            if !Task.isCancelled, let image { self?.face.picture = image }
        }
    }
    /// 끌 때는 테두리와 글자 없이 그림만 따라온다.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let c = NSDraggingImageComponent(key: .icon), t = face.thumb
        guard let rep = t.bitmapImageRepForCachingDisplay(in: t.bounds) else { return super.draggingImageComponents }
        t.cacheDisplay(in: t.bounds, to: rep)
        let image = NSImage(size: t.bounds.size); image.addRepresentation(rep)
        c.contents = image; c.frame = t.frame
        return [c]
    }
}

final class HistoryCellView: NSView {
    let thumb = NSView()
    private let ring = CALayer(), pill = CALayer(), label = NSTextField(labelWithString: ""), badge = NSTextField(labelWithString: ""), badgeBack = NSView(), buttons = NSStackView()
    private var pixels = CGSize.zero, tracking: NSTrackingArea?
    var selected = false { didSet { if selected != oldValue { needsDisplay = true; describe() } } }
    /// 끌어서 고르는 동안 미리 보이는 상태.
    var lit = false { didSet { if lit != oldValue { needsDisplay = true } } }
    /// 다른 창을 쓰는 동안에는 테두리를 회색으로 둔다.
    var active = true { didSet { if active != oldValue { needsDisplay = true } } }
    private(set) var hovering = false
    /// 찾은 글자가 있는 줄. 그림 위에 형광펜처럼 칠한다.
    var marks: [CGRect] = [] { didSet { if marks != oldValue { paint() } } }
    private let ink = CALayer()
    /// 이미 끌어다 놓은 것에 붙이는 체크.
    var sent = false { didSet { if sent != oldValue { tick.isHidden = !sent; describe() } } }
    private let tick = NSImageView()
    /// 다른 앱을 쓰는 중에도 첫 클릭부터 듣고 단추를 보인다.
    var floats = false { didSet { if floats != oldValue { updateTrackingAreas() } } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { floats }
    var picture: NSImage? { didSet { needsLayout = true; thumb.layer?.contents = picture; fit() } }
    var copy: () -> Void = {}, open: () -> Void = {}, more: (NSView) -> Void = { _ in }, trash: () -> Void = {}, look: () -> Void = {}
    private var name = "", item: HistoryItem?
    /// 완성본인지, 완성본이 있는 원본인지. 시각 옆에 적는다.
    var role: Role? { didSet { if role != oldValue { chip.stringValue = role?.name ?? ""; chip.sizeToFit(); describe(); needsLayout = true; needsDisplay = true } } }
    private var named: Role?
    private let chip = NSTextField(labelWithString: ""), chipBack = CALayer()
    /// 좁은 칸에서는 꼬리표가 옆 칸을 덮으므로 감춘다. 이름은 마우스를 올리면 나온다.
    var chipShown: Bool { role != nil && label.frame.width + 8 + chip.frame.width + 12 <= bounds.width }
    /// 시각 대신 보여 줄 말.
    var caption: String?
    var canTrash = true

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(ring); layer?.addSublayer(pill)
        ring.cornerRadius = 12; ring.cornerCurve = .continuous; ring.borderWidth = 3
        pill.cornerRadius = 4
        chipBack.cornerRadius = 4; chipBack.cornerCurve = .continuous; layer?.addSublayer(chipBack)
        chip.font = .systemFont(ofSize: 10, weight: .semibold)
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 8; thumb.layer?.cornerCurve = .continuous; thumb.layer?.masksToBounds = true; thumb.layer?.borderWidth = 1
        thumb.layer?.addSublayer(ink)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold); badge.textColor = .white
        badgeBack.wantsLayer = true; badgeBack.layer?.cornerRadius = 9; badgeBack.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        badgeBack.addSubview(badge)
        buttons.frame.size = CGSize(width: 90, height: 24); buttons.spacing = 5; buttons.alphaValue = 0; buttons.isHidden = true
        tick.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        tick.contentTintColor = .white; tick.wantsLayer = true; tick.isHidden = true
        tick.layer?.cornerRadius = 9; tick.layer?.backgroundColor = NSColor.systemGreen.cgColor
        for v in [thumb, label, chip, badgeBack, tick, buttons] { addSubview(v) }
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    /// 그림이 실제로 그려진 자리.
    private var shown: CGRect {
        let b = thumb.bounds, w = max(1, pixels.width), h = max(1, pixels.height), k = w < b.width && h < b.height ? 1 : min(b.width / w, b.height / h)
        return CGRect(x: b.midX - w * k / 2, y: b.midY - h * k / 2, width: w * k, height: h * k)
    }
    private func paint() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ink.frame = thumb.bounds
        ink.sublayers?.forEach { $0.removeFromSuperlayer() }
        let r = shown, flip = thumb.layer?.contentsAreFlipped() == true
        for m in marks {
            let l = CALayer(), h = max(5, m.height * r.height), y = r.minY + (flip ? 1 - m.midY : m.midY) * r.height
            l.frame = CGRect(x: r.minX + m.minX * r.width, y: y - h / 2, width: max(8, m.width * r.width), height: h).insetBy(dx: -2, dy: -1.5)
            l.cornerRadius = 2.5; l.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.42).cgColor
            l.borderWidth = 1; l.borderColor = NSColor.systemOrange.withAlphaComponent(0.85).cgColor
            ink.addSublayer(l)
        }
        CATransaction.commit()
    }

    func reset() { marks = []; picture = nil; hover(false, animated: false); lit = false; toolTip = nil }

    func show(_ item: HistoryItem, facts: HistoryFacts) {
        self.item = item; pixels = facts.pixels
        name = caption ?? item.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .words))
        label.stringValue = name; label.sizeToFit()
        badge.stringValue = item.isImage ? "" : item.isMovie ? "▶ " + (facts.length ?? "") : "GIF"
        badge.sizeToFit(); badgeBack.isHidden = item.isImage
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file)
        toolTip = "\(item.url.lastPathComponent)\n\(Int(pixels.width)) × \(Int(pixels.height)), \(size)" + (role.map { "\n\($0.note)" } ?? "")
        if buttons.arrangedSubviews.isEmpty || buttons.arrangedSubviews.count != (item.isImage || item.isMovie ? 3 : 2) || named != role {
            named = role
            buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
            buttons.addArrangedSubview(RoundButton("doc.on.doc", L("복사")) { [weak self] _ in self?.copy() })
            if item.isImage || item.isMovie { buttons.addArrangedSubview(RoundButton("pencil", role == .film ? L("이어서 편집") : L("편집")) { [weak self] _ in self?.open() }) }
            buttons.addArrangedSubview(RoundButton("ellipsis", L("더 보기")) { [weak self] b in self?.more(b) })
        }
        let actions: [NSAccessibilityCustomAction] = [.init(name: L("크게 보기")) { [weak self] in self?.look(); return true }, .init(name: role == .film ? L("이어서 편집") : item.opens) { [weak self] in self?.open(); return true },
                                       .init(name: L("복사")) { [weak self] in self?.copy(); return true }, .init(name: L("휴지통으로 옮기기")) { [weak self] in self?.trash(); return true }]
        setAccessibilityCustomActions(canTrash ? actions : Array(actions.dropLast()))
        describe(); needsLayout = true; needsDisplay = true
    }
    private func describe() {
        guard let item else { return }
        setAccessibilityLabel("\(item.isImage ? L("이미지") : item.isMovie ? L("동영상") : "GIF"), \(name)\(role.map { ", " + $0.name } ?? "")\(selected ? L(", 선택됨") : "")\(sent ? L(", 끌어다 놓음") : "")")
    }
    override func accessibilityPerformPress() -> Bool { look(); return true }

    /// 작은 캡처는 억지로 키우지 않고 가운데에 둔다.
    private func fit() {
        guard let l = thumb.layer else { return }
        l.contentsGravity = pixels.width < thumb.bounds.width && pixels.height < thumb.bounds.height ? .center : .resizeAspect
        l.contentsScale = 1
    }
    override func layout() {
        super.layout()
        let r = HistoryLayout.ring, h = bounds.height - r * 2 - HistoryLayout.caption
        CATransaction.begin(); CATransaction.setDisableActions(true)
        thumb.frame = CGRect(x: r, y: r, width: bounds.width - r * 2, height: h); fit()
        ring.frame = thumb.frame.insetBy(dx: -5, dy: -5)
        label.setFrameOrigin(CGPoint(x: r + (selected || lit ? 4 : -2), y: thumb.frame.maxY + 8))
        pill.frame = CGRect(x: r, y: label.frame.minY - 1, width: label.frame.width + 8, height: label.frame.height + 2)
        let shows = chipShown
        chip.isHidden = !shows; chipBack.isHidden = !shows
        chipBack.frame = CGRect(x: label.frame.maxX + (selected || lit ? 6 : 5), y: pill.frame.minY, width: chip.frame.width + 6, height: pill.frame.height)
        chip.setFrameOrigin(CGPoint(x: chipBack.frame.minX + 3, y: chipBack.frame.midY - chip.frame.height / 2))
        CATransaction.commit()
        if !marks.isEmpty { paint() }
        let b = CGSize(width: badge.frame.width + 12, height: 18)
        badgeBack.frame = CGRect(x: thumb.frame.maxX - b.width - 7, y: thumb.frame.maxY - 25, width: b.width, height: b.height)
        badge.setFrameOrigin(CGPoint(x: 6, y: (18 - badge.frame.height) / 2))
        tick.frame = CGRect(x: thumb.frame.minX + 7, y: thumb.frame.minY + 10, width: 18, height: 18)
        let s = buttons.fittingSize
        buttons.frame = CGRect(x: max(thumb.frame.minX + 2, thumb.frame.maxX - s.width - 7), y: thumb.frame.minY + 7, width: s.width, height: s.height)
        // 좁은 칸에서는 더 보기만 남긴다.
        for (i, v) in buttons.arrangedSubviews.enumerated() { v.isHidden = thumb.frame.width < 92 && i < buttons.arrangedSubviews.count - 1 }
    }
    override func updateLayer() {
        let on = selected || lit, dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = active ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.borderColor = on ? color.cgColor : NSColor.clear.cgColor
        pill.backgroundColor = on ? (active ? NSColor.controlAccentColor : .unemphasizedSelectedContentBackgroundColor).cgColor : NSColor.clear.cgColor
        thumb.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.14) : .black.withAlphaComponent(0.12)).cgColor
        thumb.layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.06) : .black.withAlphaComponent(0.04)).cgColor
        let film = role == .film, green = dark ? NSColor(srgbRed: 0.45, green: 0.86, blue: 0.58, alpha: 1) : NSColor(srgbRed: 0.05, green: 0.42, blue: 0.2, alpha: 1)
        chipBack.backgroundColor = (film ? green.withAlphaComponent(dark ? 0.2 : 0.13) : dark ? NSColor.white.withAlphaComponent(0.13) : .black.withAlphaComponent(0.075)).cgColor
        CATransaction.commit()
        chip.textColor = film ? green : .secondaryLabelColor
        label.textColor = on ? (active ? .white : .labelColor) : .secondaryLabelColor
        needsLayout = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    /// 단추가 아닌 곳은 모두 칸을 누른 것으로 본다.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        return v is NSButton && hovering ? v : self
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        tracking.map(removeTrackingArea)
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, floats ? .activeAlways : .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t); tracking = t
        // 스크롤로 칸이 움직이면 마우스 밑의 칸이 바뀐다.
        if hovering, let w = window, !bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) { hover(false) }
    }
    override func mouseEntered(with e: NSEvent) { hover(true) }
    override func mouseExited(with e: NSEvent) { hover(false) }
    func hover(_ on: Bool, animated: Bool = true) {
        guard on != hovering else { return }
        hovering = on
        if on { buttons.isHidden = false }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = animated ? Motion.duration(0.14) : 0
            buttons.animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in MainActor.assumeIsolated { if let self, !self.hovering { self.buttons.isHidden = true } } })
    }
}

/// 그림 위에 얹는 둥근 단추.
final class RoundButton: NSButton {
    private let run: (NSView) -> Void
    init(_ symbol: String, _ name: String, _ run: @escaping (NSView) -> Void) {
        self.run = run
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        isBordered = false; contentTintColor = .white; toolTip = name; refusesFirstResponder = true
        wantsLayer = true; layer?.cornerRadius = 12; layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        setAccessibilityLabel(name)
        target = self; action = #selector(press)
        // 자리를 잡기 전 크기 0인 묶음 안에서 부딪히지 않게 한 단계 낮춘다.
        for c in [widthAnchor.constraint(equalToConstant: 24), heightAnchor.constraint(equalToConstant: 24)] { c.priority = .init(999); c.isActive = true }
    }
    required init?(coder: NSCoder) { nil }
    @objc private func press() { run(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// 그림마다 다른 정렬 여백 때문에 찌그러지지 않게 한다.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var isHighlighted: Bool { didSet { layer?.backgroundColor = NSColor.black.withAlphaComponent(isHighlighted ? 0.85 : 0.62).cgColor } }
}

final class HistoryHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("HistoryHeader")
    private let title = NSTextField(labelWithString: ""), count = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 15, weight: .bold)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); count.textColor = .secondaryLabelColor
        for v in [title, count] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -2), title.centerYAnchor.constraint(equalTo: centerYAnchor),
                                     count.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6), count.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor)])
    }
    required init?(coder: NSCoder) { nil }
    func show(_ t: String, _ n: Int) { title.stringValue = t; count.stringValue = L("\(n)개") }
}
