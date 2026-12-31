import AppKit

/// Finder 설정은 그대로 두고, 배경화면을 그린 창으로 아이콘을 덮는다.
@MainActor
enum DesktopIcons {
    private static var covers: [KeyPanel] = []
    static var hidden: Bool { !covers.isEmpty }

    static func toggle() { hidden ? show() : hide() }

    static func hide() {
        guard !hidden else { return }
        for screen in NSScreen.screens {
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) else { continue }
            let p = KeyPanel.overlay(frame: screen.frame,
                level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1))
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let v = NSView()
            v.wantsLayer = true
            v.layer?.contents = image.layerContents(forContentsScale: screen.backingScaleFactor)
            v.layer?.contentsGravity = .resizeAspectFill
            v.layer?.masksToBounds = true
            p.contentView = v
            p.orderFrontRegardless()
            Capture.visibleWindows.insert(CGWindowID(p.windowNumber))
            covers.append(p)
        }
        if covers.isEmpty { HUD.show(L("배경화면을 읽을 수 없어 아이콘을 숨기지 못했습니다")) }
    }

    static func show() {
        covers.forEach { Capture.visibleWindows.remove(CGWindowID($0.windowNumber)); $0.close() }
        covers = []
    }
}
