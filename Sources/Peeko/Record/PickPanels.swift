import AVFoundation
import AppKit
import SwiftUI

/// 시간 줄에서 고른 것을 옆 패널에서 고친다. 줌, 조각, 소리의 패널이 여기 있다.
extension MovieModel {
    /// 시간 줄에서 고르면 그 설정이 옆에 따라온다. 닫는 것은 사용자가 직접 할 때뿐이다.
    func follow(_ s: Side) {
        guard progress == nil else { return }
        if s == .sound { choosing = false }
        // 필름은 재생 위치를 옮기려고도 자주 누른다. 조각 패널을 직접 닫았으면 다시 나눌 때까지 저절로 열지 않는다.
        if side == nil, s == .clip, hushed { return }
        if side != s { open(s) }
    }
    func open(_ s: Side?) {
        popup.close()
        smoothing = false
        if s != .note { finishWriting() }
        side = s
        renew()
    }
    /// 고른 것이 하나라도 있는지.
    var hasPick: Bool { pickedZoom != nil || pickedClip != nil || pickedTune != nil || pickedEffect != nil || pickedSpan != nil || pickedWords != nil || pickedSay != nil || pickedCaption != nil }
    func dropPick() { pickedCaption = nil; pickedSay = nil; picked = nil; pickedClip = nil; pickedTune = nil; pickedEffect = nil; pickedSpan = nil; pickedNote = nil }
    func removePick() {
        if let s = pickedSay { removeSay(s); return }
        if pickedLine != nil { removeCaption(); return }
        if pickedZoom != nil { removePicked() } else if let c = pickedClip { removeClip(c) } else if pickedTune != nil { removeMusic() }
        else if let e = pickedEffect { removeEffect(e) } else if pickedPart != nil { removeSpan() } else if pickedWords != nil { removeNote() }
    }
    /// 고른 줌이 지금 보여 주는 자리의 가운데를 옮긴다(0~1, 왼쪽 위 기준).
    func aim(to p: CGPoint) {
        guard let i = zooms.firstIndex(where: { $0.id == picked }) else { return }
        let z = paced(zooms[i]), n = z.stop(at: time), w = 0.5 * slot.width / z.scale, h = 0.5 * slot.height / z.scale
        settleStops(i, z)
        zooms[i].stops[n].x = min(1 - w, max(w, p.x)); zooms[i].stops[n].y = min(1 - h, max(h, p.y))
    }
}

/// 편집 창의 단축키. 보이는 단추가 없는 일을 모아 둔다.
struct MovieKeys: View {
    @ObservedObject var model: MovieModel
    var body: some View {
        let free = model.progress == nil
        // 녹음하는 동안의 자판은 창이 직접 받는다: takeKey
        if model.take == nil { Group {
            key("v") { model.record() }.disabled(!free)
            key("z", .command) { model.undo() }.disabled(!model.canUndo)
            key("z", [.command, .shift]) { model.redo() }.disabled(!model.canRedo)
            key("s") { model.split() }.disabled(!model.canSplit)
            key("t") { model.insertNote() }.disabled(!free)
            key("h") { model.freeze() }.disabled(!free)
            // 손잡이를 당기는 것과 같은 일이라 단추로는 두지 않는다.
            key("=", .command) { model.stretchMore() }.disabled(!free)
            key("+", .command) { model.stretchMore() }.disabled(!free)
            key("-", .command) { model.stretchLess() }.disabled(!free)
            key("0", .command) { model.stretchNone() }.disabled(!free)
            key("[") { model.setStart(model.time) }.disabled(!free)
            key("]") { model.setEnd(model.time) }.disabled(!free)
            if model.audible, free { key("m") { model.muted.toggle() } }
            if free, model.hasPick {
                key(.delete) { model.removePick() }
                key(.escape) { model.dropPick() }
            } else if free, model.side != nil {
                // 고른 것이 있으면 Esc는 그것을 먼저 놓고, 다음에 패널을 닫는다.
                key(.escape) { model.side.map(model.toggle) }
            }
        }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true) }
    }
    private func key(_ k: KeyEquivalent, _ m: EventModifiers = [], _ run: @escaping () -> Void) -> some View { Button("", action: run).keyboardShortcut(k, modifiers: m) }
}

