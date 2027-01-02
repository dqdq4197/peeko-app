import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 오른쪽에서 밀려 나오는 배경 설정. 이미지를 가리지 않아 바꾸는 대로 결과가 보인다.
enum PanelSize { static let width: CGFloat = 272, inset: CGFloat = 18 }
struct BackdropPanel<Host: BackdropHost>: View {
    @ObservedObject var editor: Host
    @ObservedObject var presets: PresetStore
    var close: () -> Void = {}
    /// 스크롤하지 않고 다 보이는 데 필요한 높이를 알린다.
    var needs: (CGFloat) -> Void = { _ in }
    @LocalState private var dropping = false
    @LocalState private var picking = false
    @Still private var still

    private static var grid: [GridItem] { Array(repeating: GridItem(.fixed(34), spacing: 6), count: 6) }
    private static var ratios: [(String, CGFloat?)] { [(L("자동"), nil), ("1:1", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)] }
    private var stage: Stage { editor.stage }
    private var on: Bool { stage.backdrop != nil }
    private var noun: String { editor.moves ? L("영상") : L("이미지") }

    var body: some View {
        SidePanel(title: L("배경"), key: "B", close: close, needs: needs) {
            if !on, let last = presets.last { PanelChip(name: L("지난 배경"), hint: L("마지막에 쓴 배경과 설정으로")) { apply(last) }.transition(.opacity) }
        } content: { sections }
            .overlay { if dropping { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2).padding(4).allowsHitTesting(false) } }
            .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
                guard let item = items.first else { return false }
                _ = item.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in editor.usePicture(url) } } }
                return true
            }
        .animation(still ? nil : .snappy(duration: 0.22), value: stage.backdrop)
        .animation(still ? nil : .snappy(duration: 0.22), value: [stage.ratio != nil, stage.fills == true])
        .animation(still ? nil : .snappy(duration: 0.22), value: presets.presets)
        .animation(still ? nil : .snappy(duration: 0.22), value: editor.pictures)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editor.moves { ratio; PanelRule() }
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: Self.grid, spacing: 6) {
                    tile(L("없음"), stage.backdrop == nil, glance: with(nil)) { Image(systemName: "nosign").foregroundStyle(.secondary) } action: { pick(nil) }
                    fill(L("\(noun)에서 뽑은 색"), Stage.autoColor, badge: "eyedropper.halffull")
                    fill(editor.moves ? L("영상을 흐리게") : L("이미지를 흐리게"), Stage.selfBlur, badge: "drop.fill")
                    ForEach(Drawing.backdrops.indices, id: \.self) { fill(Drawing.backdrops[$0].name, $0) }
                    tile(L("단색"), stage.backdrop == Drawing.solid, glance: with(Drawing.solid)) {
                        solid
                        Image(systemName: "paintpalette.fill").font(.system(size: 11)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2)
                    } action: { pick(Drawing.solid) }
                }
                if stage.backdrop == Drawing.solid {
                    PanelRow(L("색 고르기")) {
                        Button { picking.toggle() } label: {
                            HStack(spacing: 7) {
                                Text("#\(HSB.hex(solid))").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(solid).overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.18))).frame(width: 34, height: 20)
                            }.padding(.leading, 5).frame(height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityLabel("단색 고르기")
                        .popup($picking, .leading, editor.popup) {
                            ColorPalette(color: Binding(get: { solid }, set: { c in
                                guard let v = NSColor(c).usingColorSpace(.sRGB) else { return }
                                editor.changeStage { $0.solidColor = [v.redComponent, v.greenComponent, v.blueComponent, 1]; $0.backdrop = Drawing.solid }
                            }))
                        }
                    }.transition(.opacity)
                }
            }
            PanelRule()
            PanelSection(L("사진")) {
                LazyVGrid(columns: Self.grid, spacing: 6) {
                    tile(L("지금 바탕화면"), false) { Image(systemName: "desktopcomputer").foregroundStyle(.secondary) } action: { useDesktop() }
                    tile(L("사진 고르기…"), false) { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary) } action: { choose() }
                    ForEach(editor.pictures, id: \.self) { name in
                        Removable(name: L("이 사진 빼기")) { editor.removePicture(name) } content: {
                            tile(L("배경 사진"), stage.backdrop == Stage.picked && stage.picture == name, glance: with(Stage.picked, name)) { image(Stage(backdrop: Stage.picked, picture: name)) } action: {
                                editor.changeStage { $0.picture = name; $0.backdrop = Stage.picked }
                            }
                        }.transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                if stage.backdrop == Stage.picked { slider(L("흐리게"), \.blur, 0...1).transition(.opacity) }
            }
            PanelRule()
            PanelSection(noun, reset: shaped ? { editor.changeStage { d in Self.shapes.forEach { d[keyPath: $0] = Stage()[keyPath: $0] }; d.balance = false } } : nil) {
                VStack(spacing: 4) {
                    slider(L("여백"), \.padding, 0...0.3)
                    if !editor.moves { slider(L("안쪽 여백"), \.inset, 0...0.2).disabled(clear) }
                    slider(L("모서리"), \.corner, 0...0.12).disabled(clear)
                    slider(L("그림자"), \.shadow, 0...0.9)
                }.disabled(!on).opacity(on ? 1 : 0.45)
                // 꽉 채우면 남는 곳이 없어 자리를 고를 것이 없다. 배경을 고를 때 칸이 밀리지 않게 여기에 둔다.
                if editor.moves, stage.fills != true { align(on || stage.ratio != nil) }
                if !editor.moves {
                    PanelRow(L("내용을 가운데로"), note: clear ? L("창 캡처는 창 모양을 그대로 둡니다") : even ? nil : L("둘레가 한 가지 색이어야 합니다")) {
                        Toggle("내용을 가운데로", isOn: bind(\.balance)).labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(!even)
                    }.help("빈 둘레를 네 방향 똑같이 맞춥니다")
                }
            }.disabled(!on && !editor.moves)
            if !editor.moves { PanelRule(); ratio }
            PanelRule()
            PanelSection(L("내 설정")) { mine }
        }.font(.system(size: 12.5))
    }
    /// 영상에서는 배경이 없어도 비율을 바꿀 수 있어 맨 위에 둔다.
    private var ratio: some View {
        let movie = editor as? MovieModel, on = on || movie != nil
        return PanelSection(movie == nil ? L("비율과 위치") : L("비율"), reset: stage.ratio != nil || stage.align != 4 ? { editor.changeStage { $0.ratio = nil; $0.align = 4; $0.fills = nil }; if let movie, movie.panWork != PanWork() { movie.resetPan() } } : nil) {
                Segments(count: Self.ratios.count, selected: Self.ratios.firstIndex { same($0.1, stage.ratio) }, tint: .primary, cell: nil, name: { L("비율 \(Self.ratios[$0].0)") },
                         pick: { i in choose(Self.ratios[i].1) }) { Text(Self.ratios[$0].0).font(.system(size: 11, weight: .medium)).monospacedDigit() }
                if let movie, stage.ratio != nil { FillPicker(model: movie).transition(.opacity) }
                if movie == nil { align(true) }
            }.disabled(!on).opacity(on ? 1 : 0.45)
    }
    private func align(_ on: Bool) -> some View {
        AlignPicker(selected: stage.align) { i in editor.changeStage { $0.align = i } }.frame(maxWidth: .infinity).disabled(!on).opacity(on ? 1 : 0.45).transition(.opacity)
    }
    /// 세로와 정사각형은 그대로 넣으면 영상이 너무 작아져 채우기로 시작한다. 직접 고른 방식은 바꾸지 않는다.
    private func choose(_ r: CGFloat?) {
        func usual(_ r: CGFloat?) -> Bool { r.map { $0 < 1.01 } ?? false }
        editor.changeStage {
            let own = $0.ratio != nil && ($0.fills == true) != usual($0.ratio)
            if editor.moves, !own { $0.fills = usual(r) }
            $0.ratio = r
        }
    }
    private static var shapes: [WritableKeyPath<Stage, CGFloat>] { [\.padding, \.inset, \.corner, \.shadow] }
    /// 이미지 묶음에 기본값과 다른 것이 있는지.
    private var shaped: Bool { stage.balance || Self.shapes.contains { stage[keyPath: $0] != Stage()[keyPath: $0] } }

    // MARK: 내 설정

    private var mine: some View {
        let now = presets.presets.first { editor.fitted($0.stage) == stage }
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 6), count: 3), spacing: 6) {
                ForEach(presets.presets) { p in
                    let chosen = p.id == now?.id, auto = !editor.moves && presets.auto?.id == p.id
                    Removable(name: L("이 설정 빼기")) { presets.remove(p.id) } content: {
                        tile(auto ? L("내 설정, 자동으로 입힘") : L("내 설정"), chosen, size: CGSize(width: 74, height: 52), glance: p.stage) {
                            if let t = editor.thumb(p.stage, size: CGSize(width: 74, height: 52), whole: true) { Image(decorative: t, scale: 2) }
                        } action: { apply(p.stage) }
                            .overlay(alignment: .bottomLeading) {
                                if auto { Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(.white).frame(width: 15, height: 15).background(Color.accentColor, in: Circle()).padding(4).allowsHitTesting(false) }
                            }
                    }.transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                if on, now == nil {
                    Button { presets.add(stage) } label: {
                        VStack(spacing: 3) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)); Text("담아 두기").font(.system(size: 10, weight: .medium)) }
                            .foregroundStyle(.secondary).frame(width: 74, height: 52)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("지금 배경 설정을 담아 두기").transition(.opacity)
                }
            }
            if let now, !editor.moves {
                PanelRow(L("새 이미지에 자동으로")) {
                    Toggle("새 이미지에 자동으로", isOn: Binding(get: { presets.auto?.id == now.id }, set: { presets.setAuto($0 ? now.id : nil) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }.transition(.opacity)
            } else if !on, presets.presets.isEmpty {
                Text("배경을 고르고 담아 두면 다음 이미지와 영상에도 한 번에 쓸 수 있습니다.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 동작

    private func pick(_ i: Int?) { editor.changeStage { $0.backdrop = i } }
    private func apply(_ s: Stage) { editor.changeStage { $0 = s } }
    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        if AppWindows.ask(p) == .OK, let u = p.url { editor.usePicture(u) }
    }
    private func useDesktop() {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main, let u = NSWorkspace.shared.desktopImageURL(for: screen) else { HUD.show(L("바탕화면 사진을 찾을 수 없습니다")); return }
        editor.usePicture(u)
    }
    private var edge: Edge { editor.renderer.edge(editor.renderer.contentRect(editor.canvasDrawing), editor.canvasDrawing) }
    private var clear: Bool { edge.transparent }
    private var even: Bool { edge.uniform }
    private func same(_ a: CGFloat?, _ b: CGFloat?) -> Bool { a == nil ? b == nil : b.map { abs($0 - a!) < 0.001 } ?? false }

    // MARK: 조각

    private var solid: Color { let c = stage.solidColor; return Color(red: c[0], green: c[1], blue: c[2]) }
    private func bind<T>(_ key: WritableKeyPath<Stage, T>) -> Binding<T> {
        Binding(get: { editor.stage[keyPath: key] }, set: { v in editor.changeStage { $0[keyPath: key] = v } })
    }
    private func slider(_ name: String, _ key: WritableKeyPath<Stage, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        FillSlider(name: name, value: bind(key), range: range, normal: Stage()[keyPath: key])
    }
    @ViewBuilder private func image(_ s: Stage) -> some View {
        if let t = editor.thumb(s, size: CGSize(width: 34, height: 34)) { Image(decorative: t, scale: 2) }
    }
    private func fill(_ name: String, _ i: Int, badge: String? = nil) -> some View {
        tile(name, stage.backdrop == i, glance: with(i)) {
            image(Stage(backdrop: i))
            if let badge { Image(systemName: badge).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 2) }
        } action: { pick(i) }
    }
    /// 고르면 안쪽이 살짝 줄고 둘레에 테두리가 생긴다.
    private func tile(_ name: String, _ on: Bool, size: CGSize = CGSize(width: 34, height: 34), glance: Stage? = nil, @ViewBuilder _ content: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack { Color.primary.opacity(0.06); content() }
                .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
                .scaleEffect(on ? 0.84 : 1)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.88))
                .contentShape(Rectangle())
                .animation(still ? nil : .snappy(duration: 0.2), value: on)
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).onHover { editor.glance($0 ? glance : nil) }.help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func with(_ i: Int?, _ picture: String? = nil) -> Stage { var s = stage; s.backdrop = i; if let picture { s.picture = picture }; return s }
}

