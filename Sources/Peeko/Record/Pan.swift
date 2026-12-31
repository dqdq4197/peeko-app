import AppKit
import AVFoundation
import SwiftUI

/// 다른 비율의 틀을 영상으로 꽉 채울 때, 틀에 담을 곳을 정하는 일.
struct PanWork: Codable, Equatable {
    /// 클릭한 곳을 따라갈지. 끄면 spot에 가만히 있는다.
    var follow = true
    var spot: Zoom.Stop?
    /// 직접 끌어 놓은 곳(원본의 때). 다음 클릭까지 이곳을 보여 준다.
    var hands: [Zoom.Stop] = []
    func checked(_ duration: Double) -> PanWork {
        func fine(_ s: Zoom.Stop) -> Bool { s.t.isFinite && s.t >= 0 && s.t <= duration + 0.01 && (0...1).contains(s.x) && (0...1).contains(s.y) }
        var w = self
        w.hands = hands.filter(fine).sorted { $0.t < $1.t }
        if let s = spot, !fine(s) { w.spot = nil }
        return w
    }
}

/// 틀에 담기는 넓이와 그 가운데가 지나가는 길.
struct Pan: Equatable {
    /// 영상에서 한 번에 보이는 만큼(0~1). 하나는 늘 1이다.
    var base: CGSize, path: Zoom
    /// 화면을 잘랐으면 남긴 곳. 이 밖은 보이지 않는다.
    var area = CGRect.unit

    func view(_ t: Double) -> CGRect {
        guard base != area.size else { return area }
        let c = path.center(t)
        func at(_ c: Double, _ w: Double, _ lo: Double, _ hi: Double) -> Double { min(hi - w, max(lo, c - w / 2)) }
        return CGRect(x: at(c.x, base.width, area.minX, area.maxX), y: at(c.y, base.height, area.minY, area.maxY), width: base.width, height: base.height)
    }

    /// 누르기 직전에 도착하고, 이미 잘 보이는 곳을 누르면 움직이지 않는다.
    static func path(_ clicks: [ClickSpot], _ work: PanWork, base: CGSize, area: CGRect = .unit, duration: Double) -> Zoom {
        let middle = Zoom.Stop(t: 0, x: area.midX, y: area.midY)
        var stops: [Zoom.Stop]
        if !work.follow { var s = work.spot ?? middle; s.t = 0; stops = [s] } else {
            let clicks = clicks.sorted { $0.t < $1.t }
            var first = clicks.first.map { Zoom.Stop(t: 0, x: $0.x, y: $0.y) } ?? middle
            if let h = work.hands.first, h.t < 0.01 { first = h; first.t = 0 }
            stops = [first]
            let hands = work.hands.filter { $0.t >= 0.01 }.map { (stop: $0, own: true) }
            for (s, own) in (hands + clicks.map { (Zoom.Stop(t: $0.t - Zoom.lead, x: $0.x, y: $0.y), false) }).sorted(by: { $0.0.t < $1.0.t }) where own || s.t > 0 {
                guard let last = stops.last else { continue }
                // 끌어 놓은 곳이 그 클릭의 자리를 대신한다.
                if !own, hands.contains(where: { abs($0.stop.t - s.t) < 0.01 }) { continue }
                if own || !seen(s, last, base, area) { stops.append(s) }
            }
        }
        return Zoom(start: 0, end: duration, scale: 1 / min(base.width, base.height), stops: stops)
    }
    /// last를 가운데 두었을 때 s가 여유 있게 보이는지. base는 보이는 넓이.
    static func seen(_ s: Zoom.Stop, _ last: Zoom.Stop, _ base: CGSize, _ area: CGRect = .unit) -> Bool {
        func near(_ v: Double, _ c: Double, _ w: Double, _ lo: Double, _ hi: Double) -> Bool { abs(v - min(hi - w / 2, max(lo + w / 2, c))) <= 0.32 * w || w > (hi - lo) * 0.999 }
        return near(s.x, last.x, base.width, area.minX, area.maxX) && near(s.y, last.y, base.height, area.minY, area.maxY)
    }
    /// 누르지 않은 녹화에서 따라갈 곳: 포인터가 한자리에 머문 때.
    static func rests(_ spots: [(t: Double, x: Double, y: Double)], duration: Double) -> [ClickSpot] {
        var out: [ClickSpot] = [], i = 0
        while i < spots.count {
            let a = spots[i]
            var j = i + 1
            while j < spots.count, hypot(spots[j].x - a.x, spots[j].y - a.y) < 0.03 { j += 1 }
            let until = j < spots.count ? spots[j].t : duration
            if until - a.t >= 0.8, (0...1).contains(a.x), (0...1).contains(a.y) { out.append(ClickSpot(t: a.t, x: a.x, y: a.y)) }
            i = max(j, i + 1)
        }
        return out
    }
}

