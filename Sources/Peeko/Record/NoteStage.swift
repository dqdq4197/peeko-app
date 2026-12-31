import AppKit

/// 미리보기 위의 글. 저장할 때와 같은 그림을 얹고, 쓰는 동안에는 그 자리에 글상자를 놓는다.
@MainActor
final class NoteStage: NSView, NSTextViewDelegate {
    /// 유리에 깔린 어두운 정도.
    static let dark: CGFloat = 0.66
    private let model: MovieModel, veil = NSView(), glass = NSVisualEffectView(), tint = NSView(), plate = NSView(), picture = NSView(), ring = NSView(), down = NSView(), across = NSView(), dots = (0..<4).map { _ in NSView() }
    /// 말풍선의 바탕과 고른 테두리, 가리킬 곳을 잡는 점.
    private let skin = NSView(), pin = NSView(), trace = CAShapeLayer()
    private var shaped: (rect: CGSize, at: CGPoint, side: NoteTip.Side, radius: CGFloat, scale: CGFloat)?
    /// 지금 말풍선이 놓인 모습. 말풍선이 아니면 nil.
    private(set) var call: (tip: NoteTip, at: CGPoint, shape: NoteShape)?
    let captions: CaptionStage
    private var view = CGRect.unit, penned: UUID?
    private var pen: NotePen?, drawn: (note: Note, card: CGSize, scale: CGFloat, step: Int?, writing: Bool)?, art: NoteArt?, rounded: CGFloat = 0
    /// 글 상자가 보이는 자리(왼쪽 위 기준). 보이지 않으면 nil.
    private(set) var box: CGRect?
    /// 끄는 동안의 안내선.
    var guides: (x: Double?, y: Double?) = (nil, nil)
    var over = false

    init(_ model: MovieModel) {
        self.model = model; captions = CaptionStage(model)
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = true; layer?.zPosition = 10
        glass.material = .hudWindow; glass.blendingMode = .withinWindow; glass.state = .active; glass.appearance = NSAppearance(named: .darkAqua)
        for v in [veil, tint, plate, picture, ring, down, across, skin, pin] { v.wantsLayer = true }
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
        for v in [veil, glass, skin, tint, plate, picture, ring, down, across] { v.isHidden = true; addSubview(v) }
        skin.layer?.contentsGravity = .resize
        trace.fillColor = nil; trace.lineWidth = 2; trace.isHidden = true; layer?.addSublayer(trace)
        pin.isHidden = true; addSubview(pin)
        if let l = pin.layer { l.backgroundColor = NSColor(srgbRed: 0.93, green: 0.3, blue: 0.55, alpha: 1).cgColor; l.cornerRadius = 7; l.borderWidth = 2; l.borderColor = .white; l.shadowOpacity = 0.4; l.shadowRadius = 2.5; l.shadowOffset = .zero }
        dots.forEach(addSubview); addSubview(captions)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// 글을 쓰는 동안 글상자만 직접 눌린다. 나머지는 영상이 받는다.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let pen, let s = superview, pen.frame.insetBy(dx: -4, dy: -4).contains(convert(p, from: s)), box?.contains(convert(p, from: s)) == true else { return nil }
        return pen
    }

