import AVFoundation
import AppKit
import SwiftUI

extension Color { static let zoom = Color(red: 0.49, green: 0.34, blue: 0.9) }

/// 줌을 고치는 일. 끌거나 벌리는 동안의 변화는 한 번의 취소로 되돌린다.
extension MovieModel {
    var activeZooms: [Zoom] { zoomOn ? zooms : [] }
    /// 이은 때로 옮긴 줌. 지운 곳을 지나도 다가가고 돌아오는 움직임이 끊기지 않는다. 거의 다 지워진 줌은 뺀다.
    var joinedZooms: [Zoom] {
        guard zoomOn, !zooms.isEmpty else { return [] }
        let key = zoomKey
        if let m = settled.shown, m.key == key { return m.all }
        let all = paced.map { reel.joined($0) }.filter { $0.length >= 0.3 }; settled.shown = (key, all); return all
    }
    var zoomKey: Placed.ZoomKey { .init(reel: reelTurn, zooms: settled.zooms, on: zoomOn, slot: slot, smooth: raw == nil ? 0 : shownLook.smooth, crop: crop) }
    /// 조각이 바뀐 횟수. 번호만 읽으면 화면이 조각을 지켜보지 못하므로 조각도 함께 읽는다.
    var reelTurn: Int { _ = reel; return settled.reel }
    /// 시간 줄에 놓인 줌(이은 때). 거의 다 지워진 줌은 뺀다.
    var laidZooms: [Zoom] {
        let z = zooms, key = Placed.NoteKey(reel: reelTurn, notes: settled.zooms)
        if let m = settled.laid, m.key == key { return m.all }
        let all = z.map { reel.joined($0) }.filter { $0.length >= 0.3 }; settled.laid = (key, all); return all
    }
    /// 보이는 포인터에 맞춘 줌(원본의 때). 화면을 그릴 때마다 쓰므로 바뀔 때만 다시 구한다.
    private var paced: [Zoom] {
        let b = slot, now = b == CGSize(width: 1, height: 1) ? activeZooms : activeZooms.map { $0.widened(clicks, b, area) }
        guard raw != nil, !now.isEmpty else { return now }
        let smooth = shownLook.smooth
        if let k = pacing, k.smooth == smooth, k.from == now { return k.to }
        let to = now.map(pace)
        pacing = (now, smooth, to)
        return to
    }
    /// 보이는 포인터가 움직이는 때에 맞춘다.
    func pace(_ z: Zoom) -> Zoom {
        guard let raw else { return z }
        let show = PointerShow(track: raw.track, images: [], look: shownLook), w = raw.track.width, h = raw.track.height
        return z.paced(clicks) { show.place($0).map { CGPoint(x: $0.x / w, y: $0.y / h) } }
    }
    func paced(_ z: Zoom) -> Zoom { paced.first { $0.id == z.id } ?? z }
    var now: MovieNote.Work { .init(on: zoomOn, zooms: zooms, clips: reel.isWhole ? nil : reel.clips, stage: stage == Stage() ? nil : stage, pointer: look, sound: levels.contains { $0 != 1 } ? levels : nil, tunes: tunes.isEmpty ? nil : tunes, effects: effects.isEmpty ? nil : effects, effectLevel: effectLevel == 1 ? nil : effectLevel, face: face == faceBase ? nil : face, pan: panWork == PanWork() ? nil : panWork, notes: notes.isEmpty ? nil : notes, captions: captions.isEmpty ? nil : captions, captionLook: captions.isEmpty ? nil : captionLook, says: says.isEmpty ? nil : says, sayLevel: sayLevel == 1 ? nil : sayLevel, raw: polished ? nil : true, crop: crop, stock: stock.isPlain ? nil : stock.all, signs: signs.isEmpty ? nil : signs, secrets: secrets) }
    func keep() { note(now) }
    var pickedZoom: Zoom? { zoomOn ? zooms.first { $0.id == picked } : nil }
    /// 미리보기를 끌어 보여 줄 곳을 맞출 수 있는지.
    var canAim: Bool { !playing && progress == nil && !cropping && pickedZoom.map { time >= $0.start && time <= $0.end } == true }
    /// 클릭한 곳대로의 줌에서 달라졌는지.
    var strayed: Bool {
        let a = Zoom.auto(clicks.filter(area.holds), duration: duration)
        return a.count != zooms.count || zip(a, zooms).contains { $0.start != $1.start || $0.end != $1.end || $0.scale != $1.scale || $0.stops != $1.stops }
    }

    func beginEdit() { finishWriting(); if before == nil { before = now } }
    func endEdit() {
        guard let b = before else { return }
        if !stock.isPlain { var r = reel; r.mend(); if r != reel { reel = r } }
        before = nil; stageTouch = nil; lookTouch = nil; faceTouch = nil
        defer { findBeat() }
        let now = now
        guard b != now else { return }
        undone = []; done.append(b)
        note(now)
        if b.clips != now.clips || b.stock != now.stock { settle() } else if b.tunes != now.tunes || b.effects != now.effects || b.says != now.says || b.raw != now.raw || b.sayLevel != now.sayLevel, refresh() { seek(time) } else if remakes, !clean { renew() }
    }
    /// 조각이 바뀐 뒤 재생할 동영상과 위치를 맞춘다.
    private func settle() { refresh(); if pickedClip != nil, !reel.clips.contains(where: { $0.id == pickedClip }) { pickedClip = nil }; seek(time) }
    func edit(_ run: () -> Void) { beginEdit(); run(); endEdit() }
    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    func undo() { step(&done, &undone) }
    func redo() { step(&undone, &done) }
    private func step(_ from: inout [MovieNote.Work], _ to: inout [MovieNote.Work]) {
        guard before == nil, progress == nil, let w = from.popLast() else { return }
        to.append(now); stageTouch = nil; lookTouch = nil; faceTouch = nil
        wear(w)
        settle()
        if cropping { readCrop() }
        if pickedZoom == nil { picked = nil }
        if tune?.id != pickedTune { pickedTune = nil }
        if !effects.contains(where: { $0.id == pickedEffect }) { pickedEffect = nil }
        if !says.contains(where: { $0.id == pickedSay }) { pickedSay = nil }
        if pickedPart == nil { pickedSpan = nil }
        if pickedWords == nil { pickedNote = nil }
        if pickedMark == nil { pickedSign = nil }
        if pickedLine == nil { pickedCaption = nil }; askedWord = nil
        note(w)
    }

    /// 처음 켜면 클릭한 곳에 줌을 놓는다. 끄면 고친 것은 그대로 두고 쓰지만 않는다.
    func setZoom(_ on: Bool) {
        edit { zoomOn = on; if on, zooms.isEmpty { zooms = Zoom.auto(clicks.filter(area.holds), duration: duration) } }
        if !on { picked = nil }
    }
    func resetZooms() { edit { zooms = Zoom.auto(clicks.filter(area.holds), duration: duration) }; picked = nil }

