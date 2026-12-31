import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 저장할 형식과 크기. 마지막에 고른 값을 다음에도 쓴다.
struct ExportOptions: Codable, Equatable {
    enum Format: String, Codable, CaseIterable { case png, jpeg, heic
        var name: String { rawValue.uppercased() }
        var ext: String { self == .jpeg ? "jpg" : rawValue }
        var type: UTType { switch self { case .png: .png; case .jpeg: .jpeg; case .heic: .heic } }
        var hint: String { switch self { case .png: L("원본 그대로, 투명한 곳 유지"); case .jpeg: L("어디서나 열림, 투명한 곳은 흰색"); case .heic: L("가장 작음, 투명한 곳 유지") } }
    }
    var format = Format.png
    var quality: CGFloat = 0.85
    var percent = 100

    func size(_ w: Int, _ h: Int, width: Int? = nil) -> (w: Int, h: Int) {
        let k = width.map { CGFloat($0) / CGFloat(w) } ?? CGFloat(percent) / 100
        return (max(1, Int((CGFloat(w) * k).rounded())), max(1, Int((CGFloat(h) * k).rounded())))
    }
    /// 이미지를 줄이고 고른 형식으로 바꾼다. width를 주면 비율 대신 그 너비에 맞춘다.
    func encode(_ image: CGImage, scale: CGFloat, width: Int? = nil) -> Data? {
        let (w, h) = size(image.width, image.height, width: width)
        var out = image
        if w != image.width || h != image.height || format == .jpeg {
            guard let c = Renderer.bitmap(w, h) else { return nil }
            c.interpolationQuality = .high
            // JPEG에는 투명이 없다. 그냥 두면 검게 나온다.
            if format == .jpeg { c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let made = c.makeImage() else { return nil }
            out = made
        }
        let data = NSMutableData(), dpi = 72 * max(1, scale * CGFloat(w) / CGFloat(image.width))
        guard let d = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, out, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi, kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
}

@MainActor
final class Exporter: ObservableObject {
    private static let key = "exportOptions"
    private let defaults: UserDefaults?
    @Published var options: ExportOptions { didSet {
        if options.percent != oldValue.percent { width = nil }
        if options != oldValue { if let d = try? JSONEncoder().encode(options) { defaults?.set(d, forKey: Self.key) }; refresh() }
    } }
    /// 직접 적은 너비. 이 창에서만 쓴다.
    @Published var width: Int? { didSet { if width != oldValue { refresh() } } }
    struct Result { var data: Data, preview: CGImage, w: Int, h: Int }
    @Published private(set) var result: Result?
    @Published private(set) var working = false
    private(set) var source: CGImage?
    private var scale: CGFloat = 1
    private var name = "Peeko"
    private var job: Task<Void, Never>?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        var o = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ExportOptions.self, from: $0) } ?? ExportOptions()
        if !o.quality.isFinite { o.quality = 0.85 }
        o.quality = min(1, max(0.3, o.quality)); o.percent = min(100, max(10, o.percent))
        options = o
    }
    /// 저장 버튼 이름표에 붙일 말. 기본값이면 없다.
    var summary: String? {
        options.format == .png && options.percent == 100 && width == nil ? nil : "\(options.format.name) \(width.map { "\($0)px" } ?? "\(options.percent)%")"
    }
    func open(_ image: CGImage?, scale: CGFloat, name: String) { source = image; self.scale = scale; self.name = name; result = nil; refresh() }
    func close() { job?.cancel(); source = nil; result = nil; working = false }
    func setWidth(_ w: Int) { if let s = source { width = w >= s.width ? nil : max(16, w); if w >= s.width { options.percent = 100 } } }

    /// 예상 결과를 만든다. 슬라이더를 끄는 동안에는 잠깐 기다렸다가 마지막 값만 만든다.
    private func refresh() {
        job?.cancel()
        guard let source else { return }
        let o = options, w = width, k = scale
        working = true
        job = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) { () -> Result? in
                guard let d = o.encode(source, scale: k, width: w), let s = CGImageSourceCreateWithData(d as CFData, nil),
                      let p = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 520] as CFDictionary) else { return nil }
                let size = o.size(source.width, source.height, width: w)
                return Result(data: d, preview: p, w: size.w, h: size.h)
            }.value
            guard !Task.isCancelled else { return }
            result = made
            working = false
        }
    }
    /// 다른 앱에 건넬 파일. 아직 만드는 중이면 없다.
    private func write() -> URL? {
        let folder = Sharer.outbox
        let url = folder.appendingPathComponent(name).appendingPathExtension(options.format.ext)
        guard !working, let data = result?.data, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        shot = result?.preview
        return url
    }
    /// 마지막으로 건넨 파일의 작은 그림. 팝업을 닫은 뒤에도 남는다.
    private(set) var shot: CGImage?
    /// 만드는 중이면 기다렸다가 건넨다.
    func file() async -> URL? {
        while working { try? await Task.sleep(for: .milliseconds(15)); if Task.isCancelled { return nil } }
        return write()
    }
    /// 미리보기를 다른 앱으로 끌 때 건넬 파일.
    func dragItem() -> NSItemProvider { write().flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
    static func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
}