    private var chosen: (want: NoteTip, views: [CGRect], card: CGSize, box: CGSize, tip: NoteTip)?, molded: (q: CGPoint, rect: CGRect, shape: NoteShape)?
    /// 말풍선의 쪽을 새로 고른 횟수. 점검에서 본다.
    private(set) var chose = 0
    /// 얹은 것이 달라졌으면 true.
    func update(at u: Double, view: CGRect = .unit, live: Bool, corner: CGFloat, still: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if corner != rounded { rounded = corner; layer?.cornerRadius = corner }
        let card = bounds.size; self.view = view
        if captions.frame != bounds { captions.frame = bounds }
        captions.update(at: u, live: live)
        if let w = model.writing, model.note(at: model.reel.joined(model.time))?.id != w { model.finishWriting() }
        guard card.width > 20, let n = model.note(at: u) else { hide(); return }
        let beat = live ? NoteFilm.beat(n.id, n.start, n.end, u) : NoteFilm.Beat(id: n.id, alpha: 1, drop: 0)
        guard let beat else { hide(); return }
        let writing = model.writing == n.id
        if writing { edit(n, card) } else if pen != nil { put() }
        let scale = window?.backingScaleFactor ?? 2
        var same = n; if let d = drawn { same.x = d.note.x; same.y = d.note.y; same.start = d.note.start; same.end = d.note.end }
        same.tip = drawn?.note.tip
        let step = n.style == .call ? model.steps[n.id] : nil
        // 쓰는 동안에는 번호만 그림으로 두고 글은 글상자가 보인다.
        if drawn.map({ $0.note != same || $0.card != card || $0.scale != scale || $0.step != step || $0.writing != writing }) ?? true, !writing || step != nil {
            if !writing { art = NoteArt(n, card: card, step: step) }
            drawn = (n, card, scale, step, writing)
            picture.layer?.contents = n.blank ? nil : art?.draw(space: ZoomPainter.film, scale: scale, words: !writing)
        }
        guard let art else { return }
        var r = art.frame(n.x, n.y)
        if n.style == .call {
            // 꼬리 모양을 여러 번 그려 보는 일이라, 놓일 곳이 그대로면 앞서 고른 것을 쓴다.
            let want = n.tip ?? NoteTip(), views = model.views(joined: n)
            if chosen.map({ $0.want != want || $0.views != views || $0.card != card || $0.box != art.box }) ?? true { chosen = (want, views, card, art.box, art.settle(want, views)); chose += 1; molded = nil }
            let tip = chosen!.tip, q = tip.point(view, card)
            if molded?.q != q { let s = art.seat(tip, q, sides: [tip.side]); molded = (q, s.rect, art.shape(s.rect, s.side, q)) }
            r = molded!.rect; call = (tip, q, molded!.shape)
        } else { call = nil }
        let real = r, sunk = CGFloat(beat.drop) * NoteArt.unit(card) * 1.6
        r.origin.y += sunk
        box = real
        let a = CGFloat(beat.alpha)
        func set(_ v: NSView, _ f: CGRect, _ alpha: CGFloat) { if v.isHidden { v.isHidden = false }; if v.frame != f { v.frame = f }; if v.alphaValue != alpha { v.alphaValue = alpha } }
        if n.style == .title { set(veil, bounds, NoteFilm.dim * a) } else { veil.isHidden = true }
        if n.style == .pill {
            set(glass, r, a); set(tint, r, a); mask(art.radius); tint.layer?.cornerRadius = min(art.radius, r.height / 2)
            skin.isHidden = true
        } else if let c = call {
            let b = c.shape.bounds, rel = CGPoint(x: c.at.x - real.minX, y: c.at.y - real.minY)
            tint.isHidden = true
            if shaped.map({ $0.rect != real.size || abs($0.at.x - rel.x) > 0.2 || abs($0.at.y - rel.y) > 0.2 || $0.side != c.tip.side || $0.radius != c.shape.radius || $0.scale != scale }) ?? true {
                shaped = (real.size, rel, c.tip.side, c.shape.radius, scale); masked = 0
                if let m = c.shape.mask(b, scale: scale) { glass.maskImage = NSImage(cgImage: m, size: b.size) }
                skin.layer?.contents = c.shape.draw(space: ZoomPainter.film, scale: scale, dark: 0.42)
            }
            set(glass, b.offsetBy(dx: 0, dy: sunk), a); set(skin, b.offsetBy(dx: 0, dy: sunk), a)
        } else { glass.isHidden = true; tint.isHidden = true; skin.isHidden = true }
        if writing, n.style == .sub { set(plate, r, a); plate.layer?.cornerRadius = art.radius } else { plate.isHidden = true }
        if writing, step == nil { picture.isHidden = true } else { set(picture, r.insetBy(dx: -art.bleed, dy: -art.bleed), a) }
        if let pen {
            let w = art.widest + 4, h = art.box.height - art.pad.height * 2
            let f = CGRect(x: art.lead > 0 ? r.minX + art.pad.width + art.lead : r.midX - w / 2, y: r.minY + art.pad.height, width: w, height: h)
            if pen.frame != f { pen.frame = f }
        }
        let on = !live && !model.playing && (writing || model.pickedNote == n.id || over)
        if on, let c = call {
            ring.isHidden = true; trace.isHidden = false
            trace.path = c.shape.outline(4); trace.opacity = model.pickedNote == n.id ? 1 : 0.55
            trace.strokeColor = writing ? NSColor.controlAccentColor.cgColor : NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor
        } else { trace.isHidden = true }
        if on, call == nil {
            set(ring, r.insetBy(dx: -4, dy: -4), model.pickedNote == n.id ? 1 : 0.55)
            ring.layer?.borderColor = writing ? NSColor.controlAccentColor.cgColor : NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor
            ring.layer?.cornerRadius = min(art.radius, r.height / 2) + 4
        } else { ring.isHidden = true }
        let held = on && !writing && model.pickedNote == n.id
        if held, let k = knob { set(pin, CGRect(x: k.x - 7, y: k.y - 7, width: 14, height: 14), 1) } else if !pin.isHidden { pin.isHidden = true }
        for (d, p) in zip(dots, corners(r)) { if held { set(d, CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10), 1) } else if !d.isHidden { d.isHidden = true } }
        let m = NoteArt.margin(card)
        func line(_ v: Double, _ all: CGFloat) -> CGFloat { v == 0 ? m : v == 1 ? all - m : all / 2 }
        if let x = guides.x { set(down, CGRect(x: line(x, card.width) - 0.5, y: 0, width: 1, height: card.height), 1) } else { down.isHidden = true }
        if let y = guides.y { set(across, CGRect(x: 0, y: line(y, card.height) - 0.5, width: card.width, height: 1), 1) } else { across.isHidden = true }
    }
    private func hide() {
        box = nil; call = nil; trace.isHidden = true
        if pen != nil { put() }
        for v in [veil, glass, skin, tint, plate, picture, ring, down, across, pin] + dots where !v.isHidden { v.isHidden = true }
    }
    private var masked: CGFloat = 0
    /// 어떤 크기에도 늘려 쓸 수 있는 둥근 모양.
    private func mask(_ radius: CGFloat) {
        let k = radius.rounded(.down)
        guard k != masked, k > 0 else { return }
        masked = k; shaped = nil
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
    /// 가리킬 곳을 잡는 점.
    func pinned(_ p: CGPoint) -> Bool { !pin.isHidden && knob.map { hypot($0.x - p.x, $0.y - p.y) < 13 } == true }
    /// 잡는 점의 자리. 선으로 이었을 때는 선 끝의 점에 겹쳐 하나로 보이게 한다.
    var knob: CGPoint? { call.flatMap { c in bounds.insetBy(dx: -1, dy: -1).contains(c.at) ? c.shape.line != nil ? c.shape.dot ?? c.at : c.at : nil } }
    /// 말풍선의 가운데를 c로 옮긴다. 가리키는 곳은 그대로다.
    func carry(_ c: CGPoint) -> NoteTip? {
        guard let art, let now = call else { return nil }
        let m = NoteArt.margin(bounds.size), s = art.box
        func fit(_ v: CGFloat, _ size: CGFloat, _ all: CGFloat) -> CGFloat { size > all - m * 2 ? (all - size) / 2 : min(all - m - size, max(m, v)) }
        var t = art.tip(now.tip, CGRect(x: fit(c.x - s.width / 2, s.width, bounds.width), y: fit(c.y - s.height / 2, s.height, bounds.height), width: s.width, height: s.height), now.at)
        t.own = true
        return t
    }
    /// 가리킬 곳을 p로 옮긴다. 작은 꼬리로 붙은 상자는 따라오고, 떨어뜨려 둔 상자(rest)는 제자리에 있다.
    func point(_ p: CGPoint, rest: CGRect?) -> NoteTip? {
        guard let art, let now = call, bounds.width > 0 else { return nil }
        var t = now.tip
        t.x = min(1, max(0, Double(view.minX + min(bounds.width, max(0, p.x)) / bounds.width * view.width))); t.y = min(1, max(0, Double(view.minY + min(bounds.height, max(0, p.y)) / bounds.height * view.height)))
        if let rest { t = art.tip(t, rest, t.point(view, bounds.size)); t.own = true }
        return t
    }
    func anchor(_ n: Note) -> CGPoint? {
        if let c = call, let b = box { switch c.tip.side { case .above: return CGPoint(x: b.midX, y: b.maxY); case .below: return CGPoint(x: b.midX, y: b.minY); case .right: return CGPoint(x: b.minX, y: b.midY); case .left: return CGPoint(x: b.maxX, y: b.midY) } }
        return box.map { CGPoint(x: n.x == 0 ? $0.minX : n.x == 1 ? $0.maxX : $0.midX, y: n.y == 0 ? $0.minY : n.y == 1 ? $0.maxY : $0.midY) } }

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
        let size = NoteArt.font(n.style, n.size, card), step = n.style == .call ? model.steps[n.id] : nil
        // 다음 글로 바로 넘어가면 글상자도 새로 놓는다.
        if pen != nil, penned != n.id { put() }
        if pen == nil {
            penned = n.id
            let p = NotePen(frame: .zero); p.delegate = self; p.model = model; p.string = n.text
            pen = p; model.pen = p; addSubview(p)
            p.dress(n.style, size, NoteArt(style: n.style, font: size, card: card, step: step).widest, left: step != nil)
            window?.makeFirstResponder(p)
            p.setSelectedRange(NSRange(location: (n.text as NSString).length, length: 0))
        }
        guard let p = pen else { return }
        var a = NoteArt(style: n.style, font: size, card: card, step: step)
        p.dress(n.style, size, a.widest, left: step != nil)
        a.size(for: p.wanted); if art?.box != a.box || drawn?.writing != true { drawn = nil }; art = a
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
        case #selector(NSResponder.insertTab(_:)): model.writeNext(1); return true
        case #selector(NSResponder.insertBacktab(_:)): model.writeNext(-1); return true
        default: return false
        }
    }
}