    /// 고른 줌이 보이게 재생 위치도 그 안으로 옮긴다.
    func pick(_ id: UUID?) {
        picked = id
        if let z = pickedZoom { hold(z) }
    }
    /// 다 다가간 때로 옮긴다.
    func hold(_ z: Zoom) {
        let held = reel.joined(paced(z)).held, u = reel.joined(time)
        guard !held.contains(u) else { return }
        stopPlaying()
        seek(reel.source(min(held.upperBound, max(held.lowerBound, u))))
    }
    @discardableResult func addZoom(at t: Double, scale: Double = 2, center: CGPoint? = nil) -> UUID? {
        guard let j = gap(at: t) else { return nil }
        let from = reel.source(j.lowerBound), g = from...max(from + 1e-7, reel.source(j.upperBound, before: true))
        // 가까이에 클릭이 있으면 그곳을, 없으면 가운데를 본다.
        let near = clicks.filter { g.contains($0.t) && area.holds($0) }.min { abs($0.t - t) < abs($1.t - t) }
        let c = center ?? near.map { CGPoint(x: $0.x, y: $0.y) } ?? CGPoint(x: area.midX, y: area.midY)
        let z = Zoom(start: g.lowerBound, end: g.upperBound, scale: scale, stops: [.init(t: g.lowerBound, x: c.x, y: c.y)])
        zooms = (zooms + [z]).sorted { $0.start < $1.start }
        return z.id
    }
    func insertZoom() { guard progress == nil else { return }; stopPlaying(); var id: UUID?; edit { id = addZoom(at: time) }; if let id { pick(id) } }
    /// 새 줌을 넣을 빈 자리(이은 때).
    func gap(at t: Double) -> ClosedRange<Double>? { zooms.map { reel.joined($0) }.gap(at: reel.joined(t), duration: reel.total) }
    func removePicked() {
        guard let p = picked, progress == nil else { return }
        edit { zooms.removeAll { $0.id == p } }
        picked = nil
    }
    func setScale(_ s: Double) { guard let i = index(picked) else { return }; zooms[i].scale = min(Zoom.scales.upperBound, max(Zoom.scales.lowerBound, s)) }

    enum Part { case start, end, whole }
    /// 이웃한 줌과 겹치지 않는 데까지만 바꾼다. d는 이은 때, from은 끌기 시작할 때의 줌.
    func drag(_ from: Zoom, _ part: Part, by d: Double) {
        guard let i = index(from.id) else { return }
        let lo = i > 0 ? reel.joined(zooms[i - 1].end) : 0, hi = i + 1 < zooms.count ? reel.joined(zooms[i + 1].start) : reel.total
        let old = from, from = reel.joined(from)
        var z = from
        switch part {
        case .whole: z.shift(min(hi - from.end, max(lo - from.start, d)))
        case .start: z.start = min(from.end - Zoom.shortest, max(lo, from.start + d))
        case .end: z.end = max(from.start + Zoom.shortest, min(hi, from.end + d))
        }
        // 움직인 끝만 원본의 때로 되돌린다.
        var out = old
        if part != .end { out.start = reel.source(z.start) }
        if part != .start { out.end = reel.source(z.end, before: true) }
        if part == .whole { for i in out.stops.indices { out.stops[i].t = reel.source(z.stops[i].t) } }
        zooms[i] = out
    }
    /// 보이는 화면을 끈 만큼(보이는 크기의 비율) 보여 줄 곳을 옮긴다.
    func aim(_ dx: Double, _ dy: Double) {
        guard let i = index(picked) else { return }
        let z = paced(zooms[i]), n = z.stop(at: time), v = view(reel.joined(time)), b = slot, a = area
        settleStops(i, z)
        func moved(_ c: Double, _ d: Double, _ w: Double, _ b: Double, _ lo: Double, _ hi: Double) -> Double { let half = 0.5 * b / zooms[i].scale; return min(hi - half, max(lo + half, min(hi - half, max(lo + half, c)) - d * w)) }
        zooms[i].stops[n].x = moved(zooms[i].stops[n].x, dx, v.width, b.width, a.minX, a.maxX)
        zooms[i].stops[n].y = moved(zooms[i].stops[n].y, dy, v.height, b.height, a.minY, a.maxY)
    }
    /// 틀이 좁아 더 들르던 곳도 직접 맞추기 시작하면 제 자리로 삼는다.
    func settleStops(_ i: Int, _ z: Zoom) { if z.stops.count != zooms[i].stops.count { zooms[i].stops = z.stops.map { .init(t: $0.t, x: $0.x, y: $0.y) } } }
    private func index(_ id: UUID?) -> Int? { id.flatMap { id in zooms.firstIndex { $0.id == id } } }
}

/// 동영상 미리보기. 줌을 그대로 보여 주고, 끌어서 보여 줄 곳을, 두 손가락으로 벌려 배율을 바꾼다.
struct MovieStage: NSViewRepresentable {
    let model: MovieModel
    func makeNSView(context: Context) -> Screen { Screen(model) }
    func updateNSView(_ v: Screen, context: Context) {}
    static func dismantleNSView(_ v: Screen, coordinator: ()) { v.stop() }

