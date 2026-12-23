import AppKit

/// 스테이지 매니저의 앱 목록이 차지하는 자리. 카드가 목록을 가리면 앱을 바꾸기 어렵다.
enum AppStrip {
    /// 앱 목록과 카드 사이.
    static let gap: CGFloat = 16
    /// 목록이 비어 있거나 잠시 숨어 있을 때 비워 둘 폭. 앱이 늘고 줄어도 카드가 오가지 않게 한다.
    static let usual: CGFloat = 136

    /// 구석이 있는 쪽 화면 끝에서 목록이 끝나는 곳까지의 폭. 그쪽에 목록이 늘 보이는 때가 아니면 0.
    @MainActor static func width(on screen: NSScreen, at corner: CardCorner) -> CGFloat {
        guard let s = strip(on: screen), s.corner == corner else { return 0 }
        return s.width
    }
    /// 늘 보이는 목록이 있는 쪽과 폭.
    @MainActor static func strip(on screen: NSScreen) -> (corner: CardCorner, width: CGFloat)? {
        let id = "com.apple.WindowManager" as CFString
        CFPreferencesAppSynchronize(id)
        func on(_ key: String) -> Bool { (CFPreferencesCopyAppValue(key as CFString, id) as? NSNumber)?.boolValue ?? false }
        guard shows(enabled: on("GloballyEnabled"), hides: on("AutoHide")), let top = NSScreen.screens.first?.frame.maxY else { return nil }
        // 창의 자리만 보므로 화면 기록 권한이 필요 없다.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> CGRect? in
            guard w[kCGWindowOwnerName as String] as? String == "WindowManager", w[kCGWindowLayer as String] as? Int == 0,
                  let d = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: d as! CFDictionary) else { return nil }
            return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        }
        return measure(windows, in: screen.frame, dockLeft: dock == "left")
    }
    /// Dock의 위치. left, bottom, right.
    static var dock: String {
        let id = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(id)
        return CFPreferencesCopyAppValue("orientation" as CFString, id) as? String ?? "bottom"
    }
    static func shows(enabled: Bool, hides: Bool) -> Bool { enabled && !hides }
    /// 창을 바꾸는 동안 지나가는 큰 창은 빼고 가장자리의 작은 창만 잰다. 목록이 비어 어느 쪽인지 보이지 않으면 Dock의 반대쪽으로 본다.
    static func measure(_ windows: [CGRect], in screen: CGRect, dockLeft: Bool = false) -> (corner: CardCorner, width: CGFloat) {
        func end(_ list: [CGRect]) -> CGFloat? {
            list.filter { $0.intersects(screen) && $0.minX < screen.minX + 60 && $0.width < screen.width * 0.2 }.map { $0.maxX - screen.minX }.max()
        }
        let left = end(windows), right = end(windows.map { CGRect(x: screen.minX + screen.maxX - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) })
        let corner: CardCorner = (left == nil) == (right == nil) ? (dockLeft ? .right : .left) : left == nil ? .right : .left
        return (corner, max(usual, (corner == .left ? left : right) ?? 0))
    }
}
