import AppKit
import SwiftUI

/// 따로 녹화한 내 모습의 모양과 자리를 고치는 패널.
struct FacePanel: View {
    @ObservedObject var model: MovieModel
    var close: () -> Void = {}
    var needs: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var still
    private var look: FaceLook { model.face.look }
    private var base: FaceLook { model.faceBase.look }

    var body: some View {
        SidePanel(title: "내 모습", key: "F", close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 14) {
                PanelRow("영상에 보이기") { toggle("영상에 내 모습 보이기", \.shown) }
                if look.shown { PickedSpan(model: model); sections.transition(.opacity) }
            }.font(.system(size: 12.5))
        }
        .animation(still ? nil : .snappy(duration: 0.22), value: look.shown)
    }
    private var sections: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelSection("모양", reset: look.shape != base.shape || look.border != base.border || look.flipped != base.flipped ? { model.changeFace { $0.shape = base.shape; $0.border = base.border; $0.flipped = base.flipped } } : nil) {
                HStack(spacing: 6) {
                    ForEach(FaceLook.Shape.allCases, id: \.self) { s in
                        PictureTile(title: s.title, label: "모양 \(s.title)", on: look.shape == s) { model.changeFace { $0.shape = s } } picture: { _ in
                            FaceThumb(image: model.raw?.face?.poster, shape: s, height: s == .wide ? 34 : 40, flipped: look.flipped).frame(maxWidth: .infinity).frame(height: 54)
                                .background(.primary.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                VStack(spacing: 4) {
                    FillSlider(name: "테두리", value: bind(\.border), range: 0...1, normal: base.border)
                    PanelRow("좌우 뒤집기") { toggle("좌우 뒤집기", \.flipped) }
                }
            }
            PanelSection("자리", reset: look.corner != base.corner || look.size != base.size || look.shrinks != base.shrinks ? { model.changeFace { $0.corner = base.corner; $0.size = base.size; $0.shrinks = base.shrinks } } : nil) {
                CornerPad(look: look, aspect: model.layout.card.width / max(1, model.layout.card.height), image: model.raw?.face?.poster) { c in model.changeFace { $0.corner = c } }
                VStack(spacing: 4) {
                    FillSlider(name: "크기", value: bind(\.size), range: CGFloat(FaceLook.sizes.lowerBound)...CGFloat(FaceLook.sizes.upperBound), normal: base.size, text: { "\(Int(($0 * 100).rounded()))%" })
                    PanelRow("줌할 때 작게", note: "화면 내용을 덜 가립니다") { toggle("줌할 때 작게", \.shrinks) }
                }
            }
        }
    }
    private func toggle(_ name: String, _ key: WritableKeyPath<FaceLook, Bool>) -> some View {
        Toggle(name, isOn: Binding(get: { model.face.look[keyPath: key] }, set: { v in model.changeFace { $0[keyPath: key] = v } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
    }
    private func bind(_ key: WritableKeyPath<FaceLook, Double>) -> Binding<CGFloat> {
        Binding(get: { CGFloat(model.face.look[keyPath: key]) }, set: { v in model.changeFace { $0[keyPath: key] = Double(v) } })
    }
}

/// 녹화한 얼굴을 그 모양으로 오려 보여 주는 작은 그림.
struct FaceThumb: View {
    let image: CGImage?, shape: FaceLook.Shape, height: CGFloat
    var flipped = false
    var body: some View {
        let size = CGSize(width: height * shape.aspect, height: height)
        ZStack {
            Rectangle().fill(Color(white: 0.45))
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).scaleEffect(x: flipped ? -1 : 1) }
        }
        .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: shape.radius(size), style: .circular)).accessibilityHidden(true)
    }
}

/// 네 구석 가운데 하나를 고르는 작은 화면.
struct CornerPad: View {
    let look: FaceLook, aspect: CGFloat, image: CGImage?
    let pick: (FaceLook.Corner) -> Void
    @LocalState private var over: FaceLook.Corner?
    @Environment(\.accessibilityReduceMotion) private var still
    static let height: CGFloat = 112
    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, Self.height * aspect), h = w / aspect, card = CGSize(width: w, height: h)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.07)).overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.14)) }
                ForEach(FaceLook.Corner.allCases, id: \.self) { c in
                    let r = place(c, card), on = c == look.corner
                    RoundedRectangle(cornerRadius: look.shape.radius(r.size), style: .circular).strokeBorder(.primary.opacity(on ? 0 : over == c ? 0.7 : 0.28), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                let r = place(look.corner, card)
                FaceThumb(image: image, shape: look.shape, height: r.height, flipped: look.flipped)
                    .overlay { RoundedRectangle(cornerRadius: look.shape.radius(r.size) + 2.5, style: .circular).strokeBorder(Color.accentColor, lineWidth: 2).padding(-2.5) }
                    .offset(x: r.minX, y: r.minY)
                // 누르는 자리는 네 칸으로 넓게 나눈다.
                VStack(spacing: 0) { ForEach([false, true], id: \.self) { b in HStack(spacing: 0) { ForEach([false, true], id: \.self) { r in cell(.at(right: r, bottom: b)) } } } }
            }
            .frame(width: w, height: h).frame(maxWidth: .infinity)
            .animation(still ? nil : .snappy(duration: 0.3), value: look.corner).animation(.easeOut(duration: 0.12), value: over)
        }.frame(height: Self.height)
    }
    private func place(_ c: FaceLook.Corner, _ card: CGSize) -> CGRect { var l = look; l.corner = c; l.size = min(0.4, max(0.24, l.size)); if l.shape == .wide { l.size = min(l.size, 0.34) }; return l.frame(card) }
    private func cell(_ c: FaceLook.Corner) -> some View {
        Button { pick(c) } label: { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).onHover { if $0 { over = c } else if over == c { over = nil } }
            .help(c.title).accessibilityLabel("자리 \(c.title)").accessibilityAddTraits(c == look.corner ? .isSelected : [])
    }
}
