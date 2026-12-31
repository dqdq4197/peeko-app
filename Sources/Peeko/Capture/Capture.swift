import AppKit
import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// ScreenCaptureKit을 감싼 정지 화면 캡처.
/// 영역은 Cocoa 전역 좌표(왼쪽 아래 원점, pt)로 주고받는다.
@MainActor
enum Capture {
    /// 앱 자신의 창은 캡처에서 빠지지만, 여기 등록된 창(고정 이미지, 아이콘 가림막)은 찍힌다.
    static var visibleWindows = Set<CGWindowID>()

    /// 권한 없이 목록을 달라고 하면 그때마다 macOS가 확인 창을 띄운다. 먼저 확인하고, 없으면 묻지 않고 그만둔다.
    /// all이면 화면에 창이 없는 앱까지 준다.
    static func content(all: Bool = false) async throws -> SCShareableContent {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError(L("화면 기록 권한이 없습니다.")) }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: !all)
    }

    static func filter(for screen: NSScreen, content: SCShareableContent, without hidden: Set<CGWindowID> = []) throws -> SCContentFilter {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw CaptureError(L("디스플레이를 찾을 수 없습니다."))
        }
        let me = content.applications.filter { $0.processID == getpid() }
        let keep = content.windows.filter { visibleWindows.contains($0.windowID) && !hidden.contains($0.windowID) }
        return SCContentFilter(display: display, excludingApplications: me, exceptingWindows: keep)
    }

    /// 전역 영역을 ScreenCaptureKit이 쓰는 디스플레이 기준(왼쪽 위 원점) 영역으로 바꾼다.
    nonisolated static func sourceRect(_ rect: CGRect, inScreenFrame frame: CGRect) -> CGRect {
        CGRect(x: rect.minX - frame.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    static func image(of screen: NSScreen, rect: CGRect? = nil,
                      content given: SCShareableContent? = nil) async throws -> CGImage {
        let shareable: SCShareableContent
        if let given { shareable = given } else { shareable = try await content() }
        let area = rect ?? screen.frame
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.sourceRect = sourceRect(area, inScreenFrame: screen.frame)
        config.width = Int((area.width * screen.backingScaleFactor).rounded())
        config.height = Int((area.height * screen.backingScaleFactor).rounded())
        config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(
            contentFilter: try filter(for: screen, content: shareable), configuration: config)
    }

    static func image(ofWindow id: CGWindowID, scale: CGFloat) async throws -> CGImage {
        guard let window = try await content().windows.first(where: { $0.windowID == id }) else {
            throw CaptureError(L("선택한 창이 닫혔습니다."))
        }
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        return try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
    }

    /// 앞에서 뒤 순서로 정렬된 일반 창 목록.
    static func windowsFrontToBack() -> [(id: CGWindowID, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds), r.width > 40, r.height > 40
            else { return nil }
            return (id, CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height))
        }
    }

    /// 창을 가진 앱의 이름.
    static func owner(of id: CGWindowID) -> String? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first?[kCGWindowOwnerName as String] as? String
    }

    /// 권한이 없으면 왜 없는지에 맞는 안내를 띄운다.
    @MainActor static func ensurePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { PermissionModel.remember(); return true }
        PermissionWindow.show()
        return false
    }
}
