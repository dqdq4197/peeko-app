import AppKit
import SwiftUI

/// 편집기의 상태. 그림, 고른 도구와 모양, 실행 취소, 자르는 중인 틀을 갖는다.
@MainActor
final class Editor: ObservableObject {
    let popup = PopupState()
    /// 편집기마다 다른 이름표. 메모리 주소는 닫은 창의 것을 새 창이 물려받을 수 있다.
    let tag = UUID()
    /// 다음에 열 때도 이어지는 도구와 모양. 형광펜은 색을, 글자와 번호는 크기를 따로 기억한다.
    private struct Memory: Codable {
        var tool = Tool.arrow
        var color: [CGFloat] = [0.95, 0.2, 0.2]
        var highlight: [CGFloat] = [1, 0.84, 0.1]
        var widths: [String: CGFloat] = [:]
        var filled = false
        /// 도구 이름마다의 모양. 형광펜은 글자 줄에 맞추는 것으로 시작한다.
        var styles: [String: Int] = [Tool.highlight.rawValue: 2]
        var font = 0
        var shadow = false
        var strength: CGFloat = 0
        /// 나중에 더한 값은 비어 있을 수 있게 해서, 전에 저장한 모양을 잃지 않고 읽는다.
        var rim: Bool?
        var zoom: CGFloat?
        var sheer: Bool?
        var light: Bool?
        var align: Int?
        /// 점선으로 긋는 도구들.
        var dashes: Set<String>?
    }
    private static let memoryKey = "editorStyle"
    /// 편집 창이 쓰는 보관함. 점검할 때는 사용자의 설정을 건드리지 않게 바꿔 끼운다.
    nonisolated(unsafe) static var store = UserDefaults.standard
    private let defaults: UserDefaults?
    private var memory: Memory { didSet { if let d = try? JSONEncoder().encode(memory) { defaults?.set(d, forKey: Self.memoryKey) } } }

