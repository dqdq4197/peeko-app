import AppKit
import SwiftUI

@MainActor
enum SettingsWindow {
    /// 다시 열면 마지막에 보던 곳에서 시작한다.
    static var last = SettingsPane.general
    static let sizeKey = "settingsSize", least = CGSize(width: 640, height: 380), widest: CGFloat = 900
    /// 지난번에 맞춰 둔 크기. 화면이 작아졌으면 그 안에 들어오게 한다.
    static func size(_ saved: String?, room: CGSize) -> CGSize {
        guard let saved else { return SettingsView.size }
        let s = NSSizeFromString(saved)
        guard s.width > 0, s.height > 0 else { return SettingsView.size }
        return CGSize(width: max(least.width, min(widest, room.width, s.width)), height: max(least.height, min(room.height, s.height)))
    }
    /// 크기를 바꾸면 기억한다.
    private final class Host: NSHostingView<SettingsView> {
        override func setFrameSize(_ n: NSSize) {
            super.setFrameSize(n)
            if window?.isVisible == true { UserDefaults.standard.set(NSStringFromSize(n), forKey: SettingsWindow.sizeKey) }
        }
    }
    private static let single = SingleWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size(UserDefaults.standard.string(forKey: sizeKey), room: NSScreen.main?.visibleFrame.size ?? SettingsView.size)), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Peeko 설정"
        // 왼쪽 메뉴가 창 단추 뒤까지 이어지고, 제목은 오른쪽에 고른 이름으로 나온다.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.collectionBehavior.insert(.fullScreenNone)
        let host = Host(rootView: SettingsView(shortcuts: .shared, pane: last) { last = $0 })
        // 제목 막대만큼 창이 더 커지지 않게 한다.
        host.safeAreaRegions = []
        host.sizingOptions = []
        // 창에 바로 넣으면 SwiftUI가 아래의 크기 제한을 풀어 버린다.
        let back = NSView(frame: CGRect(origin: .zero, size: w.frame.size))
        host.frame = back.bounds; host.autoresizingMask = [.width, .height]
        back.addSubview(host)
        w.contentView = back
        // 너무 넓으면 이름과 값이 멀어져 읽기 어렵다. 전체 화면 대신 화면 높이만큼만 커진다.
        w.contentMinSize = least
        w.contentMaxSize = CGSize(width: widest, height: 10_000)
        return w
    }
    static func show() { single.show() }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, capture, file, record, card, keys, auto
    var id: Self { self }
    var title: String {
        switch self { case .general: "일반"; case .capture: "캡처"; case .file: "파일"; case .record: "녹화"; case .card: "카드"; case .keys: "단축키"; case .auto: "자동화" }
    }
    var symbol: String {
        switch self { case .general: "gearshape.fill"; case .capture: "camera.viewfinder"; case .file: "doc.fill"; case .record: "record.circle"; case .card: "rectangle.stack.fill"; case .keys: "command"; case .auto: "sparkles" }
    }
    var tint: Color {
        switch self { case .general: .gray; case .capture: .indigo; case .file: .blue; case .record: .red; case .card: .orange; case .keys: Color(red: 0.42, green: 0.45, blue: 0.55); case .auto: .purple }
    }
}

struct SettingsView: View {
    @ObservedObject var shortcuts: Shortcuts
    @LocalState var pane = SettingsPane.general
    var changed: (SettingsPane) -> Void = { _ in }
    static let side: CGFloat = 180, bar: CGFloat = 52
    /// 처음 크기. 작은 화면에서는 화면에 맞춘다.
    static var size: CGSize { CGSize(width: 720, height: min(600, (NSScreen.main?.visibleFrame.height ?? 800) - 60)) }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) {
                ForEach(SettingsPane.allCases) { p in
                    HStack(spacing: 9) {
                        Image(systemName: p.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).frame(width: 22, height: 22)
                            .background(p.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).accessibilityHidden(true)
                        Text(p.title).font(.system(size: 13))
                    }.padding(.vertical, 3).tag(p)
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            .padding(.top, Self.bar - 10).frame(width: Self.side)
            .background(SidebarBack())
            Divider()
            VStack(spacing: 0) {
                Text(pane.title).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 22).frame(height: Self.bar).accessibilityAddTraits(.isHeader)
                Group {
                    switch pane {
                    case .general: GeneralSettings()
                    case .capture: CaptureSettings()
                    case .file: FileSettings()
                    case .record: RecordSettings()
                    case .card: CardSettings()
                    case .keys: ShortcutSettings(shortcuts: shortcuts)
                    case .auto: AutoSettings()
                    }
                }.contentMargins(.top, 4, for: .scrollContent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onChange(of: pane) { _, p in changed(p) }
    }
}

/// 시스템 설정처럼 뒤가 은은하게 비치는 왼쪽 바탕.
private struct SidebarBack: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
