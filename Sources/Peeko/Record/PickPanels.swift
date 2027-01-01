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
    var hasPick: Bool { pickedZoom != nil || pickedClip != nil || pickedTune != nil || pickedEffect != nil || pickedSpan != nil || pickedWords != nil || pickedMark != nil || pickedSay != nil || pickedCaption != nil }
    func dropPick() { pickedCaption = nil; pickedSay = nil; picked = nil; pickedClip = nil; pickedTune = nil; pickedEffect = nil; pickedSpan = nil; pickedNote = nil; pickedSign = nil }
    func removePick() {
        if let s = pickedSay { removeSay(s); return }
        if pickedMark != nil { removeSign(); return }
        if pickedLine != nil { removeCaption(); return }
        if pickedZoom != nil { removePicked() } else if let c = pickedClip { removeClip(c) } else if pickedTune != nil { removeMusic() }
        else if let e = pickedEffect { removeEffect(e) } else if pickedPart != nil { removeSpan() } else if pickedWords != nil { removeNote() }
    }
    /// 고른 줌이 지금 보여 주는 자리의 가운데를 옮긴다(0~1, 왼쪽 위 기준).
    func aim(to p: CGPoint) {
        guard let i = zooms.firstIndex(where: { $0.id == picked }) else { return }
        let z = paced(zooms[i]), n = z.stop(at: time), w = 0.5 * slot.width / z.scale, h = 0.5 * slot.height / z.scale, a = area
        settleStops(i, z)
        zooms[i].stops[n].x = min(a.maxX - w, max(a.minX + w, p.x)); zooms[i].stops[n].y = min(a.maxY - h, max(a.minY + h, p.y))
    }
}

/// 편집 창의 단축키. 보이는 단추가 없는 일을 모아 둔다.
struct MovieKeys: View {
    let model: MovieModel
    var body: some View {
        let free = model.progress == nil
        // 녹음하는 동안의 자판은 창이 직접 받는다: takeKey
        if model.take == nil { Group {
            key("v") { model.record() }.disabled(!free)
            key("s") { model.split() }.disabled(!model.splits)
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
                key(.escape) { if model.side == .sign, model.secretOpen { model.closeSecrets() } else { model.side.map(model.toggle) } }
            }
        }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true) }
    }
    private func key(_ k: KeyEquivalent, _ m: EventModifiers = [], _ run: @escaping () -> Void) -> some View { Button("", action: run).keyboardShortcut(k, modifiers: m) }
}

/// 몇 가지 가운데 하나를 고르는 줄. 이름은 왼쪽, 고를 것은 오른쪽에 둔다. 고른 자리로 칸이 미끄러진다.
struct PanelChoice<T: Hashable>: View {
    let name: String, all: [T], value: T?
    var help: PanelHelp?
    let title: (T) -> String, pick: (T) -> Void
    var body: some View { PanelRow(name, help: help) { PanelTabs(name: name, all: all, value: value, title: title, pick: pick) } }
}

