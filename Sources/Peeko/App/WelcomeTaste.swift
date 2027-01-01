import SwiftUI

/// 권한을 묻기 전에 안내 창 안의 연습 화면에서 찍고, 꾸미고, 녹화해 본다. 실제 화면은 읽지 않는다.
@MainActor
final class Taste: ObservableObject {
    enum Stage: Int { case drag, card, dress, film, end }
    static let size = CGSize(width: 560, height: 540)
    /// 연습 화면에 떠 있는 창.
    static let window = CGRect(x: 65, y: 96, width: 430, height: 300)
    /// 편집기의 배경 가운데 넷.
    static let backs = [5, 0, 4, 2]

    @Published private(set) var stage = Stage.drag
    /// 끄는 중인 영역.
    @Published private(set) var picking: CGRect?
    /// 찍은 영역.
    @Published private(set) var shot = CGRect.zero
    @Published private(set) var back = 0
    /// 마우스를 올린 배경. 누르기 전에 미리 보여 준다.
    @Published var over: Int?
    /// 녹화에서 다가간 곳. 찍은 것 안의 자리다.
    @Published private(set) var near: CGPoint?
    @Published private(set) var taps: [Tap] = []
    struct Tap: Identifiable { let id = UUID(); let at: CGPoint }
    var shown: Int { Self.backs[over ?? back] }
    /// 찍기, 꾸미기, 녹화하기 가운데 몇 개를 해 봤는지.
    var done: Int { switch stage { case .drag: 0; case .card, .dress: 1; case .film: 2; case .end: 3 } }

    func drag(from a: CGPoint, to b: CGPoint) {
        guard stage == .drag else { return }
        func hold(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), Self.size.width), y: min(max(p.y, 0), Self.size.height)) }
        let a = hold(a), b = hold(b)
        picking = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    /// 손을 뗐다. 누르기만 했거나 너무 작으면 창을 찍는다.
    func drop() {
        guard stage == .drag else { return }
        let r = picking ?? .zero
        shot = r.width < 50 || r.height < 36 ? Self.window : r
        picking = nil; stage = .card
    }
    func open() { if stage == .card { stage = .dress } }
    func choose(_ i: Int) { back = i }
    func film() { guard stage == .dress else { return }; over = nil; stage = .film }
    /// 녹화하는 화면을 눌렀다. p는 찍은 것 안의 자리다.
    func tap(_ p: CGPoint, at stagePoint: CGPoint) {
        guard stage == .film || stage == .end else { return }
        near = p; stage = .end
        let t = Tap(at: stagePoint); taps.append(t)
        Moment.after(0.6) { [weak self] in self?.taps.removeAll { $0.id == t.id } }
        Moment.after(1.7) { [weak self] in if self?.near == p { self?.near = nil } }
    }

    // MARK: 자리

    /// 카드로 접혔을 때의 자리.
    var card: CGRect {
        let k = min(150 / shot.width, 100 / shot.height), s = CGSize(width: shot.width * k, height: shot.height * k)
        return CGRect(x: Self.size.width - 22 - s.width, y: Self.size.height - 22 - s.height, width: s.width, height: s.height)
    }
    /// 배경 위에 펼쳤을 때의 자리.
    var dressed: CGRect {
        let k = min(430 / shot.width, 320 / shot.height), s = CGSize(width: shot.width * k, height: shot.height * k)
        return CGRect(x: 280 - s.width / 2, y: 244 - s.height / 2, width: s.width, height: s.height)
    }
    /// 다가갔을 때 찍은 것을 키우고 옮기는 값. 가장자리 밖이 드러나지 않는다.
    static func zoom(_ p: CGPoint?, in s: CGSize, by z: CGFloat = 1.9) -> (scale: CGFloat, offset: CGSize) {
        guard let p else { return (1, .zero) }
        return (z, CGSize(width: min(0, max(s.width * (1 - z), s.width / 2 - p.x * z)), height: min(0, max(s.height * (1 - z), s.height / 2 - p.y * z))))
    }
}