/// 저장 버튼 옆에서 열리는 내보내기 설정.
struct ExportPanel: View {
    @ObservedObject var exporter: Exporter
    let save: () -> Void, saveAs: () -> Void
    var saveProject: () -> Void = {}
    @Still private var still
    var body: some View {
        let o = exporter.options
        VStack(alignment: .leading, spacing: 12) {
            ExportPreview(exporter: exporter)
            ExportControls(exporter: exporter)
            HStack(spacing: 8) {
                Button(action: saveAs) { Text("다른 곳에…").frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0.08, tint: .primary))
                Button(action: save) {
                    Text("\(Library.shelfName)에 저장").fontWeight(.semibold).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 30)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary))
            }
            Divider()
            Button(action: saveProject) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 13, weight: .medium)).frame(width: 18)
                    Text("이어서 편집할 파일로 저장…")
                    Spacer(minLength: 0)
                    Text("⇧⌘S").foregroundStyle(.secondary)
                }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
            }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help("다른 Mac의 Peeko에서도 그대로 이어서 고칠 수 있습니다").padding(.vertical, -4)
        }
        .font(.system(size: 12)).padding(14).frame(width: 288)
        .animation(still ? nil : .snappy(duration: 0.22), value: o)
        .animation(still ? nil : .snappy(duration: 0.22), value: exporter.width)
    }
}

/// 형식, 품질, 크기. 저장과 공유가 함께 쓴다.
struct ExportControls: View {
    @ObservedObject var exporter: Exporter
    private static let percents = [100, 75, 50, 25]
    var body: some View {
        let o = exporter.options, lossy = o.format != .png
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Segments(count: ExportOptions.Format.allCases.count, selected: ExportOptions.Format.allCases.firstIndex(of: o.format), tint: .primary, cell: nil,
                         name: { ExportOptions.Format.allCases[$0].name }, pick: { exporter.options.format = ExportOptions.Format.allCases[$0] }) {
                    Text(ExportOptions.Format.allCases[$0].name).font(.system(size: 11.5, weight: .semibold))
                }
                Text(o.format.hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if lossy {
                FillSlider(name: L("품질"), value: $exporter.options.quality, range: 0.3...1, normal: 0.85, shown: { Int(($0 * 100).rounded()) }).transition(.opacity)
            }
            HStack(spacing: 8) {
                Text("크기").frame(width: 32, alignment: .leading)
                Segments(count: Self.percents.count, selected: exporter.width == nil ? Self.percents.firstIndex(of: o.percent) : nil, tint: .primary, cell: nil,
                         name: { "\(Self.percents[$0])%" }, pick: { exporter.width = nil; exporter.options.percent = Self.percents[$0] }) {
                    Text("\(Self.percents[$0])%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                }
            }
            if let s = exporter.source {
                let now = o.size(s.width, s.height, width: exporter.width)
                HStack(spacing: 6) {
                    Text("너비").frame(width: 32, alignment: .leading)
                    TextField("너비", value: Binding(get: { now.w }, set: { if $0 != now.w { exporter.setWidth($0) } }), format: .number.grouping(.never))
                        .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().labelsHidden()
                        .frame(width: 58, height: 24).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7)).accessibilityLabel("너비")
                    Text("× \(String(now.h)) px").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 만들어질 파일의 모습과 용량. 다른 앱으로 끌어다 놓을 수도 있다.
struct ExportPreview: View {
    @ObservedObject var exporter: Exporter
    /// 다른 것을 보내려고 보여 주기만 할 때. 크기와 끌기는 이 그림의 것이라 숨긴다.
    var still = false
    @Still private var calm
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.05))
            if let r = exporter.result {
                Image(decorative: r.preview, scale: 2).resizable().scaledToFit().padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(exporter.working ? 0.55 : 1)
                if !still { Text(Exporter.bytes(r.data.count)).font(.system(size: 11, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(.white).padding(.horizontal, 7).frame(height: 20).background(Color(white: 0.13).opacity(0.92), in: Capsule()).padding(7)
                    .accessibilityLabel("예상 크기 \(Exporter.bytes(r.data.count))").transition(.opacity) }
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .frame(height: 140)
        .contentShape(Rectangle()).onDrag { exporter.dragItem() }
        .help("다른 앱으로 끌어다 놓을 수 있습니다").allowsHitTesting(!still)
        .animation(calm ? nil : .easeOut(duration: 0.15), value: exporter.working)
    }
}
