import AppKit
import SwiftUI

/// 필름 아래에 놓이는 줄. 위에서부터 이 차례로 놓인다.
enum LaneKind: CaseIterable { case face, zoom, note, sign, caption, say, music, effect }

extension MovieModel {
    private static let roomyKey = "movieLanesOpen"
    /// 처음에는 모두 펼쳐 둔다. 얇은 띠만 보고는 무슨 줄인지 알기 어렵다.
    static var keptRoomy: Bool { get { defaults?.object(forKey: roomyKey) as? Bool ?? true } set { defaults?.set(newValue, forKey: roomyKey) } }

    /// 지금 보이는 줄.
    var lanes: [LaneKind] {
        LaneKind.allCases.filter {
            switch $0 {
            case .face: showsSpans
            case .zoom: zoomOn
            case .note: showsNotes
            case .sign: showsSigns
            case .caption: scribing != nil || !captions.isEmpty
            case .say: take != nil || !says.isEmpty
            case .music: tune != nil || incoming != nil && landing == nil
            case .effect: !effects.isEmpty || landing != nil
            }
        }
    }
    /// 줄이 둘뿐이면 얇게 해도 얻는 자리가 없다. 셋째 줄부터 다루는 줄만 펼치면 두 줄일 때와 높이가 같다.
    var folds: Bool { !roomy && lanes.count > 2 }
    /// 얇게 볼 때 펼쳐 둘 줄. 녹음하거나 끌어다 놓는 동안에는 그 일이 벌어지는 줄이 먼저다.
    var openLane: LaneKind? {
        let all = lanes
        if take != nil { return .say }
        if landing != nil { return .effect }
        if incoming != nil { return .music }
        return lane.flatMap { all.contains($0) ? $0 : nil } ?? all.first
    }
    /// 그 줄을 펼친다. 누르고 있는 동안에는 손 밑의 칸이 달아나지 않게 놓을 때까지 기다린다.
    func unfold(_ l: LaneKind) {
        guard folds, l != openLane, NSEvent.pressedMouseButtons & 1 == 1 else { if lifted != nil { lifted = nil }; if lane != l { lane = l }; return }
        guard lifted != l else { return }
        lifted = l
        Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 == 1 { try? await Task.sleep(for: .milliseconds(16)) }
            guard let self, lifted == l else { return }
            lane = l; lifted = nil
        }
    }
    func toggleRoomy() { roomy.toggle(); Self.keptRoomy = roomy }

    struct Bar: Equatable { var x: CGFloat, w: CGFloat, faint = false }
    /// 얇게 볼 때의 칸. 펼친 줄의 칸과 자리가 같다.
    func bars(_ l: LaneKind, _ r: Ruler) -> [Bar] {
        func at(_ a: Double, _ b: Double, _ faint: Bool = false) -> Bar? { r.cut(r.x(a), r.x(b)).map { Bar(x: $0.x, w: $0.w, faint: faint) } }
        let t = trim
        switch l {
        case .face: return face.spans.map(joined).filter { $0.length >= 0.3 }.compactMap { at($0.start, $0.end) }
        case .zoom: return laidZooms.compactMap { at($0.start, $0.end) }
        case .sign: return (hasSecrets ? [at(0, reel.total)].compactMap { $0 } : []) + signs.map(joined).filter { $0.end - $0.start >= 0.2 }.compactMap { at($0.start, $0.end) }
        case .note: return joinedNotes.compactMap { at($0.start, $0.end) }
        case .caption: return Crowd.join(shownCaptions.compactMap { at($0.start, $0.end, $0.end <= t.start + 0.02 || $0.start >= t.end - 0.02) })
        case .say: return spoken.compactMap { at($0.at, $0.at + $0.length, $0.at + $0.length <= t.start || $0.at >= t.end) }
        case .music:
            guard let tune, let song else { return [] }
            let p = tune.span(t.length, song.seconds)
            return [at(t.start + p.from, t.start + p.to)].compactMap { $0 }
        case .effect:
            return effects.compactMap { e in
                guard let p = place(e) else { return nil }
                let w = max(EffectLane.least, CGFloat(min(p.length, max(0.05, duration - p.at)) / r.per))
                return r.cut(r.x(p.at), r.x(p.at) + w).map { Bar(x: $0.x, w: $0.w, faint: p.hit < t.start - 1e-6 || p.hit >= t.end - 0.01) }
            }
        }
    }
}