    let renderer: Renderer
    let scale: CGFloat
    /// 표시의 1pt가 이미지에서 몇 화소인지. 보통은 scale과 같다.
    /// 웹이나 휴대폰에서 온 큰 이미지는 배율이 적혀 있지 않아, 그대로 쓰면 선과 글자가 실처럼 가늘다. 화면에 들어온 만큼 줄었을 때를 기준으로 키운다.
    let unit: CGFloat
    static func unit(_ w: Int, _ h: Int, scale: CGFloat) -> CGFloat {
        // 길게 이어 붙인 이미지는 긴 쪽이 아니라 좁은 쪽으로 본다.
        scale > 1 ? scale : max(scale, min(CGFloat(max(w, h)), CGFloat(min(w, h)) * 1.6) / 1920)
    }
    var drawing = Drawing() { willSet { if !quiet { objectWillChange.send() } } }
    /// 표시를 옮기는 동안에는 자리만 바뀌므로 막대들을 다시 그리지 않는다. 놓으면 한 번 알린다.
    var quiet = false { didSet { if oldValue, !quiet { objectWillChange.send() } } }
    @Published var tool: Tool = .arrow { didSet { if tool != oldValue { popup.close(); switched(from: oldValue) } } }
    @Published var color = Color.red { didSet { restyle { if $0.tool.hasColor { $0.color = markColor } } } }
    @Published var thickness: CGFloat = 4 { didSet { let mixed = !group.isEmpty && styledTool == .select; restyle { if !mixed || Self.strokes.contains($0.tool) { $0.width = markWidth } } } }
    @Published var filled = false { didSet { restyle { if $0.canFill { $0.filled = filled } } } }
    /// 테두리 안쪽을 비치게. 사각형과 타원이 함께 기억한다.
    @Published var sheer = false { didSet { restyle { if $0.canFill { $0.sheer = sheer } } } }
    /// 테두리만, 점선, 비치게, 꽉 채우기 가운데 지금 것.
    var fillKind: Int { filled ? 3 : sheer ? 2 : dash ? 1 : 0 }
    /// 여러 값을 함께 바꿔도 실행 취소는 한 번이다.
    func pickFill(_ i: Int) {
        if i < 3 { dash = i == 1; sheer = i == 2 }
        filled = i == 3
    }
    /// 점선. 도구마다 따로 기억한다.
    @Published var dash = false { didSet { restyle { if $0.canDash { $0.dash = dash } } } }
    /// 점선으로 바꿀 수 있는 것을 다루는 중인지.
    var canDash: Bool { group.isEmpty ? styledTool.canDash && !(styledTool == .arrow && style == 3) : pickedMarks.allSatisfy(\.canDash) }
    /// 도구마다의 모양. Tool.variants의 값.
    @Published var style = 0 { didSet { restyle { m in
        guard m.tool.variants.contains(where: { $0.value == style }) else { return }
        m.style = style
        if m.isCurved, m.bend == .zero { m.bend = Mark.defaultBend }
    } } }
    @Published var font = 0 { didSet { restyle { if $0.tool == .text { $0.font = font } } } }
    /// 글을 굵게. 이미지 속 글을 고칠 때는 잰 굵기를 쓰고, 여기서 바꾸면 고른 것을 따른다.
    @Published var bold = true { didSet { if bold != oldValue { restyle { if $0.tool == .text { $0.heft = bold ? nil : 0 } } } } }
    /// 여러 줄을 맞추는 쪽: 0 왼쪽, 1 가운데, 2 오른쪽.
    @Published var align = 0 { didSet { restyle { if $0.tool == .text { $0.align = align } } } }
    @Published var shadow = false { didSet { restyle { if $0.tool.hasShadow { $0.shadow = shadow } } } }
    /// 번호와 글 상자의 흰 테두리.
    @Published var rim = false { didSet { restyle { if Self.rims.contains($0.tool) { $0.rim = rim } } } }
    /// 모자이크와 흐림의 세기(0~1).
    @Published var strength: CGFloat = 0 { didSet { restyle { if $0.tool == .pixelate { $0.strength = strength } } } }
    /// 돋보기의 배율. 0.1배씩 바뀐다.
    @Published var power: CGFloat = 2 { didSet { restyle { if $0.isLens { $0.zoom = power } } } }
    func setPower(_ v: CGFloat) { let v = (min(Lens.powers.upperBound, max(Lens.powers.lowerBound, v)) * 10).rounded() / 10; if v != power { power = v } }
    /// 표시를 고르면 옵션 막대도 그 표시의 색과 굵기로 바뀐다.
    @Published var selected: UUID? { didSet {
        let had = !grouping && !group.isEmpty
        if had { group = [] }
        if selected != oldValue || had { syncStyle() }
    } }
    /// 함께 고른 둘 이상의 표시. 이때 selected는 비어 있다.
    @Published private(set) var group: Set<UUID> = []
    private var grouping = false
    /// 몇 개를 고르든 이것으로 고른다.
    func pick(_ ids: Set<UUID>) {
        guard ids != picked else { return }
        lastTouch = nil
        guard ids.count > 1 else { selected = ids.first; return }
        grouping = true
        selected = nil
        group = ids
        grouping = false
        syncStyle()
    }
    @Published var showsBackdrop = false { didSet { if showsBackdrop != oldValue { popup.close(); if showsBackdrop { showsTone = false } else { endLook() } } } }
    /// 사진 보정 패널. 배경 패널과 같은 자리를 쓰므로 하나만 열린다.
    @Published var showsTone = false { didSet { if showsTone != oldValue { popup.close(); if showsTone { showsBackdrop = false } else { comparing = false; endLook() } } } }
    var showsPanel: Bool { showsBackdrop || showsTone }
    func closePanel() { showsBackdrop = false; showsTone = false }
    /// 누르고 있는 동안 보정하기 전의 이미지를 보여 준다.
    @Published var comparing = false
    /// 마우스를 올린 것을 누르기 전에 화면에만 비춰 본 모습. 그림은 그대로라 저장과 실행 취소에 남지 않는다.
    enum Trial: Equatable { case tone(Tone), stage(Stage) }
    @Published private(set) var trial: Trial?
    private lazy var glances = Glance<Trial> { [weak self] in self?.trial = $0 }
    func look(_ t: Trial?) { glances.over(t) }
    func endLook() { glances.end() }
    /// 보정 막대를 끄는 중인지. 캔버스는 이때 손을 바로 따라가고, 그 밖에는 부드럽게 바뀐다.
    private(set) var slides = false
    private var slid = false
    /// 기울기 다이얼을 끄는 중인지. 이때는 틀 안에 모눈을 보인다.
    @Published var leans = false
    /// 수평을 찾는 중인지.
    @Published var levels = false
    var leanHeld = false
    /// 이어서 기울기를 고칠 때 셈을 시작할 그림과 틀, 그리고 지금 놓인 모습.
    var leanSeed: (from: Drawing, to: Drawing)?, frameSeed: (from: CGRect, tilt: CGFloat, to: CGRect)?
    static let tiltTouch = UUID()
    /// 개인정보 찾기. 찾는 중이거나 가릴 곳을 고르는 동안만 있다.
    @Published var privacy: PrivacySearch? { didSet { if (privacy == nil) != (oldValue == nil) { popup.close() }; if let s = privacy { privacyShown = s } } }
    private(set) var privacyShown = PrivacySearch()
    var privacyTurn = UUID()
    let presets: PresetStore
    let exporter: Exporter
    /// 화면에 보이는 배율(%). 캔버스가 알려 준다.
    @Published var zoom = 100
    private var syncing = false
    private var lastTouch: (id: UUID, time: Date)?
    private var undoStack: [Drawing] = []
    private var redoStack: [Drawing] = []

