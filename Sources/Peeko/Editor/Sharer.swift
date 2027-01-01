import AppKit
import SwiftUI

/// 편집한 이미지를 저장하지 않고 바로 보낸다. 형식과 크기는 저장할 때와 같은 것을 쓴다.
@MainActor
final class Sharer: NSObject, ObservableObject {
    enum Way: CaseIterable { case airdrop, message, mail, more
        var name: String { switch self { case .airdrop: "AirDrop"; case .message: L("메시지"); case .mail: L("메일"); case .more: L("더 보기") } }
        var service: NSSharingService? {
            switch self { case .airdrop: NSSharingService(named: .sendViaAirDrop); case .message: NSSharingService(named: .composeMessage); case .mail: NSSharingService(named: .composeEmail); case .more: nil }
        }
    }
    /// 보낼 것. 완성본에는 가린 것과 잘라 낸 것이 남지 않는다.
    enum What { case finished, work }
    @Published var what = What.finished
    private let finished: () async -> URL?
    /// 이어서 편집할 파일을 만든다.
    var editable: () async -> URL? = { nil }
    /// 날아가는 그림.
    var shot: () -> CGImage? = { nil }
    /// 만드는 데 오래 걸려서 팝업을 먼저 닫는지. 그동안의 모습과 그만두기는 편집 창이 맡는다.
    private let long: Bool
    /// 보내는 창이 뜰 때 이미지가 여기서 나와 날아간다.
    weak var window: NSWindow?
    var frame: () -> CGRect = { .zero }
    /// 실제로 보낸 뒤에 부른다.
    var shared: () -> Void = {}
    /// 시스템의 공유 목록이 매달릴 자리.
    let anchor = NSView()
    /// 파일이 만들어지기를 기다리는 곳.
    @Published private(set) var waiting: Way?
    private var job: Task<Void, Never>?
    /// 점검에서는 실제로 보내지 않고 여기로 받는다.
    var perform: ((Way, URL) -> Void)?
    private var picker: NSSharingServicePicker?, service: NSSharingService?

    init(exporter: Exporter) { finished = { await exporter.file() }; long = false; super.init(); shot = { exporter.shot } }
    init(long make: @escaping () async -> URL?) { finished = make; long = true }

    /// 건넬 파일을 두는 곳. 하루가 지나면 치운다.
    nonisolated static let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("Peeko-export", isDirectory: true)
    static func place(_ name: String, _ ext: String) -> URL {
        try? FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        return outbox.appendingPathComponent(name).appendingPathExtension(ext)
    }
    static func temp(_ name: String, _ ext: String, _ write: (URL) throws -> Void) -> URL? {
        let u = place(name, ext)
        do { try write(u); return u } catch { return nil }
    }

    /// 파일이 준비되면 팝업을 닫고 보내는 창을 연다.
    func send(_ way: Way, close: @escaping () -> Void) {
        guard waiting == nil else { return }
        waiting = way
        let make = what == .work ? editable : finished
        if long { close() }
        job = Task {
            let file = await make()
            guard !Task.isCancelled else { return }
            waiting = nil
            guard let file else { if !long { HUD.show(L("공유할 파일을 만들지 못했습니다")) }; return }
            if !long { close() }
            // 팝업이 접힌 다음에 떠야 보내는 창이 가려지거나 함께 닫히지 않는다.
            try? await Moment.wait(0.22)
            begin(way, file)
        }
    }
    /// 기다리는 동안 팝업을 닫으면 그만둔다.
    func cancel() { if waiting != nil, !long { job?.cancel(); waiting = nil } }

    func closePicker() { picker?.close(); picker = nil }
    private func begin(_ way: Way, _ file: URL) {
        if let perform { perform(way, file); return }
        guard let s = way.service else {
            let p = NSSharingServicePicker(items: [file])
            p.delegate = self
            picker = p
            p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            return
        }
        guard s.canPerform(withItems: [file]) else { HUD.show(L("이 Mac에서 \(way.name)을(를) 쓸 수 없습니다")); return }
        s.delegate = self
        service = s
        s.perform(withItems: [file])
    }
}

