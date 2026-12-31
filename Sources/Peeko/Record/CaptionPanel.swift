import AppKit
import SwiftUI

/// 글 패널의 '자막'. 말소리로 만들고, 줄을 고치고, 모양을 고른다.
struct CaptionPanel: View {
    let model: MovieModel
    @Still private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let w = model.scribing { working(w).transition(.opacity) }
            else if model.captions.isEmpty { empty.transition(.opacity) }
            else { lines; PanelRule(); styles; PanelRule(); burn }
        }
        .animation(still ? nil : .easeOut(duration: 0.16), value: model.scribing == nil).animation(still ? nil : .easeOut(duration: 0.16), value: model.captions.isEmpty)
    }

    // MARK: 만들기

    @ViewBuilder private var empty: some View {
        if model.captionSources.isEmpty {
            PanelHint(model.hasSound ? L("영상의 소리가 꺼져 있습니다. 소리를 켜거나 목소리를 입히면 자막을 만들 수 있습니다.") : L("이 영상에는 소리가 없습니다. 목소리를 입히면 그 말로 자막을 만들 수 있습니다."))
            PanelButton(title: L("목소리 입히기"), symbol: "mic.fill", key: "V", main: true) { model.record() }
        } else {
            PanelHint(L("영상 속 말을 받아 적어 때에 맞춰 보여 줍니다. 소리는 이 Mac 밖으로 나가지 않습니다."))
            PanelButton(title: L("말소리로 자막 만들기"), symbol: "captions.bubble", main: true) { model.makeCaptions() }
            PanelRow(L("말하는 언어")) { TonguePicker(model: model).labelsHidden().fixedSize().controlSize(.small) }
            if model.sounds.count > 1 { PanelRow(L("받아 적을 소리")) { TrackPicker(model: model).labelsHidden().fixedSize().controlSize(.small) } }
        }
    }
    @ViewBuilder private func working(_ w: Writing) -> some View {
        HStack(spacing: 10) {
            Text(w.waiting ? "macOS가 받아쓰기 자료를 받는 중" : "받아 적는 중").fontWeight(.semibold)
            Spacer(minLength: 0)
            if !w.waiting { Text("\(Int(w.done * 100))%").monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText()) }
            Button("취소") { model.stopScribing() }.buttonStyle(.plain).foregroundStyle(Color.linkText)
        }
        if w.waiting { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: min(1, w.done)).animation(.linear(duration: 0.2), value: w.done) }
        if w.waiting { PanelHint(L("고른 언어를 처음 쓸 때 한 번만 받습니다.")) }
        VStack(alignment: .leading, spacing: 8) { ForEach(Array(w.lines.enumerated()), id: \.offset) { i, l in Text(l).lineLimit(1).opacity(i + 1 == w.lines.count ? 1 : 0.55).frame(height: 22) } }
    }

    // MARK: 줄

    private var lines: some View {
        let all = model.shownCaptions, doubts = model.doubts
        return VStack(alignment: .leading, spacing: 6) {
            if doubts > 0 {
                Button { model.nextDoubt() } label: {
                    HStack(spacing: 5) { Text("확인할 곳 \(doubts)"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }.font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.doubt).padding(.horizontal, 10).frame(height: 23).background(Color.doubt.opacity(0.16), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).help("잘 못 들은 말로 가기").transition(.opacity)
            }
            if all.isEmpty { PanelHint(L("보이는 자막이 없습니다. 말이 든 장면을 되살리면 다시 나옵니다.")) } else { list(all) }
            if !model.unheard.isEmpty { PanelButton(title: L("새로 녹음한 말도 받아 적기"), symbol: "waveform.badge.plus", main: true) { model.makeCaptions(model.unheard) } }
        }.animation(still ? nil : .easeOut(duration: 0.15), value: doubts)
    }
    private func list(_ all: [Caption.Shown]) -> some View {
        // 줄과 함께 여기서 읽는다. 목록 안에서 따로 읽으면 안쪽만 먼저 그려져, 새로 고치는 줄에 예전 글이 들어간다.
        let now = Now(picked: model.pickedCaption, typed: model.typedCaption, asked: model.askedWord)
        return ScrollViewReader { reader in
            Group {
                // 줄이 많으면 안에서 따로 굴려, 모양을 고르는 곳이 늘 가까이 있게 한다.
                if all.count > 7 { ScrollView { LazyVStack(alignment: .leading, spacing: 1) { rows(all, now) }.padding(.horizontal, 10) }.frame(height: 246) }
                else { VStack(alignment: .leading, spacing: 1) { rows(all, now) }.padding(.horizontal, 10) }
            }
            // 고른 줄의 바탕이 패널 가장자리까지 조금 더 나간다. 시각은 다른 줄의 이름과 왼쪽이 맞는다.
            .padding(.horizontal, -18)
            .background { Own { Color.clear.onChange(of: model.litCaption) { _, id in if let id, all.count > 7, model.typedCaption == nil { withAnimation(still ? nil : .easeOut(duration: 0.25)) { reader.scrollTo(id, anchor: .center) } } } } }
            .onAppear { if let id = model.pickedCaption ?? model.caption(at: model.reel.joined(model.time))?.id, all.count > 7 { reader.scrollTo(id, anchor: .center) } }
        }
    }
    private struct Now { var picked: Caption.Key?, typed: Caption.Key?, asked: MovieModel.Ask? }
    private func rows(_ all: [Caption.Shown], _ now: Now) -> some View {
        ForEach(all) { s in CaptionRow(model: model, line: s, picked: s.id == now.picked, typed: s.id == now.typed, asked: now.asked.flatMap { $0.line == s.id ? $0.index : nil }).id(s.id) }
    }

    // MARK: 모양

    private var styles: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) { ForEach(CaptionLook.Style.allCases, id: \.self) { StyleCard(style: $0, tint: model.captionLook.tint, on: model.captionLook.style == $0, look: { model.glance($0) }) { s in model.changeCaptions { $0.style = s } } } }.padding(.horizontal, -3)
            if model.captionLook.style == .spot {
                PanelRow(L("짚는 색")) {
                    HStack(spacing: 2) {
                        ForEach(CaptionLook.tints.indices, id: \.self) { i in
                            let on = model.captionLook.tint == i
                            Button { model.changeCaptions { $0.tint = i } } label: {
                                Circle().fill(CaptionLook.color(i)).frame(width: 16, height: 16).overlay(Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 1))
                                    .padding(3).overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0)).frame(width: 25, height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(CaptionLook.tints[i].name).accessibilityLabel("짚는 색 \(CaptionLook.tints[i].name)").accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }.padding(.trailing, -1)
                }.transition(.opacity)
            }
            PanelChoice(name: L("크기"), all: Note.sizes, value: model.captionLook.size, title: Note.name) { v in model.changeCaptions { $0.size = v } }
            PanelChoice(name: L("자리"), all: [0, 0.5, 1], value: model.captionLook.y, title: { $0 == 1 ? L("아래") : $0 == 0 ? L("위") : L("가운데") }) { v in model.changeCaptions { $0.y = v } }
        }.animation(still ? nil : .snappy(duration: 0.2), value: model.captionLook.style).disabled(!model.captionLook.burn).opacity(model.captionLook.burn ? 1 : 0.45)
    }
    private var burn: some View {
        PanelRow(L("영상에 새기기"), note: model.captionLook.burn ? nil : L("영상에는 보이지 않습니다"), help: PanelHelp(name: L("영상에 새기기"), text: L("자막을 화면의 일부로 저장합니다. 유튜브처럼 자막을 켜고 끄는 곳에 올릴 때는 끄고, ⋯ 메뉴에서 자막 파일을 따로 저장하세요."), popup: model.popup)) {
            PanelSwitch(name: L("영상에 새기기"), on: Binding(get: { model.captionLook.burn }, set: { v in model.changeCaptions { $0.burn = v } }))
        }
    }
}

