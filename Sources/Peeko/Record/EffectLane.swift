import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Color { static let effect = Color(red: 0.11, green: 0.62, blue: 0.54) }

extension MovieModel {
    /// 재생선, 클릭한 때, 이음매, 처음 가까이면 거기에 붙인다. 때는 이은 때.
    func snapped(_ u: Double, _ near: Double) -> Double {
        let marks = [trim.start, reel.joined(time)] + clicks.lazy.filter { !self.reel.isCut($0.t) }.map { self.reel.joined($0.t) } + reel.clips.dropFirst().map { reel.joined($0.start) }
        return marks.min { abs($0 - u) < abs($1 - u) }.flatMap { abs($0 - u) < near ? $0 : nil } ?? u
    }
}

/// 효과음을 놓는 얇은 줄. 끌어서 옮기고, ⌥를 누르고 끌면 하나 더 놓는다.
struct EffectLane: View {
    static let height: CGFloat = 26, least: CGFloat = 14
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (id: UUID, at: Double)?
    @LocalState private var moved = false
    @LocalState private var over: UUID?
    @LocalState private var stuck: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), per = model.duration / span
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                ForEach(model.effects) { e in
                    if let r = box(e, per) {
                        block(e, r.w).offset(x: r.x).zIndex(e.id == model.pickedEffect ? 1 : 0)
                            .transition(still ? .opacity : .scale(scale: 0.6, anchor: UnitPoint(x: (r.x + r.w / 2) / g.size.width, y: 0.5)).combined(with: .opacity))
                    }
                }
                if let l = model.landing {
                    RoundedRectangle(cornerRadius: 6).fill(Color.music.opacity(0.2)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.music, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
                        .frame(width: max(Self.least, CGFloat(l.length / per)), height: Self.height).offset(x: grip + CGFloat(l.at / per)).zIndex(2).allowsHitTesting(false).transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                guard held == nil else { return }
                if case let .active(at) = p { over = hit(at.x, per)?.id; (over == nil ? NSCursor.arrow : .openHand).set() } else { over = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, per) }.onEnded { finish($0) })
            .overlay(alignment: .topLeading) { bubble(per, g.size.width) }
            .animation(still ? nil : .snappy(duration: 0.22), value: model.effects.map(\.id)).animation(.easeOut(duration: 0.12), value: model.landing == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
    }

    /// 아무리 짧아도 잡을 수 있는 너비를 지킨다.
    private func box(_ e: Effect, _ per: Double) -> (x: CGFloat, w: CGFloat)? {
        guard let p = model.place(e) else { return nil }
        return (grip + CGFloat(p.at / per), max(Self.least, CGFloat(min(p.length, max(0.05, model.duration - p.at)) / per)))
    }
    private func block(_ e: Effect, _ w: CGFloat) -> some View {
        let on = e.id == model.pickedEffect, s = model.songs[e.file], p = model.place(e)
        let out = p.map { $0.at < model.trim.start - 1e-6 || $0.at >= model.trim.end - 0.01 } ?? true
        return RoundedRectangle(cornerRadius: 6).fill(Color.effect)
            .overlay { if let s { EffectWave(file: e.file, wave: s.wave, seconds: s.seconds, level: model.effectLevel, width: w).equatable() } }
            .overlay { RoundedRectangle(cornerRadius: 6).fill(.white.opacity(over == e.id && !on ? 0.12 : 0)) }
            // 겹쳐 놓아도 하나하나 가려볼 수 있게 가장자리를 둔다.
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.primary.opacity(0.9) : .black.opacity(0.28), lineWidth: on ? 2 : 1) }
            .frame(width: w, height: Self.height).opacity(out ? 0.35 : 1)
            .animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: over)
            .contextMenu {
                Button("들어 보기") { Listen.play(e.file, model.effectLevel) }
                Button("하나 더 놓기") { model.copyEffect(e) }
                if Chime.of(e.file) == nil { Button("배경 음악으로 쓰기") { model.useAsMusic(e) } }
                Divider()
                Button("효과음 빼기", role: .destructive) { model.removeEffect(e.id) }
                if model.effects.count > 1 { Button("효과음 모두 빼기", role: .destructive) { model.removeEffects() } }
            }
            .accessibilityElement().accessibilityLabel("효과음 \(e.name)").accessibilityValue(out ? "잘라 낸 곳" : "\(MovieModel.seconds((p?.at ?? 0) - model.trim.start))에")
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickedEffect = e.id }
            .accessibilityAction(named: "들어 보기") { Listen.play(e.file, model.effectLevel) }.accessibilityAction(named: "빼기") { model.removeEffect(e.id) }
    }
    /// 끄는 동안에는 때를, 가리키면 이름과 길이를 보여 준다.
    @ViewBuilder private func bubble(_ per: Double, _ all: CGFloat) -> some View {
        let drag = moved ? held?.id : nil, shown = drag ?? (held == nil ? over : nil)
        if let l = model.landing {
            tip("\(model.incoming ?? "") · \(MovieModel.seconds(l.at - model.trim.start))", true, grip + CGFloat(l.at / per), all)
        } else if let e = model.effects.first(where: { $0.id == shown }), let r = box(e, per), let p = model.place(e) {
            tip("\(e.name) · \(drag != nil ? MovieModel.seconds(p.at - model.trim.start) : MovieModel.seconds(p.length))", drag != nil, drag != nil ? r.x : r.x + r.w / 2, all)
        }
    }
    private func tip(_ text: String, _ live: Bool, _ x: CGFloat, _ all: CGFloat) -> some View {
        Color.clear.frame(width: all, height: 24).overlay(alignment: .leading) {
            Text(text).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(live ? .white : Color.headText).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24).background { Capsule().fill(live ? Color.music : .head).shadow(color: .black.opacity(0.3), radius: 3, y: 1) }
                .alignmentGuide(.leading) { d in -Perch.left(x, d.width, all) }
        }.offset(y: -28).allowsHitTesting(false).accessibilityHidden(true).transition(.opacity.animation(.easeOut(duration: 0.12)))
    }

    /// 겹쳤으면 고른 것, 그다음에는 나중에 놓은 것을 잡는다.
    private func hit(_ x: CGFloat, _ per: Double) -> Effect? {
        let all = model.effects.filter { box($0, per).map { x >= $0.x - 2 && x <= $0.x + $0.w + 2 } ?? false }
        return all.first { $0.id == model.pickedEffect } ?? all.last
    }
    private func change(_ v: DragGesture.Value, _ per: Double) {
        if held == nil, !moved {
            guard let e = hit(v.startLocation.x, per), let p = model.place(e) else { return }
            held = (e.id, p.at); model.pickedEffect = e.id
        }
        guard let h = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit(); NSCursor.closedHand.set()
            if NSEvent.modifierFlags.contains(.option), let e = model.effects.first(where: { $0.id == h.id }) {
                let c = Effect(file: e.file, name: e.name, at: e.at)
                model.effects.append(c); held = (c.id, h.at); model.pickedEffect = c.id
            }
        }
        let u = h.at + Double(v.translation.width) * per, to = model.snapped(u, 5 * per)
        if to != u { if stuck != to { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }; stuck = to } else { stuck = nil }
        if let h = held { model.moveEffect(h.id, to: to) }
    }
    private func finish(_ v: DragGesture.Value) {
        if let h = held { if moved { model.endEdit() } else if let e = model.effects.first(where: { $0.id == h.id }) { Listen.play(e.file, model.effectLevel) } }
        else if abs(v.translation.width) < 4 { model.pickedEffect = nil }
        held = nil; moved = false; stuck = nil; NSCursor.arrow.set()
    }
}

