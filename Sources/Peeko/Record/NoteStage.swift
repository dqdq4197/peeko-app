import AppKit

/// 미리보기 위의 글. 저장할 때와 같은 그림을 얹고, 쓰는 동안에는 그 자리에 글상자를 놓는다.
@MainActor
final class NoteStage: NSView, NSTextViewDelegate {
    /// 유리에 깔린 어두운 정도.
    static let dark: CGFloat = 0.66
    private let model: MovieModel, veil = NSView(), glass = NSVisualEffectView(), tint = NSView(), plate = NSView(), picture = NSView(), ring = NSView(), down = NSView(), across = NSView(), dots = (0..<4).map { _ in NSView() }
    private var pen: NotePen?, drawn: (note: Note, card: CGSize, scale: CGFloat)?, art: NoteArt?, rounded: CGFloat = 0
    /// 글 상자가 보이는 자리(왼쪽 위 기준). 보이지 않으면 nil.
    private(set) var box: CGRect?
    /// 끄는 동안의 안내선.
    var guides: (x: Double?, y: Double?) = (nil, nil)
    var over = false

    init(_ model: MovieModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = true; layer?.zPosition = 10
        glass.material = .hudWindow; glass.blendingMode = .withinWindow; glass.state = .active; glass.appearance = NSAppearance(named: .darkAqua)
        for v in [veil, tint, plate, picture, ring, down, across] { v.wantsLayer = true }
        veil.layer?.backgroundColor = .black
        tint.layer?.backgroundColor = CGColor(srgbRed: 0.09, green: 0.09, blue: 0.105, alpha: 0.42)
        plate.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.8)
        picture.layer?.contentsGravity = .resize
        ring.layer?.borderWidth = 2
        for d in dots {
            d.wantsLayer = true; d.isHidden = true
            if let l = d.layer { l.backgroundColor = .white; l.cornerRadius = 5; l.borderWidth = 1.5; l.borderColor = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor; l.shadowOpacity = 0.35; l.shadowRadius = 2; l.shadowOffset = .zero }
        }
        for l in [down, across] { l.layer?.backgroundColor = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor }
        for v in [veil, glass, tint, plate, picture, ring, down, across] { v.isHidden = true; addSubview(v) }
        dots.forEach(addSubview)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// 글을 쓰는 동안 글상자만 직접 눌린다. 나머지는 영상이 받는다.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let pen, let s = superview, pen.frame.insetBy(dx: -4, dy: -4).contains(convert(p, from: s)), box?.contains(convert(p, from: s)) == true else { return nil }
        return pen
    }

    /// 얹은 것이 달라졌으면 true.
    func update(at u: Double, live: Bool, corner: CGFloat, still: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if corner != rounded { rounded = corner; layer?.cornerRadius = corner }
        let card = bounds.size
        if let w = model.writing, model.note(at: model.reel.joined(model.time))?.id != w { model.finishWriting() }
        guard card.width > 20, let n = model.note(at: u) else { hide(); return }
        let beat = live ? NoteFilm.beat(n.id, n.start, n.end, u) : NoteFilm.Beat(id: n.id, alpha: 1, drop: 0)
        guard let beat else { hide(); return }
        let writing = model.writing == n.id
        if writing { edit(n, card) } else if pen != nil { put() }
        let scale = window?.backingScaleFactor ?? 2
        var same = n; if let d = drawn { same.x = d.note.x; same.y = d.note.y; same.start = d.note.start; same.end = d.note.end }
        if !writing, drawn.map({ $0.note != same || $0.card != card || $0.scale != scale }) ?? true {
            let a = NoteArt(n, card: card); art = a; drawn = (n, card, scale)
            picture.layer?.contents = n.text.isEmpty ? nil : a.draw(space: ZoomPainter.film, scale: scale)
        }
        guard let art else { return }
        var r = art.frame(n.x, n.y); let real = r
        r.origin.y += CGFloat(beat.drop) * NoteArt.unit(card) * 1.6
        box = real
        let a = CGFloat(beat.alpha)
        func set(_ v: NSView, _ f: CGRect, _ alpha: CGFloat) { if v.isHidden { v.isHidden = false }; if v.frame != f { v.frame = f }; if v.alphaValue != alpha { v.alphaValue = alpha } }
        if n.style == .title { set(veil, bounds, NoteFilm.dim * a) } else { veil.isHidden = true }
        if n.style == .pill {
            set(glass, r, a); set(tint, r, a); mask(art.radius); tint.layer?.cornerRadius = min(art.radius, r.height / 2)
        } else { glass.isHidden = true; tint.isHidden = true }
        if writing, n.style == .sub { set(plate, r, a); plate.layer?.cornerRadius = art.radius } else { plate.isHidden = true }
        if writing { picture.isHidden = true } else { set(picture, r.insetBy(dx: -art.bleed, dy: -art.bleed), a) }
        if let pen {
            let w = art.widest + 4, h = art.box.height - art.pad.height * 2
            let f = CGRect(x: r.midX - w / 2, y: r.minY + art.pad.height, width: w, height: h)
            if pen.frame != f { pen.frame = f }
        }
        let on = !live && !model.playing && (writing || model.pickedNote == n.id || over)
        if on {
            set(ring, r.insetBy(dx: -4, dy: -4), model.pickedNote == n.id ? 1 : 0.55)
            ring.layer?.borderColor = writing ? NSColor.controlAccentColor.cgColor : NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor
            ring.layer?.cornerRadius = min(art.radius, r.height / 2) + 4
        } else { ring.isHidden = true }
        let held = on && !writing && model.pickedNote == n.id
        for (d, p) in zip(dots, corners(r)) { if held { set(d, CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10), 1) } else if !d.isHidden { d.isHidden = true } }
        let m = NoteArt.margin(card)
        func line(_ v: Double, _ all: CGFloat) -> CGFloat { v == 0 ? m : v == 1 ? all - m : all / 2 }
        if let x = guides.x { set(down, CGRect(x: line(x, card.width) - 0.5, y: 0, width: 1, height: card.height), 1) } else { down.isHidden = true }
        if let y = guides.y { set(across, CGRect(x: 0, y: line(y, card.height) - 0.5, width: card.width, height: 1), 1) } else { across.isHidden = true }
    }
    private func hide() {
        box = nil
        if pen != nil { put() }
        for v in [veil, glass, tint, plate, picture, ring, down, across] + dots where !v.isHidden { v.isHidden = true }
    }
    private var masked: CGFloat = 0
    /// 어떤 크기에도 늘려 쓸 수 있는 둥근 모양.
    private func mask(_ radius: CGFloat) {
        let k = radius.rounded(.down)
        guard k != masked, k > 0 else { return }
        masked = k
        let i = NSImage(size: CGSize(width: k * 2 + 1, height: k * 2 + 1), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: k, yRadius: k).fill(); return true }
        i.capInsets = NSEdgeInsets(top: k, left: k, bottom: k, right: k); i.resizingMode = .stretch
        glass.maskImage = i
    }

    // MARK: 끌기

    /// 테두리의 네 모서리. 둥근 만큼 안쪽으로 들어온다. 순서는 왼쪽 위, 오른쪽 위, 왼쪽 아래, 오른쪽 아래.
    private func corners(_ r: CGRect) -> [CGPoint] {
        let q = r.insetBy(dx: -4, dy: -4), k = (min(art?.radius ?? 0, r.height / 2) + 4) * 0.293
        return [CGPoint(x: q.minX + k, y: q.minY + k), CGPoint(x: q.maxX - k, y: q.minY + k), CGPoint(x: q.minX + k, y: q.maxY - k), CGPoint(x: q.maxX - k, y: q.maxY - k)]
    }
    /// 잡을 수 있는 모서리. p는 이 화면의 왼쪽 위에서 잰 곳.
    func grip(_ p: CGPoint) -> Int? { dots[0].isHidden ? nil : box.flatMap { corners($0).firstIndex { hypot($0.x - p.x, $0.y - p.y) < 11 } } }
    /// 크기가 바뀌어도 움직이지 않는 곳. 끝에 붙인 글은 그 끝, 나머지는 가운데다.
    func anchor(_ n: Note) -> CGPoint? { box.map { CGPoint(x: n.x == 0 ? $0.minX : n.x == 1 ? $0.maxX : $0.midX, y: n.y == 0 ? $0.minY : n.y == 1 ? $0.maxY : $0.midY) } }

    /// 글 상자의 가운데를 c로 옮길 때의 자리. 가운데와 끝에 가까우면 붙는다.
    func land(_ c: CGPoint) -> (x: Double, y: Double, guides: (Double?, Double?)) {
        guard let r = box, bounds.width > 0 else { return (0.5, 1, (nil, nil)) }
        let m = NoteArt.margin(bounds.size), near = max(5, bounds.width * 0.012)
        func at(_ c: CGFloat, _ all: CGFloat, _ size: CGFloat) -> (Double, Double?) {
            if abs(c - all / 2) < near { return (0.5, 0.5) }
            if c - size / 2 < m + near { return (0, 0) }
            if c + size / 2 > all - m - near { return (1, 1) }
            return (Double(c / all), nil)
        }
        let x = at(c.x, bounds.width, r.width), y = at(c.y, bounds.height, r.height)
        return (x.0, y.0, (x.1, y.1))
    }

    // MARK: 쓰기

    private func edit(_ n: Note, _ card: CGSize) {
        let size = NoteArt.font(n.style, n.size, card)
        if pen == nil {
            let p = NotePen(frame: .zero); p.delegate = self; p.model = model; p.string = n.text
            pen = p; model.pen = p; addSubview(p)
            p.dress(n.style, size, NoteArt(style: n.style, font: size, card: card).widest)
            window?.makeFirstResponder(p)
            p.setSelectedRange(NSRange(location: (n.text as NSString).length, length: 0))
        }
        guard let p = pen else { return }
        var a = NoteArt(style: n.style, font: size, card: card)
        p.dress(n.style, size, a.widest)
        a.size(for: p.wanted); art = a; drawn = nil
    }
    /// 글상자를 치운다.
    private func put() {
        guard let p = pen else { return }
        pen = nil; model.pen = nil; drawn = nil
        if window?.firstResponder === p { window?.makeFirstResponder(nil) }
        p.delegate = nil; p.removeFromSuperview()
    }
    func textDidChange(_ notification: Notification) { if let pen { model.type(pen.string) } }
    func textView(_ v: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool { (v.string as NSString).length - r.length + ((s ?? "") as NSString).length <= Note.longest }
    func textView(_ v: NSTextView, doCommandBy c: Selector) -> Bool {
        switch c {
        case #selector(NSResponder.insertNewline(_:)):
            // ⇧⏎나 ⌥⏎는 줄을 바꾸고, ⏎는 마친다.
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { v.insertText("\n", replacementRange: v.selectedRange()) } else { model.finishWriting() }
            return true
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): v.insertText("\n", replacementRange: v.selectedRange()); return true
        case #selector(NSResponder.cancelOperation(_:)): model.finishWriting(); return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return true
        default: return false
        }
    }
}

