import AppKit
import SwiftUI

/// 편집한 이미지를 저장하지 않고 바로 보낸다. 형식과 크기는 저장할 때와 같은 것을 쓴다.
@MainActor
final class Sharer: NSObject, ObservableObject {
    enum Way: CaseIterable { case airdrop, message, mail, more
        var name: String { switch self { case .airdrop: "AirDrop"; case .message: "메시지"; case .mail: "메일"; case .more: "더 보기" } }
        var service: NSSharingService? {
            switch self { case .airdrop: NSSharingService(named: .sendViaAirDrop); case .message: NSSharingService(named: .composeMessage); case .mail: NSSharingService(named: .composeEmail); case .more: nil }
        }
    }
    private let exporter: Exporter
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

    init(exporter: Exporter) { self.exporter = exporter }

    /// 파일이 준비되면 팝업을 닫고 보내는 창을 연다.
    func send(_ way: Way, close: @escaping () -> Void) {
        guard waiting == nil else { return }
        waiting = way
        job = Task {
            let file = await exporter.file()
            guard !Task.isCancelled else { return }
            waiting = nil
            guard let file else { HUD.show("공유할 파일을 만들지 못했습니다"); return }
            close()
            // 팝업이 접힌 다음에 떠야 보내는 창이 가려지거나 함께 닫히지 않는다.
            try? await Task.sleep(for: .milliseconds(220))
            begin(way, file)
        }
    }
    /// 기다리는 동안 팝업을 닫으면 그만둔다.
    func cancel() { if waiting != nil { job?.cancel(); waiting = nil } }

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
        guard s.canPerform(withItems: [file]) else { HUD.show("이 Mac에서 \(way.name)을(를) 쓸 수 없습니다"); return }
        s.delegate = self
        service = s
        s.perform(withItems: [file])
    }
}

extension Sharer: @preconcurrency NSSharingServicePickerDelegate, @preconcurrency NSSharingServiceDelegate {
    func sharingServicePicker(_ p: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { service = nil; shared(); HUD.show("공유했습니다") }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        service = nil
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSUserCancelledError { return }   // 직접 그만둔 것은 알릴 일이 아니다.
        HUD.show("공유하지 못했습니다: \(e.localizedDescription)")
    }
    func sharingService(_ s: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect { frame() }
    func sharingService(_ s: NSSharingService, transitionImageForShareItem item: Any, contentRect: UnsafeMutablePointer<NSRect>) -> NSImage? {
        exporter.shot.map { NSImage(cgImage: $0, size: .zero) }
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
    let close: () -> Void
    @LocalState private var adjusting = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let o = exporter.options
        VStack(alignment: .leading, spacing: 12) {
            ExportPreview(exporter: exporter)
            HStack(spacing: 4) {
                ForEach(Sharer.Way.allCases, id: \.self) { way in
                    ShareTile(way: way, busy: sharer.waiting == way) { sharer.send(way, close: close) }
                        .disabled(sharer.waiting != nil && sharer.waiting != way)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Button { adjusting.toggle() } label: {
                    HStack(spacing: 6) {
                        Text("형식과 크기")
                        Spacer(minLength: 0)
                        Text(detail).monospacedDigit().foregroundStyle(.secondary).contentTransition(still ? .identity : .numericText())
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(.secondary).rotationEffect(.degrees(adjusting ? 180 : 0))
                    }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle(fill: 0.05, tint: .primary)).accessibilityLabel("형식과 크기, \(detail)")
                if adjusting { ExportControls(exporter: exporter).transition(.opacity) }
            }
        }
        .font(.system(size: 12)).padding(14).frame(width: 288)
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

private struct ShareTile: View {
    let way: Sharer.Way, busy: Bool, action: () -> Void
    @LocalState private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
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