struct EffectWave: View, Equatable {
    let file: String, wave: [Float], seconds: Double, level: Double, width: CGFloat
    nonisolated static func == (a: Self, b: Self) -> Bool { a.file == b.file && a.level == b.level && a.width == b.width }
    var body: some View {
        Canvas { c, size in
            var p = Path()
            let n = max(1, Int((size.width - 6 + 1.5) / 3.5)), left = (size.width - CGFloat(n) * 3.5 + 1.5) / 2
            for i in 0..<n where !wave.isEmpty {
                let a = wave.count * i / n, b = max(a + 1, wave.count * (i + 1) / n), v = CGFloat(wave[a..<min(b, wave.count)].max() ?? 0)
                let h = max(2, v * CGFloat((min(2, level) / 2).squareRoot()) * 1.2 * (size.height - 8))
                p.addRoundedRect(in: CGRect(x: left + CGFloat(i) * 3.5, y: (size.height - min(h, size.height - 5)) / 2, width: 2, height: min(h, size.height - 5)), cornerSize: CGSize(width: 1, height: 1))
            }
            c.fill(p, with: .color(.white.opacity(0.85)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 고른 효과음의 이름과 듣기, 빼기.
struct EffectControls: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    private var e: Effect? { model.effects.first { $0.id == model.pickedEffect } }
    var body: some View {
        HStack(spacing: 2) {
            if let e {
                Text(e.name).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 130, alignment: .trailing).fixedSize(horizontal: e.name.count < 12, vertical: true).padding(.trailing, 3)
                button("play.fill", "들어 보기") { Listen.play(e.file, model.effectLevel) }
                button("trash", "효과음 빼기 (Delete)") { model.removeEffect(e.id) }
                Divider().frame(height: 16).padding(.horizontal, 6)
            }
        }
        .transition(.opacity).disabled(model.progress != nil).animation(still ? nil : .snappy(duration: 0.2), value: model.pickedEffect)
        .background {
            if let e, model.progress == nil {
                Group {
                    Button("") { model.removeEffect(e.id) }.keyboardShortcut(.delete, modifiers: [])
                    Button("") { model.pickedEffect = nil }.keyboardShortcut(.escape, modifiers: [])
                }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
    private func button(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 30, height: 24).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(help).accessibilityLabel(help)
    }
}

/// 소리 패널의 효과음 자리. 놓은 것이 있으면 크기 막대가 함께 나온다.
struct EffectRow: View {
    @ObservedObject var model: MovieModel
    let open: () -> Void
    @LocalState private var over = false
    var body: some View {
        VStack(spacing: 6) {
            if !model.effects.isEmpty {
                let v = model.effectLevel
                HStack(spacing: 6) {
                    Button { model.silenceEffects() } label: {
                        Image(systemName: v == 0 ? "bell.slash.fill" : "bell.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(v == 0 ? Color.secondary : .music).opacity(v == 0 ? 0.6 : 1)
                            .contentTransition(.symbolEffect(.replace)).frame(width: 34, height: 34).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(v == 0 ? "효과음 켜기" : "효과음 끄기").accessibilityLabel(v == 0 ? "효과음 켜기" : "효과음 끄기")
                    FillSlider(name: "효과음", value: Binding(get: { CGFloat(model.effectLevel) }, set: { model.setEffectLevel(Double($0)) }), range: 0...2, normal: 1,
                               text: { "\(Int(($0 * 100).rounded()))%" }, held: { $0 ? model.beginEdit() : model.endEdit() }, tint: .music)
                }
            }
            Button(action: open) {
                HStack(spacing: 7) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.musicText)
                    Text("효과음 추가").fontWeight(.semibold).foregroundStyle(Color.musicText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }.padding(.horizontal, 12).frame(height: 34).background(Color.music.opacity(over ? 0.24 : 0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        }
    }
}

/// 효과음 고르기. 누르면 들리고, +로 넣는다. 시간 줄로 끌어도 된다.
struct ChimePicker: View {
    @ObservedObject var model: MovieModel
    let back: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("소리로 돌아가기").accessibilityLabel("뒤로")
                Text("효과음").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Button { model.chooseEffect() } label: { Text("내 파일…").font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("내 소리 파일을 효과음으로 넣기")
            }
            ForEach(Chime.groups, id: \.name) { g in
                VStack(alignment: .leading, spacing: 5) {
                    Text(g.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 3)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) { ForEach(g.all) { ChimeChip(model: model, chime: $0) } }
                }
            }
            Text("누르면 들립니다. +를 누르면 재생선 자리에 들어가고, 시간 줄로 끌어다 놓아도 됩니다.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3)
        }
    }
}

/// 끌고 있는 동안 패널을 비켜 준다. 작은 창에서는 패널이 시간 줄을 가리기 때문이다. 놓으면 돌아온다.
@MainActor
enum Veil {
    static func hide(_ w: NSWindow, held: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }) {
        guard !w.ignoresMouseEvents else { return }
        w.ignoresMouseEvents = true
        fade(w, 0)
        Task {
            while held() { try? await Task.sleep(for: .milliseconds(40)) }
            w.ignoresMouseEvents = false
            fade(w, 1)
        }
    }
    private static func fade(_ w: NSWindow, _ a: CGFloat) { NSAnimationContext.runAnimationGroup { $0.duration = 0.16; w.animator().alphaValue = a } }
}

struct ChimeChip: View {
    @ObservedObject var model: MovieModel
    let chime: Chime
    @LocalState private var over = false
    @LocalState private var overAdd = false
    @LocalState private var beat = 0
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 0) {
            Text(chime.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85).padding(.leading, 9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Button { model.stopPlaying(); model.addEffect(chime) } label: {
                Image(systemName: "plus").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.musicText).frame(width: 24, height: 24)
                    .background(Color.music.opacity(overAdd ? 0.3 : 0), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { overAdd = $0 }.padding(.trailing, 3).help("재생선 자리에 넣기").accessibilityLabel("\(chime.name) 넣기")
        }
        .frame(height: 32).background(Color.primary.opacity(over ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        .keyframeAnimator(initialValue: 1.0, trigger: beat) { v, s in v.scaleEffect(still ? 1 : s) } keyframes: { _ in CubicKeyframe(0.95, duration: 0.07); SpringKeyframe(1, duration: 0.3, spring: .bouncy) }
        .onHover { over = $0 }.animation(.easeOut(duration: 0.1), value: over)
        .onTapGesture { beat += 1; model.stopPlaying(); Listen.play(chime.file, model.effectLevel == 0 ? 1 : model.effectLevel) }
        .onDrag {
            guard let u = try? chime.url() else { return NSItemProvider() }
            MusicDrop.carried = u
            if let w = NSApp.currentEvent?.window, w.parent != nil { Veil.hide(w) }
            return NSItemProvider(object: u as NSURL)
        } preview: {
            Text(chime.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28).background(Color.effect, in: Capsule())
        }
        .accessibilityElement(children: .combine).accessibilityLabel(chime.name).accessibilityHint("눌러서 듣기").accessibilityAddTraits(.isButton)
        .accessibilityAction { Listen.play(chime.file) }.accessibilityAction(named: "재생선 자리에 넣기") { model.addEffect(chime) }
    }
}
