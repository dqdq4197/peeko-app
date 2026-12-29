import AVFoundation
import AppKit
import Speech

/// Peeko가 쓰는 macOS의 권한. 그 기능을 처음 쓸 때 하나씩 묻는다.
enum Permit: String, CaseIterable, Identifiable {
    case screen, control, camera, mic, speech
    var id: String { rawValue }
    var name: String { switch self { case .screen: "화면 기록"; case .control: "손쉬운 사용"; case .camera: "카메라"; case .mic: "마이크"; case .speech: "음성 인식" } }
    var why: String {
        switch self {
        case .screen: "화면을 찍고 녹화합니다"
        case .control: "누른 키 표시와 자동 스크롤에 씁니다"
        case .camera: "녹화에 내 모습을 담습니다"
        case .mic: "녹화와 녹음에 목소리를 담습니다"
        case .speech: "말소리로 자막을 만듭니다"
        }
    }
    var symbol: String { switch self { case .screen: "rectangle.dashed.badge.record"; case .control: "accessibility"; case .camera: "camera.fill"; case .mic: "mic.fill"; case .speech: "waveform" } }
    private var page: String { switch self { case .screen: "ScreenCapture"; case .control: "Accessibility"; case .camera: "Camera"; case .mic: "Microphone"; case .speech: "SpeechRecognition" } }
    var settings: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page)")! }
    /// 목록에 앱을 직접 넣을 수 있는지. 나머지는 한 번 물어본 앱만 나온다.
    var addable: Bool { self == .screen || self == .control }

    /// 시스템 설정에서 할 일. 켠 뒤 앱을 다시 열어야 하는 것은 macOS가 그때 묻는다.
    var steps: [String] {
        switch self {
        case .screen: ["목록에서 Peeko 켜기", "'종료하고 다시 열기' 누르기"]
        case .control: ["목록에서 Peeko 켜기"]
        default: ["목록에서 Peeko 켜기", "macOS가 물으면 다시 열기"]
        }
    }
    var allowed: Bool {
        switch self {
        case .screen: CGPreflightScreenCaptureAccess()
        case .control: AXIsProcessTrusted()
        case .camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .mic: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speech: SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }
}

enum MicAccess {
    /// 점검할 때만 정한다.
    nonisolated(unsafe) static var forced: Bool?
    /// 한 번 거절하면 macOS가 다시 묻지 않는다.
    static var denied: Bool { if let forced { return !forced }; let s = AVCaptureDevice.authorizationStatus(for: .audio); return s == .denied || s == .restricted }
}

/// 안내가 붙을 시스템 설정 창을 찾는다. 창의 자리는 권한 없이도 알 수 있다.
enum SystemSettings {
    static let app = "com.apple.systempreferences"
    /// 보이는 설정 창의 자리(AppKit 좌표). 숨었거나 다른 데스크탑에 있으면 nil.
    @MainActor static func frame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.processIdentifier,
              let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return pick(all, pid: pid, top: NSScreen.screens.first?.frame.maxY ?? 0)
    }
    /// 묻는 창이 위에 떠 있어도 본 창을 고른다.
    static func pick(_ all: [[String: Any]], pid: pid_t, top: CGFloat) -> CGRect? {
        let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }.filter { $0.width >= 400 && $0.height >= 300 }
        guard let r = mine.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
    }
    @MainActor static var front: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app }
}
