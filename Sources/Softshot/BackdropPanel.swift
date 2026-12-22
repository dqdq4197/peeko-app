import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 오른쪽에서 밀려 나오는 배경 설정. 이미지를 가리지 않아 바꾸는 대로 결과가 보인다.
struct BackdropPanel: View {
    @ObservedObject var editor: Editor
    @ObservedObject var presets: PresetStore
    var close: () -> Void = {}
    @State private var dropping = false
    @Environment(\.accessibilityReduceMotion) private var still

    static let width: CGFloat = 272
    private static let grid = Array(repeating: GridItem(.fixed(35), spacing: 6), count: 6)
    private static let ratios: [(String, CGFloat?)] = [("자동", nil), ("1:1", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]
    private var stage: Stage { editor.drawing.stage }
    private var on: Bool { stage.backdrop != nil }

    var body: some View {
        HStack(spacing: 0) {
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text("배경").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if !on, let last = presets.last {
                        Button { apply(last) } label: { Text("지난 배경").font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle()) }
                            .buttonStyle(BarButtonStyle(fill: 0.07, tint: .primary)).help("마지막에 쓴 배경과 설정으로").transition(.opacity)
                    }
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("닫기  B").accessibilityLabel("배경 설정 닫기")
                }.padding(.leading, 16).padding(.trailing, 10).frame(height: 40)
                ScrollView { sections.padding(.horizontal, 16).padding(.bottom, 18) }
            }
            .overlay { if dropping { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2).padding(4).allowsHitTesting(false) } }
            .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
                guard let item = items.first else { return false }
                _ = item.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in editor.usePicture(url) } } }
                return true
            }
        }
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(still ? nil : .snappy(duration: 0.22), value: stage.backdrop)
        .animation(still ? nil : .snappy(duration: 0.22), value: presets.presets)
        .animation(still ? nil : .snappy(duration: 0.22), value: editor.pictures)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Self.grid, spacing: 6) {
                tile("없음", stage.backdrop == nil) { Image(systemName: "nosign").foregroundStyle(.secondary) } action: { pick(nil) }
                fill("이미지에서 뽑은 색", Stage.autoColor, badge: "eyedropper.halffull")
                fill("이미지를 흐리게", Stage.selfBlur, badge: "drop.fill")
                ForEach(Drawing.backdrops.indices, id: \.self) { fill(Drawing.backdrops[$0].name, $0) }
                tile("단색", stage.backdrop == Drawing.solid) {
                    solid
                    Image(systemName: "paintpalette.fill").font(.system(size: 11)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2)
                } action: { pick(Drawing.solid) }
            }
            if stage.backdrop == Drawing.solid {
                HStack {
                    Text("단색")
                    Spacer()
                    ColorPicker("단색 고르기", selection: Binding(get: { solid }, set: { c in
                        guard let v = NSColor(c).usingColorSpace(.sRGB) else { return }
                        editor.changeBackdrop { $0.solidColor = [v.redComponent, v.greenComponent, v.blueComponent, 1]; $0.backdrop = Drawing.solid }
                    }), supportsOpacity: false).labelsHidden()
                }.transition(.opacity)
            }
            section("사진") {
                LazyVGrid(columns: Self.grid, spacing: 6) {
                    tile("지금 바탕화면", false) { Image(systemName: "desktopcomputer").foregroundStyle(.secondary) } action: { useDesktop() }
                    tile("사진 고르기…", false) { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary) } action: { choose() }
                    ForEach(editor.pictures, id: \.self) { name in
                        Removable(name: "이 사진 빼기") { editor.removePicture(name) } content: {
                            tile("배경 사진", stage.backdrop == Stage.picked && stage.picture == name) { image(Stage(backdrop: Stage.picked, picture: name)) } action: {
                                editor.changeBackdrop { $0.stage.picture = name; $0.backdrop = Stage.picked }
                            }
                        }.transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                if stage.backdrop == Stage.picked { slider("흐리게", \.blur, 0...1).transition(.opacity) }
            }
            section("이미지") {
                slider("여백", \.padding, 0...0.3)
                slider("안쪽 여백", \.inset, 0...0.2).disabled(clear)
                slider("모서리", \.corner, 0...0.12).disabled(clear)
                slider("그림자", \.shadow, 0...0.9)
                Toggle(isOn: bind(\.balance)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("내용을 가운데로")
                        Text(clear ? "창 캡처는 창 모양을 그대로 둡니다" : even ? "빈 둘레를 네 방향 똑같이 맞춥니다" : "둘레가 한 가지 색인 이미지에서만 됩니다")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch).controlSize(.mini).disabled(!even)
            }.disabled(!on).opacity(on ? 1 : 0.45)
            section("비율과 위치") {
                Segments(count: Self.ratios.count, selected: Self.ratios.firstIndex { same($0.1, stage.ratio) }, tint: .primary, cell: nil, name: { "비율 \(Self.ratios[$0].0)" },
                         pick: { i in editor.changeBackdrop { $0.stage.ratio = Self.ratios[i].1 } }) { Text(Self.ratios[$0].0).font(.system(size: 11, weight: .medium)).monospacedDigit() }
                AlignPicker(selected: stage.align) { i in editor.changeBackdrop { $0.stage.align = i } }.frame(maxWidth: .infinity)
            }.disabled(!on).opacity(on ? 1 : 0.45)
            section("내 설정") { mine }
        }.font(.system(size: 12))
    }

    // MARK: 내 설정

    private var mine: some View {
        let now = presets.presets.first { $0.stage == stage }
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 6), count: 3), spacing: 6) {
                ForEach(presets.presets) { p in
                    let chosen = p.id == now?.id, auto = presets.auto?.id == p.id
                    Removable(name: "이 설정 빼기") { presets.remove(p.id) } content: {
                        tile(auto ? "내 설정, 자동으로 입힘" : "내 설정", chosen, size: CGSize(width: 76, height: 52)) {
                            if let t = editor.thumb(p.stage, size: CGSize(width: 76, height: 52), whole: true) { Image(decorative: t, scale: 2) }
                        } action: { apply(p.stage) }
                            .overlay(alignment: .bottomLeading) {
                                if auto { Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(.white).frame(width: 15, height: 15).background(Color.accentColor, in: Circle()).padding(4).allowsHitTesting(false) }
                            }
                    }.transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                if on, now == nil {
                    Button { presets.add(stage) } label: {
                        VStack(spacing: 3) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)); Text("담아 두기").font(.system(size: 10, weight: .medium)) }
                            .foregroundStyle(.secondary).frame(width: 76, height: 52)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).contentShape(Rectangle())
                    }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("지금 배경 설정을 담아 두기").transition(.opacity)
                }
            }
            if let now {
                Toggle(isOn: Binding(get: { presets.auto?.id == now.id }, set: { presets.setAuto($0 ? now.id : nil) })) { Text("새 이미지를 열 때 자동으로").frame(maxWidth: .infinity, alignment: .leading) }
                    .toggleStyle(.switch).controlSize(.mini).transition(.opacity)
            } else if !on, presets.presets.isEmpty {
                Text("배경을 고르고 담아 두면 다음 이미지에도 한 번에 쓸 수 있습니다.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 동작

    private func pick(_ i: Int?) { editor.changeBackdrop { $0.backdrop = i } }
    private func apply(_ s: Stage) { editor.changeBackdrop { $0.stage = s } }
    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        if p.runModal() == .OK, let u = p.url { editor.usePicture(u) }
    }
    private func useDesktop() {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main, let u = NSWorkspace.shared.desktopImageURL(for: screen) else { HUD.show("바탕화면 사진을 찾을 수 없습니다"); return }
        editor.usePicture(u)
    }
    private var edge: Edge { editor.renderer.edge(editor.renderer.contentRect(editor.drawing), editor.drawing) }
    private var clear: Bool { edge.transparent }
    private var even: Bool { edge.uniform }
    private func same(_ a: CGFloat?, _ b: CGFloat?) -> Bool { a == nil ? b == nil : b.map { abs($0 - a!) < 0.001 } ?? false }

    // MARK: 조각

    private var solid: Color { let c = stage.solidColor; return Color(red: c[0], green: c[1], blue: c[2]) }
    private func bind<T>(_ key: WritableKeyPath<Stage, T>) -> Binding<T> {
        Binding(get: { editor.drawing.stage[keyPath: key] }, set: { v in editor.changeBackdrop { $0.stage[keyPath: key] = v } })
    }
    private func section(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 9) { Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary); content() }
    }
    private func slider(_ name: String, _ key: WritableKeyPath<Stage, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 8) {
            Text(name).frame(width: 54, alignment: .leading)
            Slider(value: bind(key), in: range).controlSize(.small).accessibilityLabel(name)
            Text("\(Int((stage[keyPath: key] / range.upperBound * 100).rounded()))").monospacedDigit().foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
        }
    }
    @ViewBuilder private func image(_ s: Stage) -> some View {
        if let t = editor.thumb(s, size: CGSize(width: 35, height: 35)) { Image(decorative: t, scale: 2) }
    }
    private func fill(_ name: String, _ i: Int, badge: String? = nil) -> some View {
        tile(name, stage.backdrop == i) {
            image(Stage(backdrop: i))
            if let badge { Image(systemName: badge).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 2) }
        } action: { pick(i) }
    }
    /// 고르면 안쪽이 살짝 줄고 둘레에 테두리가 생긴다.
    private func tile(_ name: String, _ on: Bool, size: CGSize = CGSize(width: 35, height: 35), @ViewBuilder _ content: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack { Color.primary.opacity(0.06); content() }
                .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
                .scaleEffect(on ? 0.84 : 1)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.88))
                .contentShape(Rectangle())
                .animation(still ? nil : .snappy(duration: 0.2), value: on)
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 마우스를 올리면 빼기 단추가 나온다.
private struct Removable<Content: View>: View {
    let name: String, remove: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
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
    @Environment(\.accessibilityReduceMotion) private var still
    private static let names = ["왼쪽 위", "위", "오른쪽 위", "왼쪽", "가운데", "오른쪽", "왼쪽 아래", "아래", "오른쪽 아래"]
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
