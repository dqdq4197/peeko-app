import AppKit
import SwiftUI

/// 받아 적는 동안의 모습.
struct Writing: Equatable { var done = 0.0, waiting = false, lines: [String] = [] }
/// 마지막으로 셈한 자막. 무엇이 바뀌었을 때만 다시 셈한다.
struct CaptionMemo {
    struct From: Equatable { var reel: Int, captions: Int, says: Int }
    struct Dress: Equatable { var shown: Int, burn: Bool, look: CaptionLook, card: CGSize, scale: CGFloat, notes: Int }
    /// turn은 자막을 다시 셈할 때마다 는다.
    var doubts = 0, turn = 0
    var shown: (from: From, all: [Caption.Shown])?, film: (from: Dress, film: CaptionFilm?)?
    /// 비춰 보는 모양으로 짠 것.
    var tried: (from: Dress, film: CaptionFilm?)?
}

/// 말소리에서 자막을 만들고 고치는 일.
extension MovieModel {
    var shownCaptions: [Caption.Shown] {
        if captions.isEmpty { return [] }
        _ = says
        let from = CaptionMemo.From(reel: reelTurn, captions: settled.captions, says: settled.says)
        if let m = captionMemo.shown, m.from == from { return m.all }
        let all = Caption.placed(captions, reel, spoken); captionMemo.shown = (from, all); captionMemo.turn += 1; captionMemo.doubts = all.reduce(0) { $0 + $1.words.filter(\.word.doubt).count }; return all
    }
    /// 영상에 새길 자막.
    var burned: [Caption.Shown] { captionLook.burn ? shownCaptions : [] }
    var pickedLine: Caption.Shown? { pickedCaption.flatMap { k in shownCaptions.first { $0.id == k } } }
    func caption(at u: Double) -> Caption.Shown? {
        let all = shownCaptions; var lo = 0, hi = all.count
        while lo < hi { let m = (lo + hi) / 2; if all[m].start - 0.001 <= u { lo = m + 1 } else { hi = m } }
        return lo > 0 && u < all[lo - 1].end ? all[lo - 1] : nil
    }
    /// 잘 못 들은 말의 수.
    var doubts: Int { shownCaptions.isEmpty ? 0 : captionMemo.doubts }

    func captionFilm(card: CGSize, space: CGColorSpace) -> CaptionFilm? { let b = burned; return b.isEmpty ? nil : CaptionFilm(b, captionLook, card: card, space: space, busy: noteBoxes(card)) }
    /// 미리보기에 쓸 것. 화면이나 글이 바뀔 때만 다시 짠다.
    func captionFilm(preview card: CGSize, scale: CGFloat) -> CaptionFilm? {
        let shown = burned, from = CaptionMemo.Dress(shown: captionMemo.turn, burn: captionLook.burn, look: captionLook, card: card, scale: scale, notes: settled.notes)
        if let m = captionMemo.film, m.from == from { return m.film }
        let f = CaptionFilm(shown, captionLook, card: card, space: ZoomPainter.film, scale: scale, busy: noteBoxes(card)); captionMemo.film = (from, f); return f
    }

    /// 멈춰 있을 때 자막 모양을 비춰 본다.
    func glance(_ style: CaptionLook.Style?) {
        guard let style, !playing, progress == nil, captionLook.burn, style != captionLook.style, !captions.isEmpty else { glances.over(nil); return }
        glances.over(.caption(style))
    }
    func triedFilm(_ style: CaptionLook.Style, _ card: CGSize, scale: CGFloat) -> CaptionFilm? {
        var look = captionLook; look.style = style
        let shown = burned, from = CaptionMemo.Dress(shown: captionMemo.turn, burn: look.burn, look: look, card: card, scale: scale, notes: settled.notes)
        if let m = captionMemo.tried, m.from == from { return m.film }
        let f = CaptionFilm(shown, look, card: card, space: ZoomPainter.film, scale: scale, busy: noteBoxes(card)); captionMemo.tried = (from, f); return f
    }
    /// 비춰 볼 줄. 재생 위치에 자막이 없으면 가장 가까운 줄을 빌려 온다.
    func nearestCaption(_ u: Double) -> Caption.Shown? {
        if let s = caption(at: u) { return s }
        let all = shownCaptions; var lo = 0, hi = all.count
        while lo < hi { let m = (lo + hi) / 2; if all[m].start <= u { lo = m + 1 } else { hi = m } }
        return [lo - 1, lo].filter(all.indices.contains).map { all[$0] }.min { gap($0, u) < gap($1, u) }
    }
    private func gap(_ s: Caption.Shown, _ u: Double) -> Double { max(s.start - u, u - s.end, 0) }