private struct TonguePicker: View {
    let model: MovieModel
    var body: some View { Picker("말하는 언어", selection: Binding(get: { model.tongue }, set: { model.tongue = $0 })) { ForEach(Dictation.tongues, id: \.id) { Text($0.name).tag($0.id) } } }
}
private struct TrackPicker: View {
    let model: MovieModel
    var body: some View { Picker("받아 적을 소리", selection: Binding(get: { model.captionTrack ?? 0 }, set: { model.askedTrack = $0 })) { ForEach(model.sounds.indices, id: \.self) { Text(model.sounds[$0]).tag($0) } } }
}

/// 자막에서 가끔 쓰는 일. 줄을 고치고 모양을 고르는 자리를 비워 두려고 머리의 메뉴에 모은다.
struct CaptionMenu: View {
    let model: MovieModel
    @LocalState private var over = false
    var body: some View {
        Menu {
            Button("자막 파일(SRT) 저장", systemImage: "square.and.arrow.down") { model.saveSRT() }.disabled(model.shownCaptions.isEmpty)
            Divider()
            TonguePicker(model: model)
            if model.sounds.count > 1 { TrackPicker(model: model) }
            Button("처음부터 다시 받아 적기", systemImage: "arrow.clockwise") { model.makeCaptions() }.disabled(model.captionSources.isEmpty)
            Divider()
            Button("자막 모두 지우기", systemImage: "trash", role: .destructive) { model.removeCaptions() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary).frame(width: 28, height: 24).background(.primary.opacity(over ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().onHover { over = $0 }.help("자막 파일 저장, 언어, 다시 받아 적기").accessibilityLabel("자막 더 보기")
    }
}

extension Color { static let doubt = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0.78, blue: 0.3, alpha: 1) : NSColor(srgbRed: 0.64, green: 0.42, blue: 0, alpha: 1) }) }
extension CaptionLook { static func color(_ i: Int) -> Color { let c = tints[i].rgb; return Color(red: c.0, green: c.1, blue: c.2) } }

