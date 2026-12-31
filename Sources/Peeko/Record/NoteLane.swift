import AppKit
import SwiftUI

/// 설명 글의 줄. 끌어 옮기고, 끝을 당겨 길이를 바꾸고, 빈 곳을 누르면 새로 쓴다.
struct NoteLane: View {
    static let height: CGFloat = 26
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var held: (note: Note, part: MovieModel.Part)?
    @LocalState private var moved = false
    @LocalState private var hover: CGFloat?
    @LocalState private var stuck: Double?
    @Still private var still

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), per = ruler.per
            let x = { (t: Double) in ruler.x(model.reel.joined(t)) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if model.notes.isEmpty {
                    HStack(spacing: 4) { Image(systemName: "textformat").font(.system(size: 10.5, weight: .medium)); Text("여기를 눌러 글 넣기").font(.system(size: 11)) }.foregroundStyle(.secondary)
                        .frame(width: span, height: Self.height).offset(x: grip).opacity(hover == nil ? 1 : 0)
                }
                // 재생하는 동안 포인터가 줄 위에 있어도 여기만 다시 그린다.
                Own {
                    if held == nil, let h = hover, let t = time(h, ruler), let gap = model.noteGap(at: t) {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.note.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .background(Color.note.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.noteText))
                            .frame(width: CGFloat((gap.upperBound - gap.lowerBound) / per)).offset(x: ruler.x(gap.lowerBound)).allowsHitTesting(false).transition(.opacity)
                    }
                }
                let all = Crowd.split(model.notes.compactMap { n in model.joined(n).length < 0.3 ? nil : { ruler.cut(x($0.0), x($0.1)) }(model.held(n.start, n.end)).map { Crowd.Seat(item: n, x: $0.x, w: $0.w) } }) { $0.id == model.pickedNote || $0.id == held?.note.id }
                CrowdBars(all: all.bars, color: .note, name: L("설명 글"))
                ForEach(all.seats) { s in Own { block(s.item, s.w) }.offset(x: s.x).rides(model, { model.reel.joined(($0.0 + $0.1) / 2) }(model.held(s.item.start, s.item.end)), per).transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity)) }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                if case let .active(at) = p { hover = at.x; cursor(part(at.x, x)?.part) } else { hover = nil; NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, g.size.width) }.onEnded { finish($0, ruler) })
            .animation(still ? nil : .snappy(duration: 0.22), value: model.notes.map(\.id))
            .animation(still ? nil : .snappy(duration: 0.28), value: model.reel.clips.map { [$0.id.hashValue, $0.rate.hashValue] })
            .animation(.easeOut(duration: 0.12), value: hover == nil)
        }
        .frame(height: Self.height).disabled(model.progress != nil)
        .accessibilityAction(named: "재생 위치에 글 넣기") { model.insertNote() }
    }
    private func time(_ x: CGFloat, _ ruler: Ruler) -> Double? {
        let u = ruler.u(x), per = ruler.per
        if abs(u - model.reel.joined(model.time)) < 7 * per { return model.time }
        return u > model.reel.total + 6 * per ? nil : model.reel.source(max(0, u))
    }
    private func block(_ n: Note, _ w: CGFloat) -> some View {
        let on = n.id == model.pickedNote, now = model.litNote == n.id, words = n.text.replacingOccurrences(of: "\n", with: " "), step = model.steps[n.id]
        return RoundedRectangle(cornerRadius: 7).fill(Color.note.opacity(on || now ? 1 : 0.72))
            .overlay {
                HStack(spacing: 6) {
                    edge
                    if let step, w > 26 { Text("\(step)").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.note).frame(width: 15, height: 15).background(.white, in: Circle()) }
                    if w > (step == nil ? 40 : 62) { Text(words.isEmpty ? step == nil ? L("새 글") : L("설명 쓰기") : words).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.tail).opacity(words.isEmpty ? 0.7 : 1).frame(maxWidth: .infinity, alignment: .leading) } else { Spacer(minLength: 0) }
                    edge
                }.foregroundStyle(.white).padding(.horizontal, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(on ? 0.9 : 0), lineWidth: 2))
            .frame(width: max(8, w), height: Self.height)
            .animation(.easeOut(duration: 0.15), value: on || now)
            .contextMenu {
                Button("글 고치기") { model.write(n.id) }
                Button("복사") { model.pickNote(n.id); model.copyNote() }
                Divider()
                ForEach(Note.Style.allCases, id: \.self) { s in Button(s.name) { model.pickNote(n.id); model.setNote(s) } }
                Divider()
                Button("글 지우기", role: .destructive) { model.pickedNote = n.id; model.removeNote() }
            }
            .accessibilityElement().accessibilityLabel(step.map { "\($0)번 설명 \(words)" } ?? "설명 글 \(words)").accessibilityValue(String(format: L("%.1f초부터 %.1f초까지"), n.start, n.end))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickNote(n.id) }
            .accessibilityAction(named: "고치기") { model.write(n.id) }
            .accessibilityAction(named: "지우기") { model.pickedNote = n.id; model.removeNote() }
    }
    private var edge: some View { Capsule().fill(.white.opacity(0.6)).frame(width: 2, height: 11) }

    private func part(_ p: CGFloat, _ x: (Double) -> CGFloat) -> (note: Note, part: MovieModel.Part)? {
        for n in model.notes where model.joined(n).length >= 0.3 {
            let a = x(n.start), b = x(n.end), e = min(9, (b - a) / 4)
            if p >= a - 1, p <= b + 1 { return (n, p < a + e ? .start : p > b - e ? .end : .whole) }
        }
        return nil
    }
    private func cursor(_ p: MovieModel.Part?) {
        guard held == nil else { return }
        switch p { case .start, .end: NSCursor.resizeLeftRight.set(); case .whole: NSCursor.openHand.set(); case nil: NSCursor.pointingHand.set() }
    }
    private func change(_ v: DragGesture.Value, _ width: CGFloat) {
        let ruler = model.ruler(width), per = ruler.per, x = { (t: Double) in ruler.x(model.reel.joined(t)) }
        if held == nil, !moved {
            guard var hit = part(v.startLocation.x, x) else { return }
            // 쓰던 글이면 먼저 담는다. 비어서 사라졌으면 잡을 것이 없다.
            if model.writing != nil { model.finishWriting(); guard let n = model.notes.first(where: { $0.id == hit.note.id }) else { return }; hit.note = n }
            held = hit
            if model.pickedNote != hit.note.id { model.pickedNote = hit.note.id }
        }
        guard let d = held else { return }
        if !moved {
            guard abs(v.translation.width) > 3 else { return }
            moved = true; model.stopPlaying(); model.beginEdit(); model.anchor = model.time
            if d.part == .whole { NSCursor.closedHand.set() }
        }
        defer { model.pull(v.location.x, moved: v.translation.width, width) { change(v, width) } }
        var by = Double(v.translation.width + model.tow.slid) * per
        // 재생하던 자리, 자른 끝, 클릭한 때, 이웃한 글, 줌의 끝에 가까우면 붙는다.
        let j = model.joined(d.note), ends = d.part == .end ? [j.end] : d.part == .start ? [j.start] : [j.start, j.end]
        var marks = [model.reel.joined(model.anchor ?? model.time), model.trim.start, model.trim.end] + model.clicks.map { model.reel.joined($0.t) }
        for n in model.joinedNotes where n.id != d.note.id { marks += [n.start, n.end] }
        for z in model.joinedZooms { marks += [z.start, z.end] }
        var best: (gap: Double, mark: Double)?
        for e in ends { for m in marks { let gap = m - (e + by); if abs(gap) < 5 * per, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, m) } } }
        if let b = best { by += b.gap; if stuck != b.mark { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
        stuck = best?.mark; model.clutch(.note, best?.mark)
        model.drag(d.note, d.part, by: by)
        if let n = model.pickedWords, d.part != .whole { model.seek(d.part == .start ? n.start : n.end) }
    }
    private func finish(_ v: DragGesture.Value, _ ruler: Ruler) {
        model.letGo()
        if let d = held {
            if moved { model.endEdit() }
            model.pickNote(d.note.id)
        } else if abs(v.translation.width) < 4 {
            if model.writing != nil { model.finishWriting() }
            else if let t = time(v.startLocation.x, ruler), model.noteGap(at: t) != nil { model.insertNote(at: t) } else { model.pickedNote = nil }
        }
        held = nil; moved = false; stuck = nil; model.anchor = nil
        if model.pickedWords != nil { model.follow(.note) }
    }
}