/// 마우스를 올리면 빼기 단추가 나온다.
private struct Removable<Content: View>: View {
    let name: String, remove: () -> Void
    @ViewBuilder let content: () -> Content
    @LocalState private var hovering = false
    var body: some View {
        content()
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 7, weight: .black)).foregroundStyle(.white).frame(width: 15, height: 15).background(Color(white: 0.2), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 0.5)).contentShape(Circle())
                }.buttonStyle(.plain).help(name).accessibilityLabel(name).offset(x: 4, y: -4).opacity(hovering ? 1 : 0).scaleEffect(hovering ? 1 : 0.6)
            }
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .contextMenu { Button(name, action: remove) }
    }
}

/// 배경 안에서 이미지를 놓을 자리.
private struct AlignPicker: View {
    let selected: Int, pick: (Int) -> Void
    @Namespace private var space
    @Still private var still
    private static let names = [L("왼쪽 위"), L("위"), L("오른쪽 위"), L("왼쪽"), L("가운데"), L("오른쪽"), L("왼쪽 아래"), L("아래"), L("오른쪽 아래")]
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { column in
                        let i = row * 3 + column
                        Button { pick(i) } label: {
                            ZStack {
                                Circle().fill(.primary.opacity(0.25)).frame(width: 4, height: 4).opacity(selected == i ? 0 : 1)
                                if selected == i { RoundedRectangle(cornerRadius: 4).fill(Color.accentColor).frame(width: 26, height: 15).matchedGeometryEffect(id: "at", in: space) }
                            }.frame(width: 36, height: 22).contentShape(Rectangle())
                        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(Self.names[i]).accessibilityLabel("위치 \(Self.names[i])").accessibilityAddTraits(selected == i ? .isSelected : [])
                    }
                }
            }
        }
        .padding(4).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .animation(still ? nil : .snappy(duration: 0.24), value: selected)
    }
}
