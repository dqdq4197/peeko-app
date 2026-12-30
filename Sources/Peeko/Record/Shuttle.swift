import AppKit

/// 자판으로 앞뒤로 훑어보고, 고른 것을 되풀이해 보는 일.
extension MovieModel {
    /// J는 거꾸로, K는 멈춤, L은 앞으로. 같은 쪽을 다시 누르면 두 배씩 빨라진다. /는 고른 것을 되풀이한다.
    /// 한글 입력 상태에서도 듣도록 글자가 아니라 누른 자리로 본다.
    func shuttleKey(_ e: NSEvent) -> Bool {
        guard [38, 40, 37, 44].contains(e.keyCode), e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, progress == nil, take == nil, !(e.window?.firstResponder is NSText) else { return false }
        // 누르고 있으면 저절로 빨라지지 않게 처음 한 번만 듣는다.
        if e.isARepeat { return true }
        switch e.keyCode { case 38: shuttle(-1); case 37: shuttle(1); case 40: stopPlaying(); default: replay() }
        return true
    }
    static let fastest = 8.0
    /// way는 앞(1)이나 뒤(-1). 반대쪽으로 가고 있었으면 보통 빠르기로 돌아선다.
    func shuttle(_ way: Double) {
        guard progress == nil, take == nil else { return }
        finishWriting()
        guard playing else {
            let now = reel.joined(time)
            if way < 0, now <= trim.start + 0.05 { return }
            if way > 0 { rewind() } else if now > trim.end { seek(reel.clips.last!.end) }
            deck.play(from: trim.start, until: trim.end, pace: way); return
        }
        deck.shift(deck.pace * way > 0 ? way * min(Self.fastest, abs(deck.pace) * 2) : way)
    }
    /// 끝까지 본 뒤에 누르면 처음부터 시작한다.
    func rewind() { let now = reel.joined(time); if now < trim.start - 0.01 || now >= trim.end - 0.05 { seek(reel.clips[0].start) } }

    /// 고른 것이 놓인 구간(이은 때). 고른 것이 없으면 남길 구간 전부다.
    var pickedStretch: ClosedRange<Double> {
        var r: (Double, Double)?
        if let i = reel.clips.firstIndex(where: { $0.id == pickedClip }) { let a = reel.clips[..<i].reduce(0) { $0 + $1.length }; r = (a, a + reel.clips[i].length) }
        else if let z = joinedZooms.first(where: { $0.id == picked }) { r = (z.start, z.end) }
        else if let s = joinedSpans.first(where: { $0.id == pickedSpan }) { r = (s.start, s.end) }
        else if let n = joinedNotes.first(where: { $0.id == pickedNote }) { r = (n.start, n.end) }
        else if let s = pickedMark { r = joined(s) }
        else if let c = pickedLine { r = (c.start, c.end) }
        else if let s = spoken.first(where: { $0.say.id == pickedSay }) { r = (s.at, s.at + s.length) }
        else if let e = effects.first(where: { $0.id == pickedEffect }), let p = place(e) { r = (p.at, p.at + p.length) }
        else if let t = tune, t.id == pickedTune, let s = songs[t.file] { let p = t.span(trim.length, s.seconds); r = (trim.start + p.from, trim.start + p.to) }
        let all = trim, a = max(all.start, r?.0 ?? all.start), b = min(all.end, r?.1 ?? all.end)
        // 짧은 효과음은 앞뒤를 조금 보태야 무엇인지 들린다.
        if b - a < Self.shortestReplay { let m = (a + b) / 2, h = Self.shortestReplay / 2, lo = max(all.start, min(m - h, all.end - 2 * h)); return lo...max(lo, min(all.end, lo + 2 * h)) }
        return a...b
    }
    static let shortestReplay = 0.5
    /// 고른 것을 처음부터 되풀이한다. 되풀이하고 있으면 멈춘다.
    func replay() {
        guard progress == nil, take == nil else { return }
        if looping { stopPlaying(); return }
        finishWriting(); stopPlaying()
        let r = pickedStretch
        seek(reel.source(r.lowerBound)); deck.play(from: trim.start, until: trim.end, over: r)
    }
}