/// 몇 가지 가운데 하나를 고르는 줄. 고른 자리로 색이 미끄러진다.
struct PanelChoice<T: Hashable>: View {
    let name: String, all: [T], value: T?, tint: Color
    var ink = Color.white
    let title: (T) -> String, pick: (T) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 2) {
            ForEach(all, id: \.self) { v in
                let on = v == value
                Button { pick(v) } label: {
                    Text(title(v)).font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(on ? ink : .primary.opacity(0.75)).frame(maxWidth: .infinity).frame(height: 28)
                        .background { if on { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint).matchedGeometryEffect(id: "on", in: space) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(name) \(title(v))").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .animation(still ? nil : .snappy(duration: 0.2), value: value)
    }
}

/// 패널 안에서 한 줄을 다 쓰는 단추.
struct PanelButton: View {
    let title: String, symbol: String
    var key: String?, tint: Color?
    let run: () -> Void
    @LocalState private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 16)
                Text(title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                if let key { Text(key).font(.system(size: 12.5)).foregroundStyle(.secondary) }
            }
            .foregroundStyle(tint ?? .primary.opacity(0.85)).padding(.horizontal, 12).frame(height: 34)
            .background((tint ?? .primary).opacity(over && enabled ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.4).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
    }
}

/// 아무것도 고르지 않았을 때의 안내.
struct PanelHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading) }
}

// MARK: 줌

struct ZoomPanel: View {
    @ObservedObject var model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var still
    static let scales = [1.5, 2, 2.5, 3]
    var body: some View {
        SidePanel(title: "줌", key: "Z", close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 14) {
                PanelRow("영상에 줌 쓰기", note: model.clicks.isEmpty ? "원하는 곳을 크게 보여 줍니다" : "클릭한 곳으로 다가갔다 돌아옵니다") {
                    Toggle("영상에 줌 쓰기", isOn: Binding(get: { model.zoomOn }, set: { model.setZoom($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(.zoom)
                }
                if let z = model.pickedZoom { picked(z).transition(.opacity) } else if model.zoomOn { idle.transition(.opacity) }
            }.font(.system(size: 12.5))
        }
        .animation(still ? nil : .snappy(duration: 0.22), value: model.zoomOn).animation(still ? nil : .easeOut(duration: 0.16), value: model.pickedZoom == nil)
    }
    private func picked(_ z: Zoom) -> some View {
        PanelSection("고른 줌  \(MovieModel.seconds(model.reel.joined(z).length))") {
            PanelChoice(name: "확대", all: Self.scales, value: Self.scales.first { abs($0 - z.scale) < 0.05 }, tint: .zoom, title: ZoomLane.name) { s in model.edit { model.setScale(s) } }
            AimPad(model: model, zoom: z)
            PanelButton(title: "이 줌 지우기", symbol: "trash", key: "⌫") { model.removePicked() }
        }
    }
    private var idle: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHint(model.zooms.isEmpty ? "시간 줄 아래 빈 줄을 누르면 그 자리에 줌이 생깁니다." : "보라색 칸을 누르면 배율과 보여 줄 곳을 여기서 고칠 수 있습니다.")
            PanelButton(title: "재생선 자리에 줌 넣기", symbol: "plus", tint: .zoomText) { model.insertZoom() }.disabled(model.gap(at: model.time) == nil)
            if !model.clicks.isEmpty, model.strayed { PanelButton(title: "클릭한 곳대로 되돌리기", symbol: "arrow.counterclockwise") { model.resetZooms() } }
        }
    }
}

/// 고른 줌이 보여 줄 곳을 맞추는 작은 화면.
struct AimPad: View {
    @ObservedObject var model: MovieModel
    let picked: Zoom
    init(model: MovieModel, zoom: Zoom) { self.model = model; picked = zoom }
    /// 채우느라 더 들르는 곳까지 넣은 줌.
    private var zoom: Zoom { model.paced(picked) }
    @LocalState private var shot: CGImage?
    @LocalState private var grip: CGSize?
    @LocalState private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let aspect = model.size.width / max(1, model.size.height), n = model.paced(zoom).stop(at: model.time), many = zoom.stops.count > 1
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                let w = min(g.size.width, g.size.height * aspect), h = w / aspect, r = box(zoom.stops[n], w, h)
                ZStack(alignment: .topLeading) {
                    Color(white: 0.3)
                    if let shot { Image(decorative: shot, scale: 1).resizable().interpolation(.high).frame(width: w, height: h) }
                    // 보이지 않을 곳은 어둡게 덮는다.
                    Path { p in p.addRect(CGRect(x: 0, y: 0, width: w, height: h)); p.addRoundedRect(in: r, cornerSize: CGSize(width: 4, height: 4)) }.fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                    ForEach(zoom.stops.indices.filter { $0 != n }, id: \.self) { i in
                        let o = box(zoom.stops[i], w, h)
                        RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])).frame(width: o.width, height: o.height).offset(x: o.minX, y: o.minY)
                    }
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.zoom, lineWidth: grip != nil || over ? 3 : 2).background(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.8), lineWidth: 1).padding(-1))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    if grip == nil {
                        model.stopPlaying(); model.beginEdit(); model.aimed = true
                        // 네모 밖을 누르면 그곳이 가운데가 된다.
                        grip = r.contains(v.startLocation) ? CGSize(width: r.midX - v.startLocation.x, height: r.midY - v.startLocation.y) : .zero
                        NSCursor.closedHand.set()
                    }
                    model.aim(to: CGPoint(x: (v.location.x + grip!.width) / w, y: (v.location.y + grip!.height) / h))
                }.onEnded { _ in grip = nil; model.endEdit(); NSCursor.openHand.set() })
                .onContinuousHover { p in
                    if case .active = p { over = true; if grip == nil { NSCursor.openHand.set() } } else { over = false; NSCursor.arrow.set() }
                }
                .frame(maxWidth: .infinity).animation(still || grip != nil ? nil : .snappy(duration: 0.24), value: r)
            }.aspectRatio(max(1.2, aspect), contentMode: .fit)
            Text(many ? "보여 줄 곳 \(n + 1)/\(zoom.stops.count). 재생선을 옮기면 다음 자리를 맞춥니다" : "네모를 끌어 보여 줄 곳을 맞춥니다").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
        .task(id: [zoom.id.hashValue, n, Int(zoom.held.lowerBound * 4)]) { await load(n) }
        .accessibilityElement(children: .ignore).accessibilityLabel("보여 줄 곳").accessibilityValue("가로 \(Int(zoom.stops[n].x * 100))%, 세로 \(Int(zoom.stops[n].y * 100))%")
    }
    private func box(_ s: Zoom.Stop, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        let b = model.slot, p = b.width / zoom.scale, q = b.height / zoom.scale, x = min(1 - p / 2, max(p / 2, s.x)), y = min(1 - q / 2, max(q / 2, s.y))
        return CGRect(x: (x - p / 2) * w, y: (y - q / 2) * h, width: p * w, height: q * h)
    }
    /// 그 줌이 보여 주는 장면. 칸을 끄는 동안에는 잠깐 기다렸다가 읽는다.
    private func load(_ n: Int) async {
        if shot != nil { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: model.url)), t = max(zoom.held.lowerBound, zoom.stops[n].t)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 520, height: 520)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 4); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
        if let i = try? await g.image(at: CMTime(seconds: min(zoom.end, t), preferredTimescale: 600)).image, !Task.isCancelled { shot = i }
    }
}