/// 글자로 된 것 가운데 하나를 고르는 회색 칸. 패널 머리의 탭도 같은 모양이다.
struct PanelTabs<T: Hashable>: View {
    let name: String, all: [T], value: T?
    let title: (T) -> String, pick: (T) -> Void
    @Namespace private var space
    @Still private var still
    var body: some View {
        HStack(spacing: 1) {
            ForEach(all, id: \.self) { v in PanelTab(title: title(v), label: "\(name) \(title(v))", on: v == value, space: space) { pick(v) } }
        }
        .padding(2).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).fixedSize()
        .animation(still ? nil : .snappy(duration: 0.2), value: value)
    }
}
private struct PanelTab: View {
    let title: String, label: String, on: Bool, space: Namespace.ID, pick: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: pick) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(.primary.opacity(on ? 1 : over ? 0.85 : 0.62)).padding(.horizontal, 10).frame(height: 24)
                .background { if on { RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(.primary.opacity(0.15)).matchedGeometryEffect(id: "on", in: space) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 패널 안에서 한 줄을 다 쓰는 단추. 그 화면에서 가장 먼저 할 일 하나만 파랗게 둔다.
struct PanelButton: View {
    let title: String, symbol: String
    var key: String?, main = false
    /// 지우기처럼 한발 물러나 있을 일.
    var quiet = false
    let run: () -> Void
    @LocalState private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 16)
                Text(title).fontWeight(main ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 0)
                if let key { Text(key).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .foregroundStyle(main ? AnyShapeStyle(Color.linkText) : AnyShapeStyle(.primary.opacity(quiet && !over ? 0.62 : 0.9))).padding(.horizontal, main ? 10 : 8).frame(height: main ? 32 : 30)
            .background(main ? Color.accentColor.opacity(over && enabled ? 0.27 : 0.18) : .primary.opacity(over && enabled ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            .padding(.horizontal, main ? 0 : -8)
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.4).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
    }
}

/// 처음 보는 화면이나 막힌 까닭을 알리는 글. 해 보면 바로 보이는 것은 적지 않는다.
struct PanelHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
}

/// 고른 것을 지우는 줄. 잘못 누르지 않게 늘 맨 아래, 선 밑에 둔다.
struct PanelDelete: View {
    let title: String, run: () -> Void
    var body: some View { PanelRule(); PanelButton(title: title, symbol: "trash", key: "⌫", quiet: true, run: run) }
}

/// 패널의 스위치.
struct PanelSwitch: View {
    let name: String
    @Binding var on: Bool
    var body: some View { Toggle(name, isOn: $on).labelsHidden().toggleStyle(.switch).controlSize(.mini) }
}

// MARK: 줌

struct ZoomPanel: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    @Still private var still
    static let scales = [1.5, 2, 2.5, 3]
    var body: some View {
        let z = model.zoomOn ? model.pickedZoom : nil
        SidePanel(title: L("줌"), key: "Z", aside: z.map { MovieModel.seconds(model.reel.joined($0).length) }, close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 10) {
                if let z { picked(z).transition(.opacity) } else {
                    PanelRow(L("영상에 줌 쓰기")) { PanelSwitch(name: L("영상에 줌 쓰기"), on: Binding(get: { model.zoomOn }, set: { model.setZoom($0) })) }
                    if model.zoomOn { idle.transition(.opacity) } else { PanelHint(model.clicks.isEmpty ? L("원하는 곳을 크게 보여 줍니다.") : L("클릭한 곳으로 다가갔다 돌아옵니다.")).transition(.opacity) }
                }
            }.font(.system(size: 12.5))
        }
        .animation(still ? nil : .snappy(duration: 0.22), value: model.zoomOn).animation(still ? nil : .easeOut(duration: 0.16), value: model.pickedZoom == nil)
    }
    @ViewBuilder private func picked(_ z: Zoom) -> some View {
        PanelChoice(name: L("확대"), all: Self.scales, value: Self.scales.first { abs($0 - z.scale) < 0.05 }, title: ZoomLane.name) { s in model.edit { model.setScale(s) } }
        AimPad(model: model, zoom: z)
        PanelDelete(title: L("이 줌 지우기")) { model.removePicked() }
    }
    @ViewBuilder private var idle: some View {
        PanelHint(model.zooms.isEmpty ? L("시간 줄 아래 빈 줄을 누르면 그 자리에 줌이 생깁니다.") : L("시간 줄의 줌 칸을 누르면 배율과 보여 줄 곳을 고칠 수 있습니다."))
        Own { PanelButton(title: L("재생선 자리에 줌 넣기"), symbol: "plus", main: true) { model.insertZoom() }.disabled(model.gap(at: model.time) == nil) }
        if !model.clicks.isEmpty, model.strayed { PanelButton(title: L("클릭한 곳대로 되돌리기"), symbol: "arrow.counterclockwise") { model.resetZooms() } }
    }
}

