import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 시간 줄 아래의 음악. 잡아 끌어 시작을 옮기고, 끝을 당겨 줄인다. 물결의 높이가 들리는 크기다.
struct MusicLane: View {
    static let height: CGFloat = 34
    @ObservedObject var model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (tune: Tune, part: MovieModel.Hold, a: Double, b: Double)?
    @LocalState private var moved = false
    @LocalState private var over = false
    @LocalState private var snapped: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), per = model.duration / span, zero = grip + CGFloat(model.trim.start / per)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if let t = model.tune, let s = model.song, let score = model.score, model.incoming == nil || model.landing != nil {
                    let p = t.span(model.trim.length, s.seconds), x = zero + CGFloat(p.from / per), w = max(14, CGFloat((p.to - p.from) / per))
                    block(t, s, score, w).offset(x: x)
                        .transition(still ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                }
                if let name = model.incoming, model.landing == nil {
                    ghost(name, CGFloat(model.trim.length / per)).offset(x: zero).transition(.opacity)
                }
            }
            // 줄 전체를 잡을 수 있게 양 끝의 여백까지 넓힌다. 그러지 않으면 맨 끝이 눌리지 않는다.
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { let h = part(at.x, zero, per); over = h != nil; cursor(h?.part) } else { over = false; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, zero, per) }.onEnded { finish($0) })
            .overlay(alignment: .topLeading) {
                if let t = model.tune, let s = model.song, model.incoming == nil {
                    let p = t.span(model.trim.length, s.seconds)
                    bubble(t, p, max(14, CGFloat((p.to - p.from) / per)), zero + CGFloat(p.from / per), g.size.width)
                }
            }
            .animation(still ? nil : .snappy(duration: 0.22), value: model.tune?.id).animation(.easeOut(duration: 0.15), value: model.incoming)
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
        }
        .frame(height: Self.height).disabled(model.progress != nil)
    }

    private func block(_ t: Tune, _ s: Song, _ score: Score, _ w: CGFloat) -> some View {
        let on = t.id == model.pickedTune, tag = Self.tag(t.name, w)
        return HStack(spacing: 0) {
            if tag.icon {
                HStack(spacing: 5) {
                    Image(systemName: "music.note").font(.system(size: 11, weight: .semibold))
                    if tag.text > 0 { Text(t.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.tail).frame(width: tag.text, alignment: .leading) }
                }.foregroundStyle(.white).padding(.horizontal, 8).frame(height: Self.height).background(Color.musicTag)
            }
            MusicWave(wave: s.wave, seconds: s.seconds, score: score, level: t.level, skip: tag.width, width: w).equatable()
        }
        .frame(width: w, height: Self.height, alignment: .leading).background(Color.musicBlock).clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).fill(.white.opacity(over && !on ? 0.07 : 0)) }
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2) }
        .animation(.easeOut(duration: 0.12), value: on).animation(.easeOut(duration: 0.12), value: over)
        .contextMenu {
            Button("음악 바꾸기…") { model.chooseMusic() }
            Toggle("영상 끝까지 반복", isOn: Binding(get: { t.loops }, set: { v in model.changeTune { $0.loops = v; $0.end = nil } })).disabled(s.seconds < 1)
            if model.voice != nil { Toggle("말할 때 음악 작게", isOn: Binding(get: { t.ducks }, set: { v in model.changeTune { $0.ducks = v } })) }
            if s.seconds < Tune.effect { Button("효과음으로 쓰기") { model.useAsEffect(t) } }
            Divider()
            Button("음악 빼기", role: .destructive) { model.removeMusic() }
        }
        .accessibilityElement().accessibilityLabel("음악 \(t.name)").accessibilityValue("\(MovieModel.seconds(score.at - model.trim.start))부터 \(MovieModel.seconds(score.length)) 동안")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickedTune = t.id }
        .accessibilityAction(named: "빼기") { model.removeMusic() }
    }
    /// 놓기 전에 보여 주는 자리. 파일을 읽는 동안에도 남는다.
    private func ghost(_ name: String, _ w: CGFloat) -> some View {
        let tag = Self.tag(name, w)
        return HStack(spacing: 5) {
            Image(systemName: "music.note").font(.system(size: 11, weight: .semibold))
            if tag.text > 0 { Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(width: tag.text, alignment: .leading) }
        }.foregroundStyle(Color.music).padding(.horizontal, 8).frame(width: w, height: Self.height, alignment: .leading)
            .background(Color.music.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.music, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
            .allowsHitTesting(false).accessibilityLabel("넣을 음악 \(name)")
    }
    /// 이름표의 너비. 칸의 절반을 넘지 않고, 이름을 둘 자리가 없으면 음표만, 그것도 좁으면 비운다.
    static func tag(_ name: String, _ w: CGFloat) -> (icon: Bool, text: CGFloat, width: CGFloat, cut: Bool) {
        let own = ceil((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width) + 1, icon: CGFloat = 26
        guard w >= 40 else { return (false, 0, 0, true) }
        let room = min(130, w * 0.5 - icon - 5)
        guard room >= min(own, 34) else { return (true, 0, icon, true) }
        let text = min(own, room)
        return (true, text, icon + 5 + text, own > room)
    }

    /// 끄는 동안에는 때를, 이름이 잘렸으면 마우스를 올렸을 때 이름을 보여 준다.
    private func bubble(_ t: Tune, _ p: (from: Double, to: Double), _ w: CGFloat, _ x: CGFloat, _ all: CGFloat) -> some View {
        let drag = moved ? held : nil, name = drag == nil, end = drag?.part == .end
        let on = !name || over && held == nil && Self.tag(t.name, w).cut
        return Text(name ? "\(t.name) · \(MovieModel.whole(p.to - p.from))" : end ? (t.end == nil && t.loops ? "영상 끝까지" : "\(MovieModel.seconds(p.to))에 끝") : p.from < 0.05 ? "처음부터" : "\(MovieModel.seconds(p.from))부터")
            .font(.system(size: name ? 11.5 : 12, weight: name ? .medium : .semibold).monospacedDigit()).foregroundStyle(name ? Color.headText : .white).lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 10).frame(height: 24).background { Capsule().fill(name ? Color.head : .music).shadow(color: .black.opacity(0.3), radius: 3, y: 1) }
            .opacity(on ? 1 : 0).animation(.easeOut(duration: 0.12), value: on).allowsHitTesting(false).accessibilityHidden(true)
            .modifier(Hung(x: end ? x + w : x, center: !name, all: all, inset: grip))
    }
    /// 줄 위에 띄운다. 양 끝에서는 줄 밖으로 나가지 않는다.
    private struct Hung: ViewModifier {
        let x: CGFloat, center: Bool, all: CGFloat, inset: CGFloat
        func body(content: Content) -> some View {
            // 조건이 붙은 뷰 안에서는 맞춤 값이 밖으로 전해지지 않아, 줄 너비의 빈 자리를 두고 그 안에서 맞춘다.
            Color.clear.frame(width: all, height: 24).overlay(alignment: .leading) {
                content.fixedSize(horizontal: false, vertical: true).alignmentGuide(.leading) { d in -(center ? Perch.left(x, d.width, all) : max(inset, min(x, all - inset - d.width))) }
            }.offset(y: -28).allowsHitTesting(false)
        }
    }

    private func part(_ x: CGFloat, _ zero: CGFloat, _ per: Double) -> (tune: Tune, part: MovieModel.Hold, a: Double, b: Double)? {
        guard model.incoming == nil || model.landing != nil, let t = model.tune, let s = model.song else { return nil }
        let p = t.span(model.trim.length, s.seconds), l = zero + CGFloat(p.from / per), r = max(l + 14, zero + CGFloat(p.to / per)), e = min(9, (r - l) / 4)
        guard x >= l - 3, x <= r + 3 else { return nil }
        return (t, x < l + e ? .start : x > r - e ? .end : .whole, p.from, p.to)
    }
    private func cursor(_ p: MovieModel.Hold?) {
        guard held == nil else { return }
        switch p { case .start, .end: NSCursor.resizeLeftRight.set(); case .whole: NSCursor.openHand.set(); case nil: NSCursor.arrow.set() }
    }
    private func change(_ v: DragGesture.Value, _ zero: CGFloat, _ per: Double) {
        if held == nil, !moved {
            guard let h = part(v.startLocation.x, zero, per) else { return }
            held = h; model.pickedTune = h.tune.id
        }
        guard let h = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit()
            if h.part == .whole { NSCursor.closedHand.set() }
        }
        var by = Double(v.translation.width) * per
        // 처음과 끝, 재생선, 자른 자리에 가까우면 붙는다.
        let edge = h.part == .end ? h.b : h.a, reel = model.reel, marks = [0, model.trim.length, model.spot] + reel.clips.dropFirst().map { reel.joined($0.start) - model.trim.start }
        let hit = marks.min { abs($0 - edge - by) < abs($1 - edge - by) }.flatMap { abs($0 - edge - by) < 5 * per ? $0 : nil }
        if let hit { by = hit - edge; if snapped != hit { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        snapped = hit
        model.dragMusic(h.part, h.tune, a: h.a, b: h.b, by: by)
    }
    private func finish(_ v: DragGesture.Value) {
        if held != nil { if moved { model.endEdit() } } else if abs(v.translation.width) < 4 { model.pickedTune = nil }
        held = nil; moved = false; snapped = nil; NSCursor.arrow.set()
    }
}

/// 소리 물결. 재생하는 동안 다시 그리지 않도록 바뀔 때만 그린다.
struct MusicWave: View, Equatable {
    let wave: [Float], seconds: Double, score: Score, level: Double, skip: CGFloat, width: CGFloat
    nonisolated static func == (a: Self, b: Self) -> Bool { a.score == b.score && a.level == b.level && a.skip == b.skip && a.width == b.width && a.seconds == b.seconds && a.wave.count == b.wave.count }
    static let step: CGFloat = 3.5
    /// 그 자리의 막대 높이(0~1).
    func bar(_ x: CGFloat) -> Double {
        let per = score.length / Double(max(1, width)), a = Double(x) * per, n = wave.count
        guard n > 0, seconds > 0 else { return 0 }
        let from = Int(a.truncatingRemainder(dividingBy: seconds) / Song.tick), count = max(1, min(n, Int(Double(Self.step) * per / Song.tick)))
        var top: Float = 0
        for i in 0..<count { top = max(top, wave[(from + i) % n]) }
        return Double(top) * score.volume(score.at + a) * (min(2, level) / 2).squareRoot()
    }
    var body: some View {
        Canvas { c, size in
            var p = Path()
            for x in stride(from: skip + 3, to: width - 2, by: Self.step) {
                let h = max(1.5, CGFloat(bar(x)) * (size.height - 6))
                p.addRoundedRect(in: CGRect(x: x - skip, y: (size.height - h) / 2, width: 2, height: h), cornerSize: CGSize(width: 1, height: 1))
            }
            c.fill(p, with: .color(.white.opacity(0.66)))
            // 되풀이하는 이음매.
            let per = score.length / Double(max(1, width))
            var t = seconds
            while t < score.length - 0.05, seconds / per > 6 { let x = CGFloat(t / per); if x > skip { c.fill(Path(CGRect(x: x - skip - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(.black.opacity(0.55))) }; t += seconds }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 고른 음악의 길이와 빼기.
struct MusicControls: View {
    @ObservedObject var model: MovieModel
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 2) {
            if let t = model.tune, t.id == model.pickedTune, let s = model.score {
                Text("음악 \(MovieModel.whole(s.length))").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize().padding(.trailing, 3)
                Button { model.removeMusic() } label: { Image(systemName: "trash").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("음악 빼기 (Delete)").accessibilityLabel("음악 빼기")
                Divider().frame(height: 16).padding(.horizontal, 6)
            }
        }
        .transition(.opacity).disabled(model.progress != nil).animation(still ? nil : .snappy(duration: 0.2), value: model.pickedTune)
        .background {
            if model.tune != nil, model.tune?.id == model.pickedTune, model.progress == nil {
                Group {
                    Button("") { model.removeMusic() }.keyboardShortcut(.delete, modifiers: [])
                    Button("") { model.pickedTune = nil }.keyboardShortcut(.escape, modifiers: [])
                }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}

/// 소리 패널의 음악 자리. 넣기 전에는 추가 단추, 넣은 뒤에는 크기 막대다.
struct MusicRow: View {
    @ObservedObject var model: MovieModel
    @LocalState private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 6) {
            if let t = model.tune {
                HStack(spacing: 6) {
                    Button { model.silenceMusic() } label: {
                        Image(systemName: "music.note").font(.system(size: 14, weight: .semibold)).foregroundStyle(t.level == 0 ? Color.secondary : .music).opacity(t.level == 0 ? 0.6 : 1).frame(width: 34, height: 34).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(t.level == 0 ? "음악 켜기" : "음악 끄기").accessibilityLabel(t.level == 0 ? "음악 켜기" : "음악 끄기")
                    FillSlider(name: "음악", value: Binding(get: { CGFloat(model.tune?.level ?? 0) }, set: { model.setMusicLevel(Double($0)) }), range: 0...2, normal: 1,
                               text: { "\(Int(($0 * 100).rounded()))%" }, held: { $0 ? model.beginEdit() : model.endEdit() }, tint: .music)
                }
                if model.voice != nil {
                    Toggle(isOn: Binding(get: { t.ducks }, set: { v in model.changeTune { $0.ducks = v } })) { Text("말할 때 음악 작게").frame(maxWidth: .infinity, alignment: .leading) }
                        .toggleStyle(.switch).controlSize(.small).tint(.music).padding(.leading, 52).padding(.trailing, 6).frame(height: 28).help("마이크에 말소리가 있는 동안 음악을 줄입니다")
                }
            } else {
                Button { model.chooseMusic() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("음악 추가…").fontWeight(.semibold)
                            Text("파일을 창에 끌어다 놓아도 됩니다").font(.system(size: 11)).foregroundStyle(Color.secondary)
                        }
                        Spacer(minLength: 0)
                    }.foregroundStyle(Color.musicText).padding(.horizontal, 12).padding(.vertical, 8).background(Color.music.opacity(over ? 0.24 : 0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(Press()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
            }
        }
    }
    private struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.97 : 1).opacity(c.isPressed ? 0.7 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed) } }
}

extension MovieModel {
    func chooseMusic() {
        guard progress == nil else { return }
        popup.close(); stopPlaying()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]; p.message = "영상에 넣을 음악을 고르세요"; p.prompt = "넣기"
        if p.runModal() == .OK, let u = p.url { addMusic(u) }
    }
}

/// 창 어디에나 음악 파일을 끌어다 놓을 수 있다.
struct MusicDrop: DropDelegate {
    let model: MovieModel
    /// 끌고 있는 음악 파일. 놓기 전에도 이름을 알 수 있게 끌기 보관함에서 읽는다.
    /// 점검할 때는 따로 둔 보관함을 쓴다.
    @MainActor static var board = NSPasteboard(name: .drag)
    @MainActor static var file: URL? {
        if let all = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !all.isEmpty { return all.first(where: MusicStore.canAdd) }
        // 패널에서 끌어 온 효과음은 놓을 때까지 주소가 비어 있을 수 있다.
        return board.types?.contains(.fileURL) == true ? carried : nil
    }
    /// 패널에서 마지막으로 끌기 시작한 효과음.
    @MainActor static var carried: URL?
    func validateDrop(info: DropInfo) -> Bool { MainActor.assumeIsolated { model.progress == nil && Self.file != nil } }
    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            guard let f = Self.file else { return }
            model.pulling = true; model.incoming = Chime.of(f)?.name ?? MovieModel.title(f)
            model.landing = Song.isShort(f) ? .init(at: spot(info), length: Self.length(f)) : nil
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        MainActor.assumeIsolated { if model.landing != nil { let u = spot(info); if model.landing?.at != u { model.landing?.at = u } } }
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) { MainActor.assumeIsolated { model.pulling = false; model.incoming = nil; model.landing = nil } }
    @MainActor private static func length(_ f: URL) -> Double { (try? AVAudioFile(forReading: f)).map { Double($0.length) / max(1, $0.fileFormat.sampleRate) } ?? 0.5 }
    /// 시간 줄 가까이에서는 가리킨 때에, 영상 위에서는 재생선 자리에 놓인다.
    @MainActor private func spot(_ info: DropInfo) -> Double {
        let r = model.strip, grip = MovieTimeline.grip, t = model.trim
        guard r.width > grip * 2, info.location.y > r.minY - Perch.room, info.location.x > r.minX - 8, info.location.x < r.maxX + 8 else { return model.reel.joined(model.time) }
        let per = model.duration / Double(r.width - grip * 2), u = Double(info.location.x - r.minX - grip) * per
        return min(max(t.start, t.end - 0.1), max(t.start, model.snapped(u, 5 * per)))
    }
    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            model.pulling = false
            let at = model.landing?.at
            model.landing = nil
            guard let f = Self.file else { model.incoming = nil; return false }
            if at != nil { model.incoming = nil }
            model.addSound(f, at: at); return true
        }
    }
}