/// 연습 화면에 떠 있는 여행 앱.
struct TasteScene: View {
    var body: some View {
        let w = Taste.window
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Color(red: 0.66, green: 0.83, blue: 0.95).frame(height: 138)
                    Color(red: 0.36, green: 0.62, blue: 0.76).frame(height: 48)
                    Color(red: 0.94, green: 0.87, blue: 0.73)
                }
                Circle().fill(Color(red: 1, green: 0.95, blue: 0.78)).frame(width: 30, height: 30).offset(x: 22, y: 30)
                UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34).fill(Color(red: 0.41, green: 0.61, blue: 0.5)).frame(width: 112, height: 36).offset(x: 88, y: 78 + 24)
            }.frame(width: 186, height: w.height, alignment: .topLeading).clipped()
            VStack(alignment: .leading, spacing: 0) {
                Text("가을 여행").font(.system(size: 11)).foregroundStyle(Color(white: 0.5))
                Text("제주 3일").font(.system(size: 19, weight: .bold)).padding(.top, 3).padding(.bottom, 12)
                plan(L("협재 해변"), L("1일차")); plan(L("오름 산책"), L("2일차"))
                Text("일정 저장").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 32)
                    .background(Color(red: 0.07, green: 0.53, blue: 0.5), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 10)
                Spacer(minLength: 0)
            }.foregroundStyle(Color(white: 0.12)).padding(.horizontal, 24).padding(.top, 46)
        }
        .frame(width: w.width, height: w.height).background(.white).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.black.opacity(0.14), lineWidth: 0.5))
        .shadow(color: Color(red: 0.12, green: 0.12, blue: 0.35).opacity(0.22), radius: 17, y: 12)
        .offset(x: w.minX, y: w.minY)
        .frame(width: Taste.size.width, height: Taste.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .light)
    }
    private func plan(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(minLength: 6); Text(b).fontWeight(.semibold) }.font(.system(size: 11.5)).lineLimit(1).padding(.bottom, 6)
    }
}

struct TasteView: View {
    @ObservedObject var taste: Taste
    @Still private var still
    /// 가만히 있으면 끄는 법을 보여 준다. 0에서 1까지 끈다.
    @LocalState private var ghost: CGFloat = 0
    @LocalState private var hinting = false
    @LocalState private var flash = false
    @LocalState private var seconds = 3
    private static let from = CGPoint(x: 48, y: 82), to = CGPoint(x: 512, y: 412)