    init(image: CGImage, scale: CGFloat, defaults: UserDefaults? = nil) {
        renderer = Renderer(image); self.scale = scale; unit = Self.unit(image.width, image.height, scale: scale); self.defaults = defaults
        presets = PresetStore.of(defaults)
        exporter = Exporter(defaults: defaults)
        memory = defaults?.data(forKey: Self.memoryKey).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
        for list in [memory.color, memory.highlight] where list.count != 3 || !list.allSatisfy(\.isFinite) { memory = Memory() }
        tool = memory.tool
        syncStyle()
        findText()
    }

    var markWidth: CGFloat { thickness * unit }

    // MARK: 글자 크기

    static let textSizes = [12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 96], textLimits = 8...200
    /// 글자 크기(pt). 굵기의 6배로 그려지므로 같은 값을 pt로 바꿔 보여 준다.
    var textSize: Int {
        get { Int((thickness * 6).rounded()) }
        set { thickness = CGFloat(min(Self.textLimits.upperBound, max(Self.textLimits.lowerBound, newValue))) / 6 }
    }
    /// 목록에서 바로 옆의 크기로.
    func stepTextSize(_ up: Bool) {
        if let n = up ? Self.textSizes.first(where: { $0 > textSize }) : Self.textSizes.last(where: { $0 < textSize }) { textSize = n }
    }
    var markColor: CGColor { NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? CGColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1) }
    var selectedMark: Mark? { drawing.marks.first { $0.id == selected } }
    /// 옵션 막대가 다룰 도구. 고른 표시가 있으면 그 표시의 도구다.
    /// 여럿을 골랐을 때는 모두 같은 도구일 때만 그 도구다.
    var styledTool: Tool {
        if group.isEmpty { return selectedMark?.tool ?? tool }
        let kinds = Set(pickedMarks.map(\.tool))
        return kinds.count == 1 ? kinds.first! : .select
    }
    /// 굵기를 함께 쓰는 도구. 글자와 번호는 굵기가 크기를 뜻해서 섞어 바꾸지 않는다.
    static let strokes: Set<Tool> = [.arrow, .line, .pen, .rect, .ellipse]

    // MARK: 모양

    private func widthGroup(_ t: Tool) -> String { [.text, .counter, .highlight].contains(t) ? t.rawValue : "stroke" }
    /// 굵기를 정할 수 있는지. 형광펜은 자유롭게 그을 때만 굵기가 있다.
    /// 다음에 스포트라이트로 끌면 돋보기가 그려지는지. 도구 막대의 그림이 이것을 따른다.
    var drawsLens: Bool { memory.styles[Tool.spotlight.rawValue] == Lens.style }
    var usesWidth: Bool { styledTool.hasWidth || styledTool == .highlight && style == 1 }
    /// 흰 테두리를 함께 쓰는 도구. 번호와 글 상자를 같이 놓으면 한 세트로 보인다.
    private static let rims: Set<Tool> = [.counter, .text]
    /// 새 표시에 지금 모양을 입힌다.
    func newMark(_ p: CGPoint) -> Mark {
        var m = Mark(tool: tool, start: p, end: p, color: markColor, width: markWidth, filled: filled && tool.canFill)
        m.style = tool.variants.contains { $0.value == style } ? style : 0
        if tool == .text { m.font = font; m.align = align; if !bold { m.heft = 0 } }
        m.dash = dash && tool.canDash
        m.sheer = sheer && tool.canFill
        m.shadow = shadow && tool.hasShadow
        if tool == .pixelate { m.strength = strength }
        m.zoom = power
        if m.isCurved { m.bend = Mark.defaultBend }
        if m.isStroke { m.points = [p]; if tool == .pen { m.weights = [Nib.first] } }
        if tool == .counter { m.number = nextNumber }
        if Self.rims.contains(tool) { m.rim = rim }
        return m
    }

    /// 색과 굵기를 고른 표시나 지금 도구에 맞춘다.
    func syncStyle() {
        syncing = true
        defer { syncing = false }
        if !group.isEmpty {
            // 섞여 있으면 맨 위 표시의 모양을 보여 준다.
            let all = pickedMarks
            if let m = all.last(where: { $0.tool.hasColor }) { color = Color(cgColor: m.color) }
            if let m = all.last(where: { Self.strokes.contains($0.tool) }) ?? all.last { thickness = m.width / unit }
            if let m = all.last(where: \.canFill) { filled = m.filled; sheer = m.sheer }
            if let m = all.last(where: \.canDash) { dash = m.dash }
            if let m = all.last(where: { $0.tool.hasShadow }) { shadow = m.shadow }
            if let m = all.last(where: { Self.rims.contains($0.tool) }) { rim = m.rim }
            if styledTool != .select, let m = all.last { style = m.style; font = m.font; bold = m.isBold; align = m.align; strength = m.strength; if m.isLens { power = m.zoom } }
        } else if let m = selectedMark {
            color = Color(cgColor: m.color)
            thickness = m.width / unit
            if m.canFill { filled = m.filled; sheer = m.sheer }
            style = m.style
            if m.tool.canDash { dash = m.dash }
            if m.tool == .text { font = m.font; bold = m.isBold; align = m.align }
            if m.tool.hasShadow { shadow = m.shadow }
            if m.tool == .pixelate { strength = m.strength }
            if m.isLens { power = m.zoom }
            if Self.rims.contains(m.tool) { rim = m.rim }
        } else {
            let c = tool == .highlight ? memory.highlight : memory.color
            color = Color(red: c[0], green: c[1], blue: c[2])
            let limits: ClosedRange<CGFloat> = tool == .text ? CGFloat(Self.textLimits.lowerBound) / 6...CGFloat(Self.textLimits.upperBound) / 6 : 2...12
            thickness = min(limits.upperBound, max(limits.lowerBound, memory.widths[widthGroup(tool)] ?? 4))
            filled = memory.filled
            sheer = memory.sheer ?? false
            style = memory.styles[tool.rawValue] ?? 0
            dash = memory.dashes?.contains(tool.rawValue) ?? false
            font = min(3, max(0, memory.font))
            bold = memory.light != true; align = min(2, max(0, memory.align ?? 0))
            shadow = memory.shadow
            strength = memory.strength
            power = memory.zoom.map { min(Lens.powers.upperBound, max(Lens.powers.lowerBound, $0)) } ?? 2
            rim = memory.rim ?? false
        }
    }
    private func restyle(_ change: (inout Mark) -> Void) {
        guard !syncing else { return }
        let t = styledTool
        var m = memory
        if t.hasColor, let c = markColor.components, c.count >= 3 { if t == .highlight { m.highlight = Array(c[0..<3]) } else { m.color = Array(c[0..<3]) } }
        if usesWidth { m.widths[widthGroup(t)] = thickness }
        if t.canFill { m.filled = filled; m.sheer = sheer }
        if t.canDash { var all = m.dashes ?? []; if dash { all.insert(t.rawValue) } else { all.remove(t.rawValue) }; if all != m.dashes ?? [] { m.dashes = all } }
        if t.variants.contains(where: { $0.value == style }) { m.styles[t.rawValue] = style }
        if t == .text { m.font = font; m.light = !bold; m.align = align }
        if t.hasShadow { m.shadow = shadow }
        if t == .pixelate { m.strength = strength }
        if t == .spotlight { m.zoom = power }
        if Self.rims.contains(t) { m.rim = rim }
        memory = m
        changeSelected(change)
    }
    private func switched(from old: Tool) {
        stopPrivacy()
        if old == .crop { applyCrop() }
        if tool == .crop {
            selected = nil
            cropFrom = undoStack.count
            cropDraft = drawing.crop == nil ? paper : renderer.contentRect(drawing)
        } else if tool != .select { selected = nil; memory.tool = tool }
        // 배경 패널과 그리기 도구는 한 번에 하나만 쓴다.
        if tool != .select { closePanel() }
        syncStyle()
        findText()
    }

    // MARK: 글자 줄

    /// 형광펜이 붙거나 텍스트 도구로 고칠 글자. 그 도구를 처음 고를 때 한 번 찾는다.
    @Published private(set) var textLines: TextLines?
    private var finding = false
    func findText() {
        refindText()
        guard tool == .highlight || tool == .text, textLines == nil, !finding else { return }
        finding = true
        let own = paper, d = drawing.untoned, key = renderer.paperKey(d)
        guard let image = key.isEmpty ? renderer.base : renderer.paperImage(d, own, Int(own.width), Int(own.height)) else { finding = false; return }
        Task {
            var found = await TextLines.find(in: image)
            if own.origin != .zero { found.lines = found.lines.map { $0.map { $0.offsetBy(dx: own.minX, dy: own.minY) } } }
            finding = false
            // 찾는 동안 이미지가 바뀌었으면 다시 찾는다.
            if renderer.paperKey(drawing) == key { textLines = found; textKey = key } else { findText() }
        }
    }
    private var textKey = ""
    /// 이미지를 넣거나 옮겨 글자의 자리가 달라졌으면 다음에 다시 찾는다.
    func refindText() { if textLines != nil, renderer.paperKey(drawing) != textKey { textLines = nil } }

    /// 이미지를 합쳐 생긴 빈 곳을 채우거나 비운다.
    func fillGaps(_ on: Bool) { guard on != drawing.fillsGaps else { return }; checkpoint(); drawing.fillsGaps = on }
    /// 고른 표시를 바꾼다. 슬라이더처럼 이어지는 조작은 실행 취소 한 번으로 묶는다.
    func changeSelected(_ change: (inout Mark) -> Void) {
        let ids = picked
        guard !ids.isEmpty else { return }
        var marks = drawing.marks
        for i in marks.indices where ids.contains(marks[i].id) { change(&marks[i]) }
        guard marks != drawing.marks else { return }
        let touch = selected ?? Self.groupTouch
        if lastTouch?.id != touch || Moment.date.timeIntervalSince(lastTouch!.time) > 0.8 { checkpoint() }
        lastTouch = (touch, Moment.date)
        drawing.marks = marks
    }
    private static let backdropTouch = UUID(), groupTouch = UUID()
    /// 배경 설정을 바꾼다. 슬라이더를 끄는 동안의 변화는 한 번에 취소된다.
    func changeBackdrop(_ change: (inout Drawing) -> Void) {
        var d = drawing
        change(&d)
        guard d != drawing else { return }
        if lastTouch?.id != Self.backdropTouch || Moment.date.timeIntervalSince(lastTouch!.time) > 0.8 { checkpoint() }
        lastTouch = (Self.backdropTouch, Moment.date)
        drawing = d; endLook()
        presets.remember(d.stage)
    }
    /// 배경 패널을 여닫는다. 열 때는 그리던 도구를 내려놓는다.
    func toggleBackdrop() {
        stopPrivacy()
        settleCrop()
        if !showsBackdrop { stopPrivacy(); tool = .select; selected = nil }   // 두 막대가 함께 놓일 자리는 없다.
        showsBackdrop.toggle()
    }
    /// 보정 패널을 여닫는다.
    func toggleTone() {
        stopPrivacy()
        settleCrop()
        if !showsTone { tool = .select; selected = nil; showsBackdrop = false }
        showsTone.toggle()
    }
    /// 막대를 잡고 놓을 때. 한 번 끄는 동안의 변화는 한 번에 취소된다.
    func sliding(_ on: Bool) {
        guard on != slides else { return }
        slides = on; slid = false
        if !on { keepTone(); objectWillChange.send() }
    }
    func setTone(_ t: Tone) {
        guard t != drawing.tone else { return }
        if !slides || !slid { checkpoint() }
        slid = slides
        drawing.tone = t; endLook()
        if !slides { keepTone() }
    }
    private static let toneKey = "lastTone"
    private func keepTone() { if !drawing.tone.plain, let d = try? JSONEncoder().encode(drawing.tone) { defaults?.set(d, forKey: Self.toneKey) } }
    /// 마지막에 쓴 보정. 여러 장을 같은 느낌으로 맞출 때 쓴다.
    var lastTone: Tone? { defaults?.data(forKey: Self.toneKey).flatMap { try? JSONDecoder().decode(Tone.self, from: $0) }?.checked }
    private var autoFound: (key: String, tone: Tone?)?
    /// 지금 보이는 부분에 어울리는 보정.
    var autoTone: Tone? {
        let view = renderer.contentRect(drawing), key = "\(view) \(renderer.paperKey(drawing))"
        if let a = autoFound, a.key == key { return a.tone }
        let k = min(1, 320 / max(view.width, view.height))
        let made = renderer.paperImage(drawing.untoned, view, max(1, Int(view.width * k)), max(1, Int(view.height * k))).flatMap(Tone.auto)
        autoFound = (key, made)
        return made
    }
    @Published var pictures = PictureStore.all()

    // MARK: 실행 취소

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// 다음 번호. 직접 정하지 않으면 마지막에 놓은 번호의 다음이다.
    var nextNumber: Int { chosenNumber ?? min(9999, (drawing.marks.last { $0.tool == .counter }?.number ?? 0) + 1) }
    @Published var chosenNumber: Int?
    /// 고른 번호를 바꾸거나, 고른 것이 없으면 다음 번호를 정한다.
    func setNumber(_ n: Int) {
        let n = min(9999, max(0, n))
        if selectedMark?.tool == .counter { changeSelected { $0.number = n } } else { chosenNumber = n }
    }
    var shownNumber: Int { selectedMark.flatMap { $0.tool == .counter ? $0.number : nil } ?? nextNumber }

    func checkpoint() { stopPrivacy(); undoStack.append(drawing); redoStack = []; lastTouch = nil }
    /// 잇달아 하는 조작을 한 번에 취소되게 묶는다. apart면 새로 시작한다.
    func touch(_ id: UUID, apart: Bool = false) {
        if apart || lastTouch?.id != id || Moment.date.timeIntervalSince(lastTouch!.time) > 0.8 { checkpoint() }
        lastTouch = apart ? nil : (id, Moment.date)
    }
    func dropCheckpointIfUnchanged() { if undoStack.last == drawing { undoStack.removeLast() } }
    func undo() { if let d = undoStack.popLast() { cropFrom = min(cropFrom, undoStack.count); redoStack.append(drawing); restore(d) } }
    func redo() { if let d = redoStack.popLast() { undoStack.append(drawing); restore(d) } }
    private func restore(_ d: Drawing) {
        stopPrivacy()
        let old = Set(drawing.marks.map(\.id)), chosen = picked, turn = drawing.turn, tilt = drawing.tilt, frame = cropDraft
        drawing = d
        // 고른 표시는 그대로 두고, 되살아난 표시가 있으면 그것을 고른다. 펜처럼 그린 뒤 고르지 않는 것은 뺀다.
        let seen = reachable, back = seen.filter { !old.contains($0.id) && (tool == .select || !$0.isStroke) }
        if tool == .crop { selected = nil } else { pick(back.isEmpty ? chosen.intersection(seen.map(\.id)) : Set(back.map(\.id))) }
        barChanged(from: chosen)
        syncStyle()
        lastTouch = nil
        if tool == .crop { if d.turn != turn, let frame { followCrop(frame, turn) } else if d.tilt != tilt, let frame { followTilt(frame, from: tilt) } else { cropDraft = d.crop ?? paper } }
        findText()
    }
    func deleteSelected() {
        let ids = picked
        guard !ids.isEmpty else { return }
        checkpoint()
        drawing.marks.removeAll { ids.contains($0.id) }
        selected = nil
        barChanged(from: ids)
        refindText()
    }
    /// 고른 것이 줄어 막대나 정렬 단추가 사라지면 거기 달린 팝업도 닫는다.
    private func barChanged(from old: Set<UUID>) {
        if picked.isEmpty && tool == .select || old.count > 1 && picked.count < 2 { popup.close() }
    }
    /// 고른 표시를 조금 비켜 놓아 하나 더 만든다. 번호는 다음 숫자가 된다.
    func duplicateSelected() {
        var new = copies(of: pickedMarks)
        guard !new.isEmpty else { return }
        checkpoint()
        for i in new.indices { new[i].offset(14 * unit, -14 * unit) }
        drawing.marks += new
        pick(Set(new.map(\.id)))
    }

    // MARK: 자르기

    static let cropRatios = [L("자유"), L("원본‖비율"), "1:1", "4:3", "16:9"]
    /// 맞추는 중인 틀. 자르기를 마치기 전에는 그림을 바꾸지 않는다.
    @Published var cropDraft: CGRect? { didSet { if let r = cropDraft { cropShown = r } } }
    /// 막대에 보이는 틀. 마친 뒤 막대가 사라지는 동안에도 마지막 크기를 보여 준다.
    private(set) var cropShown = CGRect.zero
    @Published private(set) var cropRatioIndex = 0
    /// 가로세로를 바꾼 비율인지.
    @Published private(set) var cropTurned = false
    var cropRatio: CGFloat? {
        let full = paper
        let r: CGFloat? = [nil, full.width / full.height, 1, 4.0 / 3, 16.0 / 9][cropRatioIndex]
        return cropTurned ? r.map { 1 / $0 } : r
    }
    func setCropRatio(_ i: Int) {
        cropRatioIndex = i
        cropTurned = false
        fitCrop()
    }
    /// 가로와 세로를 바꾼다. 비율이 자유면 지금 틀의 크기를 바꾼다.
    func turnCrop() {
        guard let r = cropDraft else { return }
        if cropRatio == nil { cropDraft = AreaMath.sized(r, width: r.height, height: r.width, ratio: nil, in: paper) } else {
            cropTurned.toggle()
            // 돌릴 때마다 작아지지 않도록 긴 변의 길이를 지킨다.
            let side = max(r.width, r.height), k = cropRatio!
            cropDraft = AreaMath.sized(r, width: k >= 1 ? side : side * k, height: nil, ratio: k, in: paper)
        }
    }
    private func fitCrop() {
        guard let k = cropRatio, let r = cropDraft else { return }
        cropDraft = AreaMath.fit(r, ratio: k, in: paper)
    }
    func sizeCrop(width: Int? = nil, height: Int? = nil) {
        guard let r = cropDraft else { return }
        cropDraft = AreaMath.sized(r, width: width.map { CGFloat($0) }, height: height.map { CGFloat($0) }, ratio: cropRatio, in: paper)
    }
    func resetCrop() { cropRatioIndex = 0; cropTurned = false; cropDraft = paper }
    /// 자르기를 시작할 때까지 쌓인 실행 취소의 수.
    private var cropFrom = 0
    /// 그만둔다. 자르는 동안 돌리거나 뒤집은 것도 처음으로 돌아간다.
    func cancelCrop() {
        if undoStack.count > cropFrom {
            let first = undoStack[cropFrom]
            undoStack.removeLast(undoStack.count - cropFrom)
            restore(first)
        }
        cropDraft = nil; tool = .select
    }
    /// 이미지를 돌린 뒤 틀이 같은 곳을 두르게 한다. from은 돌리기 전의 상태.
    func followCrop(_ frame: CGRect, _ from: Turn) {
        let by = from.toward(drawing.turn)
        cropDraft = frame.applying(by.transform(from.size(renderer.full.size)))
        if by.swaps, cropRatioIndex > 2 { cropTurned.toggle() }
    }
    /// 자르는 중이면 지금 틀로 마친다.
    func settleCrop() { if tool == .crop { tool = .select } }
    private func applyCrop() {
        guard let r = cropDraft else { return }
        cropDraft = nil
        let crop = r == paper ? nil : r
        guard crop != drawing.crop else { return }
        checkpoint()
        drawing.crop = crop
        for i in drawing.marks.indices { drawing.marks[i].cropped = crop.map { !$0.contains(drawing.marks[i].bounds) } ?? false }
    }
}
