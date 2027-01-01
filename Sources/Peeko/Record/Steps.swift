import AppKit
import SwiftUI

/// 화살표로 재생 위치와 고른 것을 옮기는 일. 때는 모두 이은 때로 센다.
extension MovieModel {
    /// 화살표 키를 받는다. ← →는 한 장면, ⇧는 1초, ↑ ↓는 클릭한 때와 자른 곳, ⌥는 고른 것을 옮긴다.
    /// SwiftUI 단축키는 화살표에서 ⇧와 ⌥를 헷갈려 창에서 바로 받는다.
    func arrow(_ e: NSEvent) -> Bool {
        let way: Int, flat: Bool
        switch e.keyCode { case 123: (way, flat) = (-1, true); case 124: (way, flat) = (1, true); case 126: (way, flat) = (-1, false); case 125: (way, flat) = (1, false); default: return false }
        // 글자를 쓰거나 막대를 잡고 있으면 그쪽에 맡긴다.
        if let r = e.window?.firstResponder, r is NSText || r is NSControl { return false }
        guard progress == nil else { return false }
        let far = e.modifierFlags.contains(.shift)
        switch (e.modifierFlags.intersection([.command, .control, .option]), flat) {
        case ([], true): if far { leap(Double(way)) } else { step(way) }
        case ([], false): if far { return false }; hop(way)
        case (.option, true): if let i = movable { moveClip(i, to: i + way); return true }; guard canNudge else { return false }; nudge(Double(way) * (far ? 1 : beat))
        default: return false
        }
        return true
    }
    /// 장면 n개만큼 옮긴다. 장면 사이에 있었으면 다음 장면의 처음에 맞춘다.
    func step(_ n: Int) {
        let k = reel.joined(time) / beat, near = k.rounded(), on = abs(k - near) < 0.05
        go(((on ? near + Double(n) : n > 0 ? k.rounded(.up) + Double(n - 1) : k.rounded(.down) + Double(n + 1))) * beat)
    }
    func leap(_ seconds: Double) { go(reel.joined(time) + seconds) }
    /// ↑ ↓로 건너뛰는 곳: 남길 구간의 양 끝, 이음매, 클릭한 때, 줌이 시작하는 때.
    var stops: [Double] {
        let t = trim
        var all = reel.clips.dropFirst().map { reel.joined($0.start) } + clicks.filter { !reel.isCut($0.t) }.map { reel.joined($0.t) }
        if zoomOn { all += joinedZooms.map(\.start) }
        all += joinedNotes.map(\.start) + signs.map { joined($0).start } + spoken.map(\.at)
        all = [t.start] + all.filter { $0 > t.start + 0.02 && $0 < t.end - 0.02 }.sorted() + [t.end]
        // 거의 같은 때가 겹치면 한 번만 멈춘다.
        return all.reduce(into: []) { if let l = $0.last, $1 - l < 0.02 { return }; $0.append($1) }
    }
    func hop(_ way: Int) {
        let u = reel.joined(time), to = way > 0 ? stops.first { $0 > u + 0.01 } : stops.last { $0 < u - 0.01 }
        if let to { go(to) }
    }
    private func go(_ u: Double) {
        guard progress == nil else { return }
        stopPlaying()
        let u = min(reel.total, max(0, u))
        seek(reel.source(u)); reveal(u, stripWidth)
    }

    /// 고른 줌, 내 모습 구간, 효과음, 음악을 조금씩 옮긴다. 조각은 옮길 수 없다.
    var canNudge: Bool { progress == nil && (pickedZoom != nil || pickedPart != nil || pickedWords != nil || pickedMark != nil || pickedEffect != nil || pickedSay != nil || pickedTune != nil && tune != nil) }
    func nudge(_ seconds: Double) {
        guard canNudge, before == nil, let id = pickedZoom?.id ?? pickedPart?.id ?? pickedWords?.id ?? pickedMark?.id ?? pickedEffect ?? pickedSay ?? pickedTune else { return }
        stopPlaying()
        let go = { [self] in
            if let z = pickedZoom { drag(z, .whole, by: seconds) }
            else if let s = pickedPart { drag(s, .whole, by: seconds) }
            else if let n = pickedWords { drag(n, .whole, by: seconds) }
            else if let s = pickedMark { drag(s, .whole, by: seconds) }
            else if let e = effects.first(where: { $0.id == pickedEffect }), let p = place(e) { moveEffect(e.id, to: p.hit + seconds) }
            else if let p = spoken.first(where: { $0.say.id == pickedSay }) { dragSay(p, .whole, by: seconds) }
            else if let t = tune, let s = songs[t.file] { let p = t.span(trim.length, s.seconds); dragMusic(.whole, t, a: p.from, b: p.to, by: seconds) }
        }
        let steps = done.count
        edit(go)
        // 이어서 누른 것은 처음 누르기 전으로 한 번에 돌아간다.
        if let n = nudged, n.id == id, Moment.date.timeIntervalSince(n.at) < 0.8, done.count == steps + 1, steps > 0 { done.removeLast() }
        nudged = done.count == steps && nudged?.id != id ? nil : (Moment.date, id)
    }
}