    final class Screen: NSView {
        private let model: MovieModel, clip = CALayer(), pane = CALayer(), sheet = CALayer(), backdrop = BackdropLayers(), cut = CAShapeLayer(), marks = PointerLayers(), ghost = GhostLayer(), person = FaceLayers(), trimmer = CropLayers(), signs = SignLayers(), words: NoteStage
        /// 글을 잡고 있는 손. from은 누른 곳, at은 글 상자의 처음 가운데.
        private var hold: (id: UUID, from: CGPoint, at: CGPoint, moved: Bool)?
        /// 글의 모서리를 잡고 있는 손. rest는 움직이지 않는 곳, from은 누른 곳.
        private var tug: (rest: CGPoint, from: CGPoint, size: Double, moved: Bool)?
        /// 지금 보이는 자리. 배경을 바꾸면 새 자리로 부드럽게 옮겨 간다. air는 배경이 있을 때 둘레에 두는 틈.
        private(set) var spot: Layout, air: CGFloat
        /// old는 이은 동영상을 바꿔 끼우는 동안 보이던 장면.
        private var film: AVPlayerLayer, old: AVPlayerLayer?
        private var ticker: FrameTicker?
        private(set) var shown = CGRect.unit
        /// 보이는 장면이 포인터 없는 화면인지.
        private var bare: Bool
        /// 끌어서 포인터 크기를 바꾸는 중이면 처음의 크기와 자리.
        private var pull: (size: Double, from: CGPoint)?, over = false
        /// 끌어서 맞출 수 있는지. 손 모양 커서는 포인터가 움직일 때 직접 바꾼다. 커서 자리(cursor rect)로 두면, 패널이 바뀌는 동안
        /// 다시 정해지면서 SwiftUI가 클릭할 곳을 잘못 기억해 재생 단추와 시간 줄이 눌리지 않게 된다.
        var aiming: Bool { model.canAim || model.canPan }
        private var handed = false
        private func hand(_ on: Bool) { if on { NSCursor.openHand.set() } else if handed { NSCursor.arrow.set() }; handed = on }
        private var last: CGPoint?, moved = false, sliding = false, pinch: Double?
        init(_ model: MovieModel) {
            self.model = model; film = model.deck.screen(); bare = model.clean; words = NoteStage(model)
            spot = model.sight; air = model.cropping || model.dressed.backdrop != nil ? 1 : 0; shown = model.sight(at: model.reel.joined(model.time))
            super.init(frame: .zero)
            wantsLayer = true; layer?.masksToBounds = true; layer?.addSublayer(ghost.layer)
            clip.masksToBounds = true; pane.anchorPoint = .zero; clip.addSublayer(pane)
            add(film)
            clip.addSublayer(signs.layer); clip.addSublayer(marks.layer); clip.addSublayer(person.layer)
            sheet.masksToBounds = true
            for l in [backdrop.back, backdrop.shade, clip] { sheet.addSublayer(l) }
            layer?.addSublayer(sheet); addSubview(words); layer?.addSublayer(trimmer.layer); layer?.addSublayer(signs.knobs)
            setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(L("동영상 미리 보기"))
        }
        required init?(coder: NSCoder) { fatalError() }
        private func add(_ f: AVPlayerLayer) { f.videoGravity = .resize; f.anchorPoint = .zero; pane.insertSublayer(f, at: 0) }
        /// 새 장면이 준비된 뒤에 옛 장면을 걷어 깜빡이지 않는다.
        private func swap() {
            guard old != nil || !model.deck.isOn(film) else { return }
            // 층을 넣고 뺄 때 저절로 생기는 흐려짐을 끈다.
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            if !model.deck.isOn(film) { old?.removeFromSuperlayer(); old = film; film = model.deck.screen(); add(film); place() }
            if old != nil, film.isReadyForDisplay, !model.seeking { old?.removeFromSuperlayer(); old = nil }
            // 보이는 장면에 포인터가 찍혀 있으면 겹쳐 그리지 않는다.
            if old == nil { bare = model.clean }
        }
        override func viewDidMoveToWindow() { stop(); if window != nil { ticker = FrameTicker(self) { [weak self] in self?.tick() } } }
        func stop() { ticker?.stop(); ticker = nil }
        /// 배경까지의 자리와 영상 화소 하나가 차지하는 길이.
        private var sheetPlace: (frame: CGRect, k: CGFloat) {
            let r = AVMakeRect(aspectRatio: spot.out.size, insideRect: bounds.insetBy(dx: min(16, bounds.width / 8) * air, dy: min(16, bounds.height / 8) * air))
            return (r, r.width / spot.out.width)
        }
        /// 영상이 놓인 자리.
        /// 표시에 나온 손잡이의 수.
        var grips: Int { signs.shown }
        var room: CGRect {
            let s = sheetPlace
            return CGRect(x: s.frame.minX + (spot.card.minX - spot.out.minX) * s.k, y: s.frame.minY + (spot.card.minY - spot.out.minY) * s.k, width: spot.card.width * s.k, height: spot.card.height * s.k)
        }
        /// 틀의 비율이 바뀌는 동안에도 영상이 찌그러지지 않게, 보일 곳을 지금 틀의 비율에 맞춘다.
        var seen: CGRect {
            let a = model.size.width / max(1, model.size.height), k = spot.card.width / max(1, spot.card.height) / a, now = shown.width / shown.height
            guard abs(now / k - 1) > 0.004 else { return shown }
            let w = min(shown.width, shown.height * k), h = min(shown.height, shown.width / k)
            return CGRect(x: shown.midX - w / 2, y: shown.midY - h / 2, width: w, height: h)
        }
        var ghosted: Float { ghost.layer.opacity }
        /// 잘리는 곳까지 편 영상 전체의 자리.
        private func beyond() {
            let r = room, v = seen, a = model.area, w = r.width / v.width, h = r.height / v.height
            ghost.update(model.filling && !model.cropping && !live && !model.playing && model.progress == nil && !model.seeking, item: model.deck.item, at: model.reel.joined(model.time),
                         frame: CGRect(x: r.minX + (a.minX - v.minX) * w, y: r.minY + (v.maxY - a.maxY) * h, width: a.width * w, height: a.height * h), area: a, still: still)
        }
        override func layout() { super.layout(); place() }
        private func place() {
            let r = room, v = seen, whole = sheetPlace
            guard r.width > 0, r.height > 0 else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            sheet.frame = whole.frame
            clip.frame = r.offsetBy(dx: -whole.frame.minX, dy: -whole.frame.minY)
            round(whole.k)
            // 자르는 동안에는 배경이 보이지 않으니 그리지 않는다.
            if !model.cropping { backdrop.fill(model.worn, model.renderer, crop: model.canvasDrawing.crop, aspect: whole.frame.width / whole.frame.height, still: still) }
            // 화면이 틀보다 작으면 배경과 그림자, 둥근 모서리가 그 화면을 따른다.
            open(whole.k)
            backdrop.place(spot, out: whole.frame, card: hole == nil || model.cropping ? clip.frame : gap.offsetBy(dx: clip.frame.minX, dy: clip.frame.minY), k: whole.k)
            for f in [film, old].compactMap({ $0 }) {
                f.bounds = CGRect(origin: .zero, size: r.size)
                f.position = CGPoint(x: -v.minX / v.width * r.width, y: -(1 - v.maxY) / v.height * r.height)
                f.transform = CATransform3DMakeScale(1 / v.width, 1 / v.height, 1)
            }
            CATransaction.commit()
        }
        /// 지금 보이는 화면이 틀에서 차지하는 자리. 틀을 다 채우면 nil. gap은 그 자리를 틀의 왼쪽 아래에서 잰 것.
        private(set) var hole: CGRect?
        var gap: CGRect { let r = clip.bounds, h = hole ?? .unit; return CGRect(x: h.minX * r.width, y: (1 - h.maxY) * r.height, width: h.width * r.width, height: h.height * r.height) }
        private func open(_ k: CGFloat) {
            pane.bounds = clip.bounds; pane.position = .zero
            hole = model.stock.isPlain ? nil : model.holes.at(live ? model.playhead : model.reel.joined(model.time), view: seen)
            guard hole != nil, model.dressed.backdrop != nil, !model.cropping else { pane.mask = nil; return }
            var p = spot; p.card = gap; p.radii = spot.radii.map { $0 * k }
            slot.frame = pane.bounds; slot.path = p.cardPath; if pane.mask !== slot { pane.mask = slot }
        }
        private let slot = CAShapeLayer()
        /// 모서리마다 반지름이 다른 동안(위치를 옮기는 중)에만 모양을 따로 오려 낸다.
        private func round(_ k: CGFloat) {
            let r = spot.radii.map { $0 * k }, top = r.max() ?? 0
            if r.allSatisfy({ $0 < 0.3 || abs($0 - top) < 0.3 }) {
                clip.mask = nil; clip.cornerRadius = top < 0.3 ? 0 : top
                let names: [CACornerMask] = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner, .layerMinXMaxYCorner]
                clip.maskedCorners = zip(names, r).reduce(into: []) { if $1.1 >= 0.3 { $0.insert($1.0) } }
            } else {
                var p = spot; p.card = clip.bounds; p.radii = r
                clip.cornerRadius = 0; cut.frame = clip.bounds; cut.path = p.cardPath; clip.mask = cut
            }
        }
        /// 배경을 바꾼 만큼 자리를 옮긴다.
        private func settle() -> Bool {
            let goal = model.sight, wide: CGFloat = model.cropping || model.dressed.backdrop != nil ? 1 : 0
            guard goal != spot || air != wide || tint != model.worn else { ticked = Moment.now; warm = 0; return false }
            tint = model.worn
            // 화면 주사율이 달라도 같은 빠르기로 다가간다. 멈춰 있다가 떠날 때는 살며시 떠난다.
            let now = Moment.now, dt = min(0.02, max(0.004, now - ticked))
            warm = min(1, warm + dt / 0.1)
            let k: CGFloat = still ? 1 : (1 - exp(-CGFloat(dt) * 16)) * CGFloat(warm), next = spot.toward(goal, k), done = still || next.near(goal, max(goal.out.width, goal.out.height) / 3000)
            ticked = now
            spot = done ? goal : next
            air = done ? wide : air + (wide - air) * k
            if done { if wide == 0 { backdrop.clear() }; window?.invalidateCursorRects(for: self) }
            return true
        }
        private var tint: Stage?, ticked = 0.0, warm = 0.0
        private var still: Bool { Motion.still }
        /// 재생 중에는 때에 맞춰, 멈춘 채 배율이나 자리를 바꾸면 부드럽게 따라간다.
        func tick() { model.deck.pair(); swap(); follow(); beyond(); sign(); point(); sit(); write(); edges() }
        /// 남긴 곳이 영상 위에서 차지하는 자리. 자르는 동안에는 틀과 같고, 다른 때에는 보이는 화면 전체다.
        private var kept: CGRect {
            let r = room
            guard model.crop != nil else { return r }
            let c = place(model.area).intersection(r)
            return c.isNull || max(abs(c.minX - r.minX), abs(c.minY - r.minY), abs(c.maxX - r.maxX), abs(c.maxY - r.maxY)) < 0.05 ? r : c
        }
        /// 원본의 자리 a가 지금 화면에서 놓인 곳.
        private func place(_ a: CGRect) -> CGRect {
            let r = room, v = seen, w = r.width / v.width, h = r.height / v.height
            return CGRect(x: r.minX + (a.minX - v.minX) * w, y: r.minY + (v.maxY - a.maxY) * h, width: a.width * w, height: a.height * h)
        }
        /// 남긴 곳에서 보이는 만큼.
        private var open: CGRect { let v = seen.intersection(model.area); return v.isNull ? model.area : v }
        /// 표시를 화면 위에 얹는다.
        private func sign() {
            let r = room
            CATransaction.begin(); CATransaction.setDisableActions(true); if signs.knobs.frame != r { signs.knobs.frame = r }; CATransaction.commit()
            signs.update(model, at: live ? model.playhead : model.reel.joined(model.time), live ? model.playheadSource : model.time, view: seen, size: clip.bounds.size, live: live, still: still)
        }
        /// 멈춰 있어 표시를 다룰 수 있는지.
        private var signing: Bool { !model.playing && !live && !model.cropping && model.progress == nil && model.take == nil && model.writing == nil }
        /// 새 표시를 그릴 수 있는지.
        private var drawing: Bool { signing && model.side == .sign }
        /// 화면의 왼쪽 위에서 잰 자리와, 원본 화면에서의 자리(0~1).
        private func flat(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - room.minX, y: room.maxY - p.y) }
        private func source(_ p: CGPoint) -> CGPoint { let q = flat(p), v = seen, r = room; return CGPoint(x: v.minX + q.x / r.width * v.width, y: v.minY + q.y / r.height * v.height) }
        /// 표시를 잡고 있는 손. knob이 없으면 통째로 옮긴다. id가 없으면 새로 그린다.
        private var draft: (id: UUID?, knob: Int?, from: CGPoint, a: CGPoint, b: CGPoint, moved: Bool)?
        /// p에서 잡히는 표시와 손잡이. 표시 패널이 열려 있지 않으면 선 위만 잡혀, 넓은 상자가 줌 맞추기와 재생을 막지 않는다.
        private func sight(_ p: CGPoint, inside: Bool = false) -> (id: UUID, knob: Int?)? {
            guard signing else { return nil }
            let q = flat(p)
            if let s = signs.sights.first(where: { $0.id == model.pickedSign }), let k = SignLayers.knobs(s).enumerated().map({ ($0.offset, hypot($0.element.x - q.x, $0.element.y - q.y)) }).filter({ $0.1 < 12 }).min(by: { $0.1 < $1.1 }) { return (s.id, k.0) }
            let all = signs.sights.filter { $0.id == model.pickedSign } + signs.sights.filter { $0.word == nil }.sorted { $0.kind.rank > $1.kind.rank }
            return all.first { $0.holds(q, inside: inside || $0.id == model.pickedSign && drawing) }.map { ($0.id, nil) }
        }
        /// p에 있는 찾은 개인정보. 그 패널을 보고 있을 때만 하나씩 뺄 수 있다.
        private func secret(_ p: CGPoint) -> Int? { drawing && model.hunt == nil && model.secretOpen && model.pickedSign == nil && room.contains(p) ? signs.secret(at: flat(p), model).flatMap { $0 < 0 ? nil : $0 } : nil }
        private func pull(_ d: (id: UUID?, knob: Int?, from: CGPoint, a: CGPoint, b: CGPoint, moved: Bool), to p: CGPoint, even: Bool) {
            guard let kind = model.pickedMark?.kind else { return }
            let s = source(p), f = source(d.from), dx = s.x - f.x, dy = s.y - f.y, w = model.size.width, h = model.size.height
            guard d.id == nil || d.knob != nil else {
                // 통째로 옮길 때 화면 밖으로 다 나가지 않게 한다.
                let lo = CGPoint(x: min(d.a.x, d.b.x), y: min(d.a.y, d.b.y)), hi = CGPoint(x: max(d.a.x, d.b.x), y: max(d.a.y, d.b.y))
                let x = min(0.98 - lo.x, max(0.02 - hi.x, dx)), y = min(0.98 - lo.y, max(0.02 - hi.y, dy))
                model.placeSign(CGPoint(x: d.a.x + x, y: d.a.y + y), CGPoint(x: d.b.x + x, y: d.b.y + y)); return
            }
            // 붙박이로 둘 곳과 움직이는 곳. 상자의 손잡이는 맞은편 모서리를 붙잡아 둔다.
            var fix = d.a, to = d.b
            if let k = d.knob {
                if kind == .arrow { if k == 0 { fix = d.b; to = d.a } }
                else { let l = min(d.a.x, d.b.x), r = max(d.a.x, d.b.x), t = min(d.a.y, d.b.y), b = max(d.a.y, d.b.y); to = CGPoint(x: k % 2 == 0 ? l : r, y: k < 2 ? t : b); fix = CGPoint(x: k % 2 == 0 ? r : l, y: k < 2 ? b : t) }
            }
            to = CGPoint(x: min(1, max(0, to.x + dx)), y: min(1, max(0, to.y + dy)))
            if even {
                let x = (to.x - fix.x) * w, y = (to.y - fix.y) * h
                if kind == .arrow { let n = hypot(x, y), a = (atan2(y, x) / (.pi / 4)).rounded() * .pi / 4; to = CGPoint(x: fix.x + cos(a) * n / w, y: fix.y + sin(a) * n / h) }
                else { let n = max(abs(x), abs(y)); to = CGPoint(x: fix.x + (x < 0 ? -n : n) / w, y: fix.y + (y < 0 ? -n : n) / h) }
            }
            if kind == .arrow, d.knob == 0 { model.placeSign(to, fix) } else { model.placeSign(fix, to) }
        }
        private func edges() { trimmer.update(model.cropping, rect: place(model.area), room: place(.unit), held: slice != nil, still: still) }
        /// 틀을 잡고 있는 손. rect는 처음 틀, from은 누른 곳(원본 화소).
        private var slice: (handle: AreaMath.Handle?, rect: CGRect, from: CGPoint, moved: Bool)?
        /// 화면의 p가 원본의 몇 번째 화소인지.
        private func pixel(_ p: CGPoint) -> CGPoint { let w = place(.unit), s = model.size; return CGPoint(x: (p.x - w.minX) / w.width * s.width, y: (p.y - w.minY) / w.height * s.height) }
        private func handle(_ p: CGPoint) -> AreaMath.Handle? { model.cropHandle(at: pixel(p), reach: 10 * model.size.width / max(1, place(.unit).width)) }
        var cropRect: CGRect? { trimmer.rect }
        /// 글은 줌과 상관없이 화면에 붙어 있다.
        private func write() {
            let r = kept; if words.frame != r { words.frame = r }
            words.update(at: live ? model.playhead : model.reel.joined(model.time), view: open, live: live, corner: clip.mask == nil ? clip.cornerRadius : 0, still: still)
        }
        /// 멈춰 있을 때 글 상자가 놓인 자리.
        var noteSpot: CGRect? { model.playing || model.cropping || model.progress != nil ? nil : words.box.map { convert($0, from: words) } }
        /// 멈춰 있을 때 자막이 놓인 자리와 그 줄.
        var captionSpot: (box: CGRect, line: Caption.Key)? { model.playing || model.cropping || model.progress != nil || model.take != nil ? nil : words.captions.spot.map { (convert($0.box, from: words), $0.line) } }
        /// 자막을 잡고 있는 손. 위아래로 끌면 세 자리 가운데 가까운 곳에 붙는다.
        private var lift: (line: Caption.Key, from: CGPoint, moved: Bool)?
        private var live: Bool { model.deck.rolling }
        private func follow() {
            let moved = settle()
            let live = live, goal = model.sight(at: live ? model.playhead : model.reel.joined(model.time))
            let next = model.stock.isPlain ? nil : model.holes.at(live ? model.playhead : model.reel.joined(model.time), view: seen)
            guard goal != shown else { if moved || next != hole { place() }; return }
            let k = still || last != nil || pinch != nil ? 1 : live ? 0.6 : 0.24
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.0004 ? b : a + (b - a) * k }
            shown = CGRect(x: mix(shown.minX, goal.minX), y: mix(shown.minY, goal.minY), width: mix(shown.width, goal.width), height: mix(shown.height, goal.height))
            place()
        }
        /// 포인터를 화면 위에 그린다.
        private func point() {
            let show = bare ? model.show : nil, t = live ? model.playheadSource : model.time
            let was = marks.arrow
            marks.update(show, at: t, view: seen, size: clip.bounds.size, scale: window?.backingScaleFactor ?? 2, outline: model.canSize && (over || pull != nil), trail: model.smoothing, still: still)
            if marks.arrow != was, model.side == .pointer, !live { window?.invalidateCursorRects(for: self) }
        }
        /// 얼굴을 화면 위에 얹는다. 끌고 있으면 손을 따라간다.
        private func sit() {
            let u = live ? model.playhead : model.reel.joined(model.time)
            // 끌고 있는 동안에는 옮긴 만큼을 처음 자리에 더한다.
            var hand = FaceLayers.Hand()
            if let g = seat, !g.sizing, g.moved { hand.moving = true; hand.offset = CGSize(width: g.by.width, height: -g.by.height) }
            hand.sizing = seat?.sizing == true
            if worn != model.face { if worn != nil { person.settling = Moment.now + 0.5 }; worn = model.face }
            let at = kept.offsetBy(dx: -room.minX, dy: -room.minY)
            CATransaction.begin(); CATransaction.setDisableActions(true); person.layer.position = at.origin; CATransaction.commit()
            let moved = person.update(bare ? model.faceShow : nil, deck: model.deck, ready: !model.seeking, at: u, view: model.area.part(open), size: at.size, live: live, seat: model.canSeat, hand: hand, still: still)
            if moved, model.side == .face, !live { window?.invalidateCursorRects(for: self) }
        }
        private var worn: FaceWork?
        /// 얼굴을 잡고 있는 손. by는 끈 만큼(왼쪽 아래 기준), size는 처음 크기.
        private var seat: (sizing: Bool, from: CGPoint, by: CGSize, size: Double, moved: Bool)?
        private var faceSpot: CGRect? { model.canSeat ? person.spot.map { $0.offsetBy(dx: room.minX, dy: room.minY) } : nil }
        /// 지금 얼굴이 보이는 자리.
        var face: CGRect? { person.spot.map { $0.offsetBy(dx: room.minX, dy: room.minY) } }
        private var knob: CGRect? { model.canSeat ? person.grip.map { CGRect(x: $0.x + room.minX - 13, y: $0.y + room.minY - 13, width: 26, height: 26) } : nil }
        /// 얼굴이 가장 가까운 구석에 앉는다.
        private func land() {
            guard let s = person.spot, room.width > 0 else { return }
            let to = FaceLook.Corner.at(right: s.midX > room.width / 2, bottom: s.midY < room.height / 2)
            if to != model.face.look.corner { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            model.changeFace { $0.corner = to }
        }
        /// 잡아서 크기를 바꿀 수 있는 자리. 작은 포인터도 잡기 쉽게 조금 넓다.
        private var grab: CGRect? { model.canSize ? marks.arrow.map { $0.insetBy(dx: -6, dy: -6).offsetBy(dx: room.minX, dy: room.minY) } : nil }
        /// 모서리마다 기운 화살표.
        private static func slant(_ corner: Int) -> NSCursor {
            guard #available(macOS 15, *) else { return .crosshair }
            return .frameResize(position: [.topLeft, .topRight, .bottomLeft, .bottomRight][corner], directions: .all)
        }
        private static let sizing: NSCursor = { if #available(macOS 15, *) { return .frameResize(position: .bottomRight, directions: .all) } else { return .openHand } }()
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with e: NSEvent) {
            let p = convert(e.locationInWindow, from: nil)
            if model.cropping { handed = true; if model.progress == nil { (handle(p)?.cursor ?? .crosshair).set() }; return }
            let hot = secret(p); if model.secretOver != hot { model.secretOver = hot }
            if hot != nil { over = false; words.over = false; words.captions.over = false; handed = true; NSCursor.pointingHand.set(); return }
            if drawing || sight(p) != nil {
                let hit = sight(p)
                over = false; words.over = false; words.captions.over = false; handed = true
                if hit?.knob != nil { NSCursor.pointingHand.set() } else if hit != nil { NSCursor.openHand.set() } else if room.contains(p) { NSCursor.crosshair.set() } else { NSCursor.arrow.set() }
                return
            }
            over = grab?.contains(p) == true; words.over = noteSpot?.contains(p) == true; words.captions.over = !words.over && captionSpot?.box.contains(p) == true
            if words.captions.over { NSCursor.openHand.set(); handed = true; return }
            if noteSpot != nil, words.pinned(words.convert(p, from: self)) { words.over = true; NSCursor.openHand.set(); handed = true; return }
            if noteSpot != nil, let g = words.grip(words.convert(p, from: self)) { words.over = true; Self.slant(g).set(); handed = true; return }
            hand(words.over || aiming && room.contains(p) && !over && faceSpot?.contains(p) != true && knob?.contains(p) != true)
        }
        override func mouseExited(with e: NSEvent) { if model.secretOver != nil { model.secretOver = nil }; over = false; words.over = false; words.captions.over = false; hand(false) }

        // MARK: 손

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() {
            let hold = grab?.intersection(room) ?? faceSpot?.union(knob ?? faceSpot!).intersection(room)
            if grab != nil, let hold, !hold.isEmpty { addCursorRect(hold, cursor: Self.sizing) }
            // 얼굴 안에서는 손잡이가 겹치지 않게 네 조각으로 나눈다.
            if let f = faceSpot, let k = knob {
                addCursorRect(k, cursor: Self.sizing)
                for part in Self.around(f, k) { addCursorRect(part, cursor: seat == nil ? .openHand : .closedHand) }
            }
        }
        /// r에서 hole을 뺀 네 조각.
        private static func around(_ r: CGRect, _ hole: CGRect) -> [CGRect] {
            let h = r.intersection(hole)
            guard !h.isEmpty else { return [r] }
            return [CGRect(x: r.minX, y: r.minY, width: r.width, height: h.minY - r.minY), CGRect(x: r.minX, y: h.maxY, width: r.width, height: r.maxY - h.maxY),
                    CGRect(x: r.minX, y: h.minY, width: h.minX - r.minX, height: h.height), CGRect(x: h.maxX, y: h.minY, width: r.maxX - h.maxX, height: h.height)].filter { !$0.isEmpty }
        }
        override func accessibilityPerformPress() -> Bool { model.togglePlay(); return true }
        override func mouseDown(with e: NSEvent) {
            let spot = convert(e.locationInWindow, from: nil)
            if model.cropping {
                guard model.progress == nil else { return }
                let h = handle(spot)
                if e.clickCount == 2, h == .move { slice = nil; model.toggle(.crop); return }
                slice = (h, model.cropBox, pixel(spot), false); if h == .move { NSCursor.closedHand.set() }
                return
            }
            // 글을 쓰다가 밖을 누르면 담기만 한다.
            if model.writing != nil { model.finishWriting(); return }
            // 표시 패널이 열려 있으면 영상 위의 손은 모두 표시를 그리고 고치는 데 쓴다.
            if drawing, room.contains(spot) || sight(spot) != nil {
                if let hit = sight(spot), let s = model.signs.first(where: { $0.id == hit.id }) { let at = model.signSpot(s); draft = (s.id, hit.knob, spot, at.a, at.b, false) } else { draft = (nil, nil, spot, source(spot), source(spot), false) }
                return
            }
            if noteSpot != nil, let c = words.call, words.pinned(words.convert(spot, from: self)) {
                aim = (words.convert(spot, from: self), c.at, c.tip.glued ? nil : words.box, false); NSCursor.closedHand.set(); return
            }
            if noteSpot != nil, let n = model.pickedWords, words.grip(words.convert(spot, from: self)) != nil, let rest = words.anchor(n) {
                tug = (rest, words.convert(spot, from: self), n.size, false); return
            }
            if let r = noteSpot, r.insetBy(dx: -4, dy: -4).contains(spot), let n = model.note(at: model.reel.joined(model.time)) {
                hold = (n.id, e.locationInWindow, words.convert(CGPoint(x: r.midX, y: r.midY), from: self), false); return
            }
            if let c = captionSpot, c.box.contains(spot) { lift = (c.line, spot, false); return }
            if let g = grab, g.contains(convert(e.locationInWindow, from: nil)) {
                if e.clickCount == 2 { pull = nil; model.changeLook { $0.size = model.base.size }; return }
                pull = (model.shownLook.size, e.locationInWindow); model.beginEdit(); return
            }
            let p = convert(e.locationInWindow, from: nil)
            if knob?.contains(p) == true {
                if e.clickCount == 2 { model.changeFace { $0.size = model.faceBase.look.size }; return }
                seat = (true, e.locationInWindow, .zero, model.face.look.size, false); model.beginEdit(); return
            }
            if faceSpot?.contains(p) == true { seat = (false, e.locationInWindow, .zero, model.face.look.size, false); NSCursor.closedHand.set(); return }
            if let hit = sight(p), let s = model.signs.first(where: { $0.id == hit.id }) { let at = model.signSpot(s); draft = (s.id, hit.knob, p, at.a, at.b, false); return }
            last = e.locationInWindow; moved = false
        }
        /// 말풍선이 가리킬 곳을 끄는 손.
        private var aim: (from: CGPoint, at: CGPoint, rest: CGRect?, moved: Bool)?
        override func mouseDragged(with e: NSEvent) {
            if var c = slice {
                let p = pixel(convert(e.locationInWindow, from: nil))
                if !c.moved { guard hypot(p.x - c.from.x, p.y - c.from.y) * place(.unit).width / model.size.width > 2 else { return }; c.moved = true; slice = c; model.beginEdit() }
                model.dragCrop(c.handle, c.rect, from: c.from, to: p, square: e.modifierFlags.contains(.shift))
                return
            }
            if var d = draft {
                let p = convert(e.locationInWindow, from: nil)
                if !d.moved {
                    guard hypot(p.x - d.from.x, p.y - d.from.y) > (d.id == nil ? 4 : 3) else { return }
                    d.moved = true; draft = d
                    if let id = d.id { if model.pickedSign != id { model.pickedSign = id }; model.beginEdit(); if d.knob == nil { NSCursor.closedHand.set() } } else if !model.startSign(at: d.a) { draft = nil; return }
                }
                pull(d, to: p, even: e.modifierFlags.contains(.shift))
                return
            }
            if var l = lift {
                let p = convert(e.locationInWindow, from: nil)
                if !l.moved { guard abs(p.y - l.from.y) > 6 else { return }; l.moved = true; lift = l; model.beginEdit(); NSCursor.closedHand.set() }
                let k = 1 - (p.y - room.minY) / max(1, room.height), y = k < 0.36 ? 0 : k > 0.64 ? 1 : 0.5
                if y != model.captionLook.y { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now); model.changeCaptions { $0.y = y } }
                return
            }
            if var a = aim {
                let p = words.convert(convert(e.locationInWindow, from: nil), from: self)
                if !a.moved { guard hypot(p.x - a.from.x, p.y - a.from.y) > 2 else { return }; a.moved = true; aim = a; model.beginEdit(); model.noted = true }
                if let t = words.point(CGPoint(x: a.at.x + p.x - a.from.x, y: a.at.y + p.y - a.from.y), rest: a.rest) { model.changeNote { $0.tip = t } }
                return
            }
            if var g = tug {
                let p = words.convert(convert(e.locationInWindow, from: nil), from: self), a = CGVector(dx: g.from.x - g.rest.x, dy: g.from.y - g.rest.y), b = CGVector(dx: p.x - g.rest.x, dy: p.y - g.rest.y)
                if !g.moved { guard hypot(p.x - g.from.x, p.y - g.from.y) > 2 else { return }; g.moved = true; tug = g; model.beginEdit(); model.noted = true }
                // 맞춰 둔 가운데와 끝은 크기가 바뀌어도 그대로임을 보여 준다.
                if let n = model.pickedWords { words.guides = ([0, 0.5, 1].contains(n.x) ? n.x : nil, [0, 0.5, 1].contains(n.y) ? n.y : nil) }
                model.stretchNote(g.size * max(0.05, (a.dx * b.dx + a.dy * b.dy) / max(1, a.dx * a.dx + a.dy * a.dy)))
                return
            }
            if var h = hold {
                let dx = e.locationInWindow.x - h.from.x, dy = h.from.y - e.locationInWindow.y
                if !h.moved { guard hypot(dx, dy) > 3 else { return }; h.moved = true; hold = h; model.pickedNote = h.id; model.beginEdit(); model.noted = true; NSCursor.closedHand.set() }
                if let was = words.call?.tip {
                    guard let t = words.carry(CGPoint(x: h.at.x + dx, y: h.at.y + dy)) else { return }
                    if t.glued && !was.glued || t.slide == 0 && was.slide != 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                    model.changeNote { $0.tip = t }
                    return
                }
                let to = words.land(CGPoint(x: h.at.x + dx, y: h.at.y + dy)), was = words.guides
                if to.guides.0 != nil && to.guides.0 != was.x || to.guides.1 != nil && to.guides.1 != was.y { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                words.guides = (to.guides.0, to.guides.1)
                model.changeNote { $0.x = to.x; $0.y = to.y }
                return
            }
            if let p = pull {
                // 오른쪽 아래로 끌면 커진다. 작은 그림이라 손보다 천천히 커져야 원하는 크기에 멈출 수 있다.
                let d = (e.locationInWindow.x - p.from.x) - (e.locationInWindow.y - p.from.y)
                if abs(d) > 2 || model.sized { model.sized = true; model.changeLook { $0.size = min(PointerLook.sizes.upperBound, max(PointerLook.sizes.lowerBound, ((p.size + d / 110) * 20).rounded() / 20)) } }
                return
            }
            if var s = seat {
                let p = e.locationInWindow, dx = p.x - s.from.x, dy = p.y - s.from.y
                if !s.moved { guard hypot(dx, dy) > 3 else { return }; s.moved = true; model.seated = true }
                s.by = CGSize(width: dx, height: dy); seat = s
                if s.sizing {
                    model.changeFace { $0.size = $0.sized(s.size, dx, dy, in: room.size) }
                }
                return
            }
            guard let l = last, room.width > 0 else { return }
            let p = e.locationInWindow, dx = p.x - l.x, dy = p.y - l.y
            if !moved {
                guard model.canAim || model.canPan, hypot(dx, dy) > 3 else { return }
                sliding = !model.canAim
                moved = true; model.beginEdit(); NSCursor.closedHand.set()
                if let z = model.pickedZoom { model.hold(z) }
            }
            last = p
            if sliding { model.slidePan(dx / room.width, -dy / room.height); model.slid = true; return }
            model.aim(dx / room.width, -dy / room.height)
            model.aimed = true
        }
        override func mouseUp(with e: NSEvent) {
            if let c = slice { slice = nil; if c.moved { model.endEdit() }; if model.cropping { (handle(convert(e.locationInWindow, from: nil))?.cursor ?? .crosshair).set() }; return }
            if model.cropping { return }
            if let d = draft {
                draft = nil
                let p = convert(e.locationInWindow, from: nil)
                if !d.moved, d.id == nil, let w = secret(p) { model.toggleSecret(w); return }
                if !d.moved, d.id == nil, drawing, !model.secretOpen, model.pickedSign == nil, sight(p, inside: true) == nil, signs.secret(at: flat(p), model) != nil { model.openSecrets(); return }
                if d.moved { if d.id == nil { model.finishSign() } else { model.endEdit() }; if model.pickedSign != nil { model.follow(.sign) }; (d.id == nil ? NSCursor.crosshair : .openHand).set() }
                else if let id = d.id ?? sight(p, inside: true)?.id { model.pickedSign = id; model.follow(.sign) }
                else if model.pickedSign != nil { model.pickedSign = nil } else { model.togglePlay() }
                return
            }
            if let l = lift { lift = nil; if l.moved { model.endEdit(); NSCursor.openHand.set() } else { model.typeCaption(l.line) }; return }
            if let a = aim { aim = nil; if a.moved { model.endEdit() }; NSCursor.openHand.set(); return }
            if let g = tug { tug = nil; words.guides = (nil, nil); if g.moved { model.endEdit() }; return }
            if let h = hold {
                hold = nil; words.guides = (nil, nil)
                if h.moved { model.endEdit(); NSCursor.openHand.set() } else { model.write(h.id) }
                model.follow(.note); return
            }
            if pull != nil { pull = nil; model.endEdit(); window?.invalidateCursorRects(for: self); return }
            if let s = seat {
                seat = nil
                if s.sizing { model.endEdit() } else if s.moved { land() }
                window?.invalidateCursorRects(for: self); return
            }
            defer { last = nil; window?.invalidateCursorRects(for: self) }
            if moved { model.endEdit(); NSCursor.openHand.set() } else if last != nil { model.togglePlay() }
        }
        override func magnify(with e: NSEvent) { magnify(e.magnification, e.phase, at: convert(e.locationInWindow, from: nil)) }
        /// 줌이 없는 때에 벌리면 그 자리에 줌이 생기고, 다 오므리면 사라진다.
        func magnify(_ d: CGFloat, _ phase: NSEvent.Phase, at p: CGPoint) {
            guard model.progress == nil, !model.cropping else { return }
            if phase == .began || phase == .mayBegin { return start() }
            if phase == .ended || phase == .cancelled { return finish() }
            if pinch == nil { start() }
            if model.pickedZoom == nil || !(model.pickedZoom!.start...model.pickedZoom!.end).contains(model.time) {
                if let z = model.activeZooms.first(where: { model.time >= $0.start && model.time <= $0.end }) { model.pick(z.id); pinch = z.scale }
                else {
                    guard d > 0, room.contains(p) else { return }
                    if !model.zoomOn { model.zoomOn = true }
                    let v = seen, c = CGPoint(x: v.minX + (p.x - room.minX) / room.width * v.width, y: v.minY + (room.maxY - p.y) / room.height * v.height)
                    guard let id = model.addZoom(at: model.time, scale: Zoom.scales.lowerBound, center: c) else { return }
                    model.pick(id); pinch = 1.1
                }
            }
            pinch = min(Zoom.scales.upperBound, max(0.9, (pinch ?? 1) * (1 + d)))
            model.setScale(pinch!)
        }
        private func start() { model.stopPlaying(); model.beginEdit(); pinch = model.pickedZoom?.scale ?? 1 }
        private func finish() {
            if let p = pinch, p < 1.08, model.pickedZoom != nil { model.zooms.removeAll { $0.id == model.picked }; model.picked = nil }
            pinch = nil; model.endEdit()
            // 영상 위에서 바로 맞추는 중이니, 패널은 열려 있을 때만 따라온다.
            if model.pickedZoom != nil, model.side != nil { model.follow(.zoom) }
        }
    }
}

