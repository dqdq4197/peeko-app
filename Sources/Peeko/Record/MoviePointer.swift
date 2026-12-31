import AVFoundation
import AppKit
import SwiftUI

/// 녹화할 때 함께 남긴, 포인터를 고치는 데 필요한 것.
struct PointerRaw: @unchecked Sendable {
    let screen: URL, asset: AVURLAsset, video: AVAssetTrack, track: PointerTrack, images: [CGImage?]
    /// 편집하는 동안 이 원본을 지우지 않게 붙잡아 둔다.
    var hold: RawHold? = nil
    /// 함께 녹화한 내 모습.
    var face: FaceRaw? = nil
    static func load(_ movie: URL) async -> PointerRaw? {
        guard let r = RawStore.find(movie), let track = RawStore.track(r), !track.spots.isEmpty else { return nil }
        let hold = RawHold(r), screen = r.screen
        // 뒷부분이 따로 있으면 하나로 이을 때까지 기다린다.
        guard screen == r.small || !FileManager.default.fileExists(atPath: r.tail.path) else { return nil }
        let asset = AVURLAsset(url: screen)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first, (try? await video.load(.timeRange, .preferredTransform)) != nil else { return nil }
        let images = track.shapes.map { s in CGImageSourceCreateWithData(s.png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) } }
        return PointerRaw(screen: screen, asset: asset, video: video, track: track, images: images, hold: hold, face: await FaceRaw.load(r))
    }
}

/// 저장할 때 쓰는 포인터. 때는 이은 때로 받아 원본의 때로 바꾼다.
struct PointerFilm: Sendable {
    let show: PointerShow, screen: URL, reel: Reel
    func scene(_ u: Double) -> PointerShow.Scene? { show.scene(reel.source(u)) }
    func draw(_ u: Double, view: CGRect, card: CGSize, space: CGColorSpace) -> (image: CGImage, frame: CGRect)? {
        scene(u).flatMap { show.draw($0, view: view, card: card, space: space) }
    }
    /// 왼쪽 아래에서 재는 그림의 card 자리에 얹는다.
    func paint(_ u: Double, view: CGRect, card: CGRect, _ c: CGContext) {
        guard let m = draw(u, view: view, card: card.size, space: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
        c.draw(m.image, in: CGRect(x: card.minX + m.frame.minX, y: card.maxY - m.frame.maxY, width: m.frame.width, height: m.frame.height))
    }
}

extension MovieModel {
    enum Side: CaseIterable {
        case crop, backdrop, pointer, zoom, note, sign, clip, sound, face
        var title: String { switch self { case .crop: L("자르기"); case .backdrop: L("배경"); case .pointer: L("포인터"); case .face: L("내 모습"); case .zoom: L("줌"); case .note: L("글"); case .sign: L("표시"); case .clip: L("조각"); case .sound: L("소리") } }
        var hint: String { switch self { case .crop: L("화면 자르기"); case .backdrop: L("배경과 여백"); case .pointer: L("포인터 크기와 강조"); case .face: L("내 모습의 자리와 모양"); case .zoom: L("화면을 크게 보여 주기"); case .note: L("설명 글"); case .sign: L("화살표, 상자, 강조, 가리기"); case .clip: L("조각의 빠르기"); case .sound: L("소리, 음악, 효과음") } }
        var symbol: String { switch self { case .crop: "crop"; case .backdrop: "photo.artframe"; case .pointer: "cursorarrow"; case .face: "person.crop.circle"; case .zoom: "plus.magnifyingglass"; case .note: "textformat"; case .sign: "arrow.up.right.square"; case .clip: "film"; case .sound: "speaker.wave.2" } }
        var key: Character { switch self { case .crop: "x"; case .backdrop: "b"; case .pointer: "p"; case .face: "f"; case .zoom: "z"; case .note: "t"; case .sign: "d"; case .clip: "c"; case .sound: "a" } }
    }
    /// 카메라를 켜고 녹화한 영상에만 '내 모습'이 있다. 나머지는 늘 같은 자리에 있어야 손이 기억한다.
    var sides: [Side] { Side.allCases.filter { $0 != .face || raw?.face != nil } }
    func toggle(_ s: Side) {
        if s == .clip { hushed = side == s }
        if s == .sound { choosing = false }
        open(side == s ? nil : s)
    }
    /// 녹화한 그대로의 모습.
    var base: PointerLook { raw?.track.look ?? PointerLook(PointerStyle.load(Self.defaults ?? .standard)) }
    var shownLook: PointerLook { look ?? base }
    var show: PointerShow? { raw.map { PointerShow(track: $0.track, images: $0.images, look: shownLook) } }
    /// 포인터나 얼굴을 고쳤을 때만 원본으로 다시 만든다.
    var pointerFilm: PointerFilm? {
        guard remakes, let raw, let show else { return nil }
        return PointerFilm(show: show, screen: raw.screen, reel: Reel(duration: duration, clips: reel.runs))
    }
    /// 화면 속 포인터를 잡아 크기를 바꿀 수 있는지.
    var canSize: Bool { side == .pointer && raw != nil && !playing && progress == nil }