/// 작은 화면에서 그 모양이 움직이는 것을 보여 준다. 가리키거나 골랐을 때만 움직인다.
private struct StyleCard: View {
    let style: CaptionLook.Style, tint: Int, on: Bool, look: (CaptionLook.Style?) -> Void, pick: (CaptionLook.Style) -> Void
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        PictureTile(title: style.name, label: L("모양 \(style.name)"), on: on) { pick(style) } picture: { _ in
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(white: 0.62)).frame(height: 44).overlay {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !over || still || style == .plain)) { t in
                    sample(over && !still ? Int(t.date.timeIntervalSinceReferenceDate / 0.5) % 3 : 1)
                }
            }
        }
        .onHover { over = $0; look($0 ? style : nil) }.onDisappear { if over { look(nil) } }.help(style == .plain ? "글자만 보입니다" : style == .flow ? "말한 낱말부터 또렷해집니다" : "말하는 낱말을 색으로 짚습니다")
    }
    private func sample(_ n: Int) -> some View {
        HStack(spacing: style == .spot ? 0 : 2.5) {
            ForEach(Array([L("말한"), L("대로"), L("글이")].enumerated()), id: \.offset) { i, w in
                let hit = style == .spot && i == n
                Text(w).font(.system(size: 8, weight: .semibold)).foregroundStyle(hit && CaptionLook.tints[tint].dark ? .black : .white).opacity(style == .flow && i > n ? 0.42 : 1)
                    .padding(.horizontal, style == .spot ? 2 : 0).frame(height: 12).background(CaptionLook.color(tint).opacity(hit ? 1 : 0), in: RoundedRectangle(cornerRadius: 3.5))
            }
        }.padding(.horizontal, style == .spot ? 2.5 : 4.5).frame(height: 17).background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 6)).fixedSize()
    }
}

