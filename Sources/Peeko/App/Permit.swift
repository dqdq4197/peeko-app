import AVFoundation
import AppKit
import Speech

/// 다른 앱을 다루는 권한이 macOS마다 다르다. 이름과 켜는 차례가 달라지는 곳은 여기서만 가른다.
enum Era: CaseIterable {
    /// 26까지: 손쉬운 사용. 27.0부터: 이름만 바뀜. 27.3부터: 손쉬운 사용은 화면 읽기 같은 앱의 것이 되고, 나머지는 새 목록에 직접 넣는다.
    case classic, renamed, split
    static func of(_ v: OperatingSystemVersion) -> Era { (v.majorVersion, v.minorVersion) >= (27, 3) ? .split : v.majorVersion >= 27 ? .renamed : .classic }
    static let here = of(ProcessInfo.processInfo.operatingSystemVersion)
    /// 점검할 때만 정한다.
    nonisolated(unsafe) static var forced: Era?
    static var now: Era { forced ?? here }
}

/// Peeko가 쓰는 macOS의 권한. 그 기능을 처음 쓸 때 하나씩 묻는다.
enum Permit: String, CaseIterable, Identifiable {
    case screen, control, keys, camera, mic, speech
    var id: String { rawValue }
    var name: String { switch self { case .screen: "화면 기록"; case .control: Self.controlName; case .keys: "입력 모니터링"; case .camera: "카메라"; case .mic: "마이크"; case .speech: "음성 인식" } }
    private static var controlName: String { switch Era.now { case .classic: "손쉬운 사용"; case .renamed: "기기 제어 및 데이터 접근"; case .split: "시스템 및 앱 보호 기능 오버라이드" } }
    var why: String {
        switch self {
        case .screen: "화면을 찍고 녹화합니다"
        case .control: "자동 스크롤에 씁니다"
        case .keys: "녹화에 누른 키를 보여 줍니다"
        case .camera: "녹화에 내 모습을 담습니다"
        case .mic: "녹화와 녹음에 목소리를 담습니다"
        case .speech: "말소리로 자막을 만듭니다"
        }
    }
    var symbol: String { switch self { case .screen: "rectangle.dashed.badge.record"; case .control: "accessibility"; case .keys: "keyboard"; case .camera: "camera.fill"; case .mic: "mic.fill"; case .speech: "waveform" } }
    private var page: String { switch self { case .screen: "ScreenCapture"; case .control: "Accessibility"; case .keys: "ListenEvent"; case .camera: "Camera"; case .mic: "Microphone"; case .speech: "SpeechRecognition" } }
    var settings: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page)")! }
    /// 목록에 앱을 직접 넣을 수 있는지. 나머지는 한 번 물어본 앱만 나온다.
    var addable: Bool { self == .screen || self == .keys || self == .control && Era.now != .split }
    /// macOS가 묻는 창을 띄우지 않아 설정을 바로 열어야 하는지.
    var silent: Bool { self == .control && Era.now == .split }
    /// 넓은 권한이라 어디에 쓰는지 안내에서도 밝힌다.
    var aside: String? { silent ? "이미 목록에 있으면 −로 지우고 다시 넣으세요.\n자동 스크롤에만 쓰며, 캡처와 녹화에는 필요 없습니다." : nil }

    /// 시스템 설정에서 할 일. 켠 뒤 앱을 다시 열어야 하는 것은 macOS가 그때 묻는다.
    var steps: [String] {
        switch self {
        case .screen: ["목록에서 Peeko 켜기", "'종료하고 다시 열기' 누르기"]
        case .control: silent ? ["+를 누르고 Peeko 고르기", "'시스템 보호 기능 오버라이드' 고르기", "경고를 읽고 허용하기"] : ["목록에서 Peeko 켜기"]
        case .keys: ["목록에서 Peeko 켜기", "'종료하고 다시 열기' 누르기"]
        default: ["목록에서 Peeko 켜기", "macOS가 물으면 다시 열기"]
        }
    }
    var allowed: Bool {
        switch self {
        case .screen: CGPreflightScreenCaptureAccess()
        case .control: ControlAccess.scope == .all
        case .keys: KeyAccess.allowed
        case .camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .mic: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speech: SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }
}

/// 다른 앱을 다루는 권한. 자동 스크롤이 쓴다.
enum ControlAccess {
    enum Scope { case none, some, all }
    /// 27.3부터는 고른 앱만 허용할 수 있다. 그때도 AXIsProcessTrusted()는 참이므로, 모든 앱을 묻는 것으로 가른다.
    static var scope: Scope {
        guard AXIsProcessTrusted() else { return .none }
        guard Era.now == .split else { return .all }
        // 27.3 SDK의 kAXTrustedCheckOptionTargetBundleIdentifier와 kAXTrustedCheckTargetAllApplications
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionTargetBundleIdentifier": "*"] as CFDictionary) ? .all : .some
    }
    /// macOS에 물어보라고 한다. 묻는 창이 뜨지 않는 macOS에서도 이것을 불러야 '최근 요청'에 나온다.
    @MainActor static func ask(then: @escaping () -> Void = {}) {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        PermitCard.lead(.control, open: Permit.control.silent, then: then)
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
    /// 권한을 묻는 macOS의 창. 손쉬운 사용은 앞의 것이, 나머지는 뒤의 것이 띄운다.
    @MainActor static var asking: Bool {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.contains { ["universalAccessAuthWarn", "UserNotificationCenter"].contains($0[kCGWindowOwnerName as String] as? String) }
    }
    @MainActor static var front: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app }
}
