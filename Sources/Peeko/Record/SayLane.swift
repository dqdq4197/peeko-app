import AppKit
import SwiftUI

/// 입힌 목소리가 놓이는 줄. 끌어서 옮기고, 양 끝을 당겨 줄인다. 녹음하는 동안에는 말하는 대로 자란다.
struct SayLane: View {
    static let height: CGFloat = 26
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (spot: Say.Spot, part: MovieModel.Hold)?
    @LocalState private var moved = false
    @LocalState private var over: UUID?
    @LocalState private var stuck: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), all = model.spoken, take = model.take
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if all.isEmpty, let take, !take.hot, take.phase != .ending {
                    Text("목소리가 여기에 담깁니다").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: span, height: Self.height).offset(x: grip).transition(.opacity)
                }
                ForEach(all, id: \.say.id) { p in
                    let x = ruler.x(p.at), w = max(4, CGFloat(p.length / ruler.per))
                    if let r = ruler.cut(x, x + w) { block(p, r.w, full: w, from: r.x - x).offset(x: r.x).opacity(fade(p)).transition(.opacity) }
                }
                if let take, take.hot || take.phase == .ending { live(take, ruler) }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                guard held == nil else { return }
                if case let .active(at) = p, let h = hit(at.x, ruler) { over = h.spot.say.id; (h.part == .whole ? NSCursor.openHand : .resizeLeftRight).set() } else { over = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { finish($0) })
            .overlay(alignment: .topLeading) { bubble(ruler, g.size.width) }
            .animation(still ? nil : .easeOut(duration: 0.18), value: model.says.map(\.id))
        }
        .frame(height: Self.height).disabled(model.progress != nil)
    }

    /// 다시 녹음하면 바뀔 부분은 흐리게 둔다.
    private func fade(_ p: Say.Spot) -> Double { model.take.map { p.say.at >= $0.anchor - 1e-6 ? 0.3 : 1 } ?? 1 }
    private func block(_ p: Say.Spot, _ w: CGFloat, full: CGFloat, from: CGFloat) -> some View {
        let on = p.say.id == model.pickedSay, file = model.voiceFile(p.say), t = model.trim, out = p.at + p.length <= t.start + 0.02 || p.at >= t.end - 0.02
        return RoundedRectangle(cornerRadius: 7).fill(Color.say)
            .overlay { if let s = model.songs[file] { SayWave(file: file, wave: s.wave, skip: p.say.skip, per: p.length / Double(max(1, full)), level: model.sayLevel, from: from, width: w).equatable() } }
            .overlay { RoundedRectangle(cornerRadius: 7).fill(.white.opacity(over == p.say.id && !on ? 0.1 : 0)) }
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Color.primary.opacity(0.9) : .black.opacity(0.28), lineWidth: on ? 2 : 1) }
            .frame(width: w, height: Self.height).opacity(out ? 0.35 : 1).animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: over)
            .contextMenu {
                Button("재생선에서 녹음") { model.record() }
                Toggle("목소리 다듬기", isOn: Binding(get: { model.polished }, set: { model.setPolished($0) }))
                Divider()
                Button("목소리 빼기", role: .destructive) { model.removeSay(p.say.id) }
                if model.says.count > 1 { Button("목소리 모두 빼기", role: .destructive) { model.removeSays() } }
            }
            .accessibilityElement().accessibilityLabel("목소리").accessibilityValue("\(MovieModel.seconds(p.at - t.start))부터 \(MovieModel.seconds(p.length)) 동안")
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickedSay = p.say.id }.accessibilityAction(named: "빼기") { model.removeSay(p.say.id) }
    }
    @ViewBuilder private func live(_ t: Take, _ ruler: Ruler) -> some View {
        let x = ruler.x(t.from), w = max(6, CGFloat(t.length / ruler.per))
        if let r = ruler.cut(x, x + w) {
            RoundedRectangle(cornerRadius: 7).fill(t.phase == .ending ? Color.say : .take)
                .overlay { SayWave(file: "", wave: Self.even(t.ticks), skip: 0, per: t.length / Double(w), level: 1, from: r.x - x, width: r.w) }
                .frame(width: r.w, height: Self.height).offset(x: r.x).allowsHitTesting(false).accessibilityLabel("녹음한 목소리 \(MovieModel.seconds(t.length))")
        }
    }
    /// 지금까지의 가장 큰 소리에 맞춘 물결.
    static func even(_ t: [Float]) -> [Float] { let top = max(0.05, t.max() ?? 0); return t.map { min(1, $0 / top) } }

    @ViewBuilder private func bubble(_ ruler: Ruler, _ all: CGFloat) -> some View {
        if moved, let h = held, let p = model.spoken.first(where: { $0.say.id == h.spot.say.id }) {
            let end = h.part == .end, x = ruler.x(end ? p.at + p.length : p.at)
            Color.clear.frame(width: all, height: 24).overlay(alignment: .leading) {
                Text(h.part == .whole ? "\(MovieModel.seconds(p.at - model.trim.start))부터" : MovieModel.seconds(p.length)).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, 10).frame(height: 24).background { Capsule().fill(Color.say).shadow(color: .black.opacity(0.3), radius: 3, y: 1) }
                    .alignmentGuide(.leading) { d in -Perch.left(x, d.width, all) }
            }.offset(y: -28).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    private func hit(_ x: CGFloat, _ ruler: Ruler) -> (spot: Say.Spot, part: MovieModel.Hold)? {
        guard model.take == nil else { return nil }
        for p in model.spoken.sorted(by: { a, _ in a.say.id == model.pickedSay }) {
            let l = ruler.x(p.at), r = max(l + 4, ruler.x(p.at + p.length)), e = min(9, (r - l) / 4)
            if x >= l - 2, x <= r + 2 { return (p, x < l + e ? .start : x > r - e ? .end : .whole) }
        }
        return nil
    }
    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per
        if held == nil, !moved { guard let h = hit(v.startLocation.x, ruler) else { return }; held = h; model.pickedSay = h.spot.say.id }
        guard let h = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit()
            if h.part == .whole { NSCursor.closedHand.set() }
        }
        defer { model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) } }
        let edge = h.part == .end ? h.spot.at + h.spot.length : h.spot.at, u = edge + Double(v.translation.width + model.tow.slid) * per, to = model.snapped(u, 5 * per)
        if to != u { if stuck != to { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }; stuck = to } else { stuck = nil }
        model.dragSay(h.spot, h.part, by: to - edge)
    }
    private func finish(_ v: DragGesture.Value) {
        model.letGo()
        if held != nil { if moved { model.endEdit() } } else if abs(v.translation.width) < 4 { model.pickedSay = nil }
        if model.pickedSay != nil { model.follow(.sound) }
        held = nil; moved = false; stuck = nil; NSCursor.arrow.set()
    }
}

