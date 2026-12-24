import AVFoundation
import AppKit
import SwiftUI

extension Color { static let zoom = Color(red: 0.49, green: 0.34, blue: 0.9) }

/// 줌을 고치는 일. 끌거나 벌리는 동안의 변화는 한 번의 취소로 되돌린다.
extension MovieModel {
    var activeZooms: [Zoom] { zoomOn ? zooms : [] }
    /// 이은 때로 옮긴 줌. 지운 곳을 지나도 다가가고 돌아오는 움직임이 끊기지 않는다. 거의 다 지워진 줌은 뺀다.
    var joinedZooms: [Zoom] { paced.map { reel.joined($0) }.filter { $0.length >= 0.3 } }
    /// 보이는 포인터에 맞춘 줌(원본의 때). 화면을 그릴 때마다 쓰므로 바뀔 때만 다시 구한다.
    private var paced: [Zoom] {
        let now = activeZooms
        guard let raw, !now.isEmpty else { return now }
        let smooth = shownLook.smooth
        if let k = pacing, k.smooth == smooth, k.from == now { return k.to }
        let show = PointerShow(track: raw.track, images: [], look: shownLook), w = raw.track.width, h = raw.track.height
        let to = now.map { $0.paced(clicks) { show.place($0).map { CGPoint(x: $0.x / w, y: $0.y / h) } } }
        pacing = (now, smooth, to)
        return to
    }
    private func paced(_ z: Zoom) -> Zoom { paced.first { $0.id == z.id } ?? z }
    private var now: MovieNote.Work { .init(on: zoomOn, zooms: zooms, clips: reel.isWhole ? nil : reel.clips, stage: stage == Stage() ? nil : stage, pointer: look, sound: levels.contains { $0 != 1 } ? levels : nil, tunes: tunes.isEmpty ? nil : tunes, effects: effects.isEmpty ? nil : effects, effectLevel: effectLevel == 1 ? nil : effectLevel, face: face == faceBase ? nil : face) }
    func keep() { MovieNote.setWork(now, url) }
    var pickedZoom: Zoom? { zoomOn ? zooms.first { $0.id == picked } : nil }
    /// 미리보기를 끌어 보여 줄 곳을 맞출 수 있는지.
    var canAim: Bool { !playing && progress == nil && pickedZoom.map { time >= $0.start && time <= $0.end } == true }
    /// 클릭한 곳대로의 줌에서 달라졌는지.
    var strayed: Bool {
        let a = Zoom.auto(clicks, duration: duration)
        return a.count != zooms.count || zip(a, zooms).contains { $0.start != $1.start || $0.end != $1.end || $0.scale != $1.scale || $0.stops != $1.stops }
    }

    func beginEdit() { if before == nil { before = now } }
    func endEdit() {
        guard let b = before else { return }
        before = nil; stageTouch = nil; lookTouch = nil; faceTouch = nil
        let now = now
        guard b != now else { return }
        undone = []; done.append(b)
        MovieNote.setWork(now, url)
        if b.clips != now.clips { settle() } else if b.tunes != now.tunes || b.effects != now.effects, refresh() { seek(time) } else if remakes, !clean { renew() }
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
        face = w.face ?? faceBase; look = w.pointer; levels = Loudness.checked(w.sound, count: levels.count); tunes = w.tunes ?? []; effects = w.effects ?? []; effectLevel = w.effectLevel ?? 1; stage = w.stage ?? Stage(); zoomOn = w.on; zooms = w.zooms; reel = Reel(duration: duration, clips: w.clips)
        settle()
        if pickedZoom == nil { picked = nil }
        if tune?.id != pickedTune { pickedTune = nil }
        if !effects.contains(where: { $0.id == pickedEffect }) { pickedEffect = nil }
        if pickedPart == nil { pickedSpan = nil }
        MovieNote.setWork(w, url)
    }