/// 자막 한 줄. 누르면 그 자리에서 고친다.
private struct CaptionRow: View {
    let model: MovieModel
    let line: Caption.Shown, picked: Bool, typed: Bool, asked: Int?
    @LocalState private var over = false
    private var now: Bool { model.litCaption == line.id }
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { model.pickCaption(line.id) } label: { Text(Self.clock(line.start - model.trim.start)).font(.system(size: 11).monospacedDigit()).foregroundStyle(now ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).frame(width: 34, alignment: .leading).frame(height: 19).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("이 줄로 가기")
            if typed {
                VStack(alignment: .leading, spacing: 3) {
                    LineBox(model: model, line: line.id, text: line.text)
                    // 고치는 줄에서만, 고치는 법을 알린다.
                    HStack(spacing: 10) { Text("⏎ 나누기"); Text("맨 앞에서 ⌫ 합치기") }.font(.system(size: 10.5)).foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            else {
                WordFlow(space: 3.6) {
                    ForEach(line.words, id: \.index) { w in word(w) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).onTapGesture { model.typeCaption(line.id) }.onHover { $0 ? NSCursor.iBeam.set() : NSCursor.arrow.set() }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.primary.opacity(typed ? 0.04 : now ? 0.11 : over ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: typed ? 2 : 1.5).opacity(picked || typed ? 1 : 0))
        .onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: now).animation(.easeOut(duration: 0.12), value: over)
        .contextMenu {
            Button("고치기") { model.typeCaption(line.id) }
            Button("이 줄 지우기", role: .destructive) { model.pickedCaption = line.id; model.removeCaption() }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("자막 \(line.text)")
    }
    @ViewBuilder private func word(_ w: Caption.Shown.Spot) -> some View {
        let t = Text(w.word.text).font(.system(size: 12.5)).frame(height: 19).layoutValue(key: WordFlow.Tight.self, value: w.word.tight)
        if w.word.doubt {
            Button { model.askedWord = .init(line: line.id, index: w.index) } label: {
                t.overlay(alignment: .bottom) { Line().stroke(Color.doubt, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [0.1, 3.2])).frame(height: 1.6) }.contentShape(Rectangle())
            }.buttonStyle(.plain).layoutValue(key: WordFlow.Tight.self, value: w.word.tight).help("잘 못 들은 말입니다").accessibilityLabel("확인할 말 \(w.word.text)")
                .popover(isPresented: Binding(get: { asked == w.index }, set: { if !$0, model.askedWord == .init(line: line.id, index: w.index) { model.askedWord = nil } }), arrowEdge: .bottom) { AskCard(model: model, line: line, spot: w) }
        } else { t }
    }
    static func clock(_ s: Double) -> String { let n = Int(max(0, s)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }
    private struct Line: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 0, y: r.midY)); $0.addLine(to: CGPoint(x: r.width, y: r.midY)) } } }
}

/// 잘 못 들은 말을 고르는 카드.
private struct AskCard: View {
    let model: MovieModel
    let line: Caption.Shown, spot: Caption.Shown.Spot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("이 말이 맞나요?").font(.system(size: 11.5)).foregroundStyle(.secondary)
            WordFlow(space: 6) { choice(spot.word.text, nil); ForEach(spot.word.others, id: \.self) { choice($0, $0) } }
            HStack {
                Button { model.hearWord(spot) } label: { Label("다시 듣기", systemImage: "play.fill") }
                Spacer(minLength: 24)
                Button("직접 쓰기") { model.askedWord = nil; model.typeCaption(line.id, caret: caret) }.foregroundStyle(.secondary)
            }.buttonStyle(.plain).font(.system(size: 12))
        }.padding(12).frame(minWidth: 200)
    }
    /// 그 낱말의 바로 뒤.
    private var caret: Int { (Caption.text(line.words.prefix { $0.index <= spot.index }.map(\.word)) as NSString).length }
    private func choice(_ s: String, _ to: String?) -> some View {
        Button { model.askedWord = nil; model.settleWord(line, spot.index, to) } label: { Text(s).fontWeight(.semibold).foregroundStyle(to == nil ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).padding(.horizontal, 14).frame(height: 28).background(to == nil ? AnyShapeStyle(Color.note) : AnyShapeStyle(.primary.opacity(0.1)), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle()) }
            .buttonStyle(.plain).font(.system(size: 12.5)).help(to == nil ? "이대로 두기" : "이 말로 바꾸기")
    }
}

/// 낱말을 줄에 맞춰 흘려 놓는다.
struct WordFlow: SwiftUI.Layout {
    struct Tight: LayoutValueKey { static let defaultValue = false }
    var space: CGFloat
    private func place(_ all: Subviews, _ width: CGFloat) -> (at: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, wide: CGFloat = 0, at: [CGPoint] = []
        for v in all {
            let s = v.sizeThatFits(.unspecified), gap = x == 0 || v[Tight.self] ? 0 : space
            if x > 0, x + gap + s.width > width + 0.5 { x = 0; y += row; row = 0 } else { x += gap }
            at.append(CGPoint(x: x, y: y)); x += s.width; row = max(row, s.height); wide = max(wide, x)
        }
        return (at, CGSize(width: wide, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(subviews, b.width).at) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: ProposedViewSize(width: min(b.width, v.sizeThatFits(.unspecified).width), height: nil)) }
    }
}