/// 줄을 담는 자리. 줄이 셋을 넘으면 다루는 줄만 제 높이로 두고 나머지는 색 띠로 보인다.
/// 포인터를 올린 줄은 옆 줄을 밀지 않고 제자리에서 커지고, 누르면 그 줄이 펼쳐진다.
struct LaneShelf: View {
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var hot: LaneKind?
    @Still private var still
    static let gap: CGFloat = 8, full: CGFloat = 26 + gap, bar: CGFloat = 8, thin: CGFloat = 13

    /// 그 높이에 있는 줄.
    static func lane(at y: CGFloat, _ all: [LaneKind], open: LaneKind?, folds: Bool, tall: (LaneKind) -> CGFloat = { _ in full }) -> LaneKind? {
        var top: CGFloat = 0
        for l in all { top += !folds || l == open ? tall(l) : thin; if y < top { return y < 0 ? nil : l } }
        return nil
    }
    /// 제 높이로 볼 때의 높이. 겹친 표시가 있는 줄만 더 높다.
    static func tall(_ m: MovieModel) -> (LaneKind) -> CGFloat { { l in l == .sign ? SignLane.height(m.signRoom) + gap : full } }
    static func height(_ n: Int, folds: Bool) -> CGFloat { folds ? full + thin * CGFloat(n - 1) : full * CGFloat(n) }

    var body: some View {
        let all = model.lanes, folds = model.folds, open = model.openLane
        VStack(spacing: 0) {
            ForEach(all, id: \.self) { l in
                let seated = !folds || l == open, up = !seated && (hot == l || model.lifted == l)
                seat(l, seated: seated, up: up).frame(height: seated ? Self.tall(model)(l) : Self.thin).zIndex(up ? 2 : seated ? 1 : 0)
                    .transition(.opacity.combined(with: .offset(y: still ? 0 : -8)))
            }
        }
        .contentShape(Rectangle())
        .background { Over { p in if let p { point(p) } else if hot != nil { hot = nil } } }
        .gesture(SpatialTapGesture().onEnded { tap($0.location) }, including: folds ? .all : .subviews)
        .padding(.vertical, -Self.gap / 2)
        .animation(still ? nil : .snappy(duration: 0.16), value: hot).animation(still ? nil : .snappy(duration: 0.24), value: model.lifted)
    }

    private func seat(_ l: LaneKind, seated: Bool, up: Bool) -> some View {
        let whole = seated || up
        // 잡히는 곳은 누를 때 셈하므로, 칸이 바뀌면 다시 정하도록 여기서 한 번 읽어 둔다.
        if !seated { _ = model.bars(l, model.ruler(model.stripWidth)) }
        return ZStack {
            // 커진 줄은 옆 줄 위에 떠 있어, 바탕을 깔아 아래의 띠와 섞이지 않게 한다.
            RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.35), radius: 5, y: 1)
                .padding(.horizontal, grip - 3).frame(height: 32).opacity(up ? 1 : 0).allowsHitTesting(false)
            if !whole { ThinLane(model: model, kind: l, grip: grip).frame(height: Self.bar).transition(.opacity).allowsHitTesting(false).accessibilityHidden(true) }
            lane(l, flat: !seated).scaleEffect(y: whole || still ? 1 : Self.bar / 26).opacity(whole ? 1 : 0.001).contentShape(Grasp(all: seated || model.lifted == l ? nil : { model.bars(l, model.ruler($0)) }))
        }
    }
    @ViewBuilder private func lane(_ l: LaneKind, flat: Bool) -> some View {
        switch l {
        case .face: FaceLane(model: model, grip: grip)
        case .zoom: ZoomLane(model: model, grip: grip)
        case .note: NoteLane(model: model, grip: grip)
        case .sign: SignLane(model: model, grip: grip, flat: flat)
        case .caption: CaptionLane(model: model, grip: grip)
        case .say: SayLane(model: model, grip: grip)
        case .music: MusicLane(model: model, grip: grip)
        case .effect: EffectLane(model: model, grip: grip)
        }
    }
    /// 얇은 줄에서 잡히는 곳. 칸만 잡히고, 빈 곳을 누르면 줄이 펼쳐지기만 한다. 펼치려고 눌렀는데 줌이나 글이 새로 생기면 안 된다.
    /// 빈 줄은 '여기를 눌러'가 보이니 바로 넣는다.
    private struct Grasp: Shape {
        let all: ((CGFloat) -> [MovieModel.Bar])?
        func path(in r: CGRect) -> Path {
            guard let bars = all?(r.width) else { return Path(r) }
            let band = CGRect(x: r.minX, y: r.midY - LaneShelf.thin / 2, width: r.width, height: LaneShelf.thin)
            return bars.isEmpty ? Path(band) : Path { p in for b in bars { p.addRect(CGRect(x: b.x - 3, y: band.minY, width: b.w + 6, height: band.height)) } }
        }
    }
    private func find(_ p: CGPoint) -> LaneKind? { Self.lane(at: p.y, model.lanes, open: model.openLane, folds: model.folds, tall: Self.tall(model)) }
    private func point(_ p: CGPoint) {
        let l = model.folds && model.progress == nil ? find(p) : nil
        if hot != l { hot = l }
    }
    private func tap(_ p: CGPoint) { if model.folds, model.progress == nil, let l = find(p), l != model.openLane { model.unfold(l) } }
}