    // MARK: 받아 적기

    struct Source: Equatable { var file: String?; var url: URL; var track: Int; var bits: [Dictation.Bit]? = nil }
    /// 받아 적을 녹화 소리. 고르지 않았으면 내 목소리를, 목소리가 없으면 컴퓨터 소리를 듣는다.
    var captionTrack: Int? {
        if let t = askedTrack, sounds.indices.contains(t) { return t }
        if let v = voice, levels.indices.contains(v), levels[v] > 0, !listened || !speech.isEmpty { return v }
        return says.isEmpty ? levels.indices.first { $0 != voice && levels[$0] > 0 } : nil
    }
    var captionSources: [Source] {
        var out: [Source] = []
        if sayLevel > 0 { for p in spoken where !out.contains(where: { $0.file == p.say.file }) { out.append(Source(file: p.say.file, url: MusicStore.url(p.say.clean ?? p.say.file), track: 0)) } }
        if let t = captionTrack { out.append(Source(file: nil, url: url, track: t, bits: stock.isPlain ? nil : stock.all.enumerated().compactMap { i, c in basis.maps[i].firstIndex(of: t).map { .init(url: basis.pieces[i].url, track: $0, start: c.start, length: c.length, at: stock.at[i]) } })) }
        return out
    }
    /// 자막을 만든 뒤에 새로 입힌 목소리.
    var unheard: [Source] { captions.isEmpty ? [] : captionSources.filter { s in s.file.map { f in !heardFiles.contains(f) && !captions.contains { $0.file == f } } ?? false } }

    /// 점검할 때 받아쓰기 대신 쓸 것.
    static var scribe: (any Scribe)?
    func makeCaptions(_ only: [Source]? = nil) {
        guard progress == nil, take == nil, scribing == nil else { return }
        let sources = only ?? captionSources, id = tongue
        guard !sources.isEmpty else { return }
        finishWriting(); popup.close(); captionTab = true
        if side != .note { open(.note) }
        scribing = Writing()
        scribeWork = Task { [weak self] in
            let busy = Busy(L("자막 만들기"))
            defer { busy.end() }
            do {
                let scribe: any Scribe
                if let s = Self.scribe { scribe = s } else { scribe = try await Dictation.open(id) { Task { @MainActor in self?.scribing?.waiting = true } } }
                self?.scribing?.waiting = false
                var made: [Caption] = []
                for (i, s) in sources.enumerated() {
                    let sound = try await Task.detached(priority: .userInitiated) { if let b = s.bits { return try await Dictation.read(b) } else { return try await Dictation.read(s.url, s.track) } }.value
                    try Task.checkCancellation()
                    let heard = try await Dictation.run(sound, scribe) { [weak self] new, k in
                        let lines = Caption.lines(new).map { Caption.text($0.words) }
                        await MainActor.run { guard let self, self.scribing != nil else { return }; self.scribing?.done = (Double(i) + k) / Double(sources.count); self.scribing?.lines = Array(((self.scribing?.lines ?? []) + lines).suffix(6)) }
                    }
                    made += Caption.lines(heard, file: s.file)
                }
                try Task.checkCancellation()
                guard let self, !self.closed else { return }
                self.scribing = nil
                self.heardFiles.formUnion(sources.compactMap(\.file))
                guard !made.isEmpty else { HUD.show(L("말소리를 찾지 못했습니다")); return }
                self.edit { self.captions = self.captions.filter { c in !sources.contains { $0.file == c.file } } + made }
            } catch {
                guard let self, !self.closed else { return }
                self.scribing = nil
                if !(error is CancellationError), !Task.isCancelled { HUD.show(L("자막을 만들지 못했습니다: \(error.localizedDescription)")) }
            }
        }
    }
    func stopScribing() { scribeWork?.cancel(); scribeWork = nil; scribing = nil }
    /// 받아 적을 말. 마지막에 고른 것을 기억한다.
    var tongue: String {
        get { _ = settings; let k = Self.defaults?.string(forKey: "captionTongue"); return Dictation.tongues.first { $0.id == k }?.id ?? Dictation.usual }
        set { settings += 1; Self.defaults?.set(newValue, forKey: "captionTongue") }
    }
    /// 새 영상은 마지막에 고른 모양으로 시작한다.
    static var lastCaption: CaptionLook {
        get { var l = defaults?.data(forKey: "captionLook").flatMap { try? JSONDecoder().decode(CaptionLook.self, from: $0) }?.checked ?? CaptionLook(); l.burn = true; return l }
        set { defaults?.set(try? JSONEncoder().encode(newValue), forKey: "captionLook") }
    }
    func changeCaptions(_ change: (inout CaptionLook) -> Void) {
        var l = captionLook; change(&l)
        guard progress == nil, l != captionLook else { return }
        if before != nil { captionLook = l } else { edit { captionLook = l } }
        Self.lastCaption = l; glances.end()
    }