    /// 처음 켜면 클릭한 곳에 줌을 놓는다. 끄면 고친 것은 그대로 두고 쓰지만 않는다.
    func setZoom(_ on: Bool) {
        edit { zoomOn = on; if on, zooms.isEmpty { zooms = Zoom.auto(clicks, duration: duration) } }
        if !on { picked = nil }
    }
    func resetZooms() { edit { zooms = Zoom.auto(clicks, duration: duration) }; picked = nil }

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
        let from = reel.source(j.lowerBound), g = from...max(from + 0.1, reel.source(j.upperBound, before: true))
        // 가까이에 클릭이 있으면 그곳을, 없으면 가운데를 본다.
        let near = clicks.filter { g.contains($0.t) }.min { abs($0.t - t) < abs($1.t - t) }
        let c = center ?? near.map { CGPoint(x: $0.x, y: $0.y) } ?? CGPoint(x: 0.5, y: 0.5)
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
        let z = paced(zooms[i]), n = z.stop(at: time), v = reel.joined(z).view(reel.joined(time)), half = 0.5 / zooms[i].scale
        func moved(_ c: Double, _ d: Double, _ w: Double) -> Double { min(1 - half, max(half, min(1 - half, max(half, c)) - d * w)) }
        zooms[i].stops[n].x = moved(zooms[i].stops[n].x, dx, v.width)
        zooms[i].stops[n].y = moved(zooms[i].stops[n].y, dy, v.height)
    }
    private func index(_ id: UUID?) -> Int? { id.flatMap { id in zooms.firstIndex { $0.id == id } } }
}

/// 동영상 미리보기. 줌을 그대로 보여 주고, 끌어서 보여 줄 곳을, 두 손가락으로 벌려 배율을 바꾼다.
struct MovieStage: NSViewRepresentable {
    let model: MovieModel
    /// 상태가 바뀌면 커서를 다시 정한다.
    let aiming: Bool
    func makeNSView(context: Context) -> Screen { Screen(model) }
    func updateNSView(_ v: Screen, context: Context) { if v.aiming != aiming { v.aiming = aiming; v.window?.invalidateCursorRects(for: v) } }
    static func dismantleNSView(_ v: Screen, coordinator: ()) { v.stop() }