// MARK: 조각

struct ClipPanel: View {
    @ObservedObject var model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    private var clip: Clip? { model.reel.clips.first { $0.id == model.pickedClip } }
    var body: some View {
        SidePanel(title: "조각", key: "C", close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 14) {
                if let c = clip, c.isHold {
                    PanelSection("멈춘 장면") {
                        // 짧은 시간을 고르기 쉽게 두 배씩 늘어나는 막대로 둔다.
                        FillSlider(name: "멈춰 두는 시간", value: Binding(get: { log2(CGFloat(model.pickedHold?.length ?? 2)) }, set: { model.setHold(c.id, (Double(exp2($0)) * 10).rounded() / 10) }), range: -1...log2(CGFloat(max(16, c.length.rounded(.up)))), normal: 1,
                                   text: { MovieModel.seconds((Double(exp2($0)) * 10).rounded() / 10) }, held: { $0 ? model.beginEdit() : model.endEdit() }, tint: .clip)
                        PanelHint("화면만 멈추고 목소리와 음악은 이어집니다. 시간 줄에서 오른쪽 끝을 당겨도 됩니다.")
                        PanelButton(title: "멈춤 빼기", symbol: "trash", key: "⌫") { model.removeClip(c.id) }.disabled(!model.canRemoveClip)
                    }
                } else if let c = clip {
                    PanelSection("고른 조각  \(MovieModel.seconds(c.length)) · 빠르기") {
                        PanelChoice(name: "빠르기", all: Clip.rates, value: c.rate, tint: .clip, ink: .black, title: ZoomLane.name) { model.setRate(c.id, $0) }
                        PanelButton(title: "이 조각 지우기", symbol: "trash", key: "⌫") { model.removeClip(c.id) }.disabled(!model.canRemoveClip)
                    }
                } else {
                    PanelHint(model.reel.clips.count > 1 ? "필름에서 조각을 누르면 빠르기를 바꾸거나 지울 수 있습니다." : "영상을 나누면 조각마다 빠르기를 바꾸거나 지울 수 있습니다.")
                }
                VStack(spacing: 6) {
                    PanelButton(title: "재생선에서 나누기", symbol: "scissors", key: "S") { model.split() }.disabled(!model.canSplit)
                    PanelButton(title: "재생선에서 멈춰 두기", symbol: "pause.rectangle", key: "H") { model.freeze() }
                }
            }.font(.system(size: 12.5))
        }
    }
}