/// 영상 위에서 바로 쓰는 글상자.
final class NotePen: NSTextView {
    static let hint = "설명을 적어 주세요"
    weak var model: MovieModel?
    private var worn: (Note.Style, CGFloat, CGFloat)?
    override convenience init(frame: CGRect) {
        let store = NSTextStorage(), manager = NSLayoutManager(), box = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        store.addLayoutManager(manager); manager.addTextContainer(box)
        self.init(frame: frame, textContainer: box)
        held = store
        box.lineFragmentPadding = 0; box.widthTracksTextView = false; textContainerInset = .zero
        isRichText = false; importsGraphics = false; drawsBackground = false; allowsUndo = true; isVerticallyResizable = false; isHorizontallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false; isContinuousSpellCheckingEnabled = false
        insertionPointColor = .white; selectedTextAttributes = [.backgroundColor: NSColor(srgbRed: 0.3, green: 0.55, blue: 1, alpha: 0.6)]
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel("설명 글")
    }
    private var held: NSTextStorage?
    /// 모양이나 크기가 바뀌었을 때만 다시 입힌다. 조합하는 중인 한글은 건드리지 않는다.
    func dress(_ s: Note.Style, _ size: CGFloat, _ wide: CGFloat) {
        if let w = worn, w.0 == s, abs(w.1 - size) < 0.01, abs(w.2 - wide) < 0.5 { return }
        worn = (s, size, wide)
        let f = NoteArt.face(s, size), p = NSMutableParagraphStyle(), tall = NoteArt(style: s, font: size, card: .zero).tall
        p.alignment = .center; p.minimumLineHeight = tall; p.maximumLineHeight = tall; p.lineBreakStrategy = .hangulWordPriority
        let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.white, .paragraphStyle: p, .baselineOffset: (tall - (f.ascender - f.descender)) / 2]
        textContainer?.size = CGSize(width: wide, height: .greatestFiniteMagnitude)
        font = f; defaultParagraphStyle = p; typingAttributes = a
        textStorage?.setAttributes(a, range: NSRange(location: 0, length: textStorage?.length ?? 0))
    }
    /// 글이 차지하는 크기. 비어 있으면 안내가 들어갈 만큼.
    var wanted: CGSize {
        guard let m = layoutManager, let c = textContainer, let w = worn else { return .zero }
        let tall = NoteArt(style: w.0, font: w.1, card: .zero).tall
        if string.isEmpty { return CGSize(width: ceil((Self.hint as NSString).size(withAttributes: [.font: NoteArt.face(w.0, w.1)]).width), height: tall) }
        m.ensureLayout(for: c)
        var wide: CGFloat = 0, rows = 0
        m.enumerateLineFragments(forGlyphRange: m.glyphRange(for: c)) { _, used, _, _, _ in wide = max(wide, used.width); rows += 1 }
        if m.extraLineFragmentTextContainer != nil { rows += 1 }
        return CGSize(width: ceil(max(wide, w.1)), height: tall * CGFloat(max(1, rows)))
    }
    override func draw(_ r: NSRect) {
        super.draw(r)
        guard string.isEmpty, let w = worn else { return }
        let f = NoteArt.face(w.0, w.1), s = Self.hint as NSString, a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.white.withAlphaComponent(0.45)], z = s.size(withAttributes: a)
        s.draw(at: CGPoint(x: (bounds.width - z.width) / 2, y: (bounds.height - z.height) / 2), withAttributes: a)
    }
    /// 조합하는 중인 한글도 바로 담아야 상자가 함께 늘어난다.
    override func setMarkedText(_ s: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(s, selectedRange: selectedRange, replacementRange: replacementRange)
        model?.type(string); needsDisplay = true
    }
    override func didChangeText() { super.didChangeText(); needsDisplay = true }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    /// 이 앱에는 편집 메뉴가 없어 직접 받는다. 쓰는 동안에는 편집 창의 단축키로 새어 나가지 않는다.
    func take(_ e: NSEvent) -> Bool {
        let m = e.modifierFlags.intersection([.command, .control, .option, .shift])
        guard m.contains(.command) else { keyDown(with: e); return true }
        switch (e.charactersIgnoringModifiers?.lowercased(), m) {
        case ("a", .command): selectAll(nil)
        case ("c", .command): copy(nil)
        case ("x", .command): cut(nil)
        case ("v", .command): paste(nil)
        case ("z", .command): undoManager?.undo()
        case ("z", [.command, .shift]): undoManager?.redo()
        case (_, _) where [123, 124, 125, 126, 51].contains(e.keyCode): keyDown(with: e)
        // 저장이나 창 닫기는 쓰던 글을 담고 이어 간다.
        case ("s", .command), ("w", .command), ("q", .command): model?.finishWriting(); return false
        default: return !["\u{1b}"].contains(e.charactersIgnoringModifiers ?? "") && m == .command && e.charactersIgnoringModifiers?.count == 1 && "=-+0".contains(e.charactersIgnoringModifiers!)
        }
        return true
    }
}
