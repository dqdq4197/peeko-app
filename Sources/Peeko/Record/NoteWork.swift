import AppKit
import SwiftUI

extension Color { static let note = Color(red: 0.78, green: 0.25, blue: 0.45), noteText = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.98, green: 0.55, blue: 0.72, alpha: 1) : NSColor(srgbRed: 0.7, green: 0.17, blue: 0.37, alpha: 1) }) }

/// 설명 글을 넣고 고치는 일.
extension MovieModel {
    /// 글이 있거나 글 패널을 연 동안에만 줄을 보인다.
    var showsNotes: Bool { side == .note && !captionTab || !notes.isEmpty }
    var pickedWords: Note? { notes.first { $0.id == pickedNote } }
    func joined(_ n: Note) -> Note { var n = n; n.start = reel.joined(n.start); n.end = reel.joined(n.end); return n }
    /// 이은 때로 옮긴 글. 거의 다 지워진 것은 뺀다.
    var joinedNotes: [Note] { placedNotes.all }
    private var placedNotes: (all: [Note], steps: [UUID: Int]) {
        let n = notes, key = Placed.NoteKey(reel: reelTurn, notes: settled.notes)
        if let m = settled.words, m.key == key { return (m.all, m.steps) }
        let all = n.map(joined).filter { $0.length >= 0.3 }, steps = Note.numbers(all); settled.words = (key, all, steps); return (all, steps)
    }
    /// 이은 때 u에 보이는 글.
    func note(at u: Double) -> Note? { joinedNotes.last { u >= $0.start - 0.001 && u < $0.end || u <= $0.end && $0.end >= reel.total - 0.02 && u >= $0.start } }
    func noteFilm(card: CGSize, space: CGColorSpace) -> NoteFilm? {
        let words = captionFilm(card: card, space: space)
        return notes.isEmpty && words == nil ? nil : NoteFilm(joinedNotes.map { n in
            guard n.style == .call else { return n }
            var n = n; n.tip = NoteArt(n, card: card, step: steps[n.id]).settle(n.tip ?? NoteTip(), views(joined: n)); return n
        }, card: card, space: space, captions: words)
    }
    /// 설명 글이 놓인 때와 자리. 자막이 비켜 갈 곳이다.
    func noteBoxes(_ card: CGSize) -> [(start: Double, end: Double, box: CGRect)] {
        guard !notes.isEmpty else { return [] }
        let key = Placed.BoxKey(zoom: zoomKey, note: .init(reel: settled.reel, notes: settled.notes), card: card, pan: panKey)
        if let m = settled.boxes, m.key == key { return m.all }
        let steps = steps
        let all = joinedNotes.map { n -> (start: Double, end: Double, box: CGRect) in
            let a = NoteArt(n, card: card, step: steps[n.id])
            guard n.style == .call else { return (n.start, n.end, a.frame(n.x, n.y)) }
            let all = views(joined: n), t = a.settle(n.tip ?? NoteTip(), all)
            return (n.start, n.end, a.seat(t, t.point(all[1], card), sides: [t.side]).rect)
        }
        settled.boxes = (key, all); return all
    }

    // MARK: 말풍선