    var body: some View {
        let t = taste, plain = t.stage == .drag || t.stage == .card
        ZStack(alignment: .topLeading) {
            StageBack()
            LinearGradient(colors: Self.colors(t.shown), startPoint: .topLeading, endPoint: .bottomTrailing).opacity(plain ? 0 : 1).animation(still ? nil : .easeOut(duration: 0.3), value: t.shown)
            TasteScene().opacity(plain ? 1 : 0).accessibilityHidden(true)
            if t.stage == .drag {
                CornerMarks(arm: 20, bend: 11).stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round)).shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .frame(width: 450, height: 320).offset(x: 55, y: 86).opacity(t.picking != nil || hinting ? 0 : 1)
                if hinting, t.picking == nil { demo }
            }
            if let r = t.picking, r.width > 1, r.height > 1 { selection(r, label: true) }
            if t.stage != .drag { shot }
            Color.white.opacity(flash ? 0.75 : 0).allowsHitTesting(false)
            if t.stage == .dress { swatches.transition(.opacity.combined(with: .offset(y: still ? 0 : 10))) }
            if t.stage == .film || t.stage == .end { badge.transition(.opacity.combined(with: .offset(y: still ? 0 : -10))) }
            ForEach(t.taps) { Ripple(still: still).position($0.at) }
        }
        .frame(width: Taste.size.width, height: Taste.size.height).clipped().contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { t.drag(from: $0.startLocation, to: $0.location) }.onEnded { _ in take() }, including: t.stage == .drag ? .gesture : .subviews)
        .onContinuousHover { if case .active = $0, t.stage == .drag { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
        .animation(still ? .easeOut(duration: 0.15) : .spring(duration: 0.55, bounce: 0.16), value: t.stage)
        .animation(still ? nil : .easeInOut(duration: 0.7), value: t.near)
        .accessibilityElement(children: .contain).accessibilityLabel("연습 화면")
        .accessibilityAction(named: Text("창 찍기")) { take() }
        .task(id: t.stage) { await play(t.stage) }
    }
    private func take() {
        guard taste.stage == .drag else { return }
        taste.drop()
        if !still { flash = true; withAnimation(.easeOut(duration: 0.32)) { flash = false } }
    }
    /// 단계마다 저절로 움직이는 것.
    private func play(_ s: Taste.Stage) async {
        hinting = false; ghost = 0
        do {
            switch s {
            case .drag:
                guard !still else { return }
                while true {
                    try await Moment.wait(1.8)
                    guard taste.picking == nil else { continue }
                    hinting = true; try await Moment.wait(0.25)
                    withAnimation(.easeInOut(duration: 1.2)) { ghost = 1 }
                    try await Moment.wait(1.5); hinting = false; ghost = 0
                }
            case .film: seconds = 3; try await count()
            case .end: try await count()
            default: break
            }
        } catch {}
    }
    private func count() async throws { while seconds < 59 { try await Moment.wait(1); seconds += 1 } }

    // MARK: 조각

    private var demo: some View {
        let w = (Self.to.x - Self.from.x) * ghost, h = (Self.to.y - Self.from.y) * ghost
        return ZStack(alignment: .topLeading) {
            selection(CGRect(x: Self.from.x, y: Self.from.y, width: max(1, w), height: max(1, h)), label: false)
            Image(systemName: "cursorarrow").font(.system(size: 20, weight: .medium)).foregroundStyle(.black).shadow(color: .white, radius: 1).shadow(color: .white, radius: 1).offset(x: Self.from.x + w - 3, y: Self.from.y + h - 3)
        }.allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
    }
    private func selection(_ r: CGRect, label: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.07, green: 0.07, blue: 0.16).opacity(0.4)
                .mask(ZStack(alignment: .topLeading) { Color.white; Color.black.frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).blendMode(.destinationOut) }.compositingGroup())
            Rectangle().strokeBorder(.white, lineWidth: 1.5).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            if label {
                Text(verbatim: "\(Int(r.width * 2)) × \(Int(r.height * 2))").font(.system(size: 11).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 5)).fixedSize()
                    .frame(width: r.width, alignment: .trailing).offset(x: r.minX, y: min(r.maxY + 6, Taste.size.height - 22))
            }
        }.allowsHitTesting(false)
    }
    private var shot: some View {
        let t = taste, r = t.shot, at = t.stage == .card ? t.card : t.dressed, k = at.width / max(1, r.width), z = Taste.zoom(t.near, in: r.size), small = t.stage == .card
        let shape = RoundedRectangle(cornerRadius: (small ? 9 : 11) / k, style: .continuous)
        return ZStack(alignment: .topLeading) { StageBack(); TasteScene() }
            .frame(width: Taste.size.width, height: Taste.size.height).offset(x: -r.minX, y: -r.minY)
            .frame(width: r.width, height: r.height, alignment: .topLeading)
            .scaleEffect(z.scale, anchor: .topLeading).offset(z.offset)
            .frame(width: r.width, height: r.height, alignment: .topLeading).clipShape(shape)
            .overlay(shape.strokeBorder(.white, lineWidth: small ? 3 / k : 0))
            .shadow(color: Color(red: 0.08, green: 0.08, blue: 0.24).opacity(0.36), radius: (small ? 12 : 22) / k, y: (small ? 8 : 16) / k)
            .contentShape(shape)
            .onTapGesture(coordinateSpace: .local) { p in
                if small { t.open(); return }
                // 이미 다가가 있으면 보이는 곳을 원래 자리로 되돌려 센다.
                t.tap(CGPoint(x: (p.x - z.offset.width) / z.scale, y: (p.y - z.offset.height) / z.scale), at: CGPoint(x: at.minX + p.x * k, y: at.minY + p.y * k))
            }
            .accessibilityElement().accessibilityLabel(small ? "찍은 이미지 카드" : "찍은 이미지").accessibilityAddTraits(.isButton)
            .accessibilityAction { if small { t.open() } else { t.tap(CGPoint(x: r.width * 0.7, y: r.height * 0.6), at: CGPoint(x: at.midX, y: at.midY)) } }
            .scaleEffect(k, anchor: .topLeading).offset(x: at.minX, y: at.minY)
            .transition(.identity)
    }
    private var swatches: some View {
        HStack(spacing: 13) {
            ForEach(Taste.backs.indices, id: \.self) { i in
                Button { taste.choose(i) } label: {
                    Circle().fill(LinearGradient(colors: Self.colors(Taste.backs[i]), startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2)).padding(3).overlay(Circle().strokeBorder(i == taste.back ? Color.accentColor : .clear, lineWidth: 2.5))
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 2).scaleEffect(taste.over == i && !still ? 1.12 : 1).contentShape(Circle())
                }
                .buttonStyle(.plain).onHover { taste.over = $0 ? i : taste.over == i ? nil : taste.over }
                .accessibilityLabel(Drawing.backdrops[Taste.backs[i]].name).accessibilityAddTraits(i == taste.back ? .isSelected : [])
            }
        }
        .animation(still ? nil : .spring(duration: 0.25, bounce: 0.4), value: taste.over)
        .frame(width: Taste.size.width).offset(y: 460)
    }
    private var badge: some View {
        HStack(spacing: 7) { Circle().fill(.red).frame(width: 8, height: 8); Text(verbatim: "0:\(seconds < 10 ? "0" : "")\(seconds)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white) }
            .padding(.horizontal, 12).frame(height: 27).background(.black.opacity(0.75), in: Capsule()).frame(width: Taste.size.width).offset(y: 32).allowsHitTesting(false).accessibilityHidden(true)
    }
    static func colors(_ i: Int) -> [Color] { let b = Drawing.backdrops[i]; return [Color.rgb(b.from), Color.rgb(b.to)] }
    private struct Ripple: View {
        let still: Bool
        @LocalState private var out = false
        var body: some View {
            Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).frame(width: 36, height: 36).scaleEffect(still || out ? 1.4 : 0.4).opacity(out ? 0 : 1).allowsHitTesting(false)
                .onAppear { withAnimation(.easeOut(duration: 0.5)) { out = true } }
        }
    }
}

/// 오른쪽 칸의 바탕. 첫 장면에서는 창 전체에 깔린다.
struct StageBack: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(colors: scheme == .dark ? [Color.rgb(0x2C2947), Color.rgb(0x1D3050)] : [Color.rgb(0xECE9FF), Color.rgb(0xDCEBFF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