/// 시간 줄 아래의 줌 칸. 끌어 옮기고, 끝을 당겨 길이를 바꾸고, 빈 곳을 누르면 새로 놓는다.
struct ZoomLane: View {
    static let height: CGFloat = 26
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var drag: (zoom: Zoom, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var hover: CGFloat?
    @LocalState private var snapped: Double?
    @Still private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), per = ruler.per
            let x = { (t: Double) in ruler.x(model.reel.joined(t)) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if model.zooms.isEmpty {
                    HStack(spacing: 4) { Image(systemName: "plus.magnifyingglass").font(.system(size: 10.5, weight: .medium)); Text("여기를 눌러 줌 넣기").font(.system(size: 11)) }.foregroundStyle(.secondary)
                        .frame(width: span, height: Self.height).offset(x: grip).opacity(hover == nil ? 1 : 0)
                }
                // 재생하는 동안 포인터가 줄 위에 있어도 여기만 다시 그린다.
                Own {
                    if drag == nil, let h = hover, let t = time(h, ruler), let gap = model.gap(at: t) {
                        let w = CGFloat((gap.upperBound - gap.lowerBound) / per)
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.zoom.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .background(Color.zoom.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.zoom))
                            .frame(width: w).offset(x: ruler.x(gap.lowerBound)).allowsHitTesting(false).transition(.opacity)
                    }
                }
                let all = Crowd.split(model.zooms.compactMap { z in model.reel.joined(z).length < 0.3 ? nil : { ruler.cut(x($0.0), x($0.1)) }(model.held(z.start, z.end)).map { Crowd.Seat(item: z, x: $0.x, w: $0.w) } }) { $0.id == model.picked || $0.id == drag?.zoom.id }
                CrowdBars(all: all.bars, color: .zoom, name: L("줌"))
                ForEach(all.seats) { s in
                    Own { block(s.item, s.w) }.offset(x: s.x).rides(model, { model.reel.joined(($0.0 + $0.1) / 2) }(model.held(s.item.start, s.item.end)), per).transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            // 줄 전체를 잡을 수 있게 양 끝의 여백까지 넓힌다. 그러지 않으면 맨 끝이 눌리지 않는다.
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { hover = at.x; cursor(part(at.x, x)?.part) } else { hover = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { finish($0, ruler) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.zooms.map(\.id))
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
            .animation(.easeOut(duration: 0.12), value: hover == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치에 줌 넣기") { model.insertZoom() }
        .help(model.zooms.isEmpty ? "누른 곳에 줌이 생깁니다. 트랙패드에서는 영상 위에서 두 손가락을 벌려도 됩니다" : "")
    }
    /// 그 자리의 원본 때. 이은 동영상보다 뒤면 nil.
    private func time(_ x: CGFloat, _ ruler: Ruler) -> Double? {
        let u = ruler.u(x), per = ruler.per
        // 재생선 가까이는 재생하던 바로 그때로 본다.
        if abs(u - model.reel.joined(model.time)) < 7 * per { return model.time }
        return u > model.reel.total + 6 * per ? nil : model.reel.source(max(0, u))
    }

    private func block(_ z: Zoom, _ w: CGFloat) -> some View {
        let on = z.id == model.picked, now = model.litZoom == z.id, over = hover.map { _ in drag?.zoom.id == z.id } ?? false
        return RoundedRectangle(cornerRadius: 7).fill(Color.zoom.opacity(on || now ? 1 : 0.62))
            .overlay {
                HStack(spacing: 0) {
                    edge; Spacer(minLength: 0)
                    if w > 62 { Image(systemName: "plus.magnifyingglass").font(.system(size: 10.5, weight: .semibold)).padding(.trailing, 3) }
                    if w > 46 { Text(Self.name(z.scale)).font(.system(size: 11, weight: .semibold).monospacedDigit()).contentTransition(still ? .identity : .numericText()).fixedSize() }
                    Spacer(minLength: 0); edge
                }.foregroundStyle(.white).padding(.horizontal, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2))
            .frame(width: max(8, w), height: Self.height)
            .scaleEffect(y: over && !still ? 1.08 : 1)
            .animation(.easeOut(duration: 0.15), value: on || now).animation(.snappy(duration: 0.18), value: over).animation(.snappy(duration: 0.18), value: z.scale)
            .contextMenu {
                ForEach([1.5, 2, 2.5, 3], id: \.self) { s in Button(Self.name(s)) { model.pick(z.id); model.edit { model.setScale(s) } } }
                Divider()
                Button("줌 지우기", role: .destructive) { model.picked = z.id; model.removePicked() }
            }
            .accessibilityElement().accessibilityLabel("줌 \(Self.name(z.scale))").accessibilityValue(String(format: L("%.1f초부터 %.1f초까지"), z.start, z.end))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pick(z.id) }
            .accessibilityAction(named: "지우기") { model.picked = z.id; model.removePicked() }
    }
    private var edge: some View { Capsule().fill(.white.opacity(0.6)).frame(width: 2, height: 11) }
    static func name(_ s: Double) -> String { let r = (s * 10).rounded() / 10; return r == r.rounded() ? L("\(Int(r))배") : String(format: L("%.1f배"), r) }

    /// 그 자리의 줌과 잡은 곳. 짧은 칸에서도 가운데를 잡을 수 있게 끝의 폭을 줄인다.
    private func part(_ p: CGFloat, _ x: (Double) -> CGFloat) -> (zoom: Zoom, part: MovieModel.Part)? {
        for z in model.zooms where model.reel.joined(z).length >= 0.3 {
            let a = x(z.start), b = x(z.end), e = min(9, (b - a) / 4)
            if p >= a - 3, p <= b + 3 { return (z, p < a + e ? .start : p > b - e ? .end : .whole) }
        }
        return nil
    }
    private func cursor(_ p: MovieModel.Part?) {
        guard drag == nil else { return }
        switch p { case .start, .end: NSCursor.resizeLeftRight.set(); case .whole: NSCursor.openHand.set(); case nil: NSCursor.pointingHand.set() }
    }
    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per, x = { (t: Double) in ruler.x(model.reel.joined(t)) }
        if drag == nil, !moved {
            guard let hit = part(v.startLocation.x, x) else { return }
            drag = hit
            if model.picked != hit.zoom.id { model.picked = hit.zoom.id }
        }
        guard let d = drag else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit()
            if d.part == .whole { NSCursor.closedHand.set() }
        }
        defer { model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) } }
        var by = Double(v.translation.width + model.tow.slid) * per
        // 재생 위치, 클릭한 때, 자른 끝에 가까우면 붙는다.
        let j = model.reel.joined(d.zoom), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        let marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end] + model.clicks.map { model.reel.joined($0.t) }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if snapped != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        snapped = best?.mark; model.clutch(.zoom, best?.mark)
        if model.anchor == nil { model.anchor = model.time }
        model.drag(d.zoom, d.part, by: by)
        // 바꾸는 끝의 장면을 보여 준다.
        if let z = model.pickedZoom, d.part != .whole { model.seek(d.part == .start ? z.start : z.end) }
    }
    private func finish(_ v: DragGesture.Value, _ ruler: Ruler) {
        model.letGo()
        if let d = drag {
            if moved { model.endEdit(); if let z = model.pickedZoom { model.hold(z) } } else { model.pick(d.zoom.id) }
        } else if abs(v.translation.width) < 4 {
            var id: UUID?
            if let t = time(v.startLocation.x, ruler) { model.edit { id = model.addZoom(at: t) } }
            if let id { model.pick(id) } else { model.picked = nil }
        }
        drag = nil; moved = false; snapped = nil; model.anchor = nil
        if model.pickedZoom != nil { model.follow(.zoom) }
    }
}