/// 고른 줌이 보여 줄 곳을 맞추는 작은 화면.
struct AimPad: View {
    let model: MovieModel
    let picked: Zoom
    init(model: MovieModel, zoom: Zoom) { self.model = model; picked = zoom }
    /// 채우느라 더 들르는 곳까지 넣은 줌.
    private var zoom: Zoom { model.paced(picked) }
    @LocalState private var shot: CGImage?
    @LocalState private var grip: CGSize?
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        let aspect = model.frameSize.width / max(1, model.frameSize.height), area = model.area, n = model.paced(zoom).stop(at: model.time), many = zoom.stops.count > 1
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                let w = min(g.size.width, g.size.height * aspect), h = w / aspect, r = box(zoom.stops[n], w, h)
                ZStack(alignment: .topLeading) {
                    Color(white: 0.3)
                    if let shot { Image(decorative: shot, scale: 1).resizable().interpolation(.high).frame(width: w / area.width, height: h / area.height).offset(x: -area.minX / area.width * w, y: -area.minY / area.height * h) }
                    // 보이지 않을 곳은 어둡게 덮는다.
                    Path { p in p.addRect(CGRect(x: 0, y: 0, width: w, height: h)); p.addRoundedRect(in: r, cornerSize: CGSize(width: 4, height: 4)) }.fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                    ForEach(zoom.stops.indices.filter { $0 != n }, id: \.self) { i in
                        let o = box(zoom.stops[i], w, h)
                        RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])).frame(width: o.width, height: o.height).offset(x: o.minX, y: o.minY)
                    }
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: grip != nil || over ? 3 : 2).background(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.8), lineWidth: 1).padding(-1))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                .frame(width: w, height: h, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    if grip == nil {
                        model.stopPlaying(); model.beginEdit(); model.aimed = true
                        // 네모 밖을 누르면 그곳이 가운데가 된다.
                        grip = r.contains(v.startLocation) ? CGSize(width: r.midX - v.startLocation.x, height: r.midY - v.startLocation.y) : .zero
                        NSCursor.closedHand.set()
                    }
                    model.aim(to: CGPoint(x: area.minX + (v.location.x + grip!.width) / w * area.width, y: area.minY + (v.location.y + grip!.height) / h * area.height))
                }.onEnded { _ in grip = nil; model.endEdit(); NSCursor.openHand.set() })
                .onContinuousHover { p in
                    if case .active = p { over = true; if grip == nil { NSCursor.openHand.set() } } else { over = false; NSCursor.arrow.set() }
                }
                .frame(maxWidth: .infinity).animation(still || grip != nil ? nil : .snappy(duration: 0.24), value: r)
            }.aspectRatio(max(1.2, aspect), contentMode: .fit)
            if many { PanelHint(L("보여 줄 곳 \(n + 1)/\(zoom.stops.count). 재생선을 옮기면 다음 자리를 맞춥니다.")) }
        }
        .task(id: [zoom.id.hashValue, n, Int(zoom.held.lowerBound * 4)]) { await load(n) }
        .accessibilityElement(children: .ignore).accessibilityLabel("보여 줄 곳").accessibilityValue("가로 \(Int(zoom.stops[n].x * 100))%, 세로 \(Int(zoom.stops[n].y * 100))%")
    }
    private func box(_ s: Zoom.Stop, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        let b = model.slot, a = model.area, p = b.width / zoom.scale, q = b.height / zoom.scale, x = min(a.maxX - p / 2, max(a.minX + p / 2, s.x)), y = min(a.maxY - q / 2, max(a.minY + q / 2, s.y))
        let r = a.part(CGRect(x: x - p / 2, y: y - q / 2, width: p, height: q))
        return CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)
    }
    /// 그 줌이 보여 주는 장면. 칸을 끄는 동안에는 잠깐 기다렸다가 읽는다.
    private func load(_ n: Int) async {
        if shot != nil { try? await Moment.wait(0.12) }
        guard !Task.isCancelled else { return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: model.url)), t = max(zoom.held.lowerBound, zoom.stops[n].t)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 520, height: 520)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 4); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
        if let i = try? await g.image(at: CMTime(seconds: min(zoom.end, t), preferredTimescale: 600)).image, !Task.isCancelled { shot = i }
    }
}

// MARK: 조각