struct NotePanel: View {
    let model: MovieModel
    var close: () -> Void = {}, needs: (CGFloat) -> Void = { _ in }
    @Still private var still
    var body: some View {
        SidePanel(title: L("글"), key: "", tabs: AnyView(tabs), close: close, needs: needs) { if model.captionTab, !model.captions.isEmpty, model.scribing == nil { CaptionMenu(model: model) } } content: {
            VStack(alignment: .leading, spacing: 10) {
                if model.captionTab { CaptionPanel(model: model).transition(.opacity) } else if let n = model.pickedWords { picked(n).transition(.opacity) } else { idle.transition(.opacity) }
            }.padding(.top, 4).font(.system(size: 12.5))
        }
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.pickedWords == nil).animation(still ? nil : .easeOut(duration: 0.16), value: model.captionTab)
    }
    private var tabs: some View {
        PanelTabs(name: L("글"), all: [false, true], value: model.captionTab, title: { $0 ? L("자막") : L("설명 글") }) { v in model.finishWriting(); model.pickedNote = nil; model.pickedCaption = nil; model.captionTab = v }
    }
    @ViewBuilder private func picked(_ n: Note) -> some View {
        HStack(spacing: 4) { ForEach(Note.Style.allCases, id: \.self) { card($0, on: n.style == $0) } }.padding(.horizontal, -3)
        PanelChoice(name: Note.sizes.contains(n.size) ? L("크기") : L("크기 \(Int((n.size * 100).rounded()))%"), all: Note.sizes, value: n.size, title: Note.name) { model.setNote(size: $0) }
        if n.style == .call {
            PanelRow(n.numbered ? model.steps[n.id].map { L("번호 붙이기  \($0)") } ?? L("번호 붙이기") : L("번호 붙이기"), help: PanelHelp(name: L("번호 붙이기"), text: L("나오는 차례대로 번호를 매깁니다. 순서가 바뀌면 저절로 다시 매깁니다."), popup: model.popup)) {
                PanelSwitch(name: L("번호 붙이기"), on: Binding(get: { n.numbered }, set: { v in model.changeNote { $0.step = v } }))
            }
            if model.nearClick != nil { PanelButton(title: L("클릭한 곳 가리키기"), symbol: "cursorarrow.click") { model.aimClick() } }
        } else {
            PanelRow(L("자리")) { SeatGrid(x: n.x, y: n.y) { x, y in model.changeNote { $0.x = x; $0.y = y } } }
        }
        PanelRow(L("키 넣기"), help: PanelHelp(name: L("키 넣기"), text: L("쓰던 자리에 기호를 넣습니다. 글에 ⌘C나 cmd+C처럼 적어도 자판 모양으로 바뀝니다."), popup: model.popup)) {
            VStack(spacing: 4) {
                keys(["⌘", "⇧", "⌥", "⌃", "⏎"]); keys(["←", "↑", "↓", "→", "⌫"])
                HStack(spacing: 4) {
                    KeyButton(name: "Space", wide: 66) { _ in model.typeKey("␣") }
                    KeyButton(name: "Esc", wide: 46) { _ in model.typeKey("⎋") }
                    KeyButton(name: "⇥", say: "Tab") { model.typeKey($0) }
                }
            }
        }
        PanelDelete(title: L("이 글 지우기")) { model.removeNote() }
    }
    private func keys(_ all: [String]) -> some View {
        HStack(spacing: 4) { ForEach(all, id: \.self) { KeyButton(name: $0, say: ["←": L("왼쪽 방향키"), "↑": L("위쪽 방향키"), "↓": L("아래쪽 방향키"), "→": L("오른쪽 방향키"), "⌫": L("지우기 키")][$0]) { k in model.typeKey(NoteRun.arrow(k)) } } }
    }
    @ViewBuilder private var idle: some View {
        PanelHint(model.notes.isEmpty ? L("영상 위에 짧은 설명을 얹습니다. 화면이 확대되어도 글은 그 자리에 있습니다.") : L("시간 줄의 글 칸을 누르면 모양을, 영상 위의 글을 누르면 내용을 고칠 수 있습니다."))
        PanelButton(title: L("재생선 자리에 글 넣기"), symbol: "plus", key: "T", main: true) { model.insertNote() }
        let n = model.stepGaps.count
        if n > 0 {
            PanelButton(title: L("클릭한 곳마다 번호 붙이기 (\(n)곳)"), symbol: "list.number") { model.numberClicks() }.help("클릭한 순서대로 번호가 붙습니다. Tab을 누르면 다음 번호로 넘어갑니다")
        }
    }
    /// 작은 화면에 그 모양을 놓아 보인다.
    private func card(_ s: Note.Style, on: Bool) -> some View {
        PictureTile(title: s.name, label: L("모양 \(s.name)"), on: on) { model.setNote(s) } picture: { _ in
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(white: s == .title ? 0.3 : 0.62)).frame(height: 44)
                .overlay(alignment: s == .title ? .center : .bottom) {
                    switch s {
                    case .pill: Text("글").font(.system(size: 9, weight: .semibold)).padding(.horizontal, 10).frame(height: 15).background(Color(white: 0.16), in: Capsule()).padding(.bottom, 7)
                    case .call:
                        VStack(spacing: 0) {
                            Text("글").font(.system(size: 9, weight: .semibold)).padding(.horizontal, 9).frame(height: 15).background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 5))
                            Path { p in p.move(to: CGPoint(x: 0, y: 0)); p.addQuadCurve(to: CGPoint(x: 5, y: 5), control: CGPoint(x: 3.5, y: 1)); p.addQuadCurve(to: CGPoint(x: 10, y: 0), control: CGPoint(x: 6.5, y: 1)) }.fill(Color(white: 0.16)).frame(width: 10, height: 5)
                        }.padding(.bottom, 10)
                    case .title: Text("글").font(.system(size: 18, weight: .bold))
                    case .sub: Text("글").font(.system(size: 9, weight: .semibold)).padding(.horizontal, 12).frame(height: 13).background(.black, in: RoundedRectangle(cornerRadius: 2)).padding(.bottom, 5)
                    }
                }.foregroundStyle(.white)
        }
    }
}

