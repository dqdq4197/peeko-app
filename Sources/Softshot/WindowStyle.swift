import AppKit
import ScreenCaptureKit
import SwiftUI

/// 창을 찍을 때 둘레를 어떻게 할지.
enum WindowStyle: String, CaseIterable {
    case plain, shadow, wallpaper
    var title: String { switch self { case .plain: "창만"; case .shadow: "그림자"; case .wallpaper: "바탕화면" } }
    var note: String {
        switch self {
        case .plain: "창 모양 그대로 찍습니다. 둥근 모서리 밖은 투명합니다."
        case .shadow: "투명한 배경에 그림자를 넣습니다. 문서나 슬라이드에 얹기 좋습니다."
        case .wallpaper: "지금 쓰는 바탕화면 위에 놓인 모습으로 찍습니다. 뒤에 있는 다른 창은 나오지 않습니다."
        }
    }
    /// ⇧를 누른 채 찍을 때 쓰는 모양.
    var swapped: WindowStyle { self == .wallpaper ? .shadow : .wallpaper }

    static func load(_ d: UserDefaults = .standard) -> WindowStyle { d.string(forKey: Pref.windowStyle).flatMap(WindowStyle.init) ?? .plain }
    static let paddings: ClosedRange<Double> = 16...120, padding = 48.0

    /// 그림자가 잘리지 않는 가장 좁은 둘레(pt).
    private static let blur: CGFloat = 28, drop: CGFloat = 10
    static var shadowMargin: CGFloat { blur + drop + 2 }

    /// 찍은 창의 둘레를 꾸민다. padding은 바탕화면을 둘 때만 쓴다.
    func dress(_ window: CGImage, scale: CGFloat, padding: CGFloat, paper: CGImage?) -> CGImage? {
        if self == .plain { return window }
        let m = ((self == .shadow ? Self.shadowMargin : padding) * scale).rounded()
        let w = window.width + Int(m) * 2, h = window.height + Int(m) * 2
        let space = window.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        if self == .wallpaper {
            let all = CGRect(x: 0, y: 0, width: w, height: h)
            c.setFillColor(CGColor(gray: 0.35, alpha: 1)); c.fill(all)
            if let paper {
                let k = max(all.width / CGFloat(paper.width), all.height / CGFloat(paper.height)), s = CGSize(width: CGFloat(paper.width) * k, height: CGFloat(paper.height) * k)
                c.draw(paper, in: CGRect(x: all.midX - s.width / 2, y: all.midY - s.height / 2, width: s.width, height: s.height))
            }
        }
        c.setShadow(offset: CGSize(width: 0, height: -Self.drop * scale), blur: Self.blur * scale, color: CGColor(gray: 0, alpha: 0.45))
        c.draw(window, in: CGRect(x: m, y: m, width: CGFloat(window.width), height: CGFloat(window.height)))
        return c.makeImage()
    }
}

extension Capture {
    /// 창을 찍어 고른 모양으로 꾸민다.
    static func image(ofWindow id: CGWindowID, on screen: NSScreen, style: WindowStyle) async throws -> CGImage {
        let scale = screen.backingScaleFactor, window = try await image(ofWindow: id, scale: scale)
        let paper = style == .wallpaper ? await wallpaper(of: screen) : nil
        let d = UserDefaults.standard, saved = d.object(forKey: Pref.windowPadding) as? Double ?? WindowStyle.padding
        let padding = min(WindowStyle.paddings.upperBound, max(WindowStyle.paddings.lowerBound, saved))
        guard let made = style.dress(window, scale: scale, padding: padding, paper: paper) else { throw CaptureError("창 둘레를 꾸미지 못했습니다.") }
        return made
    }
    /// 아이콘과 창을 뺀 바탕화면. 움직이는 바탕화면도 보이는 그대로 찍힌다.
    static func wallpaper(of screen: NSScreen) async -> CGImage? {
        if let content = try? await content(), let display = content.displays.first(where: { $0.displayID == screen.displayID }) {
            let back = content.windows.filter { $0.windowLayer <= Int(CGWindowLevelForKey(.desktopWindow)) }
            if !back.isEmpty {
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.width = Int(screen.frame.width * screen.backingScaleFactor)
                config.height = Int(screen.frame.height * screen.backingScaleFactor)
                if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, including: back), configuration: config) { return i }
            }
        }
        return NSWorkspace.shared.desktopImageURL(for: screen).flatMap { NSImage(contentsOf: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }
}