    /// 보이는 말풍선에 매긴 번호.
    var steps: [UUID: Int] { placedNotes.steps }
    /// 글이 보이는 동안의 화면 몇 장.
    func views(_ n: Note) -> [CGRect] { views(joined: joined(n)) }
    func views(joined n: Note) -> [CGRect] { [0.12, 0.5, 0.9].map { view(n.start + n.length * $0) } }
    /// 원본의 때 a부터 b 사이에 가리킬 만한 곳. 클릭한 곳, 포인터가 있던 곳, 화면 가운데 차례로 찾는다.
    func target(_ a: Double, _ b: Double) -> (x: Double, y: Double, click: Bool) {
        if let c = clicks.filter({ $0.t >= a - 0.7 && $0.t <= b && !reel.isCut($0.t) && area.holds($0) }).min(by: { abs($0.t - a) < abs($1.t - a) }) { return (c.x, c.y, true) }
        if let s = show, let p = s.place((a + min(b, a + 1)) / 2), s.track.width > 0, s.track.height > 0 {
            let x = min(1, max(0, p.x / s.track.width)), y = min(1, max(0, p.y / s.track.height))
            // 잘라 낸 곳에 있던 포인터는 가리키지 않는다.
            if area.holds(ClickSpot(t: a, x: x, y: y)) { return (x, y, false) }
        }
        let v = view(reel.joined(a)); return (v.midX, v.midY, false)
    }
    /// 말풍선인데 가리킬 곳이 없으면 정해 준다.
    private func pointed(_ n: Note) -> Note {
        guard n.style == .call, n.tip == nil else { return n }
        var n = n, t = NoteTip(); let p = target(n.start, n.end)
        t.x = p.x; t.y = p.y; n.tip = t
        return n
    }
    /// 고른 말풍선 무렵에 클릭한 곳이 있고, 지금은 다른 곳을 가리키면 그 클릭.
    var nearClick: (x: Double, y: Double)? {
        guard let n = pickedWords, n.style == .call, let t = n.tip else { return nil }
        let p = target(n.start, n.end)
        return p.click && hypot(p.x - t.x, p.y - t.y) > 0.004 ? (p.x, p.y) : nil
    }
    func aimClick() { if let p = nearClick { changeNote { $0.tip?.x = p.x; $0.tip?.y = p.y } } }
    /// 번호를 붙일 클릭마다의 자리(이은 때). 누르기 조금 전에 나타나 다음 번호 앞까지 보인다.
    var stepGaps: [(click: ClickSpot, start: Double, end: Double)] {
        var spots: [(c: ClickSpot, u: Double)] = []
        for c in clicks.sorted(by: { $0.t < $1.t }) where !reel.isCut(c.t) && area.holds(c) {
            let u = reel.joined(c.t)
            // 두 번 누른 것은 하나로 센다.
            if let l = spots.last, u - l.u < Note.shortest + 0.1 { continue }
            spots.append((c, u))
        }
        let own = joinedNotes; var out: [(click: ClickSpot, start: Double, end: Double)] = []
        for (i, s) in spots.enumerated() {
            guard !own.contains(where: { s.u >= $0.start - 0.05 && s.u < $0.end }) else { continue }
            let before = max(out.last?.end ?? 0, own.map(\.end).filter { $0 <= s.u }.max() ?? 0), start = max(before, s.u - 0.6)
            let next = min(i + 1 < spots.count ? max(s.u + 0.1, spots[i + 1].u - 0.6) : .infinity, own.map(\.start).filter { $0 > s.u }.min() ?? .infinity, reel.total), end = min(next, start + Note.usual)
            if end - start >= Note.shortest { out.append((s.c, start, end)) }
        }
        return out
    }
    /// 클릭한 곳마다 번호를 붙이고 첫 번호부터 쓴다.
    func numberClicks() {
        guard progress == nil else { return }
        finishWriting(); stopPlaying()
        let size = Self.lastNote.style == .call ? Self.lastNote.size : 1
        let made = stepGaps.map { g -> Note in
            var n = Note(start: reel.source(g.start), end: reel.source(g.end, before: true), style: .call, size: size), t = NoteTip()
            t.x = g.click.x; t.y = g.click.y; n.tip = t; n.step = true; n.y = n.style.rest
            return n
        }.filter { $0.length > 0 }
        guard let first = made.first else { return }
        edit { notes = (notes + made).sorted { $0.start < $1.start } }
        follow(.note); write(first.id)
    }
    /// 쓰던 글을 담고 앞이나 뒤의 글로 넘어간다. 번호는 번호끼리 넘어간다.
    func writeNext(_ d: Int) {
        guard let id = writing, let now = notes.first(where: { $0.id == id }) else { return }
        let all = joinedNotes.filter { $0.numbered == now.numbered }, i = all.firstIndex { $0.id == id }
        let to = i.flatMap { all.indices.contains($0 + d) ? all[$0 + d].id : nil }
        finishWriting()
        if let to { write(to) }
    }