/// 영상 위에서 바로 쓰는 글상자.
final class NotePen: NSTextView {
    static let hint = L("설명을 적어 주세요")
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
        setAccessibilityLabel(L("설명 글"))
    }
    private var held: NSTextStorage?, lefty = false
    /// 모양이나 크기가 바뀌었을 때만 다시 입힌다. 조합하는 중인 한글은 건드리지 않는다.
    func dress(_ s: Note.Style, _ size: CGFloat, _ wide: CGFloat, left: Bool = false) {
        if let w = worn, lefty == left, w.0 == s, abs(w.1 - size) < 0.01, abs(w.2 - wide) < 0.5 { return }
        worn = (s, size, wide); lefty = left
        let f = NoteArt.face(s, size), p = NSMutableParagraphStyle(), tall = NoteArt(style: s, font: size, card: .zero).tall
        p.alignment = left ? .left : .center; p.minimumLineHeight = tall; p.maximumLineHeight = tall; p.lineBreakStrategy = .hangulWordPriority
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
        s.draw(at: CGPoint(x: lefty ? 0 : (bounds.width - z.width) / 2, y: (bounds.height - z.height) / 2), withAttributes: a)
    }
    /// 조합하는 중인 한글도 바로 담아야 상자가 함께 늘어난다.
    override func setMarkedText(_ s: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(s, selectedRange: selectedRange, replacementRange: replacementRange)
        model?.type(string); needsDisplay = true
    }
    override func didChangeText() { super.didChangeText(); needsDisplay = true }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    /// 누른 키를 편집 창의 한 글자 단축키보다 먼저 받는다. 쓰는 동안에는 편집 창의 단축키로 새어 나가지 않는다.
    func take(_ e: NSEvent) -> Bool {
        typed(e) { self.model?.finishWriting() }
    }
}

extension NSTextView {
    /// 글상자의 자판. leave는 쓰던 글을 담는 일이다.
    func typed(_ e: NSEvent, leave: () -> Void) -> Bool {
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
        case ("s", .command), ("w", .command), ("q", .command): leave(); return false
        default: return !["\u{1b}"].contains(e.charactersIgnoringModifiers ?? "") && m == .command && e.charactersIgnoringModifiers?.count == 1 && "=-+0".contains(e.charactersIgnoringModifiers!)
        }
        return true
    }
}