struct WindowStylePicker: View {
    @AppStorage(Pref.windowStyle) private var raw = WindowStyle.plain.rawValue
    @AppStorage(Pref.windowPadding) private var padding = WindowStyle.padding
    @Environment(\.accessibilityReduceMotion) private var still
    private var style: WindowStyle { WindowStyle(rawValue: raw) ?? .plain }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ForEach(WindowStyle.allCases, id: \.self) { s in
                    PictureChoice(title: s.title, note: s.note, on: s == style) { withAnimation(still ? nil : .snappy(duration: 0.25)) { raw = s.rawValue } } picture: {
                        WindowPicture(style: s, padding: padding)
                    }
                }
            }
            Text(style.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading).id(style).transition(.opacity)
        }.padding(.vertical, 4)
        if style == .wallpaper {
            LabeledContent("여백") {
                HStack(spacing: 10) {
                    Slider(value: $padding, in: WindowStyle.paddings).frame(width: 190).accessibilityLabel("여백")
                    Text("\(Int(padding))pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
}

/// 설정에서 그림으로 고르는 한 칸.
struct PictureChoice<P: View>: View {
    let title: String, note: String, on: Bool, pick: () -> Void
    @ViewBuilder let picture: () -> P
    var body: some View {
        Button(action: pick) {
            VStack(spacing: 7) {
                picture().frame(height: 88).frame(maxWidth: .infinity)
                    .background(.primary.opacity(on ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.accentColor : .primary.opacity(0.08), lineWidth: on ? 2.5 : 1) }
                Text(title).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: 0, tint: .clear))
        .accessibilityLabel(title).accessibilityHint(note).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct WindowPicture: View {
    let style: WindowStyle, padding: Double
    var body: some View {
        ZStack {
            if style == .wallpaper {
                LinearGradient(colors: [Color(red: 0.98, green: 0.72, blue: 0.74), Color(red: 0.66, green: 0.62, blue: 0.93)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(width: 60 + inset * 2, height: 38 + inset * 2).clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Checker().frame(width: 92, height: 66).clipShape(RoundedRectangle(cornerRadius: 3))
            }
            window.compositingGroup().shadow(color: .black.opacity(style == .plain ? 0 : 0.5), radius: style == .plain ? 0 : 5, y: 3)
        }.accessibilityHidden(true)
    }
    /// 여백을 바꾸면 그림의 둘레도 함께 넓어진다.
    private var inset: CGFloat { 5 + 13 * (padding - WindowStyle.paddings.lowerBound) / (WindowStyle.paddings.upperBound - WindowStyle.paddings.lowerBound) }
    private var window: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2.5) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 4, height: 4) } }
            Capsule().fill(Color(white: 0.75)).frame(width: 36, height: 3)
            Capsule().fill(Color(white: 0.85)).frame(width: 26, height: 3)
            Spacer(minLength: 0)
        }
        .padding(6).frame(width: 60, height: 38, alignment: .topLeading)
        .background(.white, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
    /// 투명한 곳을 나타내는 바둑무늬.
    private struct Checker: View {
        var body: some View {
            Canvas { c, size in
                c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.92)))
                for y in 0...Int(size.height / 6) { for x in 0...Int(size.width / 6) where (x + y) % 2 == 0 {
                    c.fill(Path(CGRect(x: x * 6, y: y * 6, width: 6, height: 6)), with: .color(Color(white: 0.78)))
                } }
            }
        }
    }
}
