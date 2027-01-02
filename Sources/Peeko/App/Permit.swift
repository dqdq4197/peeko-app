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
    var name: String { switch self { case .screen: L("화면 기록"); case .control: Self.controlName; case .keys: L("입력 모니터링"); case .camera: L("카메라"); case .mic: L("마이크"); case .speech: L("음성 인식") } }
    private static var controlName: String { switch Era.now { case .classic: L("손쉬운 사용"); case .renamed: L("기기 제어 및 데이터 접근"); case .split: L("시스템 및 앱 보호 기능 오버라이드") } }
    var why: String {
        switch self {
        case .screen: L("화면을 찍고 녹화합니다")
        case .control: L("자동 스크롤에 씁니다")
        case .keys: L("녹화에 누른 키를 보여 줍니다")
        case .camera: L("녹화에 내 모습을 담습니다")
        case .mic: L("녹화와 녹음에 목소리를 담습니다")
        case .speech: L("말소리로 자막을 만듭니다")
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
    var aside: String? { silent ? L("이미 목록에 있으면 −로 지우고 다시 넣으세요.\n자동 스크롤에만 쓰며, 캡처와 녹화에는 필요 없습니다.") : nil }

    /// 시스템 설정에서 할 일. 켠 뒤 앱을 다시 열어야 하는 것은 macOS가 그때 묻는다.
    var steps: [String] {
        switch self {
        case .screen: [L("목록에서 Peeko 켜기"), L("'종료 및 다시 열기' 누르기")]
        case .control: silent ? [L("+를 누르고 Peeko 고르기"), L("'시스템 보호 기능 오버라이드' 고르기"), L("경고를 읽고 허용하기")] : [L("목록에서 Peeko 켜기")]
        case .keys: [L("목록에서 Peeko 켜기"), L("'종료 및 다시 열기' 누르기")]
        default: [L("목록에서 Peeko 켜기"), L("macOS가 물으면 다시 열기")]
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

/// 켠 권한을 앱이 다시 열리기 전에 알아챈다.
/// 화면 기록과 입력 모니터링은 앱이 처음 읽은 값이 끌 때까지 그대로다. 막 켠 Peeko는 새로 읽으므로, 잠깐 켜서 물어보고 끝낸다.
/// 알아채지 못해도 할 일은 같다. 그때는 켜졌다고 말하지 않을 뿐이다.
@MainActor
final class PermitWatch {
    static let shared = PermitWatch()
    private static let word = "permit", gap = 1.0
    private var on: Set<Permit> = [], asked: [Permit: Double] = [:], busy: Set<Permit> = []
    /// 켜졌지만 아직 이 앱에는 적용되지 않았는지. 부를 때마다 다시 알아본다.
    func turned(_ p: Permit) -> Bool {
        guard p == .screen || p == .keys else { return false }
        if !busy.contains(p), Moment.now - (asked[p] ?? -.infinity) >= Self.gap, let me = Bundle.main.executableURL {
            let t = Process()
            t.executableURL = me; t.arguments = [Self.word, p.rawValue]
            t.standardInput = FileHandle.nullDevice; t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
            t.terminationHandler = { t in
                let yes = t.terminationReason == .exit && t.terminationStatus == 0
                DispatchQueue.main.async { MainActor.assumeIsolated { self.busy.remove(p); if yes { self.on.insert(p) } else { self.on.remove(p) } } }
            }
            asked[p] = Moment.now
            if (try? t.run()) != nil { busy.insert(p) }
        }
        return on.contains(p)
    }
    /// 물어보려고 켠 것이면 답만 하고 끝낼 값을 돌려준다.
    nonisolated static func answer(_ args: [String]) -> Int32? {
        guard args.count == 3, args[1] == word, let p = Permit(rawValue: args[2]) else { return nil }
        return p.allowed ? 0 : 1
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

/// 권한이 없어 담지 못하는 것. 녹화는 그대로 시작하고, 켜는 것은 끝난 뒤에 권한다.
/// 녹화하는 중에 시스템 설정을 열면 그 화면이 영상에 담기고, 입력 모니터링은 앱을 다시 열어야 켜지기 때문이다.
@MainActor
enum RecordLack {
    /// 이번에 켜 둔 동안 이미 권한 것. 녹화할 때마다 되풀이해 묻지 않는다.
    static var offered: Set<Permit> = []
    static let note = L("꺼져 있어 담지 못했습니다")
    static func told(_ all: [Permit]) -> String? {
        guard !all.isEmpty else { return nil }
        let what = all.map { switch $0 { case .mic: L("목소리‖담을 것"); case .camera: L("내 모습‖담을 것"); case .keys: L("누른 키"); default: $0.name } }
        return L("\(all.map(\.name).joined(separator: ", ")) 권한이 없어 \(what.joined(separator: ", ")) 없이 녹화합니다")
    }
    /// 녹화하는 중인지. 점검할 때만 바꾼다.
    static var busy: () -> Bool = { Recorder.current != nil }
    /// 녹화를 시작하면 아직 누르지 않은 권유를 거둔다. 끝난 뒤에 다시 권할 수 있다.
    static func withdraw() {
        guard let c = PermitCard.current, c.look.face == .offer, c.look.note == note, !c.sent else { return }
        offered.remove(c.look.permit); c.close()
    }
    /// 하나씩 권한다. 켜면 다음 것을 권하고, 닫으면 거기서 그친다.
    static func offer(_ all: [Permit]) {
        // 그사이 다음 녹화가 시작됐으면 그 녹화가 끝난 뒤로 미룬다.
        guard !busy(), let p = all.first(where: { !offered.contains($0) && !PermitCard.world.allowed($0) }) else { return }
        offered.insert(p)
        PermitCard.offer(p, note: note) { offer(all) }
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
        return all.contains { askers.contains($0[kCGWindowOwnerName as String] as? String ?? "") }
    }
    /// 묻는 창이 다른 창에 반 넘게 가렸는지. 앞의 것부터 온다.
    static func covered(_ all: [[String: Any]]) -> Bool {
        func box(_ w: [String: Any]) -> CGRect { (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .null }
        var over: [CGRect] = []
        for w in all {
            let who = w[kCGWindowOwnerName as String] as? String ?? ""
            if askers.contains(who) { let r = box(w); return over.contains { let c = $0.intersection(r); return !c.isNull && c.width * c.height > r.width * r.height / 2 } }
            // 메뉴 막대와 Dock처럼 화면을 덮고도 비쳐 보이는 것은 빼고, 보통 창만 센다.
            if (w[kCGWindowLayer as String] as? Int) == 0, who != "WindowManager", (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.5 { over.append(box(w)) }
        }
        return false
    }
    private static let askers = ["universalAccessAuthWarn", "UserNotificationCenter"]
    /// 묻는 창은 macOS의 것이라 옮길 수 없다. 가려져 있는 동안 어디를 볼지 알린다.
    @MainActor private static var pointing: Moment.Rhythm?
    @MainActor static func point() {
        pointing?.invalidate(); let from = Moment.now; var said = -10.0
        pointing = Moment.every(0.5) {
            let now = Moment.now
            guard now - from < 60 else { pointing?.invalidate(); pointing = nil; return }
            guard now - said > 5, covered(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []) else { return }
            said = now; HUD.show(L("macOS가 권한을 묻고 있습니다. 다른 창 뒤에 있는 창에서 답해 주세요"))
        }
    }
    @MainActor static func raise() { NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.activate() }
    @MainActor static var front: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app }
}