/// 작은 화면의 아홉 곳. 누르면 글이 그 자리에 맞춰진다.
private struct SeatGrid: View {
    let x: Double, y: Double, pick: (Double, Double) -> Void
    @LocalState private var over: Int?
    @Still private var still
    private static let spots: [Double] = [0, 0.5, 1], across = [L("왼쪽"), L("가운데"), L("오른쪽")], down = [L("위"), L("가운데"), L("아래")]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { c in
                        let on = x == Self.spots[c] && y == Self.spots[r], i = r * 3 + c
                        Button { pick(Self.spots[c], Self.spots[r]) } label: {
                            Capsule().fill(on ? Color.accentColor : .primary.opacity(over == i ? 0.55 : 0.22)).frame(width: on || over == i ? 18 : 6, height: 6)
                                .frame(width: 30, height: 19).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).onHover { if $0 { over = i } else if over == i { over = nil } }
                        .help(r == 1 && c == 1 ? "한가운데" : "\(Self.down[r]) \(Self.across[c])").accessibilityLabel("자리 \(Self.down[r]) \(Self.across[c])").accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .padding(3).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(still ? nil : .snappy(duration: 0.18), value: over).animation(still ? nil : .snappy(duration: 0.2), value: [x, y])
    }
}

/// 쓰던 자리에 단축키 기호를 넣는 자판.
private struct KeyButton: View {
    let name: String
    var wide: CGFloat = 26, say: String?
    let press: (String) -> Void
    @LocalState private var over = false
    var body: some View {
        Button { press(name) } label: {
            Text(name).font(.system(size: 12.5, weight: .medium)).frame(width: wide, height: 25)
                .background(.primary.opacity(over ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).help("쓰던 자리에 \(say ?? name) 넣기").accessibilityLabel("\(say ?? name) 넣기")
    }
}
