import AppKit
import SwiftUI

/// 표시의 줄. 겹치는 표시는 아래 줄로 내려간다. 넣는 일은 영상 위에서 하므로 빈 곳을 누르면 놓기만 한다.
struct SignLane: View {
    static let most = 4
    let model: MovieModel
    let grip: CGFloat
    /// 얇게 볼 때는 한 줄에 겹쳐 둔다.
    var flat = false
    @LocalState private var held: (sign: Sign, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var stuck: Double?
    @Still private var still

    static func bar(_ tiers: Int) -> CGFloat { tiers < 2 ? 26 : 20 }
    static func height(_ tiers: Int) -> CGFloat { bar(tiers) * CGFloat(tiers) + 3 * CGFloat(tiers - 1) }

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), per = ruler.per, tiers = flat ? 1 : model.signRoom, tall = Self.height(tiers), rows = model.signRows
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span, height: tall).offset(x: grip)
                if model.hasSecrets { secrets(ruler, Self.bar(tiers)).offset(y: CGFloat(tiers - 1) * (Self.bar(tiers) + 3)) }
                if model.signs.isEmpty, !model.hasSecrets {
                    HStack(spacing: 4) { Image(systemName: "arrow.up.right").font(.system(size: 10.5, weight: .medium)); Text("영상 위를 끌면 표시가 들어갑니다").font(.system(size: 11)) }.foregroundStyle(.secondary).frame(width: span, height: tall).offset(x: grip)
                }
                ForEach(model.signs) { s in
                    let c = cut(s, ruler), row = flat ? 0 : min(Self.most - 1, rows[s.id] ?? 0)
                    if let c {
                        Own { block(s, c.x, c.w, Self.bar(tiers), ruler) }.offset(x: c.x, y: CGFloat(row) * (Self.bar(tiers) + 3)).rides(model, { model.reel.joined(($0.0 + $0.1) / 2) }(model.held(s.start, s.end)), per)
                            .zIndex(s.id == model.pickedSign ? 1 : 0).transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            .frame(width: g.size.width, height: tall, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { let hit = part(at, ruler); if hit == nil, secretRow(at.y) { NSCursor.pointingHand.set() } else { cursor(hit?.part) } } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { finish($0) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.signs.map(\.id)).animation(still ? nil : .snappy(duration: 0.22), value: rows)
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
        }
        .frame(height: Self.height(flat ? 1 : model.signRoom)).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치에 표시 넣기") { model.insertSign() }
    }
    private func cut(_ s: Sign, _ r: Ruler) -> (x: CGFloat, w: CGFloat)? {
        let h = model.held(s.start, s.end), a = model.reel.joined(h.0), b = model.reel.joined(h.1)
        return b - a < 0.2 ? nil : r.cut(r.x(a), r.x(b)).map { ($0.x, $0.w) }
    }
    private func block(_ s: Sign, _ x: CGFloat, _ w: CGFloat, _ h: CGFloat, _ ruler: Ruler) -> some View {
        let on = s.id == model.pickedSign, now = model.litSigns.contains(s.id), lost = model.signLost(s)
        return RoundedRectangle(cornerRadius: 7).fill(Color.sign.opacity(on || now ? 1 : 0.72))
            .overlay {
                // 화면이 바뀌어 따라가지 못하는 동안.
                if !lost.isEmpty {
                    Hatch(all: lost.map { (ruler.x(model.reel.joined($0.lowerBound)) - x, ruler.x(model.reel.joined($0.upperBound)) - x) }).stroke(.white.opacity(0.42), lineWidth: 1.5).clipShape(RoundedRectangle(cornerRadius: 7)).allowsHitTesting(false)
                }
            }
            .overlay {
                HStack(spacing: 6) {
                    edge
                    if w > 30 { Image(systemName: s.kind.symbol).font(.system(size: 10, weight: .bold)) }
                    if w > 78 { Text(s.kind.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize() }
                    Spacer(minLength: 0); edge
                }.foregroundStyle(.white).padding(.horizontal, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2))
            .frame(width: max(8, w), height: h)
            .animation(.easeOut(duration: 0.15), value: on || now)
            .contextMenu {
                if s.kind != .veil { Button("처음부터 끝까지 보이기") { model.pickedSign = s.id; model.changeSign { $0.start = 0; $0.end = model.duration } } }
                Button(s.rides ? "스크롤 따라가지 않기" : "스크롤하면 따라가기") { model.pickedSign = s.id; model.setRides(!s.rides) }
                Divider()
                Button("표시 지우기", role: .destructive) { model.pickedSign = s.id; model.removeSign() }
            }
            .accessibilityElement().accessibilityLabel("표시 \(s.kind.name)").accessibilityValue(String(format: L("%.1f초부터 %.1f초까지"), s.start, s.end) + (lost.isEmpty ? "" : L(", 따라가지 못하는 동안이 있음")))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickSign(s.id); model.follow(.sign) }
            .accessibilityAction(named: "지우기") { model.pickedSign = s.id; model.removeSign() }
    }
    /// 찾은 개인정보 모두를 나타내는 칸. 찾는 동안에는 나온 장면이 하나씩 찍힌다.
    @ViewBuilder private func secrets(_ r: Ruler, _ h: CGFloat) -> some View {
        if model.hunt != nil {
            ForEach(model.secretShots, id: \.t) { s in
                if let c = r.cut(r.x(model.reel.joined(s.t)) - 5, r.x(model.reel.joined(s.t)) + 5) { Capsule().fill(Color.sign).frame(width: max(4, c.w), height: 7).offset(x: c.x, y: (h - 7) / 2).transition(still ? .opacity : .scale(scale: 0.4).combined(with: .opacity)) }
            }
        } else if let s = model.secrets, let c = r.cut(r.x(0), r.x(model.reel.total)) {
            let on = model.secretOpen && model.side == .sign && model.pickedSign == nil
            RoundedRectangle(cornerRadius: 7).fill(Color.sign.opacity(on ? 1 : 0.72))
                .overlay(alignment: .leading) { HStack(spacing: 6) { Image(systemName: "lock.fill").font(.system(size: 9.5, weight: .bold)); if c.w > 90 { Text("개인정보 \(s.count)곳").font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize() } }.foregroundStyle(.white).padding(.horizontal, 10) }
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2))
                .frame(width: c.w, height: h).offset(x: c.x).animation(.easeOut(duration: 0.15), value: on)
                .contextMenu { Button("개인정보 가리기 지우기", role: .destructive) { model.removeSecrets() } }
                .accessibilityElement().accessibilityLabel("개인정보 \(s.count)곳").accessibilityAddTraits(.isButton).accessibilityAction { model.openSecrets() }
        }
    }
    /// 그 높이가 개인정보 줄인지.
    private func secretRow(_ y: CGFloat) -> Bool { let n = flat ? 1 : model.signRoom; return model.hasSecrets && y >= CGFloat(n - 1) * (Self.bar(n) + 3) }
    private var edge: some View { Capsule().fill(.white.opacity(0.6)).frame(width: 2, height: 11) }
    /// 비스듬한 줄무늬.
    struct Hatch: Shape {
        let all: [(CGFloat, CGFloat)]
        func path(in r: CGRect) -> Path {
            Path { p in
                for (a, b) in all {
                    let lo = max(r.minX, a), hi = min(r.maxX, b)
                    // 줄은 칸 전체에서 같은 자리에 놓여, 나뉜 곳이 있어도 어긋나 보이지 않는다.
                    for x in stride(from: (lo / 6).rounded(.down) * 6 - r.height, to: hi, by: 6) {
                        let l = max(lo, x), e = min(hi, x + r.height)
                        if e > l { p.move(to: CGPoint(x: l, y: r.maxY - (l - x))); p.addLine(to: CGPoint(x: e, y: r.maxY - (e - x))) }
                    }
                }
            }
        }
    }

    private func part(_ p: CGPoint, _ ruler: Ruler) -> (sign: Sign, part: MovieModel.Part)? {
        let rows = model.signRows, h = Self.bar(flat ? 1 : model.signRoom) + 3
        // 고른 것이 위에 그려지므로 먼저 본다.
        for s in model.signs.filter({ $0.id == model.pickedSign }) + model.signs.reversed() {
            guard let c = cut(s, ruler), flat || min(Self.most - 1, rows[s.id] ?? 0) == max(0, Int(p.y / h)) else { continue }
            let a = c.x, b = c.x + c.w, e = min(9, (b - a) / 4)
            if p.x >= a - 1, p.x <= b + 1 { return (s, p.x < a + e ? .start : p.x > b - e ? .end : .whole) }
        }
        return nil
    }
    private func cursor(_ p: MovieModel.Part?) {
        guard held == nil else { return }
        switch p { case .start, .end: NSCursor.resizeLeftRight.set(); case .whole: NSCursor.openHand.set(); case nil: NSCursor.arrow.set() }
    }
    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per
        if held == nil, !moved {
            guard let hit = part(v.startLocation, ruler) else { return }
            held = hit
            if model.pickedSign != hit.sign.id { model.pickedSign = hit.sign.id }
        }
        guard let d = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit(); model.anchor = model.time
            // 끄는 동안 겹치는 것이 달라져도 잡은 칸이 다른 줄로 달아나지 않는다.
            model.signHeld = (d.sign.id, model.signRows[d.sign.id] ?? 0)
            if d.part == .whole { NSCursor.closedHand.set() }
        }
        defer { model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) } }
        var by = Double(v.translation.width + model.tow.slid) * per
        let j = model.joined(d.sign), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        var marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end] + model.clicks.map { model.reel.joined($0.t) }
        for s in model.signs where s.id != d.sign.id { let o = model.joined(s); marks += [o.start, o.end] }
        for n in model.joinedNotes { marks += [n.start, n.end] }
        for z in model.joinedZooms { marks += [z.start, z.end] }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if stuck != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        stuck = best?.mark; model.clutch(.sign, best?.mark)
        model.drag(d.sign, d.part, by: by)
        if let s = model.pickedMark, d.part != .whole { model.seek(d.part == .start ? s.start : s.end) }
    }
    private func finish(_ v: DragGesture.Value) {
        model.letGo()
        if let d = held {
            if moved { model.endEdit() }
            model.signHeld = nil; model.pickSign(d.sign.id); model.follow(.sign)
        } else if abs(v.translation.width) < 4 { if secretRow(v.startLocation.y) { model.openSecrets() } else { model.pickedSign = nil } }
        held = nil; moved = false; stuck = nil; model.anchor = nil
    }
}

