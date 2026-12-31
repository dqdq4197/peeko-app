import AVFoundation
import AppKit
import SwiftUI

/// 영상 뒤에 까는 배경. 놓는 셈은 이미지 편집기와 같은 것을 쓴다.
extension MovieModel: BackdropHost {
    var moves: Bool { true }
    var canvasDrawing: Drawing { var d = Drawing(); d.stage = dressed; d.crop = crop == nil ? nil : cropBox; return d }
    /// 영상이 놓이는 자리(영상 화소, 왼쪽 아래 기준).
    var layout: Layout { renderer.layout(canvasDrawing) }

    /// 배경을 바꾼다. 막대를 끄는 동안의 변화는 한 번의 취소로 되돌린다.
    func changeStage(_ change: (inout Stage) -> Void) {
        guard progress == nil else { return }
        var s = stage
        change(&s)
        s = fitted(s)
        guard s != stage else { return }
        if let t = stageTouch, Moment.date.timeIntervalSince(t) < 0.8, before == nil, !done.isEmpty { stage = s; undone = []; keep() } else { edit { stage = s } }
        stageTouch = Moment.date; lookTouch = nil; faceTouch = nil
        presets.remember(s); glances.end()
    }
    /// 멈춰 있을 때 배경의 색만 비춰 본다. 영상의 자리나 크기가 달라지는 것은 화면이 크게 움직여 보여 주지 않는다.
    func glance(_ s: Stage?) {
        guard let s = s.map(fitted), !playing, progress == nil, stage.backdrop != nil, s.backdrop != nil, !s.sameFill(stage) else { glances.over(nil); return }
        var d = canvasDrawing; d.stage = s
        glances.over(renderer.layout(d) == layout ? .stage(s) : nil)
    }
    /// 화면에 보일 배경. 저장할 때는 늘 dressed를 쓴다.
    var worn: Stage { if case .stage(let s) = glances.value, stage.backdrop != nil { return s }; return dressed }
    func toggleBackdrop() { toggle(.backdrop) }
    /// 내보낼 화면 크기.
    func frame(_ q: MovieExport.Quality) -> CGSize { dressed.backdrop == nil ? q.size(frameSize) : q.size(MovieExport.limit(layout.out.size, source: frameSize)) }
    func plate(_ q: MovieExport.Quality? = nil) -> Plate? { renderer.plate(dressed, size: frame(q ?? quality), space: ZoomPainter.film, crop: canvasDrawing.crop, opens: !holes.all.isEmpty) }
    func gifPlate() -> Plate? {
        let out = layout.out.size, k = min(1, 960 / out.width, 1280 / out.height)
        return renderer.plate(dressed, size: CGSize(width: (out.width * k).rounded(), height: (out.height * k).rounded()), space: CGColorSpace(name: CGColorSpace.sRGB)!, crop: canvasDrawing.crop, opens: !holes.all.isEmpty)
    }

    /// 배경 색을 뽑고 작은 그림을 만들 때 쓰는 한 장면. 크기는 영상과 같다.
    static func poster(_ asset: AVAsset, duration: Double, size: CGSize) async -> CGImage {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        let near = CMTime(seconds: duration / 4, preferredTimescale: 600)
        g.requestedTimeToleranceBefore = near; g.requestedTimeToleranceAfter = near
        let image = try? await g.image(at: CMTime(seconds: duration / 2, preferredTimescale: 600)).image
        if let image, image.width == Int(size.width), image.height == Int(size.height) { return image }
        let c = Renderer.bitmap(max(1, Int(size.width)), max(1, Int(size.height)))!, r = CGRect(x: 0, y: 0, width: c.width, height: c.height)
        c.setFillColor(CGColor(gray: 0.5, alpha: 1)); c.fill(r)
        if let image { c.draw(image, in: r) }
        return c.makeImage()!
    }
}

/// 미리보기의 배경과 그림자. 끄는 동안에도 매끄럽도록 그림은 한 번만 그리고 자리만 옮긴다.
@MainActor
final class BackdropLayers {
    let back = CALayer(), shade = CALayer()
    private var drawn: Stage?, aspect: CGFloat = 0, cut: CGRect?
    init() { back.masksToBounds = true; shade.shadowOffset = .zero; shade.shadowColor = .black; shade.shadowOpacity = 0 }

