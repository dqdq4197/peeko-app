import AppKit
import SwiftUI

/// 색상, 채도, 밝기(0~1).
struct HSB: Equatable {
    var h: CGFloat, s: CGFloat, b: CGFloat

    init(h: CGFloat, s: CGFloat, b: CGFloat) { self.h = h; self.s = s; self.b = b }
    init(_ c: Color) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .red
        self.init(h: n.hueComponent, s: n.saturationComponent, b: n.brightnessComponent)
    }
    var ns: NSColor {
        // 색 공간이 달라지지 않게 sRGB 값으로 직접 바꾼다.
        let k = h * 6, c = b * s, m = b - c, x = c * (1 - abs(k.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, u): (CGFloat, CGFloat, CGFloat) = switch Int(k) % 6 { case 0: (c, x, 0); case 1: (x, c, 0); case 2: (0, c, x); case 3: (0, x, c); case 4: (x, 0, c); default: (c, 0, x) }
        return NSColor(srgbRed: r + m, green: g + m, blue: u + m, alpha: 1)
    }
    var color: Color { Color(nsColor: ns) }

    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "000000" }
        return [n.redComponent, n.greenComponent, n.blueComponent].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
    /// "#3B82F6", "3b82f6", "#38f"를 읽는다.
    static func color(hex text: String) -> Color? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, t.allSatisfy(\.isHexDigit), let v = Int(t, radix: 16) else { return nil }
        return Color(red: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// 최근에 고른 색. 새것이 앞에 온다.
struct RecentColors {
    static let key = "recentColors", limit = 7
    let defaults: UserDefaults
    var all: [String] { defaults.stringArray(forKey: Self.key) ?? [] }
    func add(_ hex: String) { defaults.set(Array(([hex] + all.filter { $0 != hex }).prefix(Self.limit)), forKey: Self.key) }
}

/// 사용자가 담아 둔 색. 자리를 외울 수 있게 담은 차례를 지킨다.
struct SavedColors {
    static let key = "savedColors", limit = 20
    let defaults: UserDefaults
    var all: [String] { Array((defaults.stringArray(forKey: Self.key) ?? []).prefix(Self.limit)) }
    func add(_ hex: String) { let a = all; if !a.contains(hex), a.count < Self.limit { defaults.set(a + [hex], forKey: Self.key) } }
    func remove(_ hex: String) { defaults.set(all.filter { $0 != hex }, forKey: Self.key) }
}

/// 색을 고르는 팝업. 고르는 대로 바로 입혀진다.
struct ColorPalette: View {
    @Binding var color: Color
    var recent: RecentColors
    @LocalState private var now = HSB(h: 0, s: 1, b: 1)
    @LocalState private var sent = ""
    @LocalState private var started = ""
    @LocalState private var text = ""
    @LocalState private var shown: [String]
    @LocalState private var mine: [String]
    @LocalState private var held: Part?
    @FocusState private var typing: Bool
    @Still private var still

    private enum Part { case field, hue }
    static let width: CGFloat = 220, field: CGFloat = 138, strip: CGFloat = 14
    private static let rainbow = (0...6).map { HSB(h: CGFloat($0) / 6, s: 1, b: 1).color }

    /// 최근 색을 처음부터 넣어 두어, 열리는 동안 팝업 크기가 바뀌지 않게 한다.
    init(color: Binding<Color>, recent: RecentColors = RecentColors(defaults: Editor.store)) {
        _color = color; self.recent = recent
        _shown = LocalState(initialValue: recent.all)
        _mine = LocalState(initialValue: SavedColors(defaults: recent.defaults).all)
    }
    private var saved: SavedColors { SavedColors(defaults: recent.defaults) }
    private func change(_ edit: () -> Void) { edit(); withAnimation(still ? nil : .snappy(duration: 0.25)) { mine = saved.all } }

    var body: some View {
        VStack(spacing: 12) {
            shades
            hue
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(now.color).frame(width: 30, height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.14)))
                    .accessibilityLabel("고른 색 #\(HSB.hex(now.color))")
                HStack(spacing: 3) {
                    Text("#").foregroundStyle(.tertiary)
                    TextField("색상 코드", text: $text).textFieldStyle(.plain).labelsHidden().focused($typing)
                        .onSubmit { if let c = HSB.color(hex: text) { choose(c) } else { text = HSB.hex(now.color) } }
                }
                .font(.system(size: 12, weight: .medium, design: .monospaced)).padding(.horizontal, 10).frame(height: 30)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5).opacity(typing ? 1 : 0))
                Button(action: sample) { Image(systemName: "eyedropper").font(.system(size: 13, weight: .medium)).frame(width: 32, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0.07, tint: .primary)).help("화면에서 색 뽑기").accessibilityLabel("화면에서 색 뽑기")
            }
            row(L("내 색")) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: (Self.width - 26 * 7) / 6), count: 7), alignment: .leading, spacing: 4) {
                    keep
                    ForEach(mine, id: \.self) { hex in
                        dot(hex, L("내 색")).contextMenu { Button("내 색에서 빼기") { change { saved.remove(hex) } } }
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
            }
            if !shown.isEmpty {
                row(L("최근")) {
                    HStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element) { i, hex in
                            if i > 0 { Spacer(minLength: 0) }
                            dot(hex, L("최근 색"))
                        }
                        ForEach(shown.count..<max(shown.count, RecentColors.limit), id: \.self) { _ in Spacer(minLength: 0); Color.clear.frame(width: 26, height: 26) }
                    }
                }
            }
        }
        .frame(width: Self.width).padding(14)
        .animation(still ? nil : .snappy(duration: 0.18), value: held)
        .onAppear { now = HSB(color); text = HSB.hex(color); sent = text; started = text; DispatchQueue.main.async { typing = false } }
        // 실행 취소처럼 밖에서 바뀐 색만 받아들인다. 내가 보낸 색이면 무채색에서도 색상 자리가 남는다.
        .onChange(of: HSB.hex(color)) { _, hex in if hex != sent { now = HSB(color); sent = hex; text = hex } }
        .onDisappear { let hex = HSB.hex(color); if hex != started { recent.add(hex) } }
    }

    private func row(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 3)
            content()
        }.frame(width: Self.width, alignment: .leading)
    }
    private func dot(_ hex: String, _ kind: String) -> some View {
        let on = hex == HSB.hex(now.color)
        return Button { if let c = HSB.color(hex: hex) { choose(c) } } label: {
            Circle().fill(HSB.color(hex: hex) ?? .clear).overlay(Circle().strokeBorder(.primary.opacity(0.16)))
                .frame(width: 18, height: 18).scaleEffect(on ? 0.85 : 1)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).frame(width: 24, height: 24).opacity(on ? 1 : 0))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("#\(hex)").accessibilityLabel("\(kind) #\(hex)").accessibilityAddTraits(on ? .isSelected : [])
    }
    /// 지금 색을 담는다. 이미 담은 색이면 뺀다.
    private var keep: some View {
        let hex = HSB.hex(now.color), has = mine.contains(hex), full = !has && mine.count >= SavedColors.limit
        let name = has ? L("내 색에서 빼기") : full ? L("\(SavedColors.limit)개까지 담을 수 있습니다") : L("지금 색 담기")
        return Button {
            // 화면을 그릴 때 본 색이 아니라 누른 순간의 색으로 정한다. 그리기가 늦으면 둘이 다를 수 있다.
            let hex = HSB.hex(color)
            change { if saved.all.contains(hex) { saved.remove(hex) } else { saved.add(hex) } }
        } label: {
            Image(systemName: has ? "minus" : "plus").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace)).frame(width: 19, height: 19)
                .overlay(Circle().strokeBorder(.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [2.6, 2.2])))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).disabled(full).opacity(full ? 0.4 : 1).help(name).accessibilityLabel(name)
    }

    private var shades: some View {
        ZStack {
            HSB(h: now.h, s: 1, b: 1).color
            LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        .overlay(alignment: .topLeading) {
            knob(now.color, held == .field ? 24 : 17).position(x: now.s * Self.width, y: (1 - now.b) * Self.field)
        }
        .frame(width: Self.width, height: Self.field).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { d in
            held = .field; typing = false
            send { $0.s = part(d.location.x, Self.width); $0.b = 1 - part(d.location.y, Self.field) }
        }.onEnded { _ in held = nil })
        .accessibilityElement().accessibilityLabel("채도와 밝기").accessibilityValue("채도 \(Int(now.s * 100)), 밝기 \(Int(now.b * 100))")
        .accessibilityAdjustableAction { a in send { $0.b = min(1, max(0, $0.b + (a == .increment ? 0.05 : -0.05))) } }
    }
    private var hue: some View {
        let r = Self.strip / 2
        return Capsule().fill(LinearGradient(colors: Self.rainbow, startPoint: UnitPoint(x: r / Self.width, y: 0), endPoint: UnitPoint(x: 1 - r / Self.width, y: 0)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.1)))
            .overlay(alignment: .topLeading) { knob(HSB(h: now.h, s: 1, b: 1).color, held == .hue ? 22 : 18).position(x: r + now.h * (Self.width - r * 2), y: r) }
            .frame(width: Self.width, height: Self.strip).contentShape(Rectangle().inset(by: -5))
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                held = .hue; typing = false
                send { $0.h = min(0.9999, part(d.location.x - r, Self.width - r * 2)) }
            }.onEnded { _ in held = nil })
            .accessibilityElement().accessibilityLabel("색상").accessibilityValue("\(Int(now.h * 360))도")
            .accessibilityAdjustableAction { a in send { $0.h = min(0.9999, max(0, $0.h + (a == .increment ? 0.02 : -0.02))) } }
    }
    private func knob(_ c: Color, _ size: CGFloat) -> some View {
        Circle().fill(c).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).frame(width: size, height: size).shadow(color: .black.opacity(0.35), radius: 2, y: 0.5)
    }
    private func part(_ v: CGFloat, _ length: CGFloat) -> CGFloat { min(1, max(0, v / length)) }

    private func send(_ change: (inout HSB) -> Void) {
        change(&now)
        let c = now.color
        sent = HSB.hex(c); text = sent
        if HSB.hex(color) != sent { color = c }
    }
    private func choose(_ c: Color) {
        let v = HSB(c)
        withAnimation(still ? nil : .snappy(duration: 0.25)) { now = HSB(h: v.s == 0 || v.b == 0 ? now.h : v.h, s: v.s, b: v.b) }
        sent = HSB.hex(c); text = sent
        color = c
    }
    /// 뽑는 동안 팝업이 닫혀도 색은 그대로 입혀진다.
    private func sample() {
        let target = $color, recent = recent
        NSColorSampler().show { picked in
            guard let n = picked?.usingColorSpace(.sRGB) else { return }
            let c = Color(.sRGB, red: n.redComponent, green: n.greenComponent, blue: n.blueComponent)
            MainActor.assumeIsolated { target.wrappedValue = c; recent.add(HSB.hex(c)) }
        }
    }
}