/// 줄 묶음 위의 포인터. 안쪽 줄이 저마다 포인터를 받아도 묶음은 늘 자리를 안다.
struct Over: NSViewRepresentable {
    /// 밖으로 나가면 nil.
    let at: (CGPoint?) -> Void
    func makeNSView(context: Context) -> Pad { let v = Pad(); v.at = at; return v }
    func updateNSView(_ v: Pad, context: Context) { v.at = at }

    @MainActor
    final class Pad: NSView {
        var at: (CGPoint?) -> Void = { _ in }
        private var waits = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard trackingAreas.isEmpty else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { tell(convert(e.locationInWindow, from: nil)) }
        override func mouseMoved(with e: NSEvent) { tell(convert(e.locationInWindow, from: nil)) }
        override func mouseExited(with e: NSEvent) { tell(nil) }
        /// 끄는 동안에는 포인터가 다른 줄 위로 가도 잡은 줄을 그대로 두고, 놓은 뒤에 있는 자리를 다시 본다.
        private func tell(_ p: CGPoint?) {
            guard NSEvent.pressedMouseButtons != 0 else { at(p); return }
            guard !waits else { return }
            waits = true
            Task { [weak self] in
                while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(30)) }
                guard let self else { return }
                waits = false
                let now = window.map { self.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
                at(now.flatMap { self.bounds.contains($0) ? $0 : nil })
            }
        }
    }
}

/// 얇게 본 줄. 언제 무엇이 있는지만 알려 준다.
struct ThinLane: View {
    let model: MovieModel
    let kind: LaneKind
    let grip: CGFloat
    var body: some View {
        GeometryReader { g in
            let all = model.bars(kind, model.ruler(g.size.width))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(0.06)).padding(.horizontal, grip)
                Bars(all: all.filter { !$0.faint }).fill(kind.tint)
                Bars(all: all.filter(\.faint)).fill(kind.tint.opacity(0.35))
            }
        }
    }
    /// 이어진 칸도 하나하나 보이게 끝을 조금씩 비운다.
    struct Bars: Shape {
        let all: [MovieModel.Bar]
        func path(in r: CGRect) -> Path {
            Path { p in for b in all { let w = max(2, b.w - 2); p.addRoundedRect(in: CGRect(x: b.x, y: r.minY, width: w, height: r.height), cornerSize: CGSize(width: min(3, w / 2), height: min(3, w / 2))) } }
        }
    }
}

/// 얇게 볼 줄이 있을 때만 재생 단추 아래, 펼쳐질 줄의 바로 옆에 놓인다.
struct FoldButton: View {
    static let height: CGFloat = 42
    let model: MovieModel
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        let open = model.roomy
        Button { model.toggleRoomy() } label: {
            VStack(spacing: 3) {
                // 펼치면 아래로 열리고 접으면 위로 닫힌다.
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0)).frame(height: 10)
                Text(open ? "접기" : "펼치기").font(.system(size: 10, weight: .semibold)).fixedSize().contentTransition(still ? .identity : .opacity)
            }
            .foregroundStyle(.primary.opacity(over ? 0.95 : 0.68)).frame(width: PlayButton.width, height: Self.height)
            .background(.primary.opacity(over ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 8)).contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(Press()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).animation(still ? nil : .snappy(duration: 0.24), value: open)
        .help(open ? "다루는 줄만 펼치고 나머지는 얇게 보기" : "모든 줄을 펼쳐 두기").accessibilityLabel(open ? "줄 접기" : "줄 모두 펼치기")
    }
    struct Press: ButtonStyle {
        func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.92 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed) }
    }
}