extension Zoom {
    /// 바탕이 되는 자리 b에서 다가간 자리. 넓이가 줄어드는 만큼 자리도 옮겨 한 점을 향해 다가가는 것처럼 보인다.
    func view(_ t: Double, from b: CGRect, in area: CGRect = .unit) -> CGRect {
        guard b != .unit else { return view(t) }
        let k = nearness(t)
        guard k > 0, scale > 1 else { return b }
        let s = pow(scale, k), q = (1 - 1 / s) / (1 - 1 / scale), c = center(t)
        func at(_ from: Double, _ size: Double, _ c: Double, _ lo: Double, _ hi: Double) -> Double { let w = size / scale; return from + (min(hi - w, max(lo, c - w / 2)) - from) * q }
        return CGRect(x: at(b.minX, b.width, c.x, area.minX, area.maxX), y: at(b.minY, b.height, c.y, area.minY, area.maxY), width: b.width / s, height: b.height / s)
    }
    /// 틀이 좁아 이 줌으로는 보이지 않게 되는 클릭이 있으면 그곳도 들른다. 직접 맞춘 자리는 건드리지 않는다.
    func widened(_ clicks: [ClickSpot], _ base: CGSize, _ area: CGRect = .unit) -> Zoom {
        guard base != CGSize(width: 1, height: 1) else { return self }
        var z = self
        let part = CGSize(width: base.width / scale, height: base.height / scale)
        for c in clicks where c.t > start && c.t < end && area.holds(c) {
            let t = c.t - Self.lead, i = z.stops.lastIndex { $0.t <= c.t } ?? 0, last = z.stops[i]
            guard clicks.contains(where: { $0.x == last.x && $0.y == last.y }), t > last.t || i > 0 else { continue }
            let s = Stop(t: max(t, last.t + 0.01), x: c.x, y: c.y)
            if !Pan.seen(s, last, part, area) { z.stops.insert(s, at: i + 1) }
        }
        return z
    }
}

extension [Zoom] {
    func view(_ t: Double, _ pan: Pan?) -> CGRect {
        guard let pan else { return view(t) }
        let b = pan.view(t)
        return first { t >= $0.start && t <= $0.end }?.view(t, from: b, in: pan.area) ?? b
    }
}