/// 목소리 물결. 파일의 때에 맞춰 그려 앞뒤를 잘라도 모양이 움직이지 않는다.
struct SayWave: View, Equatable {
    let file: String, wave: [Float], skip: Double, per: Double, level: Double, from: CGFloat, width: CGFloat
    nonisolated static func == (a: Self, b: Self) -> Bool { a.file == b.file && a.skip == b.skip && a.per == b.per && a.level == b.level && a.from == b.from && a.width == b.width }
    var body: some View {
        Canvas { c, size in
            var p = Path()
            let step = MusicWave.step, wide = max(1, Int(Double(step) * per / Song.tick))
            for x in stride(from: 4 + (max(0, from) / step).rounded(.up) * step, to: from + size.width - 3, by: step) {
                let i = Int((skip + Double(x) * per) / Song.tick)
                guard i >= 0, i < wave.count else { continue }
                let v = CGFloat(wave[i..<min(wave.count, i + wide)].max() ?? 0) * CGFloat((min(2, level) / 2).squareRoot()) * 1.3, h = max(1.6, min(1, v) * (size.height - 6))
                p.addRoundedRect(in: CGRect(x: x - from, y: (size.height - h) / 2, width: 2, height: h), cornerSize: CGSize(width: 1, height: 1))
            }
            c.fill(p, with: .color(.white.opacity(0.8)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 녹음하는 동안 패널에 보이는 것: 들어오는 소리, 지난 시간, 멈춰 두기와 멈추기.
struct TakeCard: View {
    @ObservedObject var model: MovieModel
    let take: Take
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(Color.take).frame(width: 9, height: 9).opacity(take.hot ? 1 : 0.4)
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 0)
                if take.hot || take.phase == .ending { Text(MovieModel.clock(take.length, fine: true)).foregroundStyle(.secondary).monospacedDigit() }
            }.padding(.horizontal, 4)
            // 녹음을 시작하기 전에 어느 마이크인지 보고 바꿀 수 있다.
            if !take.hot, take.phase != .ending { MicMenu(model: model).font(.system(size: 12)).padding(.horizontal, 4).transition(.opacity) }
            Meter(loud: take.loud, ticks: take.hot ? take.ticks : []).frame(height: 34).padding(.horizontal, 4)
            if take.phase == .ending { ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 34) } else {
                VStack(spacing: 6) {
                    PanelButton(title: take.holding ? "장면 다시 재생" : "장면 멈춰 두기", symbol: take.holding ? "play.fill" : "pause.rectangle", key: "H", main: take.holding) { model.recital?.toggle() }.disabled(!take.hot || take.tail)
                    Button { if take.hot { model.recital?.finish() } else { model.recital?.cancel() } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: take.hot ? "stop.fill" : "xmark").font(.system(size: 12, weight: .bold)).frame(width: 16)
                            Text(take.hot ? "멈추기" : "그만두기").fontWeight(.semibold); Spacer(minLength: 0); Text(take.hot ? "Space" : "Esc").opacity(0.75)
                        }.foregroundStyle(.white).padding(.horizontal, 12).frame(height: 32).background(Color.take, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                PanelHint(take.hot ? "Esc를 누르면 녹음을 버립니다." : "말해 보세요. 막대가 움직이면 잘 들리는 것입니다.").padding(.horizontal, 4)
            }
        }.padding(8).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(.horizontal, -10)
    }
    private var title: String {
        switch take.phase { case .opening: "마이크 켜는 중"; case .counting, .leading: "곧 녹음합니다"; case .rolling: take.holding ? "장면을 멈추고 녹음 중" : "녹음 중"; case .ending: "목소리 다듬는 중" }
    }
    /// 들어온 소리. 시작하기 전에는 지금 크기만 보여 마이크가 듣는지 알 수 있다.
    struct Meter: View {
        let loud: Float, ticks: [Float]
        var body: some View {
            Canvas { c, size in
                let step: CGFloat = 8, n = Int(size.width / step), all = SayLane.even(ticks)
                var p = Path()
                for i in 0..<n {
                    let k = all.count - n + i, middle = 1 - abs(CGFloat(i) - CGFloat(n - 1) / 2) / CGFloat(n) * 1.6
                    let v = ticks.isEmpty ? CGFloat(loud) * middle : k >= 0 ? CGFloat(all[k]) : 0, h = max(4, v * size.height)
                    p.addRoundedRect(in: CGRect(x: CGFloat(i) * step + 1.5, y: (size.height - h) / 2, width: 4, height: h), cornerSize: CGSize(width: 2, height: 2))
                }
                c.fill(p, with: .color(.sayText))
            }.animation(nil, value: loud).accessibilityLabel("마이크 소리").accessibilityValue("\(Int(loud * 100))%")
        }
    }
}

/// 녹음하는 동안 영상 위에 보이는 것. 저장한 영상에는 나오지 않는다.
struct TakeStage: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            if let t = model.take {
                // 녹음하는 동안에는 영상을 눌러도 멈추지 않는다.
                Color.black.opacity(t.phase == .counting || t.phase == .opening ? 0.3 : 0.001).contentShape(Rectangle())
                if t.hot { Rectangle().strokeBorder(t.holding ? Color.clip : .take, lineWidth: 3).allowsHitTesting(false).transition(.opacity) }
                if t.phase == .counting { VStack(spacing: 18) { dial(t, 128); pill("숫자가 끝나면 말하세요", nil) }.transition(.opacity) }
                if t.phase == .leading { VStack(spacing: 10) { Spacer(); dial(t, 84); pill("앞의 말을 듣고 이어서 말하세요", nil) }.padding(.bottom, 18).transition(.opacity) }
                if t.hot {
                    VStack { Spacer(); if t.tail { pill("영상이 끝나 마지막 장면에 멈췄습니다. 계속 말해도 됩니다", "pause.fill") } else if t.holding { pill("장면이 멈췄습니다. H를 누르면 이어집니다", "pause.fill") } else if t.length < 5 { pill("말이 길어지면 H로 장면을 멈춰 두세요", nil) } }.padding(.bottom, 16).allowsHitTesting(false).transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.take?.phase).animation(.easeOut(duration: 0.15), value: model.take?.holding).animation(.easeOut(duration: 0.3), value: (model.take?.length ?? 0) < 5)
    }
    private func pill(_ s: String, _ symbol: String?) -> some View {
        HStack(spacing: 6) { if let symbol { Image(systemName: symbol) }; Text(s) }.font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 13).frame(height: 30).background(.black.opacity(0.66), in: Capsule()).accessibilityElement(children: .combine)
    }
    private func dial(_ t: Take, _ d: CGFloat) -> some View {
        let n = Int(t.count.rounded(.up)), k = t.count / t.whole
        return ZStack {
            Circle().fill(Color(white: 0.12).opacity(0.86)).shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            Circle().stroke(.white.opacity(0.16), lineWidth: d * 0.047).padding(d * 0.094)
            Circle().trim(from: 0, to: k).stroke(t.phase == .leading ? Color(red: 0.42, green: 0.78, blue: 0.93) : .white, style: StrokeStyle(lineWidth: d * 0.047, lineCap: .round)).rotationEffect(.degrees(-90)).padding(d * 0.094)
            Text("\(n)").font(.system(size: d * 0.44, weight: .semibold, design: .rounded)).foregroundStyle(.white).contentTransition(still ? .identity : .numericText(countsDown: true)).animation(still ? nil : .snappy(duration: 0.25), value: n)
        }.frame(width: d, height: d).accessibilityElement(children: .ignore).accessibilityLabel("\(n)초 뒤에 녹음합니다")
    }
}