    /// 포인터를 바꾼다. 막대를 끄는 동안의 변화는 한 번의 취소로 되돌린다.
    func changeLook(_ change: (inout PointerLook) -> Void) {
        guard progress == nil, raw != nil else { return }
        var l = shownLook
        change(&l)
        let next = l == base ? nil : l
        guard next != look else { return }
        if before != nil { look = next }
        else if let t = lookTouch, Moment.date.timeIntervalSince(t) < 0.8, !done.isEmpty { look = next; undone = []; keep() }
        else { edit { look = next } }
        lookTouch = Moment.date; stageTouch = nil; faceTouch = nil
        renew()
    }
    /// 재생할 화면을 바꿔야 하면 보던 자리와 재생을 이어 간다.
    func renew() {
        let was = playing, old = deck.loads
        refresh()
        guard deck.loads != old else { return }
        seek(time)
        if was { togglePlay() }
    }
}

/// 미리보기의 포인터. 저장할 때와 똑같은 그림을 그때그때 그려 얹는다.
@MainActor
final class PointerLayers {
    let layer = CALayer()
    private let picture = CALayer(), before = CAShapeLayer(), after = CAShapeLayer(), ring = CAShapeLayer()
    private var drawn: Drawn?, look: PointerLook?
    private struct Drawn: Equatable { var scene: PointerShow.Scene, view: CGRect, size: CGSize, scale: CGFloat }
    /// 포인터가 그려진 자리(왼쪽 아래 기준). 화면에 보이지 않으면 nil.
    private(set) var arrow: CGRect?