struct SignPanel: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    @Still private var still
    var body: some View {
        let s = model.pickedMark, kind = s?.kind ?? model.signKind, look = shown
        SidePanel(title: L("표시"), key: "D", aside: s.map { String(format: L("%.1f초"), { $0.end - $0.start }(model.joined($0))) }, close: close, needs: needs) {} content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) { ForEach(Sign.Kind.allCases, id: \.self) { card($0, kind == $0, look) } }.padding(.horizontal, -3)
                switch kind {
                case .arrow, .box:
                    PanelRow(L("색")) { HStack(spacing: 0) { ForEach(Sign.inks.indices, id: \.self) { ink($0, look.ink == $0) } }.padding(.trailing, -4) }
                    PanelChoice(name: L("굵기"), all: [0, 1, 2], value: look.width, title: { Sign.widths[$0] }) { w in model.setSign { $0.width = w } }
                case .spot:
                    PanelChoice(name: L("모양"), all: [false, true], value: look.round, title: { $0 ? L("원") : L("네모") }) { r in model.setSign { $0.round = r } }
                    FillSlider(name: L("둘레 어둡게"), value: Binding(get: { CGFloat(look.dim) }, set: { v in model.setSign { $0.dim = Double(v) } }), range: CGFloat(Sign.dims.lowerBound)...CGFloat(Sign.dims.upperBound), normal: 0.55, shown: { Int(($0 * 100).rounded()) },
                               held: { $0 ? model.beginEdit() : model.endEdit() }).frame(height: FillSlider.height)
                case .veil:
                    PanelChoice(name: L("방법"), all: Sign.Cover.allCases, value: look.cover, title: \.name) { c in model.setSign { $0.cover = c } }
                    if s == nil {
                        let n = model.secrets?.count
                        PanelButton(title: n.map { L("개인정보 \($0)곳 보기") } ?? L("개인정보 찾기"), symbol: n == nil ? "sparkle.magnifyingglass" : "lock.fill", main: true) { if model.hasSecrets { model.openSecrets() } else { model.findSecrets() } }
                    }
                    if look.cover != .solid { PanelHint(L("비밀번호처럼 중요한 정보는 검게 가리는 것이 가장 안전합니다.")) }
                }
                if let s {
                    PanelRow(L("스크롤하면 따라가기"), help: PanelHelp(name: L("스크롤하면 따라가기"), text: L("영상 속 화면이 위아래로 스크롤되면 표시도 내용에 붙어 함께 움직입니다. 늘 같은 자리에 두려면 끄세요."), popup: model.popup)) {
                        PanelSwitch(name: L("스크롤하면 따라가기"), on: Binding(get: { s.rides }, set: { model.setRides($0) }))
                    }
                    if let p = model.gliding { PanelHint(L("스크롤을 살펴보는 중… \(Int(p * 100))%")).monospacedDigit() }
                    else if !model.signLost(s).isEmpty { PanelHint(s.kind == .veil ? L("화면이 바뀌는 곳이 있습니다. 시간 줄에 빗금 친 동안에는 처음 자리에 머무르니, 가려졌는지 확인하세요.") : L("화면이 바뀌는 곳이 있습니다. 시간 줄에 빗금 친 동안에는 따라가지 않고 제자리에 있습니다.")) }
                    PanelDelete(title: L("이 표시 지우기")) { model.removeSign() }
                } else {
                    PanelHint(kind == .veil ? L("이메일, 전화번호, 카드번호, 비밀 키 등을 찾아 가려 줍니다. 다른 곳은 영상 위를 끌어 덮으세요.") : model.signs.isEmpty ? Self.enter(kind) : L("영상 위를 끌면 새로 들어가고, 표시를 누르면 고칠 수 있습니다."))
                    PanelButton(title: L("화면에 넣기"), symbol: "plus", main: kind != .veil) { model.insertSign() }
                }
            }.padding(.top, 4).font(.system(size: 12.5))
        }
        .animation(still ? nil : .easeOut(duration: 0.16), value: kind).animation(still ? nil : .easeOut(duration: 0.16), value: model.pickedSign == nil)
    }
    private var shown: Sign.Look { _ = model.settings; return model.pickedMark?.look ?? MovieModel.lastSign }
    static func enter(_ k: Sign.Kind) -> String { switch k { case .arrow: L("영상 위를 끌면 화살표가 들어갑니다."); case .box: L("영상 위를 끌면 상자가 들어갑니다."); case .spot: L("영상 위를 끌면 밝게 비출 곳이 들어갑니다."); case .veil: L("영상 위를 끌면 가림막이 들어갑니다.") } }
    private func ink(_ i: Int, _ on: Bool) -> some View {
        Button { model.setSign { $0.ink = i } } label: {
            Circle().fill(Color(cgColor: SignArt.color(i))).overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1)).frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).frame(width: 22, height: 22).opacity(on ? 1 : 0).scaleEffect(on || still ? 1 : 0.7))
                .frame(width: 25, height: 26).contentShape(Rectangle()).animation(still ? nil : .snappy(duration: 0.2), value: on)
        }.buttonStyle(.plain).help(Sign.inks[i].name).accessibilityLabel("색 \(Sign.inks[i].name)").accessibilityAddTraits(on ? .isSelected : [])
    }
    /// 작은 화면에 그 표시를 놓아 보인다.
    private func card(_ k: Sign.Kind, _ on: Bool, _ l: Sign.Look) -> some View {
        PictureTile(title: k.name, label: L("종류 \(k.name)"), on: on) { model.setSign(k) } picture: { _ in
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(white: 0.62)).frame(height: 44)
                .overlay {
                    Canvas { g, size in
                        let c = Color(cgColor: SignArt.color(l.ink)), mid = CGRect(x: size.width / 2 - 14, y: size.height / 2 - 9, width: 28, height: 18)
                        switch k {
                        case .arrow:
                            let s = SignSight(id: UUID(), kind: .arrow, look: .init(), a: CGPoint(x: size.width / 2 - 15, y: size.height / 2 + 11), b: CGPoint(x: size.width / 2 + 14, y: size.height / 2 - 11), alpha: 1, grown: 1, part: .unit)
                            if let a = SignArt.ink(s, CGSize(width: 192, height: 200)) { let p = Path(a.path), r = StrokeStyle(lineWidth: a.rim, lineJoin: .round); g.stroke(p, with: .color(l.ink == 5 ? .black : .white), style: r); g.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: a.line, lineJoin: .round)); g.fill(p, with: .color(c)) }
                        case .box: let p = Path(roundedRect: mid, cornerRadius: 4); g.stroke(p, with: .color(l.ink == 5 ? .black : .white), lineWidth: 4); g.stroke(p, with: .color(c), lineWidth: 2.4)
                        case .spot: var p = Path(CGRect(origin: .zero, size: size)); if l.round { p.addEllipse(in: mid) } else { p.addRoundedRect(in: mid, cornerSize: CGSize(width: 4, height: 4)) }; g.fill(p, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
                        case .veil:
                            if l.cover == .solid { g.fill(Path(roundedRect: mid, cornerRadius: 3), with: .color(Color(white: 0.07))); return }
                            if l.cover == .blur { g.addFilter(.blur(radius: 2.5)) }
                            for y in 0..<3 { for x in 0..<5 { g.fill(Path(CGRect(x: mid.minX + CGFloat(x) * 5.6, y: mid.minY + CGFloat(y) * 6, width: 5.7, height: 6.1)), with: .color(Color(white: [0.25, 0.42, 0.85, 0.34, 0.72, 0.5, 0.9][(x * 3 + y * 5) % 7]))) } }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
        }.help(k == .spot ? L("한 곳만 밝게 남기고 둘레를 어둡게") : k.name)
    }
}