// MARK: 소리

struct SoundSide: View {
    @ObservedObject var model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    var body: some View { SidePanel(title: "소리", key: "A", close: close, needs: needs) { EmptyView() } content: { SoundPanel(model: model) } }
}

/// 고른 음악이나 효과음.
struct PickedSound: View {
    @ObservedObject var model: MovieModel
    var body: some View {
        if let t = model.tune, t.id == model.pickedTune, let s = model.score {
            PanelSection("고른 음악  \(MovieModel.whole(s.length))") {
                name("music.note", t.name)
                PanelButton(title: "음악 빼기", symbol: "trash", key: "⌫") { model.removeMusic() }
            }
        } else if let p = model.spoken.first(where: { $0.say.id == model.pickedSay }) {
            PanelSection("고른 목소리  \(MovieModel.seconds(p.length))") {
                PanelButton(title: "목소리 빼기", symbol: "trash", key: "⌫") { model.removeSay(p.say.id) }
            }
        } else if let e = model.effects.first(where: { $0.id == model.pickedEffect }) {
            PanelSection("고른 효과음") {
                name("bell.fill", e.name)
                PanelButton(title: "들어 보기", symbol: "play.fill") { Listen.play(e.file, model.effectLevel) }
                PanelButton(title: "하나 더 놓기", symbol: "plus.square.on.square") { model.copyEffect(e) }
                PanelButton(title: "효과음 빼기", symbol: "trash", key: "⌫") { model.removeEffect(e.id) }
            }
        }
    }
    private func name(_ symbol: String, _ s: String) -> some View {
        HStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.musicText).frame(width: 16); Text(s).fontWeight(.semibold).lineLimit(2).truncationMode(.middle) }
            .padding(.horizontal, 12).frame(minHeight: 28)
    }
}

// MARK: 내 모습의 구간

struct PickedSpan: View {
    @ObservedObject var model: MovieModel
    var body: some View {
        if let s = model.pickedPart {
            PanelSection("고른 구간  \(MovieModel.seconds(model.joined(s).length))") {
                PanelChoice(name: "이 구간에서", all: FaceSpan.Kind.allCases, value: s.kind, tint: .face, title: \.title) { model.setSpan($0) }
                PanelHint(s.kind == .big ? "내 모습으로 화면을 채웁니다" : "내 모습을 감춥니다")
                PanelButton(title: "이 구간 지우기", symbol: "trash", key: "⌫") { model.removeSpan() }
            }
        }
    }
}

/// 재생선 위의 빈자리에 놓는 저장될 길이와 제안. 때와 겹치면 반대쪽으로 비켜난다.
struct TimeInfo: View {
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var own: CGFloat = 90
    @Environment(\.accessibilityReduceMotion) private var still
    /// 가위까지 펼친 때의 너비.
    static let pill: CGFloat = 132
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, x = model.ruler(w).x(model.reel.joined(model.time))
            let left = Perch.left(x, Self.pill, w) + Self.pill > w - grip - own - 10
            HStack(spacing: 10) {
                if left { TotalTime(model: model); CalmButton(model: model) } else { CalmButton(model: model); TotalTime(model: model) }
            }
            .fixedSize().frame(height: HeadTime.height).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { own = $0 }
            .id(left).transition(.opacity)
            .frame(maxWidth: .infinity, alignment: left ? .leading : .trailing).padding(.horizontal, grip)
            .animation(still ? nil : .easeOut(duration: 0.16), value: left)
        }.frame(height: HeadTime.height).offset(y: -Perch.room)
    }
}

extension Color {
    /// 줌 글자. 바탕에 따라 읽히는 짙기가 다르다.
    static let zoomText = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.75, green: 0.66, blue: 1, alpha: 1) : NSColor(srgbRed: 0.36, green: 0.22, blue: 0.78, alpha: 1) })
}