/// 줄 안에서 고치는 글상자.
private struct LineBox: NSViewRepresentable {
    let model: MovieModel, line: Caption.Key, text: String
    func makeNSView(context: Context) -> LinePen {
        let p = LinePen(frame: .zero); p.model = model; p.line = line
        if let old = model.linePen, old.line == line, old.writing {
            // 줄 수가 바뀌어 목록의 틀이 달라지면 같은 줄의 글상자를 새로 만든다. 쓰던 글과 커서를 이어받는다.
            p.string = old.string; p.setSelectedRange(old.selectedRange())
        } else {
            p.string = text
            let n = (text as NSString).length; p.setSelectedRange(NSRange(location: min(n, model.captionCaret ?? n), length: 0))
        }
        model.linePen = p
        return p
    }
    func updateNSView(_ v: LinePen, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView v: LinePen, context: Context) -> CGSize? { let w = p.width.map { $0.isFinite ? $0 : 180 } ?? 180; return CGSize(width: w, height: v.tall(w)) }
    static func dismantleNSView(_ v: LinePen, coordinator: ()) { v.leave() }
}

final class LinePen: NSTextView {
    weak var model: MovieModel?
    var line: Caption.Key?
    /// 이 줄을 지금 고치고 있는 글상자인지. 다른 글상자가 이어받으면 치워질 때 고치기를 끝내지 않는다.
    var writing: Bool { !over && (model?.linePen == nil || model?.linePen === self) }
    private var held: NSTextStorage?, over = false
    override convenience init(frame: CGRect) {
        let store = NSTextStorage(), manager = NSLayoutManager(), box = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        store.addLayoutManager(manager); manager.addTextContainer(box); self.init(frame: frame, textContainer: box); held = store
        box.lineFragmentPadding = 0; box.widthTracksTextView = true; textContainerInset = CGSize(width: 0, height: 1)
        isRichText = false; importsGraphics = false; drawsBackground = false; allowsUndo = true; isVerticallyResizable = false; isHorizontallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false; isContinuousSpellCheckingEnabled = false
        let p = NSMutableParagraphStyle(); p.minimumLineHeight = 17; p.maximumLineHeight = 17; p.lineBreakStrategy = .hangulWordPriority
        font = .systemFont(ofSize: 12.5); textColor = .labelColor; defaultParagraphStyle = p; typingAttributes = [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        setAccessibilityLabel(L("자막 고치기"))
    }
    func tall(_ w: CGFloat) -> CGFloat {
        guard let m = layoutManager, let c = textContainer else { return 19 }
        if c.size.width != w { c.size.width = w }
        m.ensureLayout(for: c); return max(19, ceil(m.usedRect(for: c).height) + 2)
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let w = window { DispatchQueue.main.async { [weak self] in guard let self, self.window != nil else { return }; w.makeFirstResponder(self) } } }
    override func didChangeText() { super.didChangeText(); invalidateIntrinsicContentSize() }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    /// 밖을 누르면 쓰던 글을 담는다.
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { leave() }; return ok }
    func leave() { finish { $0.endTyping($1) } }
    private func finish(_ run: (MovieModel, String) -> Void) {
        guard writing, let model else { return }
        over = true; if hasMarkedText() { unmarkText() }
        run(model, string)
    }
    override func doCommand(by s: Selector) {
        switch s {
        case #selector(insertNewline(_:)): let c = selectedRange().location; finish { $0.splitCaption($1, at: c) }
        case #selector(insertTab(_:)): finish { $0.nextCaption(1, $1) }
        case #selector(insertBacktab(_:)): finish { $0.nextCaption(-1, $1) }
        case #selector(cancelOperation(_:)): leave()
        case #selector(deleteBackward(_:)) where selectedRange() == NSRange(location: 0, length: 0):
            if let m = model, let k = m.typedCaption, m.shownCaptions.first?.id != k { finish { $0.joinCaption($1); if $0.typedCaption == k { self.over = false } } }
        default: super.doCommand(by: s)
        }
    }
    func take(_ e: NSEvent) -> Bool { typed(e) { self.leave() } }
}