    /// out은 배경까지의 자리, card는 그 안에서 영상의 자리. k는 영상 화소 하나가 차지하는 길이.
    func place(_ l: Layout, out: CGRect, card: CGRect, k: CGFloat) {
        back.frame = CGRect(origin: .zero, size: out.size)
        shade.frame = back.frame
        var p = l
        p.card = card; p.radii = l.radii.map { $0 * k }
        shade.shadowPath = p.cardPath
        shade.shadowRadius = min(card.width, card.height) * Layout.shadowSize / 2
        shade.shadowOpacity = Float(l.shadow)
    }
    /// 배경이 바뀌었을 때만 다시 그린다. 다른 배경으로는 겹치며 바뀐다.
    func fill(_ stage: Stage, _ r: Renderer, crop: CGRect? = nil, aspect a: CGFloat, still: Bool) {
        guard stage.backdrop != nil else { return }
        let same = drawn?.sameFill(stage) == true && cut == crop
        var d = Drawing(); d.crop = crop
        // 사진은 자리에 맞춰 잘리고, 색은 가로세로 비율이 바뀌면 다시 그려야 기울기가 맞는다.
        let photo = stage.backdrop == Stage.picked || stage.backdrop == Stage.selfBlur ? r.picture(stage, of: d) : nil
        guard !same || photo == nil && abs(a - aspect) > 0.004 else { return }
        if !same, drawn != nil, !still { let t = CATransition(); t.type = .fade; t.duration = 0.22; back.add(t, forKey: "fade") }
        drawn = stage; aspect = a; cut = crop
        if let photo { back.contentsGravity = .resizeAspectFill; back.contents = photo; return }
        let w = a > 1 ? 640 : max(8, Int(640 * a)), h = a > 1 ? max(8, Int(640 / a)) : 640
        guard let c = Renderer.bitmap(w, h) else { return }
        r.fill(stage, of: d, in: CGRect(x: 0, y: 0, width: w, height: h), c)
        back.contentsGravity = .resize; back.contents = c.makeImage()
    }
    func clear() { drawn = nil; back.contents = nil }
}

/// 옆 패널을 여는 단추. 열려 있거나 쓰고 있으면 색이 들어온다. 이름은 올렸을 때 옆에, 열면 패널 머리에 나온다.
struct SideButton: View {
    let model: MovieModel
    let side: MovieModel.Side, rungs: SideRail.Rungs
    var pressed: () -> Void = {}
    var body: some View {
        let open = model.side == side, tint = open ? Color.accentColor : .primary
        Button { pressed(); model.toggle(side) } label: {
            VStack(spacing: rungs.space) {
                SwapIcon(name: side == .sound ? Loudness.symbol(model.loudest) : side.symbol).font(.system(size: rungs.icon, weight: .medium)).frame(height: rungs.icon + 3)
                Text(side.title).font(.system(size: rungs.label, weight: .medium)).fixedSize()
            }
            .foregroundStyle(tint.opacity(open ? 1 : 0.8)).frame(width: SideRail.width - 8, height: rungs.cell).contentShape(Rectangle())
            // 쓰고 있는 도구에는 점만 찍는다. 파랑은 지금 연 것 하나에만 쓴다.
            .overlay(alignment: .topTrailing) { if used { Circle().fill(tint.opacity(open ? 1 : 0.55)).frame(width: 5, height: 5).offset(x: -7, y: 6).transition(.opacity) } }
        }
        .buttonStyle(BarButtonStyle(fill: open ? 0.13 : 0, tint: tint)).keyboardShortcut(side == .note ? nil : KeyboardShortcut(KeyEquivalent(side.key), modifiers: []))
        .accessibilityLabel(side.title).accessibilityHint(side.hint).accessibilityValue(side != .sound ? (used ? "쓰는 중" : "") : !model.audible ? "소리 없음" : model.muted ? "꺼짐" : "켜짐").accessibilityAddTraits(open ? .isSelected : [])
    }
    private var used: Bool {
        switch side {
        case .crop: model.crop != nil
        case .backdrop: model.dressed.backdrop != nil
        case .pointer: model.look != nil
        case .face: model.face != model.faceBase
        case .zoom: model.zoomOn
        case .note: !model.notes.isEmpty || !model.captions.isEmpty
        case .sign: !model.signs.isEmpty || model.secrets != nil
        case .clip: model.reel.clips.contains { $0.rate != 1 }
        case .sound: model.levels.contains { $0 != 1 } || model.tune != nil || !model.effects.isEmpty
        }
    }
}
