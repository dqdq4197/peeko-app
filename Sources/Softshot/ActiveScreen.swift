import AppKit

/// 지금 쓰고 있는 화면. 맨 앞 앱의 가장 앞 창이 있는 곳이다.
@MainActor
enum ActiveScreen {
    static func current() -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return NSScreen.main }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for w in list where w[kCGWindowOwnerPID as String] as? pid_t == pid && w[kCGWindowLayer as String] as? Int == 0 {
            guard (w[kCGWindowAlpha as String] as? Double ?? 1) > 0, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { continue }
            return screen(of: CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height), in: NSScreen.screens)
        }
        return NSScreen.main   // 창이 없으면 메뉴 막대가 활성인 화면
    }
    /// 두 화면에 걸친 창은 더 많이 차지한 쪽으로 본다.
    static func screen(of r: CGRect, in screens: [NSScreen]) -> NSScreen? {
        func area(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.isNull ? 0 : i.width * i.height }
        return screens.max { area($0) < area($1) }.flatMap { area($0) > 0 ? $0 : nil }
    }
}