/// 자막의 줄. 말한 때에 놓여 있어 옮기지는 않고, 누르면 그 줄로 간다.
struct CaptionLane: View {
    static let height: CGFloat = 26
    let model: MovieModel
    let grip: CGFloat
    @LocalState private var over: Caption.Key?
    @Still private var still
    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - grip * 2), ruler = model.ruler(g.size.width), t = model.trim
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06)).frame(width: span).offset(x: grip)
                if let w = model.scribing, model.captions.isEmpty {
                    RoundedRectangle(cornerRadius: 7).fill(Color.note.opacity(0.35)).frame(width: max(8, span * min(1, w.done))).offset(x: grip).animation(.linear(duration: 0.2), value: w.done)
                    Text(w.waiting ? "받아쓰기 준비 중" : "받아 적는 중").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: span, height: Self.height).offset(x: grip)
                }
                let faint = { (s: Caption.Shown) in s.end <= t.start + 0.02 || s.start >= t.end - 0.02 }, clear = model.captionLook.burn ? 1 : 0.55
                let all = Crowd.split(model.shownCaptions.compactMap { s in
                    let a = ruler.x(s.start), b = max(a + 3, ruler.x(s.end) - 1.5)
                    return ruler.cut(a, b).map { Crowd.Seat(item: s, x: $0.x, w: $0.w, faint: faint(s)) }
                }) { $0.id == model.pickedCaption || $0.id == over }
                CrowdBars(all: all.bars, color: .note.opacity(0.78), name: L("자막")).opacity(clear)
                ForEach(all.seats) { s in
                    CaptionChip(line: s.item, width: max(3, s.w), on: s.id == model.pickedCaption, over: over == s.id, model: model).equatable().offset(x: s.x).rides(model, (s.item.start + s.item.end) / 2, ruler.per).opacity(s.faint ? 0.35 : clear)
                }
            }
            .frame(width: g.size.width, height: Self.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in if case let .active(at) = p, let s = hit(at.x, ruler) { over = s.id; NSCursor.pointingHand.set() } else { over = nil; NSCursor.arrow.set() } }
            .onTapGesture(count: 1, coordinateSpace: .local) { p in
                if model.writing != nil { model.finishWriting() }
                if let s = hit(p.x, ruler) { model.pickCaption(s.id); model.captionTab = true; model.follow(.note) } else { model.pickedCaption = nil; model.seek(model.reel.source(min(model.trim.end, max(model.trim.start, ruler.u(p.x))))) }
            }
        }.frame(height: Self.height).disabled(model.progress != nil)
    }
    private func hit(_ x: CGFloat, _ r: Ruler) -> Caption.Shown? { model.shownCaptions.first { x >= r.x($0.start) - 0.5 && x <= max(r.x($0.start) + 3, r.x($0.end)) } }
}

/// 자막 한 칸. 긴 영상에는 수백 칸이 놓이므로, 달라진 칸만 다시 그린다.
private struct CaptionChip: View, Equatable {
    let line: Caption.Shown, width: CGFloat, on: Bool, over: Bool, model: MovieModel
    nonisolated static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.on == b.on && a.over == b.over && a.line == b.line }
    var body: some View {
        let s = line, w = width
        return RoundedRectangle(cornerRadius: min(7, w / 3)).fill(Color.note.opacity(0.78))
            .overlay(alignment: .leading) { if w > 34 { Text(s.text).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 8).frame(width: w, alignment: .leading) } }
            .overlay(alignment: .bottomTrailing) { if s.words.contains(where: \.word.doubt), w > 12 { Circle().fill(Color(red: 1, green: 0.8, blue: 0.3)).frame(width: 5, height: 5).padding(4) } }
            .overlay { RoundedRectangle(cornerRadius: min(7, w / 3)).fill(.white.opacity(over && !on ? 0.12 : 0)) }
            .overlay { RoundedRectangle(cornerRadius: min(7, w / 3)).strokeBorder(on ? Color.primary.opacity(0.9) : .black.opacity(0.28), lineWidth: on ? 2 : 1) }
            .frame(width: w, height: CaptionLane.height).help(w > 120 ? "" : s.text)
            .contextMenu { Button("고치기") { model.typeCaption(s.id) }; Button("이 줄 지우기", role: .destructive) { model.pickedCaption = s.id; model.removeCaption() } }
            .accessibilityElement().accessibilityLabel("자막 \(s.text)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.pickCaption(s.id); model.captionTab = true; model.follow(.note) }
    }
}