    // MARK: 고르고 고치기

    /// 줄을 고르고 그때로 간다.
    func pickCaption(_ k: Caption.Key?) {
        pickedCaption = k
        guard let s = pickedLine else { return }
        let u = reel.joined(time)
        if u < s.start || u >= s.end - 0.01 { stopPlaying(); seek(reel.source(min(s.start + 0.02, s.end))) }
    }
    /// 글을 고치기 시작한다. caret은 커서가 놓일 자리이고, 없으면 맨 뒤다.
    func typeCaption(_ k: Caption.Key, caret: Int? = nil) {
        guard progress == nil, take == nil else { return }
        stopPlaying(); pickCaption(k); captionCaret = caret; typedCaption = k
        if !captionTab { captionTab = true }
        if side != .note { open(.note) }
    }
    /// 다음이나 앞의 줄로 넘어간다.
    func nextCaption(_ d: Int, _ text: String) {
        guard let k = typedCaption, let i = shownCaptions.firstIndex(where: { $0.id == k }) else { return }
        let to = shownCaptions.indices.contains(i + d) ? shownCaptions[i + d].id : nil
        endTyping(text)
        if let to { typeCaption(to) }
    }
    /// 고친 글을 담는다. 비었으면 줄을 지운다.
    func endTyping(_ text: String) {
        guard let k = typedCaption else { return }
        typedCaption = nil
        guard let s = shownCaptions.first(where: { $0.id == k }), text.trimmingCharacters(in: .whitespacesAndNewlines) != s.text else { return }
        edit { retext(s, text) }
        if pickedLine == nil { pickedCaption = nil }
    }
    func retext(_ s: Caption.Shown, _ text: String) { put(s, Caption.retime(s.words.map(\.word), text)) }
    /// 보이는 낱말만 바꾼다. 지운 장면에 든 낱말은 되살릴 때를 위해 남겨 둔다.
    private func put(_ s: Caption.Shown, _ words: [Caption.Word]) {
        guard let i = captions.firstIndex(where: { $0.id == s.cap }) else { return }
        let gone = Set(s.words.map(\.index)), all = captions[i].words
        let head = all.indices.filter { !gone.contains($0) && $0 < s.words[0].index }.map { all[$0] }, tail = all.indices.filter { !gone.contains($0) && $0 > s.words[0].index }.map { all[$0] }
        captions[i].words = head + (tail + words).enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        if captions[i].words.isEmpty { captions.remove(at: i) }
    }
    /// 커서 자리에서 두 줄로 나눈다. 낱말 가운데면 그 낱말 앞에서 나눈다.
    func splitCaption(_ text: String, at caret: Int) {
        guard let k = typedCaption, let s = shownCaptions.first(where: { $0.id == k }) else { return }
        let words = Caption.retime(s.words.map(\.word), text)
        // 커서 앞에 든 낱말의 수.
        var n = 0, at = 0
        for w in words { let size = (w.tight || at == 0 ? 0 : 1) + (w.text as NSString).length; if at + size > caret { break }; at += size; n += 1 }
        guard n > 0, n < words.count else { nextCaption(1, text); return }
        typedCaption = nil
        let new = Caption(file: s.file, words: Array(words[n...]))
        edit { put(s, Array(words[..<n])); captions.append(new) }
        if let to = shownCaptions.first(where: { $0.cap == new.id }) { typeCaption(to.id, caret: 0) }
    }
    /// 앞줄과 합친다.
    func joinCaption(_ text: String) {
        guard let k = typedCaption, let i = shownCaptions.firstIndex(where: { $0.id == k }), i > 0 else { return }
        let s = shownCaptions[i], p = shownCaptions[i - 1]
        guard p.file == s.file, p.cap != s.cap, let to = captions.firstIndex(where: { $0.id == p.cap }) else { NSSound.beep(); return }
        typedCaption = nil
        let words = Caption.retime(s.words.map(\.word), text), caret = (p.text as NSString).length
        edit { captions[to].words += words; put(s, []) }
        if let line = shownCaptions.first(where: { $0.cap == p.cap }) { typeCaption(line.id, caret: caret) }
    }
    func removeCaption() {
        guard progress == nil, let s = pickedLine else { return }
        pickedCaption = nil; typedCaption = nil; edit { put(s, []) }
    }
    func removeCaptions() { guard progress == nil, !captions.isEmpty else { return }; pickedCaption = nil; typedCaption = nil; edit { captions = [] } }
    /// 잘 못 들은 말을 정한다. 그대로 두면 맞다고 본다.
    func settleWord(_ s: Caption.Shown, _ index: Int, _ text: String? = nil) {
        guard progress == nil, let i = captions.firstIndex(where: { $0.id == s.cap }), captions[i].words.indices.contains(index) else { return }
        edit { captions[i].words[index].doubt = false; captions[i].words[index].others = []; if let text { captions[i].words[index].text = text } }
    }
    /// 다음에 살펴볼 말로 간다.
    func nextDoubt() {
        let all = shownCaptions.filter { $0.words.contains(where: \.word.doubt) }, i = shownCaptions.firstIndex { $0.id == pickedCaption } ?? -1
        if let s = all.first(where: { s in shownCaptions.firstIndex(of: s)! > i }) ?? all.first { pickCaption(s.id); askedWord = s.words.first(where: \.word.doubt).map { .init(line: s.id, index: $0.index) } }
    }
    struct Ask: Equatable { var line: Caption.Key, index: Int }
    /// 그 말만 다시 들려준다.
    func hearWord(_ w: Caption.Shown.Spot) {
        stopPlaying(); listening?.cancel()
        let end = min(trim.end, w.end + 0.35); seek(reel.source(max(trim.start, w.start - 0.35)))
        togglePlay()
        listening = Task { [weak self] in
            for _ in 0..<1500 { try? await Moment.wait(0.02); guard let self, !Task.isCancelled, !self.closed else { return }; if self.deck.rolling, self.playhead >= end { self.stopPlaying(); return } }
        }
    }
    func saveSRT(to folder: URL? = nil) {
        let folder = folder ?? Library.shelf
        let out = Library.unique(folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".srt"))
        do { try Library.put { try Caption.srt(shownCaptions, trim).write(to: out, atomically: true, encoding: .utf8) }; HUD.show(L("자막 파일을 \(Library.shelfName)에 저장했습니다")) } catch { Library.failed(error, L("자막 파일을 저장하지 못했습니다: \(error.localizedDescription)")) }
    }
}

