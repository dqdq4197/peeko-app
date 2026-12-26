import AppKit
import SwiftUI

/// 이 앱과 Mac의 정보. 문제를 알릴 때 그대로 붙여 넣을 수 있다.
struct AboutInfo {
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발용"
    var build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
    var path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
    var system: String = { let v = ProcessInfo.processInfo.operatingSystemVersion; return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") }()
    var allowed = CGPreflightScreenCaptureAccess()

    /// brew install --cask는 앱을 응용 프로그램 폴더로 옮기고 기록만 Caskroom에 남긴다.
    var cask = ["/opt/homebrew", "/usr/local"].contains { FileManager.default.fileExists(atPath: $0 + "/Caskroom/peeko") }
    var brewed: Bool { path.contains("/Cellar/peeko/") || cask && path.hasSuffix("/Applications/Peeko.app") }
    var source: String { brewed ? "Homebrew" : "직접 빌드" }
    var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 1 else { return "" }
        var b = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &b, &size, nil, 0)
        return String(cString: b)
    }
    /// 사용자 이름이 드러나는 경로는 넣지 않는다.
    var report: String { "Peeko \(version) (\(build)), \(source)\nmacOS \(system), \(chip)\n화면 기록 권한: \(allowed ? "허용됨" : "꺼짐")" }

    static let home = URL(string: "https://github.com/dqdq4197/peeko")!
    static let tags = home.appendingPathComponent("tags"), issues = home.appendingPathComponent("issues")
    static let upgrade = "brew update && brew upgrade peeko"
}

@MainActor
enum AboutWindow {
    private static let single = SingleWindow {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Peeko 정보"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: AboutView(info: AboutInfo(), update: Updates.ready ? { Updates.shared.check() } : nil))
        host.safeAreaRegions = []
        w.contentView = host
        w.setContentSize(host.fittingSize)
        return w
    }
    static func show() { single.show() }
}

struct AboutView: View {
    let info: AboutInfo
    /// 앱 안에서 업데이트할 수 있으면 그 일.
    var update: (() -> Void)?
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var copy: (String) -> Void = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }
    @LocalState private var copied: String?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 104, height: 104).accessibilityHidden(true)
            Text("Peeko").font(.system(size: 22, weight: .bold)).padding(.top, 8)
            Text("버전 \(info.version) (\(info.build))").font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled).padding(.top, 3)
            VStack(spacing: 0) {
                row("설치", info.source)
                line
                row("macOS", info.system)
                line
                HStack(spacing: 6) {
                    Text("화면 기록 권한").foregroundStyle(.secondary)
                    Spacer()
                    Circle().fill(info.allowed ? .green : .orange).frame(width: 7, height: 7)
                    Text(info.allowed ? "허용됨" : "꺼짐")
                    if !info.allowed { Button("해결하기", action: PermissionWindow.show).buttonStyle(.link) }
                }.frame(height: 34).accessibilityElement(children: .contain)
            }
            .padding(.horizontal, 14).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(.top, 20)
            VStack(spacing: 6) {
                if let update { action("arrow.down.circle", "업데이트 확인", "새 버전이 있으면 여기서 바로 설치합니다", run: update) } else { action("arrow.up.forward.square", "새 버전 확인", "GitHub에서 최신 버전을 봅니다") { open(AboutInfo.tags) } }
                if info.brewed, update == nil { copier("terminal", "업데이트 명령 복사", AboutInfo.upgrade) }
                copier("doc.on.doc", "정보 복사", info.report)
            }.padding(.top, 12)
            HStack(spacing: 4) {
                link("GitHub", AboutInfo.home)
                Text("·").foregroundStyle(.tertiary)
                link("문제 알리기", AboutInfo.issues)
            }.padding(.top, 12)
            Text("캡처와 녹화는 이 Mac에만 저장됩니다").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 6)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 24).padding(.top, 40).padding(.bottom, 20).frame(width: 304)
        .background(Color(nsColor: .windowBackgroundColor))
    }
    private var line: some View { Rectangle().fill(.primary.opacity(0.07)).frame(height: 1) }
    private func row(_ name: String, _ value: String) -> some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }.frame(height: 34).accessibilityElement(children: .combine)
    }
    private func copier(_ symbol: String, _ name: String, _ text: String) -> some View {
        let done = copied == name
        return action(done ? "checkmark" : symbol, done ? "복사했습니다" : name, text) {
            copy(text)
            withAnimation(still ? nil : .snappy(duration: 0.2)) { copied = name }
            Task { try? await Task.sleep(for: .seconds(1.6)); if copied == name { withAnimation(still ? nil : .snappy(duration: 0.2)) { copied = nil } } }
        }
    }
    private func action(_ symbol: String, _ name: String, _ help: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 16).contentTransition(still ? .identity : .symbolEffect(.replace))
                Text(name).font(.system(size: 12.5, weight: .medium)).contentTransition(.opacity)
            }.frame(maxWidth: .infinity).frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0.07, tint: .primary)).help(help)
    }
    private func link(_ name: String, _ url: URL) -> some View {
        Button { open(url) } label: { Text(name).font(.system(size: 12)).foregroundStyle(Color.accentColor).padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle()) }
            .buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).help(url.absoluteString)
    }
}