extension Sharer: @preconcurrency NSSharingServicePickerDelegate, @preconcurrency NSSharingServiceDelegate {
    func sharingServicePicker(_ p: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { service = nil; shared(); HUD.show(L("공유했습니다")) }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        service = nil
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSUserCancelledError { return }   // 직접 그만둔 것은 알릴 일이 아니다.
        HUD.show(L("공유하지 못했습니다: \(e.localizedDescription)"))
    }
    func sharingService(_ s: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect { frame() }
    func sharingService(_ s: NSSharingService, transitionImageForShareItem item: Any, contentRect: UnsafeMutablePointer<NSRect>) -> NSImage? {
        shot().map { NSImage(cgImage: $0, size: .zero) }
    }
    func sharingService(_ s: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        sharingContentScope.pointee = .item
        return window
    }
}

/// SwiftUI 단추 뒤에 두는 자리.
struct AnchorView: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// 공유 단추에서 열리는 팝업. 보낼 이미지를 보여 주고, 자주 쓰는 곳은 바로 누르게 한다.
struct SharePanel: View {
    @ObservedObject var exporter: Exporter
    @ObservedObject var sharer: Sharer
    var saveWork: () -> Void = {}
    let close: () -> Void
    @LocalState private var adjusting = false
    @Still private var still

    var body: some View {
        let o = exporter.options
        VStack(alignment: .leading, spacing: 12) {
            // 무엇을 고르든 위의 것은 제자리에 있고 맨 아래 줄만 바뀐다. 누른 줄이 손 밑에서 움직이지 않게 한다.
            ExportPreview(exporter: exporter, still: sharer.what == .work)
            ShareChoice(sharer: sharer, finished: ("photo", L("누구나 열 수 있는 \(o.format.name)")), work: L("Peeko가 있는 Mac에서 이어서"),
                        safe: L("가리거나 잘라 낸 부분의 원본은 들어가지 않습니다."), warning: L("가리거나 잘라 낸 부분의 원본도 들어갑니다.\n믿을 수 있는 사람에게만 보내세요."))
            ShareTiles(sharer: sharer, close: close)
            if sharer.what == .work { SaveWorkRow(action: saveWork) } else { VStack(alignment: .leading, spacing: 12) {
                Button { adjusting.toggle() } label: {
                    HStack(spacing: 6) {
                        Text("형식과 크기")
                        Spacer(minLength: 0)
                        Text(detail).monospacedDigit().foregroundStyle(.secondary).contentTransition(still ? .identity : .numericText())
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(.secondary).rotationEffect(.degrees(adjusting ? 180 : 0))
                    }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0.05, tint: .primary)).accessibilityLabel("형식과 크기, \(detail)")
                if adjusting { ExportControls(exporter: exporter).transition(.opacity) }
            } }
        }
        .font(.system(size: 12)).padding(14).frame(width: 288)
        .onDisappear { sharer.what = .finished }
        .animation(still ? nil : .snappy(duration: 0.22), value: sharer.what)
        .animation(still ? nil : .snappy(duration: 0.22), value: adjusting)
        .animation(still ? nil : .snappy(duration: 0.22), value: o)
        .animation(still ? nil : .snappy(duration: 0.22), value: exporter.width)
    }
    private var detail: String {
        guard let s = exporter.source else { return exporter.options.format.name }
        let now = exporter.options.size(s.width, s.height, width: exporter.width)
        return "\(exporter.options.format.name) · \(String(now.w)) × \(String(now.h))"
    }
}

/// 완성본을 보낼지, 이어서 편집할 파일을 보낼지. 늘 완성본이 먼저 골라져 있어 원본이 실수로 나가지 않는다.
struct ShareChoice: View {
    @ObservedObject var sharer: Sharer
    let finished: (symbol: String, note: String), work: String, safe: String, warning: String
    @Still private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(.finished, finished.symbol, L("완성본"), finished.note)
            row(.work, "square.and.pencil", L("이어서 편집할 파일"), work)
            Group {
                if sharer.what == .work { Label { Text(warning) } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) } } else { Text(safe) }
            }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .topLeading).padding(.top, 4).id(sharer.what).transition(.opacity)
        }
        .animation(still ? nil : .snappy(duration: 0.22), value: sharer.what)
    }
    private func row(_ w: Sharer.What, _ symbol: String, _ title: String, _ note: String) -> some View {
        let on = sharer.what == w
        return Button { sharer.what = w } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.white : .primary.opacity(0.7)).frame(width: 30, height: 30)
                    .background(on ? Color.accentColor : .primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 46).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(fill: on ? 0.05 : 0, tint: .primary))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Color.accentColor : .primary.opacity(0.1), lineWidth: on ? 1.5 : 1).allowsHitTesting(false) }
        .disabled(sharer.waiting != nil).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ShareTiles: View {
    @ObservedObject var sharer: Sharer
    let close: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Sharer.Way.allCases, id: \.self) { way in
                ShareTile(way: way, busy: sharer.waiting == way) { sharer.send(way, close: close) }
                    .disabled(sharer.waiting != nil && sharer.waiting != way)
            }
        }
    }
}