extension MovieModel {
    /// 실제로 까는 배경. 배경 없이 비율만 바꾸면 남는 곳은 검게 둔다.
    var dressed: Stage {
        guard stage.backdrop == nil, stage.ratio != nil else { return stage }
        var s = Stage(); s.backdrop = Drawing.solid; s.solidColor = [0, 0, 0, 1]; s.padding = 0; s.corner = 0; s.shadow = 0
        s.ratio = stage.ratio; s.align = stage.align; s.fills = stage.fills
        return s
    }
    var filling: Bool { stage.ratio != nil && stage.fills == true }
    /// 채울 때 한 번에 보이는 만큼. 채우지 않으면 전부.
    var slot: CGSize { filling ? { CGSize(width: min(area.width, $0.width / size.width), height: min(area.height, $0.height / size.height)) }(layout.card.size) : area.size }
    /// 따라갈 곳들. 지운 구간의 클릭은 따라가지 않는다.
    private var marks: [ClickSpot] {
        let c = clicks.isEmpty ? rests : clicks
        return c.filter { !reel.isCut($0.t) && area.holds($0) }
    }
    /// 틀이 지나가는 길(이은 때). 채우거나 자르지 않으면 nil. 화면마다 쓰므로 바뀔 때만 다시 구한다.
    var pan: Pan? {
        guard let key = panKey else { return nil }
        if let p = panned, p.key == key { return p.pan }
        let b = slot, a = area
        // 자르기만 했으면 남긴 곳에 가만히 있는다.
        guard filling else { let p = Pan(base: b, path: Zoom(start: 0, end: reel.total, scale: 1, stops: [.init(t: 0, x: a.midX, y: a.midY)]), area: a); panned = (key, p); return p }
        let path = pace(Pan.path(marks, panWork, base: b, area: a, duration: duration)), p = Pan(base: b, path: reel.joined(path), area: a)
        panned = (key, p)
        return p
    }
    var panKey: PanKey? { filling || crop != nil ? PanKey(stage: stage, work: panWork, stock: stock, clips: reel.clips, smooth: raw == nil ? 0 : shownLook.smooth, crop: crop) : nil }
    struct PanKey: Equatable { var stage: Stage, work: PanWork, stock: Stock, clips: [Clip], smooth: Double, crop: CGRect? }
    func view(_ u: Double) -> CGRect { joinedZooms.view(u, pan) }

    /// 채우기를 켜고 끈다.
    func setFill(_ on: Bool) { changeStage { $0.fills = on } }
    func setFollow(_ on: Bool) {
        guard progress == nil, on != panWork.follow else { return }
        // 끄면 지금 보이는 곳에 멈춘다.
        let v = pan?.view(reel.joined(time))
        edit { panWork.follow = on; if !on, let v { panWork.spot = .init(t: 0, x: v.midX, y: v.midY) } }
    }
    func resetPan() { edit { panWork = PanWork() } }

    /// 영상을 끌어 틀에 담을 곳을 바꿀 수 있는지. 줌이 다가가 있을 때는 줌을 고른다.
    var canPan: Bool {
        guard filling, !playing, progress == nil, !cropping, !canAim else { return false }
        let u = reel.joined(time)
        return !joinedZooms.contains { u > $0.start && u < $0.end }
    }
    /// 보이는 화면을 끈 만큼(보이는 크기의 비율) 옮긴다.
    func slidePan(_ dx: Double, _ dy: Double) {
        guard let pan else { return }
        let v = pan.view(reel.joined(time)), b = pan.base
        func moved(_ c: Double, _ d: Double, _ w: Double, _ lo: Double, _ hi: Double) -> Double { min(hi - w / 2, max(lo + w / 2, c - d * w)) }
        let a = area, x = moved(v.midX, dx, b.width, a.minX, a.maxX), y = moved(v.midY, dy, b.height, a.minY, a.maxY)
        guard panWork.follow else { panWork.spot = .init(t: 0, x: x, y: y); return }
        // 막 옮겨 온 자리이면 그 자리를 고치고, 한참 뒤이면 지금부터 새 자리로 옮긴다.
        let path = Pan.path(marks, panWork, base: b, area: a, duration: duration), now = path.stops[path.stop(at: time)].t
        let near = path.stops.first { $0.t > time && $0.t - time < 0.8 }?.t, t = near ?? (time - now < 0.8 ? now : time)
        if let i = panWork.hands.firstIndex(where: { abs($0.t - t) < 0.01 }) { panWork.hands[i].x = x; panWork.hands[i].y = y } else {
            panWork.hands = (panWork.hands + [.init(t: t, x: x, y: y)]).sorted { $0.t < $1.t }
        }
    }
}