    /// 새 글이 들어갈 자리(이은 때). t에서 시작하고, 뒤가 좁으면 앞으로 당긴다.
    func noteGap(at t: Double) -> ClosedRange<Double>? {
        let u = reel.joined(t), all = notes.map(joined)
        guard !all.contains(where: { u >= $0.start - 1e-6 && u < $0.end - 1e-6 }) else { return nil }
        let lo = all.map(\.end).filter { $0 <= u + 1e-6 }.max() ?? 0, hi = all.map(\.start).filter { $0 >= u - 1e-6 }.min() ?? reel.total
        guard hi - lo >= Note.shortest else { return nil }
        let end = min(hi, max(u + Note.shortest, u + Note.usual)), start = max(lo, min(u, end - Note.shortest))
        return start...end
    }
    /// 재생선 자리에 글을 넣고 바로 쓴다. 이미 글이 있으면 그것을 고친다.
    func insertNote() { insertNote(at: time) }
    func insertNote(at t: Double) {
        guard progress == nil, take == nil else { return }
        finishWriting()
        stopPlaying()
        if let n = note(at: reel.joined(t)) { follow(.note); write(n.id); return }
        guard let g = noteGap(at: t) else { HUD.show(L("글을 넣을 자리가 좁습니다")); return }
        let from = reel.source(g.lowerBound), last = Self.lastNote
        var n = Note(start: from, end: max(from + 1e-7, reel.source(g.upperBound, before: true)), style: last.style, size: last.size)
        n.y = n.style.rest
        // 번호를 매기던 영상이면 새 말풍선도 이어서 매긴다.
        if n.style == .call { n.step = notes.contains(where: \.numbered) }
        n = pointed(n)
        follow(.note); beginEdit()
        notes = (notes + [n]).sorted { $0.start < $1.start }
        pickedNote = n.id; writing = n.id
        show(n)
    }
    /// 글이 보이는 때로 옮긴다.
    private func show(_ n: Note) {
        let j = joined(n), u = reel.joined(time)
        if u < j.start || u >= j.end - 0.01 { seek(reel.source(u < j.start ? j.start : max(j.start, j.end - 0.05))) }
    }
    func pickNote(_ id: UUID?) {
        pickedNote = id
        if let n = pickedWords { if reel.joined(time) < joined(n).start || reel.joined(time) >= joined(n).end { stopPlaying() }; show(n) }
    }
    /// 영상 위에서 글을 쓰기 시작한다.
    func write(_ id: UUID) {
        guard progress == nil, writing != id, let n = notes.first(where: { $0.id == id }) else { return }
        finishWriting(); stopPlaying()
        pickedNote = id; show(n)
        beginEdit(); writing = id; noted = true
    }
    /// 쓰는 동안 글을 그때그때 옮겨 담는다.
    func type(_ s: String) { if let i = notes.firstIndex(where: { $0.id == writing }), notes[i].text != s { notes[i].text = String(s.prefix(Note.longest)) } }
    /// 다 쓴 글을 담는다. 비었으면 글을 없앤다. 넣고 쓴 것까지 한 번에 취소된다.
    func finishWriting() {
        guard let id = writing else { return }
        writing = nil
        if let i = notes.firstIndex(where: { $0.id == id }) {
            notes[i].text = notes[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if notes[i].blank { notes.remove(at: i); if pickedNote == id { pickedNote = nil } }
        }
        endEdit()
    }
    /// 고른 글을 바꾼다. 쓰는 중이면 쓰던 일에 함께 담긴다.
    func changeNote(_ change: (inout Note) -> Void) {
        guard progress == nil, let i = notes.firstIndex(where: { $0.id == pickedNote }) else { return }
        var n = notes[i]
        change(&n)
        guard n != notes[i] else { return }
        // 번호나 모양을 바꿔 보일 것이 없어지면 바로 쓰게 한다. 쓰지 않고 나가면 글이 사라지고 한 번에 되돌린다.
        if n.blank, writing != n.id, before == nil { write(n.id) }
        if writing == n.id || before != nil { notes[i] = n } else { edit { notes[i] = n } }
    }
    /// 직접 옮기지 않았으면 모양에 어울리는 자리로 함께 옮긴다.
    func setNote(_ s: Note.Style) {
        changeNote { n in if n.x == 0.5, n.y == n.style.rest { n.y = s.rest }; n.style = s; n = self.pointed(n) }
        remember()
    }
    func setNote(size: Double) { changeNote { $0.size = size }; remember() }
    /// 모서리를 끌어 바꾼다. 작게, 보통, 크게에 가까우면 붙는다.
    func stretchNote(_ size: Double) {
        let s = min(Note.most, max(Note.least, size)), to = Note.sizes.first { abs($0 / s - 1) < 0.035 } ?? (s * 100).rounded() / 100
        guard let was = pickedWords?.size, was != to else { return }
        if Note.sizes.contains(to) { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        setNote(size: to)
    }
    /// 다음에 넣는 글도 마지막에 고른 모양과 크기를 쓴다.
    private func remember() { if let n = pickedWords { Self.lastNote = (n.style, n.size) } }
    static var lastNote: (style: Note.Style, size: Double) {
        get {
            let v = defaults?.string(forKey: "noteStyle")?.split(separator: " ")
            return (v?.first.flatMap { Note.Style(rawValue: String($0)) } ?? .pill, v?.last.flatMap { Double($0) }.flatMap { (Note.least...Note.most).contains($0) ? $0 : nil } ?? 1)
        }
        set { defaults?.set("\(newValue.style.rawValue) \(newValue.size)", forKey: "noteStyle") }
    }
    /// 단축키 기호를 쓰던 자리에 넣는다.
    func typeKey(_ k: String) {
        if writing != nil, let pen { pen.insertText(k, replacementRange: pen.selectedRange()); return }
        guard let n = pickedWords else { return }
        write(n.id); type(n.text + (n.text.isEmpty || n.text.last.map { "⌘⌥⇧⌃ ".contains($0) } == true ? "" : " ") + k)
    }
    func removeNote() {
        guard progress == nil, let p = pickedNote else { return }
        if writing == p { writing = nil; notes.removeAll { $0.id == p }; endEdit() } else { edit { notes.removeAll { $0.id == p } } }
        pickedNote = nil
    }
    /// 이웃과 겹치지 않는 데까지만 바꾼다. d는 이은 때, from은 끌기 시작할 때의 글.
    func drag(_ from: Note, _ part: Part, by d: Double) {
        guard let i = notes.firstIndex(where: { $0.id == from.id }) else { return }
        let lo = i > 0 ? reel.joined(notes[i - 1].end) : 0, hi = i + 1 < notes.count ? reel.joined(notes[i + 1].start) : reel.total, j = joined(from)
        switch part {
        case .whole: let k = min(hi - j.end, max(lo - j.start, d)); notes[i].start = reel.source(j.start + k); notes[i].end = reel.source(j.end + k, before: true)
        case .start: notes[i].start = reel.source(min(j.end - Note.shortest, max(lo, j.start + d)))
        case .end: notes[i].end = reel.source(max(j.start + Note.shortest, min(hi, j.end + d)), before: true)
        }
    }

    // MARK: 복사

    static let noteType = NSPasteboard.PasteboardType("io.github.dqdq4197.peeko.note")
    /// 점검할 때는 사용자의 클립보드 대신 다른 것을 쓴다.
    static var board: NSPasteboard = .general
    var pastes: Bool { Self.board.availableType(from: [Self.noteType, .string]) != nil && Self.board.types?.contains(.fileURL) != true }
    func copyNote(_ to: NSPasteboard? = nil) {
        let board = to ?? Self.board
        guard let n = pickedWords, let d = try? JSONEncoder().encode(n) else { return }
        board.clearContents(); board.setData(d, forType: Self.noteType); board.setString(n.text, forType: .string)
        HUD.show(L("글을 복사했습니다. ⌘V로 재생선 자리에 붙입니다"))
    }
    /// 복사한 글이나 다른 앱에서 복사한 글자를 재생선 자리에 붙인다.
    @discardableResult func pasteNote(_ from: NSPasteboard? = nil) -> Bool {
        let board = from ?? Self.board
        guard progress == nil, writing == nil else { return false }
        var n: Note
        if let d = board.data(forType: Self.noteType), let v = try? JSONDecoder().decode(Note.self, from: d), let c = Note.checked([v], .infinity).first { n = c }
        else if board.types?.contains(.fileURL) != true, let s = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let last = Self.lastNote; n = Note(start: 0, end: Note.usual, text: String(s.prefix(Note.longest)), style: last.style, size: last.size); n.y = n.style.rest
        } else { return false }
        stopPlaying()
        // 글 위에서 붙이면 그 글의 바로 뒤에 놓는다.
        var u = reel.joined(time)
        if let on = note(at: u) { u = on.end }
        guard u < reel.total - 0.05, let g = noteGap(at: reel.source(u)) else { HUD.show(L("글을 넣을 자리가 좁습니다")); return true }
        let end = min(g.lowerBound + max(Note.shortest, n.length), joinedNotes.map(\.start).filter { $0 >= g.lowerBound }.min() ?? reel.total)
        n.id = UUID(); n.start = reel.source(g.lowerBound); n.end = max(n.start + 1e-7, reel.source(end, before: true)); n = pointed(n)
        edit { notes = (notes + [n]).sorted { $0.start < $1.start } }
        follow(.note); pickNote(n.id)
        return true
    }
    /// 자판의 ⌫와 ⌦로 고른 것을 지운다. 버튼의 단축키는 자판이 보내는 글자(7F)를 알아듣지 못할 때가 있어 직접 받는다.
    func eraseKey(_ e: NSEvent) -> Bool {
        guard [51, 117].contains(e.keyCode), e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, progress == nil, hasPick else { return false }
        if let r = e.window?.firstResponder, r is NSText { return false }
        removePick(); return true
    }
    /// 고른 글의 ⌘C와 ⌘V. 고른 글이 없으면 ⌘C는 영상을 복사한다.
    func noteKey(_ e: NSEvent) -> Bool {
        guard progress == nil, e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, !(e.window?.firstResponder is NSText) else { return false }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "c" where pickedWords != nil: copyNote(); return true
        case "v": return pasteNote()
        default: return false
        }
    }
}
