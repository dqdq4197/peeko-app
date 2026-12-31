import AppKit
import SwiftUI

/// 녹화 화면 자르기. 원본은 그대로 두고 남길 곳만 적어 둔다.
/// 줌과 포인터, 말풍선은 원본의 자리로 적혀 있어서, 자르거나 되돌려도 가리키던 곳을 그대로 가리킨다.
extension MovieModel {
    static let cropRatios: [(name: String, value: CGFloat?)] = [(L("자유"), nil), (L("원본"), 0), ("1:1", 1), ("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]
    /// 이보다 작게는 자르지 않는다(화소).
    static let leastCrop: CGFloat = 64

    /// 자르기 패널이 열려 있어 원본 전체를 보여 주는 동안.
    var cropping: Bool { side == .crop }
    /// 남긴 곳(0~1, 왼쪽 위 기준).
    var area: CGRect { crop ?? .unit }
    var sheetBox: CGRect { CGRect(origin: .zero, size: size) }
    /// 남긴 곳(원본 화소, 왼쪽 아래 기준).
    var cropBox: CGRect {
        guard let c = crop else { return sheetBox }
        return CGRect(x: (c.minX * size.width).rounded(), y: size.height - (c.maxY * size.height).rounded(), width: (c.width * size.width).rounded(), height: (c.height * size.height).rounded())
    }
    /// 자른 뒤의 화면 크기.
    var frameSize: CGSize { cropBox.size }
    /// 미리보기에 놓을 모습. 자르는 동안에는 배경 없이 원본 전체를 보여 준다.
    var sight: Layout { cropping ? renderer.layout(Drawing()) : layout }
    /// 미리보기에 보일 곳.
    func sight(at u: Double) -> CGRect { cropping ? .unit : view(u) }

    nonisolated static func checked(_ c: CGRect) -> CGRect? {
        guard [c.minX, c.minY, c.width, c.height].allSatisfy(\.isFinite), c.width > 0, c.height > 0 else { return nil }
        let r = c.intersection(.unit)
        guard !r.isNull, r.width >= 0.005, r.height >= 0.005, r != .unit else { return nil }
        // 이미 안에 들어 있으면 다시 셈하지 않는다. 열 때마다 끝자리가 달라지면 화소가 어긋난다.
        return CGRect.unit.contains(c) ? c : r
    }
    /// 그림에서 남긴 곳만.
    func cropped(_ i: CGImage) -> CGImage {
        guard !cropping, let c = crop else { return i }
        let w = CGFloat(i.width), h = CGFloat(i.height)
        return i.cropping(to: CGRect(x: c.minX * w, y: c.minY * h, width: c.width * w, height: c.height * h).integral) ?? i
    }

    var cropRatioValue: CGFloat? { let v = Self.cropRatios[cropRatio].value; return v == 0 ? size.width / max(1, size.height) : v }
    /// 패널을 열 때 지금 틀에 맞는 비율을 짚어 준다.
    func readCrop() {
        cropSeed = nil
        guard crop != nil else { cropRatio = 0; return }
        let b = cropBox, k = b.width / max(1, b.height), all = Self.cropRatios.indices.dropFirst()
        func value(_ i: Int) -> CGFloat { let v = Self.cropRatios[i].value!; return v == 0 ? size.width / size.height : v }
        cropRatio = all.first { abs(k / value($0) - 1) < 2.5 / min(b.width, b.height) } ?? 0
    }
    /// 틀을 놓는다. 동영상은 짝수 화소로만 만들 수 있어 한 화소를 줄이기도 한다. 그때도 h의 반대쪽 변은 움직이지 않는다.
    func putCrop(_ r: CGRect, keeping h: AreaMath.Handle = .move) {
        guard progress == nil else { return }
        let r = r.intersection(sheetBox)
        guard !r.isNull else { return }
        let w = (r.width / 2).rounded(.down) * 2, t = (r.height / 2).rounded(.down) * 2
        guard w >= min(Self.leastCrop, (size.width / 2).rounded(.down) * 2), t >= min(Self.leastCrop, (size.height / 2).rounded(.down) * 2) else { return }
        // 거의 다 남겼으면 자르지 않은 것으로 친다.
        let all = r.width > size.width - 2 && r.height > size.height - 2
        let b = CGRect(x: h.x < 0 ? r.maxX - w : r.minX, y: h.y < 0 ? r.maxY - t : r.minY, width: w, height: t)
        let next = all ? nil : CGRect(x: b.minX / size.width, y: (size.height - b.maxY) / size.height, width: w / size.width, height: t / size.height)
        if next != crop { crop = next }
    }
    func setCropRatio(_ i: Int) {
        guard Self.cropRatios.indices.contains(i), progress == nil else { return }
        cropRatio = i
        guard let k = cropRatioValue else { return }
        let from = cropSeed ?? cropBox; cropSeed = from
        edit { putCrop(AreaMath.fit(from, ratio: k, in: sheetBox)) }
    }
    func sizeCrop(width: Int? = nil, height: Int? = nil) {
        cropSeed = nil
        edit { putCrop(AreaMath.sized(cropBox, width: width.map { max(Self.leastCrop, CGFloat($0)) }, height: height.map { max(Self.leastCrop, CGFloat($0)) }, ratio: cropRatioValue, in: sheetBox)) }
    }
    func resetCrop() { cropRatio = 0; cropSeed = nil; edit { crop = nil } }

    /// 영상 위의 p(원본 화소)에서 잡을 수 있는 것. 아직 자르지 않았으면 안쪽을 끌어 새 틀을 그린다.
    func cropHandle(at p: CGPoint, reach: CGFloat) -> AreaMath.Handle? {
        let h = AreaMath.handle(at: p, of: cropBox, reach: reach)
        return h == .move && crop == nil ? nil : h
    }
    func dragCrop(_ h: AreaMath.Handle?, _ rect: CGRect, from: CGPoint, to p: CGPoint, square: Bool) {
        let k = square ? 1 : cropRatioValue
        cropSeed = nil
        if h == .move { putCrop(AreaMath.move(rect, by: CGPoint(x: p.x - from.x, y: p.y - from.y), in: sheetBox)); return }
        if let h { putCrop(AreaMath.resize(rect, h, to: p, ratio: k, in: sheetBox), keeping: h); return }
        let a = CGPoint(x: min(max(from.x, 0), size.width), y: min(max(from.y, 0), size.height))
        putCrop(AreaMath.rect(from: a, to: p, ratio: k, in: sheetBox), keeping: .init(x: p.x < a.x ? -1 : 1, y: p.y < a.y ? -1 : 1))
    }
    /// ↩로 자르기를 마친다. 숫자를 적고 있으면 그 칸에 맡긴다.
    func cropKey(_ e: NSEvent) -> Bool {
        guard cropping, [36, 76].contains(e.keyCode), e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, !(e.window?.firstResponder is NSText) else { return false }
        toggle(.crop); return true
    }
}

/// 자르는 동안 영상 위에 놓는 틀. 모습은 이미지 자르기와 같다.
@MainActor
final class CropLayers {
    let layer = CALayer()
    private let dark = CAShapeLayer(), thirds = CAShapeLayer(), under = CAShapeLayer(), edge = CAShapeLayer(), shade = CAShapeLayer(), marks = CAShapeLayer()
    private var drawn: (rect: CGRect, room: CGRect)?, on = false
    /// 지금 틀이 놓인 자리. 자르는 동안이 아니면 nil.
    var rect: CGRect? { on ? drawn?.rect : nil }

    init() {
        layer.opacity = 0; layer.zPosition = 20
        dark.fillColor = CGColor(gray: 0, alpha: 0.55); dark.fillRule = .evenOdd
        for l in [thirds, under, edge, shade, marks] { l.fillColor = nil }
        under.strokeColor = CGColor(gray: 0, alpha: 0.25); under.lineWidth = 2
        thirds.strokeColor = CGColor(gray: 1, alpha: 0.6); thirds.lineWidth = 1
        edge.strokeColor = CGColor(gray: 1, alpha: 0.6); edge.lineWidth = 1
        shade.strokeColor = CGColor(gray: 0, alpha: 0.45); shade.lineWidth = 5
        marks.strokeColor = CGColor(gray: 1, alpha: 1); marks.lineWidth = 3
        for l in [shade, marks] { l.lineCap = .round; l.lineJoin = .round }
        under.opacity = 0; thirds.opacity = 0
        for l in [dark, under, thirds, edge, shade, marks] { layer.addSublayer(l) }
    }
    func update(_ show: Bool, rect r: CGRect, room: CGRect, held: Bool, still: Bool) {
        if show != on { on = show; fade(layer, show ? 1 : 0, still) }
        guard show else { return }
        // 삼등분선은 끄는 동안에만 보인다.
        for l in [under, thirds] { fade(l, held ? 1 : 0, still) }
        if let d = drawn, d.rect == r, d.room == room { return }
        drawn = (r, room)
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let out = CGMutablePath(); out.addRect(room.insetBy(dx: -0.5, dy: -0.5)); out.addRect(r); dark.path = out
        let lines = CGMutablePath()
        for i in 1..<3 {
            let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
            lines.move(to: CGPoint(x: x, y: r.minY)); lines.addLine(to: CGPoint(x: x, y: r.maxY)); lines.move(to: CGPoint(x: r.minX, y: y)); lines.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        under.path = lines; thirds.path = lines
        edge.path = CGPath(rect: r.insetBy(dx: -0.5, dy: -0.5), transform: nil)
        let corners = AreaMarks.corners(r.insetBy(dx: -4, dy: -4), bars: true); shade.path = corners; marks.path = corners
    }
    private func fade(_ l: CALayer, _ v: Float, _ still: Bool) {
        guard l.opacity != v else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(still ? 0 : 0.18); l.opacity = v; CATransaction.commit()
    }
}

/// 남길 비율과 크기를 고르는 패널.
struct CropPanel: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    var body: some View {
        let b = model.cropBox
        SidePanel(title: L("자르기"), key: "X", reset: model.crop == nil ? nil : { model.resetCrop() }, close: close, needs: needs) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 9) {
                name(L("비율"))
                Segments(count: MovieModel.cropRatios.count, selected: model.cropRatio, tint: .primary, cell: nil, name: { MovieModel.cropRatios[$0].name }, pick: { model.setCropRatio($0) }) { i in
                    Text(MovieModel.cropRatios[i].name).font(.system(size: 11.5, weight: .medium)).monospacedDigit().fixedSize()
                }
                name(L("크기")).padding(.top, 5)
                HStack(spacing: 8) {
                    field(L("너비"), Int(b.width)) { model.sizeCrop(width: $0) }
                    Text("×").foregroundStyle(.secondary)
                    field(L("높이"), Int(b.height)) { model.sizeCrop(height: $0) }
                }
                PanelHint(model.crop == nil ? L("영상 위에서 끌어 남길 곳을 정합니다. 원본은 그대로 남습니다.") : L("원본 \(Int(model.size.width))×\(Int(model.size.height))은 그대로 남아 있어, 언제든 다시 열어 바꿀 수 있습니다.")).padding(.top, 2)
            }.font(.system(size: 12.5))
        }
    }
    private func name(_ s: String) -> some View { Text(s).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
    private func field(_ name: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField(name, value: Binding(get: { value }, set: { if $0 != value { set($0) } }), format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.center).font(.system(size: 13, weight: .semibold)).monospacedDigit().labelsHidden()
            .frame(maxWidth: .infinity).frame(height: 30).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            // 다 적으면 자판을 창에 돌려주어 단축키가 바로 듣게 한다.
            .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }.accessibilityLabel(name)
    }
}