    final class Screen: NSView {
        private let model: MovieModel, clip = CALayer(), sheet = CALayer(), backdrop = BackdropLayers(), cut = CAShapeLayer(), marks = PointerLayers(), person = FaceLayers()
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
        var aiming = false
        private var last: CGPoint?, moved = false, pinch: Double?
        init(_ model: MovieModel) {
            self.model = model; film = AVPlayerLayer(player: model.player); bare = model.clean
            spot = model.layout; air = model.stage.backdrop == nil ? 0 : 1
            super.init(frame: .zero)
            wantsLayer = true
            clip.masksToBounds = true
            add(film)
            clip.addSublayer(marks.layer); clip.addSublayer(person.layer)
            sheet.masksToBounds = true
            for l in [backdrop.back, backdrop.shade, clip] { sheet.addSublayer(l) }
            layer?.addSublayer(sheet)
            setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("동영상 미리 보기")
        }
        required init?(coder: NSCoder) { fatalError() }
        private func add(_ f: AVPlayerLayer) { f.videoGravity = .resize; f.anchorPoint = .zero; clip.insertSublayer(f, at: 0) }
        /// 새 장면이 준비된 뒤에 옛 장면을 걷어 깜빡이지 않는다.
        private func swap() {
            guard old != nil || film.player !== model.player else { return }
            // 층을 넣고 뺄 때 저절로 생기는 흐려짐을 끈다.
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            if film.player !== model.player { old?.removeFromSuperlayer(); old = film; film = AVPlayerLayer(player: model.player); add(film); place() }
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
        var room: CGRect {
            let s = sheetPlace
            return CGRect(x: s.frame.minX + (spot.card.minX - spot.out.minX) * s.k, y: s.frame.minY + (spot.card.minY - spot.out.minY) * s.k, width: spot.card.width * s.k, height: spot.card.height * s.k)
        }
        override func layout() { super.layout(); place() }
        private func place() {
            let r = room, s = 1 / shown.width, whole = sheetPlace
            guard r.width > 0, r.height > 0 else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            sheet.frame = whole.frame
            clip.frame = r.offsetBy(dx: -whole.frame.minX, dy: -whole.frame.minY)
            round(whole.k)
            backdrop.fill(model.stage, model.renderer, aspect: whole.frame.width / whole.frame.height, still: still)
            backdrop.place(spot, out: whole.frame, card: clip.frame, k: whole.k)
            for f in [film, old].compactMap({ $0 }) {
                f.bounds = CGRect(origin: .zero, size: r.size)
                f.position = CGPoint(x: -shown.minX * s * r.width, y: -(1 - shown.maxY) * s * r.height)
                f.transform = CATransform3DMakeScale(s, s, 1)
            }
            CATransaction.commit()
        }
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
            let goal = model.layout, wide: CGFloat = model.stage.backdrop == nil ? 0 : 1
            guard goal != spot || air != wide || tint != model.stage else { ticked = CACurrentMediaTime(); warm = 0; return false }
            tint = model.stage
            // 화면 주사율이 달라도 같은 빠르기로 다가간다. 멈춰 있다가 떠날 때는 살며시 떠난다.
            let now = CACurrentMediaTime(), dt = min(0.02, max(0.004, now - ticked))
            warm = min(1, warm + dt / 0.1)
            let k: CGFloat = still ? 1 : (1 - exp(-CGFloat(dt) * 16)) * CGFloat(warm), next = spot.toward(goal, k), done = still || next.near(goal, max(goal.out.width, goal.out.height) / 3000)
            ticked = now
            spot = done ? goal : next
            air = done ? wide : air + (wide - air) * k
            if done { if wide == 0 { backdrop.clear() }; window?.invalidateCursorRects(for: self) }
            return true
        }
        private var tint: Stage?, ticked = 0.0, warm = 0.0
        private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        /// 재생 중에는 때에 맞춰, 멈춘 채 배율이나 자리를 바꾸면 부드럽게 따라간다.
        func tick() { model.pair(); swap(); follow(); point(); sit() }
        private var live: Bool { model.playing && model.player.rate != 0 }
        private func follow() {
            let moved = settle()
            let live = live, goal = model.joinedZooms.view(live ? model.player.currentTime().seconds : model.reel.joined(model.time))
            guard goal != shown else { if moved { place() }; return }
            let k = still || last != nil || pinch != nil ? 1 : live ? 0.6 : 0.24
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.0004 ? b : a + (b - a) * k }
            shown = CGRect(x: mix(shown.minX, goal.minX), y: mix(shown.minY, goal.minY), width: mix(shown.width, goal.width), height: mix(shown.height, goal.height))
            place()
        }
        /// 포인터를 화면 위에 그린다.
        private func point() {
            let show = bare ? model.show : nil, t = live ? model.reel.source(max(0, model.player.currentTime().seconds)) : model.time
            let was = marks.arrow
            marks.update(show, at: t, view: shown, size: clip.bounds.size, scale: window?.backingScaleFactor ?? 2, outline: model.canSize && (over || pull != nil), trail: model.smoothing, still: still)
            if marks.arrow != was, model.side == .pointer, !live { window?.invalidateCursorRects(for: self) }
        }
        /// 얼굴을 화면 위에 얹는다. 끌고 있으면 손을 따라간다.
        private func sit() {
            let u = live ? max(0, model.player.currentTime().seconds) : model.reel.joined(model.time)
            // 끌고 있는 동안에는 옮긴 만큼을 처음 자리에 더한다.
            var hand = FaceLayers.Hand()
            if let g = seat, !g.sizing, g.moved { hand.moving = true; hand.offset = CGSize(width: g.by.width, height: -g.by.height) }
            hand.sizing = seat?.sizing == true
            if worn != model.face { if worn != nil { person.settling = CACurrentMediaTime() + 0.5 }; worn = model.face }
            let moved = person.update(bare ? model.faceShow : nil, player: model.facePlayer, ready: !model.seeking, at: u, view: shown, size: clip.bounds.size, live: live, seat: model.canSeat, hand: hand, still: still)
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
        private static let sizing: NSCursor = { if #available(macOS 15, *) { return .frameResize(position: .bottomRight, directions: .all) } else { return .openHand } }()
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with e: NSEvent) { over = grab?.contains(convert(e.locationInWindow, from: nil)) == true }
        override func mouseExited(with e: NSEvent) { over = false }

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
            guard aiming else { return }
            // 포인터 자리는 비워 둔다. 겹쳐 두면 어느 커서가 나올지 정해지지 않는다.
            let r = room, h = hold.map { $0.isEmpty ? CGRect(x: r.midX, y: r.midY, width: 0, height: 0) : $0 } ?? CGRect(x: r.midX, y: r.midY, width: 0, height: 0)
            for part in [CGRect(x: r.minX, y: r.minY, width: r.width, height: h.minY - r.minY), CGRect(x: r.minX, y: h.maxY, width: r.width, height: r.maxY - h.maxY),
                         CGRect(x: r.minX, y: h.minY, width: h.minX - r.minX, height: h.height), CGRect(x: h.maxX, y: h.minY, width: r.maxX - h.maxX, height: h.height)] where !part.isEmpty {
                addCursorRect(part, cursor: last == nil ? .openHand : .closedHand)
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
            last = e.locationInWindow; moved = false
        }
        override func mouseDragged(with e: NSEvent) {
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
                // 구석은 그대로 두고 안쪽으로 끌면 커진다. 동그라미의 손잡이는 둘레의 비스듬한 곳에 있다.
                if s.sizing {
                    let c = model.face.look.corner, k = model.face.look.shape
                    let inward = (dx * (c.right ? -1 : 1) + dy * (c.bottom ? 1 : -1)) / (1 + k.aspect), reach: CGFloat = k == .circle ? 0.854 : 0.94
                    model.changeFace { $0.size = min(FaceLook.sizes.upperBound, max(FaceLook.sizes.lowerBound, s.size + inward / reach / min(room.width, room.height))) }
                }
                return
            }
            guard let l = last, room.width > 0 else { return }
            let p = e.locationInWindow, dx = p.x - l.x, dy = p.y - l.y
            if !moved {
                guard model.canAim, hypot(dx, dy) > 3 else { return }
                moved = true; model.beginEdit(); NSCursor.closedHand.set()
                if let z = model.pickedZoom { model.hold(z) }
            }
            last = p
            model.aim(dx / room.width, -dy / room.height)
            model.aimed = true
        }
        override func mouseUp(with e: NSEvent) {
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
            guard model.progress == nil else { return }
            if phase == .began || phase == .mayBegin { return start() }
            if phase == .ended || phase == .cancelled { return finish() }
            if pinch == nil { start() }
            if model.pickedZoom == nil || !(model.pickedZoom!.start...model.pickedZoom!.end).contains(model.time) {
                if let z = model.activeZooms.first(where: { model.time >= $0.start && model.time <= $0.end }) { model.pick(z.id); pinch = z.scale }
                else {
                    guard d > 0, room.contains(p) else { return }
                    if !model.zoomOn { model.zoomOn = true }
                    let c = CGPoint(x: (p.x - room.minX) / room.width, y: (room.maxY - p.y) / room.height)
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
        }
    }
}

/// 시간 줄 아래의 줌 칸. 끌어 옮기고, 끝을 당겨 길이를 바꾸고, 빈 곳을 누르면 새로 놓는다.
struct ZoomLane: View {
    static let height: CGFloat = 26
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var drag: (zoom: Zoom, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var hover: CGFloat?
    @LocalState private var snapped: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), per = model.duration / span
            let x = { (t: Double) in grip + CGFloat(model.reel.joined(t) / per) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if model.zooms.isEmpty {
                    HStack(spacing: 4) { Image(systemName: "plus.magnifyingglass").font(.system(size: 10.5, weight: .medium)); Text("여기를 눌러 줌 넣기").font(.system(size: 11)) }.foregroundStyle(.secondary)
                        .frame(width: span, height: Self.height).offset(x: grip).opacity(hover == nil ? 1 : 0)
                }
                if drag == nil, let h = hover, let t = time(h, per), let gap = model.gap(at: t) {
                    let w = CGFloat((gap.upperBound - gap.lowerBound) / per)
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.zoom.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .background(Color.zoom.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.zoom))
                        .frame(width: w).offset(x: grip + CGFloat(gap.lowerBound / per)).allowsHitTesting(false).transition(.opacity)
                }
                ForEach(model.zooms.filter { model.reel.joined($0).length >= 0.3 }) { z in
                    block(z, x(z.end) - x(z.start)).offset(x: x(z.start))
                        .transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            // 줄 전체를 잡을 수 있게 양 끝의 여백까지 넓힌다. 그러지 않으면 맨 끝이 눌리지 않는다.
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { hover = at.x; cursor(part(at.x, x)?.part) } else { hover = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, per, x) }.onEnded { finish($0, per) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.zooms.map(\.id))
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
            .animation(.easeOut(duration: 0.12), value: hover == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치에 줌 넣기") { model.insertZoom() }
        .help(model.zooms.isEmpty ? "누른 곳에 줌이 생깁니다. 트랙패드에서는 영상 위에서 두 손가락을 벌려도 됩니다" : "")
    }
    /// 그 자리의 원본 때. 이은 동영상보다 뒤면 nil.
    private func time(_ x: CGFloat, _ per: Double) -> Double? {
        let u = Double(x - grip) * per
        // 재생선 가까이는 재생하던 바로 그때로 본다.
        if abs(u - model.reel.joined(model.time)) < 7 * per { return model.time }
        return u > model.reel.total + 6 * per ? nil : model.reel.source(max(0, u))
    }