struct ClipPanel: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    private var clip: Clip? { model.reel.clips.first { $0.id == model.pickedClip } }
    var body: some View {
        SidePanel(title: clip?.isHold == true ? L("멈춘 장면") : L("조각"), key: "C", aside: clip.flatMap { $0.isHold ? nil : MovieModel.seconds($0.length) }, close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 10) {
                if let c = clip, c.isHold {
                    // 짧은 시간을 고르기 쉽게 두 배씩 늘어나는 막대로 둔다.
                    FillSlider(name: L("멈춰 두는 시간"), value: Binding(get: { log2(CGFloat(model.pickedHold?.length ?? 2)) }, set: { model.setHold(c.id, (Double(exp2($0)) * 10).rounded() / 10) }), range: -1...log2(CGFloat(max(16, c.length.rounded(.up)))), normal: 1,
                               text: { MovieModel.seconds((Double(exp2($0)) * 10).rounded() / 10) }, held: { $0 ? model.beginEdit() : model.endEdit() })
                    PanelHint(L("화면만 멈추고 목소리와 음악은 이어집니다."))
                } else if let c = clip {
                    let from = model.source(of: c)
                    if let from { Text(from.name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(from.name) }
                    PanelChoice(name: L("빠르기"), all: Clip.rates, value: c.rate, title: ZoomLane.name) { model.setRate(c.id, $0) }
                    if let from, from.odd { PanelChoice(name: L("화면‖채움"), all: [false, true], value: from.fills, title: { $0 ? L("꽉 채우기") : L("모두 보이기") }) { model.setFills(from.index, $0) } }
                } else {
                    PanelHint(model.reel.clips.count > 1 ? L("필름에서 조각을 누르면 빠르기를 바꾸거나 지울 수 있습니다.") : L("영상을 나누면 조각마다 빠르기를 바꾸거나 지울 수 있습니다."))
                }
                if clip != nil { PanelRule() }
                VStack(spacing: 2) {
                    PanelButton(title: L("재생선에서 나누기"), symbol: "scissors", key: "S", main: clip == nil) { model.split() }.disabled(!model.splits)
                    PanelButton(title: L("재생선에서 멈춰 두기"), symbol: "pause.rectangle", key: "H") { model.freeze() }
                }
                if let c = clip { PanelDelete(title: c.isHold ? L("멈춤 빼기") : model.alone(c.id) != nil ? L("이 조각 빼기") : L("이 조각 지우기")) { model.removeClip(c.id) }.disabled(!model.canRemoveClip) }
            }.font(.system(size: 12.5))
        }
    }
}

// MARK: 내 모습의 구간

struct PickedSpan: View {
    let model: MovieModel
    var body: some View {
        if let s = model.pickedPart {
            PanelChoice(name: L("이 구간에서"), all: FaceSpan.Kind.allCases, value: s.kind, title: \.title) { model.setSpan($0) }
            PanelButton(title: L("이 구간 지우기"), symbol: "trash", key: "⌫", quiet: true) { model.removeSpan() }
            PanelRule()
        }
    }
}

/// 재생선 위의 빈자리에 놓는 저장될 길이와 제안. 때와 겹치면 반대쪽으로 비켜난다.
struct TimeInfo: View {
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var own: CGFloat = 90
    @Still private var still
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, x = model.ruler(w).x(model.reel.joined(model.time))
            // 끌어 온 영상이 들어갈 자리의 이름표도 피한다.
            let left = (model.gate.map { model.sign($0, w) + MovieModel.sign } ?? x + HeadTime.reach) > w - grip - own - 10
            // 좁은 창에서 재생선이 가운데쯤이면 양쪽 다 모자란다. 그때는 제안을 짧게 줄인다.
            let tight = Self.tight(left, x, own, grip) && !model.idle.isEmpty
            HStack(spacing: 10) {
                if left { TotalTime(model: model); CalmButton(model: model, short: tight) } else { CalmButton(model: model); TotalTime(model: model) }
            }
            .fixedSize().frame(height: HeadTime.height).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !tight { own = $0 } }
            .id(left).transition(.opacity)
            .frame(maxWidth: .infinity, alignment: left ? .leading : .trailing).padding(.horizontal, grip)
            .animation(still ? nil : .easeOut(duration: 0.16), value: left)
        }.frame(height: HeadTime.height).offset(y: -Perch.room)
    }
    /// 왼쪽으로 비켜났는데도 때와 겹치는지. own은 줄이지 않았을 때의 폭이다.
    static func tight(_ left: Bool, _ x: CGFloat, _ own: CGFloat, _ grip: CGFloat) -> Bool { left && x - HeadTime.reach < grip + own + 10 }
}

extension Color {
    /// 옅은 파랑 위에 놓는 파란 글자. 바탕에 따라 읽히는 짙기가 다르다.
    static let linkText = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.52, green: 0.71, blue: 1, alpha: 1) : NSColor(srgbRed: 0, green: 0.33, blue: 0.8, alpha: 1) })
}