/// 미리보기 위의 자막. 유리는 macOS의 것을 쓰고, 글자는 저장할 때와 같은 그림을 얹는다.
@MainActor
final class CaptionStage: NSView {
    private let model: MovieModel, glass = NSVisualEffectView(), tint = NSView(), picture = NSView(), ring = NSView()
    private var masked: CGFloat = 0, drawn: (film: CaptionFilm, mark: CaptionFilm.Mark)?
    /// 자막이 보이는 자리(왼쪽 위 기준)와 그 줄.
    private(set) var spot: (box: CGRect, line: Caption.Key)?
    var over = false
    init(_ model: MovieModel) {
        self.model = model; super.init(frame: .zero)
        wantsLayer = true
        glass.material = .hudWindow; glass.blendingMode = .withinWindow; glass.state = .active; glass.appearance = NSAppearance(named: .darkAqua)
        for v in [tint, picture, ring] { v.wantsLayer = true }
        tint.layer?.backgroundColor = CGColor(srgbRed: 0.09, green: 0.09, blue: 0.105, alpha: 0.42); picture.layer?.contentsGravity = .resize; ring.layer?.borderWidth = 2
        for v in [glass, tint, picture, ring] { v.isHidden = true; addSubview(v) }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    /// 비춰 볼 모양과 고른 때(asked), 첫 그림이 나와 말하기 시작한 때(since), 그 줄.
    private(set) var trial: (style: CaptionLook.Style, asked: Double, since: Double, line: Caption.Shown, lent: Bool, shown: Bool)?
    /// 지금 보이는 자막의 때.
    private(set) var acting = 0.0
    /// 비춰 보는 동안 보일 때. 재생 위치는 그대로 두고 그 줄을 한 번만 말하듯 지나간 뒤 멈춘다.
    private func rehearse(_ u: Double, live: Bool) -> Double? {
        guard !live, case .caption(let style) = model.glances.value else { trial = nil; return nil }
        if trial?.style != style {
            guard let s = model.nearestCaption(u) else { trial = nil; return nil }
            let t = Moment.now; trial = (style, t, t, s, model.caption(at: u) == nil, false)
        }
        guard let t = trial else { return nil }
        let from = t.line.start + 0.001, last = max(from, (t.line.words.last?.start ?? from) + 0.2), to = min(last, t.line.end - 0.001)
        if style == .plain || Motion.still { return t.lent ? (from + to) / 2 : u }
        // 첫 그림이 나올 때까지는 첫 낱말에서 기다린다.
        return t.shown ? Self.said(from, to, Moment.now - t.since) : from
    }
    /// 비춰 볼 그림을 처음 만들 때 부른다. 점검에서 느린 Mac을 흉내 낸다.
    static var onFirst: (() -> Void)?
    /// 말하기 시작한 지 s초 뒤에 보일 때. 긴 줄은 조금 빨리 지나가 2.5초를 넘지 않는다.
    static func said(_ from: Double, _ to: Double, _ s: Double) -> Double { min(to, from + s * max(1, (to - from) / 2.5)) }
    func update(at now: Double, live: Bool) {
        let scale = window?.backingScaleFactor ?? 2, act = rehearse(now, live: live), u = act ?? now
        acting = u
        guard !model.captions.isEmpty, bounds.width > 20, let film = act == nil ? model.captionFilm(preview: bounds.size, scale: scale) : model.triedFilm(trial!.style, bounds.size, scale: scale), let i = film.item(u), var m = film.mark(u) else {
            if spot != nil { spot = nil; drawn = nil; for v in subviews { v.isHidden = true } }; return
        }
        // 멈춰 있을 때는 나타나는 중이어도 또렷하게 보인다.
        if !live { m.alpha = 24 }
        if let t = trial, t.lent { m.alpha = UInt8(min(1, (Moment.now - t.since) / 0.16) * 24) }
        spot = (i.box, i.shown.id)
        if drawn.map({ $0.film !== film || $0.mark != m }) ?? true {
            if drawn.map({ $0.film !== film || $0.mark.id != m.id || $0.mark.state != m.state }) ?? true { picture.layer?.contents = film.image(i, m.state) }
            drawn = (film, m)
            let k = i.art.radius.rounded(.down)
            if k != masked, k > 0 {
                masked = k
                let shape = NSImage(size: CGSize(width: k * 2 + 1, height: k * 2 + 1), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: k, yRadius: k).fill(); return true }
                shape.capInsets = NSEdgeInsets(top: k, left: k, bottom: k, right: k); shape.resizingMode = .stretch; glass.maskImage = shape
            }
            tint.layer?.cornerRadius = i.art.radius; ring.layer?.cornerRadius = i.art.radius + 4
            for v in [glass, tint, picture] { if v.isHidden { v.isHidden = false }; if v.frame != i.box { v.frame = i.box }; v.alphaValue = CGFloat(m.alpha) / 24 }
        }
        if act != nil, trial?.shown == false { Self.onFirst?() }
        // 첫 그림을 만드는 데 걸린 시간은 빼고 여기서부터 말하기 시작한다. 느린 Mac에서 앞의 낱말을 건너뛰지 않게 한다.
        if act != nil, trial?.shown == false { trial?.since = Moment.now; trial?.shown = true }
        let picked = model.pickedCaption == i.shown.id, on = !live && !model.playing && model.progress == nil && (picked || over)
        if ring.isHidden == on { ring.isHidden = !on }
        if on { ring.frame = i.box.insetBy(dx: -4, dy: -4); ring.alphaValue = picked ? 1 : 0.55; ring.layer?.borderColor = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.66, alpha: 1).cgColor }
    }
}