    private func block(_ z: Zoom, _ w: CGFloat) -> some View {
        let on = z.id == model.picked, now = model.time >= z.start && model.time <= z.end, over = hover.map { _ in drag?.zoom.id == z.id } ?? false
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
            .accessibilityElement().accessibilityLabel("줌 \(Self.name(z.scale))").accessibilityValue(String(format: "%.1f초부터 %.1f초까지", z.start, z.end))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pick(z.id) }
            .accessibilityAction(named: "지우기") { model.picked = z.id; model.removePicked() }
    }
    private var edge: some View { Capsule().fill(.white.opacity(0.6)).frame(width: 2, height: 11) }
    static func name(_ s: Double) -> String { let r = (s * 10).rounded() / 10; return r == r.rounded() ? "\(Int(r))배" : String(format: "%.1f배", r) }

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
    private func change(_ v: DragGesture.Value, _ per: Double, _ x: (Double) -> CGFloat) {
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
        var by = Double(v.translation.width) * per
        // 재생 위치, 클릭한 때, 자른 끝에 가까우면 붙는다.
        let j = model.reel.joined(d.zoom), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        let marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end] + model.clicks.map { model.reel.joined($0.t) }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if snapped != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        snapped = best?.mark
        if model.anchor == nil { model.anchor = model.time }
        model.drag(d.zoom, d.part, by: by)
        // 바꾸는 끝의 장면을 보여 준다.
        if let z = model.pickedZoom, d.part != .whole { model.seek(d.part == .start ? z.start : z.end) }
    }
    private func finish(_ v: DragGesture.Value, _ per: Double) {
        if let d = drag {
            if moved { model.endEdit(); if let z = model.pickedZoom { model.hold(z) } } else { model.pick(d.zoom.id) }
        } else if abs(v.translation.width) < 4 {
            var id: UUID?
            if let t = time(v.startLocation.x, per) { model.edit { id = model.addZoom(at: t) } }
            if let id { model.pick(id) } else { model.picked = nil }
        }
        drag = nil; moved = false; snapped = nil; model.anchor = nil
    }
}

