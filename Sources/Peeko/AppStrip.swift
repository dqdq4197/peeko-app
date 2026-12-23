import AppKit

/// 스테이지 매니저의 앱 목록이 차지하는 자리. 카드가 목록을 가리면 앱을 바꾸기 어렵다.
enum AppStrip {
    /// 앱 목록과 카드 사이.
    static let gap: CGFloat = 16
    /// 목록이 비어 있거나 잠시 숨어 있을 때 비워 둘 폭. 앱이 늘고 줄어도 카드가 오가지 않게 한다.
    static let usual: CGFloat = 136

    /// 화면 왼쪽 끝에서 목록이 끝나는 곳까지의 폭. 목록이 왼쪽에 늘 보이는 때가 아니면 0.
    @MainActor static func width(on screen: NSScreen) -> CGFloat {
        let id = "com.apple.WindowManager" as CFString
        CFPreferencesAppSynchronize(id)
        func on(_ key: String) -> Bool { (CFPreferencesCopyAppValue(key as CFString, id) as? NSNumber)?.boolValue ?? false }
        // Dock이 왼쪽이면 목록은 오른쪽으로 간다.
        let dock = screen.visibleFrame.minX > screen.frame.minX + 1
        guard shows(enabled: on("GloballyEnabled"), hides: on("AutoHide"), dockLeft: dock), let top = NSScreen.screens.first?.frame.maxY else { return 0 }
        // 창의 자리만 보므로 화면 기록 권한이 필요 없다.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let strip = list.compactMap { w -> CGRect? in
            guard w[kCGWindowOwnerName as String] as? String == "WindowManager", w[kCGWindowLayer as String] as? Int == 0,
                  let d = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: d as! CFDictionary) else { return nil }
            return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        }
        return measure(strip, in: screen.frame)
    }
    static func shows(enabled: Bool, hides: Bool, dockLeft: Bool) -> Bool { enabled && !hides && !dockLeft }
    /// 창을 바꾸는 동안 지나가는 큰 창은 빼고 왼쪽 가장자리의 작은 창만 잰다.
    static func measure(_ windows: [CGRect], in screen: CGRect) -> CGFloat {
        let ends = windows.filter { $0.intersects(screen) && $0.minX < screen.minX + 60 && $0.width < screen.width * 0.2 }.map { $0.maxX - screen.minX }
        return max(usual, ends.max() ?? 0)
    }
}