/// 비율과 채우기를 고르는 칸.
struct FillPicker: View {
    let model: MovieModel
    @Still private var still
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) { card(false); card(true) }
            if model.filling {
                PanelRow(model.clicks.isEmpty ? L("포인터 따라가기") : L("클릭한 곳 따라가기"), note: model.panWork.follow ? nil : L("영상을 끌어 자리를 고릅니다")) {
                    Toggle("클릭한 곳 따라가기", isOn: Binding(get: { model.panWork.follow }, set: { model.setFollow($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }.transition(.opacity)
            }
        }
    }
    private func card(_ fill: Bool) -> some View {
        let on = model.filling == fill, name = fill ? L("채우기") : L("맞추기"), r = model.stage.ratio ?? 1, h: CGFloat = 22, w = min(34, h * r), a = model.frameSize.width / max(1, model.frameSize.height)
        let box = w < h * r ? CGSize(width: w, height: w / r) : CGSize(width: w, height: h), tall = min(box.height - 5, (box.width - 5) / a)
        return Button { model.setFill(fill) } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5).strokeBorder(.primary.opacity(on ? 0.9 : 0.45), lineWidth: 1.2)
                    RoundedRectangle(cornerRadius: 1.8).fill(on ? Color.accentColor : .primary.opacity(0.4)).frame(width: fill ? box.width - 5 : max(5, tall * a), height: fill ? box.height - 5 : max(3, tall))
                }.frame(width: box.width, height: box.height).frame(height: h)
                Text(name).font(.system(size: 11.5, weight: .medium)).opacity(on ? 1 : 0.7)
            }
            .frame(maxWidth: .infinity).frame(height: 32)
            .background(on ? Color.accentColor.opacity(0.14) : .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0)).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(fill ? "화면을 꽉 채우고 넘치는 곳은 자릅니다" : "영상을 자르지 않고 모두 보여 줍니다")
        .accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : []).animation(still ? nil : .easeOut(duration: 0.15), value: on)
    }
}

/// 멈춰 있을 때 틀 밖으로 잘리는 곳을 흐리게 비춘다.
@MainActor
final class GhostLayer {
    let layer = CALayer()
    private var job: Task<Void, Never>?, key: Double?, item: AVPlayerItem?
    init() { layer.opacity = 0; layer.contentsGravity = .resize }
    /// 옮기는 동안에는 마지막 그림을 두고, 자리가 정해지면 새 장면을 읽는다.
    func update(_ on: Bool, item now: AVPlayerItem?, at t: Double, frame: CGRect, area: CGRect = .unit, still: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); layer.frame = frame; layer.contentsRect = CGRect(x: area.minX, y: 1 - area.maxY, width: area.width, height: area.height); CATransaction.commit()
        guard on, let now else { hide(still); return }
        if key != t || item !== now {
            key = t; item = now; job?.cancel()
            job = Task { [weak self] in
                try? await Moment.wait(0.06)
                guard !Task.isCancelled else { return }
                let g = AVAssetImageGenerator(asset: now.asset)
                g.appliesPreferredTrackTransform = true; g.videoComposition = now.videoComposition; g.maximumSize = CGSize(width: 1400, height: 1400)
                g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
                let i = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                guard let self, let i, !Task.isCancelled else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true); self.layer.contents = i; CATransaction.commit()
                self.fade(0.3, still)
            }
        }
    }
    private func hide(_ still: Bool) { guard key != nil || layer.opacity > 0 else { return }; job?.cancel(); key = nil; item = nil; fade(0, still) }
    private func fade(_ v: Float, _ still: Bool) {
        guard layer.opacity != v else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(still ? 0 : 0.2); layer.opacity = v; CATransaction.commit()
    }
}