/// 고른 줌의 배율과 지우기. 고른 것이 없으면 클릭한 곳대로 되돌리는 단추.
struct ZoomControls: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 8) {
            if let z = model.pickedZoom {
                HStack(spacing: 2) {
                    Text("줌 \(MovieModel.seconds(model.reel.joined(z).length)) · 확대").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize().padding(.trailing, 5)
                    ForEach([1.5, 2, 2.5], id: \.self) { s in
                        let on = abs(z.scale - s) < 0.05
                        Button { model.edit { model.setScale(s) } } label: {
                            Text(ZoomLane.name(s)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(on ? Color.white : .primary.opacity(0.75)).frame(width: 44, height: 24)
                                .background(Color.zoom.opacity(on ? 1 : 0), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Button { model.removePicked() } label: { Image(systemName: "trash").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("줌 지우기 (Delete)").accessibilityLabel("줌 지우기")
                }.transition(.opacity.combined(with: .offset(x: still ? 0 : 8)))
            } else if model.pickedClip == nil, model.pickedTune == nil, model.pickedEffect == nil, model.pickedSpan == nil, model.zoomOn, !model.clicks.isEmpty, model.strayed {
                Button { model.resetZooms() } label: { Label("클릭한 곳대로", systemImage: "arrow.counterclockwise").font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("녹화하면서 클릭한 곳에 줌을 다시 놓기").transition(.opacity)
            }
            Toggle("줌인", isOn: Binding(get: { model.zoomOn }, set: { model.setZoom($0) })).toggleStyle(.switch).controlSize(.small).tint(.zoom).font(.callout).fixedSize()
                .help(model.clicks.isEmpty ? "원하는 곳을 크게 보여 줍니다" : "클릭한 곳으로 화면이 다가갔다 돌아옵니다")
        }
        .disabled(model.progress != nil)
        .animation(still ? nil : .snappy(duration: 0.2), value: model.picked).animation(still ? nil : .snappy(duration: 0.2), value: model.zoomOn)
        .background { keys }
    }
    @ViewBuilder private var keys: some View {
        Group {
            Button("") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
            Button("") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            if model.pickedZoom != nil, model.progress == nil {
                Button("") { model.removePicked() }.keyboardShortcut(.delete, modifiers: [])
                Button("") { model.picked = nil }.keyboardShortcut(.escape, modifiers: [])
            }
        }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}