    init() {
        for l in [before, after] { l.fillColor = nil; l.lineWidth = 2.5; l.lineCap = .round; l.lineJoin = .round; l.opacity = 0 }
        before.strokeColor = CGColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 0.9); before.lineDashPattern = [1, 6]
        after.strokeColor = CGColor(srgbRed: 0.2, green: 0.55, blue: 1, alpha: 1)
        ring.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor; ring.strokeColor = NSColor.controlAccentColor.cgColor; ring.lineWidth = 1.5; ring.opacity = 0
        for l in [before, after, ring, picture] { layer.addSublayer(l) }
    }
    func update(_ show: PointerShow?, at t: Double, view: CGRect, size: CGSize, scale: CGFloat, outline: Bool, trail: Bool, still: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        guard let show, size.width > 0, let scene = show.scene(t) else { layer.isHidden = true; drawn = nil; arrow = nil; return }
        layer.isHidden = false
        let next = Drawn(scene: scene, view: view, size: size, scale: scale)
        if next != drawn || show.look != look {
            drawn = next; look = show.look
            let card = CGSize(width: size.width * scale, height: size.height * scale), m = show.draw(scene, view: view, card: card, space: ZoomPainter.film)
            picture.contents = m?.image
            if let f = m?.frame { picture.frame = CGRect(x: f.minX / scale, y: (card.height - f.maxY) / scale, width: f.width / scale, height: f.height / scale) }
            arrow = show.arrow(scene, view: view, card: size).map { CGRect(x: $0.frame.minX, y: size.height - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
                .flatMap { $0.intersects(CGRect(origin: .zero, size: size)) ? $0 : nil }
        }
        if trail {
            let p = show.trail(t)
            func path(_ all: [CGPoint]) -> CGPath {
                let c = CGMutablePath()
                c.addLines(between: all.map { let q = show.map($0, view, size); return CGPoint(x: q.x, y: size.height - q.y) })
                return c
            }
            before.path = path(p.before); after.path = path(p.after)
        }
        for l in [before, after] { fade(l, trail, still) }
        if let arrow { ring.path = CGPath(roundedRect: arrow.insetBy(dx: -5, dy: -5), cornerWidth: 7, cornerHeight: 7, transform: nil) }
        fade(ring, outline && arrow != nil, still)
    }
    private func fade(_ l: CALayer, _ on: Bool, _ still: Bool) {
        let goal: Float = on ? 1 : 0
        guard l.opacity != goal else { return }
        if !still {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = (l.presentation() ?? l).opacity; f.toValue = goal; f.duration = on ? 0.12 : 0.3; f.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(f, forKey: "fade")
        }
        l.opacity = goal
    }
}

/// 녹화한 뒤에 포인터의 크기와 움직임, 강조를 고치는 패널.
struct PointerPanel: View {
    let model: MovieModel
    var close: () -> Void = {}
    var needs: (CGFloat) -> Void = { _ in }
    @AppStorage(Pref.recordRaw) private var keeps = true
    @Still private var still
    private var look: PointerLook { model.shownLook }
    private var base: PointerLook { model.base }

    var body: some View {
        SidePanel(title: L("포인터"), key: "P", reset: model.raw != nil && (moved || marked) ? { model.changeLook { $0 = base } } : nil, close: close, needs: needs) {
            if model.raw != nil, model.look == nil {
                PanelChip(name: L("추천 모습"), hint: L("포인터를 조금 키우고 움직임을 부드럽게")) { model.changeLook { $0.size = 1.6; $0.smooth = 0.5 } }.transition(.opacity)
            }
        } content: {
            if model.raw != nil { sections } else { missing }
        }
        .animation(still ? nil : .snappy(duration: 0.22), value: model.look == nil)
        .animation(still ? nil : .snappy(duration: 0.22), value: look.mode)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 8) {
            FillSlider(name: L("크기"), value: bind(\.size), range: 1...3, normal: base.size, text: { String(format: L("%.1f배"), $0) })
            FillSlider(name: L("부드럽게"), value: bind(\.smooth), range: 0...1, normal: base.smooth, held: { model.smoothing = $0 })
            PanelRow(L("2초 멈추면 숨기기")) { PanelSwitch(name: L("2초 멈추면 숨기기"), on: Binding(get: { look.hide }, set: { v in model.changeLook { $0.hide = v } })) }
            PanelRule()
            PanelChoice(name: L("강조"), all: PointerStyle.Mode.allCases, value: look.mode, title: \.title) { m in model.changeLook { $0.mode = m } }
            if look.mode != .off {
                HStack(spacing: 4) {
                    ForEach(PointerStyle.Shape.allCases, id: \.self) { s in
                        PictureTile(title: s.title, label: L("강조 모양 \(s.title)"), on: look.shape == s) { model.changeLook { $0.shape = s } } picture: { _ in
                            PointerThumb(shape: s, tint: look.tint, mode: look.mode, zoom: 0.8).frame(maxWidth: .infinity).frame(height: 50)
                                .background(.primary.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }.padding(.horizontal, -3).transition(.opacity)
                PointerTints(selected: look.tint, ring: .accentColor) { t in model.changeLook { $0.tint = t } }.frame(maxWidth: .infinity).padding(.vertical, 1).transition(.opacity)
                FillSlider(name: L("강조 크기"), value: bind(\.radius), range: 12...44, normal: base.radius, shown: { Int((($0 - 12) / 32 * 100).rounded()) }).transition(.opacity)
            }
        }.font(.system(size: 12.5))
    }
    private var moved: Bool { look.size != base.size || look.smooth != base.smooth || look.hide != base.hide }
    private var marked: Bool { look.mode != base.mode || look.shape != base.shape || look.tint != base.tint || look.radius != base.radius }
    private func bind(_ key: WritableKeyPath<PointerLook, Double>) -> Binding<CGFloat> {
        Binding(get: { CGFloat(model.shownLook[keyPath: key]) }, set: { v in model.changeLook { $0[keyPath: key] = Double(v) } })
    }

    /// 원본이 없는 영상.
    private var missing: some View {
        VStack(spacing: 10) {
            Image(systemName: "cursorarrow.slash").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary).padding(.bottom, 2)
            Text("이 영상의 포인터는 바꿀 수 없습니다").font(.system(size: 13, weight: .semibold))
            Text(keeps ? "포인터가 화면과 함께 찍힌 녹화입니다. 새로 녹화한 영상부터 크기와 움직임을 바꿀 수 있습니다."
                 : "포인터가 화면과 함께 찍힌 녹화입니다. 아래를 켜고 새로 녹화하면 크기와 움직임을 바꿀 수 있습니다.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if !keeps { PanelRow(L("다음 녹화부터 켜기")) { Toggle("다음 녹화부터 포인터를 나중에 고칠 수 있게", isOn: $keeps).labelsHidden().toggleStyle(.switch).controlSize(.mini) }.font(.system(size: 12.5)).padding(.top, 6) }
        }.frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.top, 60)
    }
}
