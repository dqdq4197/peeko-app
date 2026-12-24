import AVFoundation
import AppKit
import SwiftUI

/// 영상 뒤에 까는 배경. 놓는 셈은 이미지 편집기와 같은 것을 쓴다.
extension MovieModel: BackdropHost {
    var moves: Bool { true }
    var canvasDrawing: Drawing { var d = Drawing(); d.stage = stage; return d }
    /// 영상이 놓이는 자리(영상 화소, 왼쪽 아래 기준).
    var layout: Layout { renderer.layout(canvasDrawing) }

    /// 배경을 바꾼다. 막대를 끄는 동안의 변화는 한 번의 취소로 되돌린다.
    func changeStage(_ change: (inout Stage) -> Void) {
        guard progress == nil else { return }
        var s = stage
        change(&s)
        s = fitted(s)
        guard s != stage else { return }
        if let t = stageTouch, Date().timeIntervalSince(t) < 0.8, before == nil, !done.isEmpty { stage = s; undone = []; keep() } else { edit { stage = s } }
        stageTouch = Date()
        presets.remember(s)
    }
    func toggleBackdrop() { popup.close(); showsBackdrop.toggle() }
    /// 내보낼 화면 크기.
    func frame(_ q: MovieExport.Quality) -> CGSize { stage.backdrop == nil ? q.size(size) : q.size(MovieExport.limit(layout.out.size, source: size)) }
    private static let filmSpace: CGColorSpace = {
        let a: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                                       kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        return CVImageBufferCreateColorSpaceFromAttachments(a as CFDictionary)?.takeRetainedValue() ?? CGColorSpace(name: CGColorSpace.itur_709)!
    }()
    /// macOS가 동영상을 읽을 때 쓰는 색 공간으로 그려야 미리보기와 같은 색으로 저장된다.
    func plate() -> Plate? { renderer.plate(stage, size: frame(quality), space: Self.filmSpace) }
    func gifPlate() -> Plate? {
        let out = layout.out.size, k = min(1, 960 / out.width, 1280 / out.height)
        return renderer.plate(stage, size: CGSize(width: (out.width * k).rounded(), height: (out.height * k).rounded()), space: CGColorSpace(name: CGColorSpace.sRGB)!)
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
    private var drawn: Stage?, aspect: CGFloat = 0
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
    func fill(_ stage: Stage, _ r: Renderer, aspect a: CGFloat, still: Bool) {
        guard stage.backdrop != nil else { return }
        let same = drawn?.sameFill(stage) == true
        // 사진은 자리에 맞춰 잘리고, 색은 가로세로 비율이 바뀌면 다시 그려야 기울기가 맞는다.
        let photo = stage.backdrop == Stage.picked || stage.backdrop == Stage.selfBlur ? r.picture(stage, of: Drawing()) : nil
        guard !same || photo == nil && abs(a - aspect) > 0.004 else { return }
        if !same, drawn != nil, !still { let t = CATransition(); t.type = .fade; t.duration = 0.22; back.add(t, forKey: "fade") }
        drawn = stage; aspect = a
        if let photo { back.contentsGravity = .resizeAspectFill; back.contents = photo; return }
        let w = a > 1 ? 640 : max(8, Int(640 * a)), h = a > 1 ? max(8, Int(640 / a)) : 640
        guard let c = Renderer.bitmap(w, h) else { return }
        r.fill(stage, of: Drawing(), in: CGRect(x: 0, y: 0, width: w, height: h), c)
        back.contentsGravity = .resize; back.contents = c.makeImage()
    }
    func clear() { drawn = nil; back.contents = nil }
}

/// 배경 패널을 여는 단추. 켜져 있으면 색이 들어온다.
struct BackdropButton: View {
    @ObservedObject var model: MovieModel
    var body: some View {
        let on = model.showsBackdrop || model.stage.backdrop != nil
        Button { model.toggleBackdrop() } label: {
            HStack(spacing: 5) { Image(systemName: "photo.artframe").font(.system(size: 13, weight: .medium)); Text("배경").font(.system(size: 12, weight: .semibold)) }
                .foregroundStyle(on ? Color.accentColor : .primary.opacity(0.8)).padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: model.showsBackdrop ? 0.09 : 0, tint: .primary)).keyboardShortcut("b", modifiers: [])
        .background {
            // 고른 줌이나 조각이 있으면 Esc는 그것을 먼저 놓는다.
            if model.showsBackdrop, model.pickedZoom == nil, model.pickedClip == nil, model.progress == nil {
                Button("") { model.toggleBackdrop() }.keyboardShortcut(.escape, modifiers: []).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
        .help("배경과 여백 (B)").accessibilityLabel("배경과 여백").accessibilityAddTraits(model.showsBackdrop ? .isSelected : [])
    }
}