struct SaveWorkRow: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { Text("이 Mac에 저장…"); Spacer(minLength: 0); Text("⇧⌘S").foregroundStyle(.secondary) }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0.05, tint: .primary))
    }
}

/// 동영상 편집기의 공유 팝업.
struct FilmSharePanel: View {
    @Bindable var model: MovieModel
    @ObservedObject var sharer: Sharer
    let close: () -> Void
    @LocalState private var size: Int64 = 0
    @Still private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FilmPreview(image: model.renderer.base, seconds: model.trim.end - model.trim.start)
            ShareChoice(sharer: sharer, finished: ("film", L("누구나 볼 수 있는 동영상\(model.size(.movie(model.quality, model.rate(model.quality))).map { " · \($0)" } ?? "")")), work: L("Peeko가 있는 Mac에서 이어서\(size > 0 ? " · \(DiskRoom.text(size))" : "")"),
                        safe: L("잘라 낸 장면과 소리는 들어가지 않습니다."), warning: L("잘라 낸 장면과 소리의 원본도 들어갑니다.\n믿을 수 있는 사람에게만 보내세요."))
            ShareTiles(sharer: sharer, close: close)
            if sharer.what == .work { SaveWorkRow { close(); model.saveWork() } } else {
                Menu {
                    Picker("화질", selection: $model.quality) { ForEach(MovieExport.Quality.allCases) { Text(MovieEditorView.label($0, model, size: true)).tag($0) } }.pickerStyle(.inline).labelsHidden()
                    let all = Pace.choices(source: model.sourceRate)
                    if all.count > 1 { Picker("초당 장수", selection: Binding(get: { model.rate(model.quality) }, set: { model.pace = $0 })) { ForEach(all, id: \.self) { Text($0 == all[0] ? "원본 \($0)장" : "\($0)장").tag($0) } }.pickerStyle(.inline) }
                } label: {
                    HStack(spacing: 6) {
                        Text("화질"); Spacer(minLength: 0); Text(MovieEditorView.label(model.quality, model)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(.secondary)
                    }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(BarButtonStyle(fill: 0.05, tint: .primary))
            }
        }
        .font(.system(size: 12)).padding(14).frame(width: 288)
        .onDisappear { sharer.what = .finished }
        .animation(still ? nil : .snappy(duration: 0.22), value: sharer.what)
        .task { let u = model.url, f = model.film; size = await Task.detached { FilmPack.size(u, film: f) }.value }
    }
}

/// 보낼 동영상의 첫 장면과 길이. 이미지의 미리보기와 같은 모양이다.
private struct FilmPreview: View {
    let image: CGImage, seconds: Double
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.05))
            Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4)).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(HistoryFacts(pixels: .zero, seconds: seconds).length ?? "").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.white).padding(.horizontal, 7).frame(height: 20).background(Color(white: 0.13).opacity(0.92), in: Capsule()).padding(7)
        }.frame(height: 140)
    }
}

private struct ShareTile: View {
    let way: Sharer.Way, busy: Bool, action: () -> Void
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    icon.opacity(busy ? 0.25 : 1).scaleEffect(over && !still ? 1.08 : 1)
                    if busy { ProgressView().controlSize(.small) }
                }.frame(width: 38, height: 38)
                Text(way.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 70).contentShape(Rectangle())
            .animation(still ? nil : .snappy(duration: 0.18), value: over)
            .animation(.easeOut(duration: 0.12), value: busy)
        }
        .buttonStyle(BarButtonStyle(fill: busy ? 0.08 : 0, tint: .primary) { over = $0 })
        .help(way == .more ? "이 Mac에서 공유할 수 있는 다른 앱" : "\(way.name)(으)로 보내기").accessibilityLabel(way == .more ? "공유할 곳 더 보기" : "\(way.name)로 보내기")
    }
    @ViewBuilder private var icon: some View {
        if let image = way.service?.image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: 36, height: 36) } else {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(.primary.opacity(0.7)).frame(width: 34, height: 34).background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        }
    }
}
