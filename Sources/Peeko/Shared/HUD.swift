import AppKit
import SwiftUI

/// 잠깐 나타났다 사라지는 알림.
@MainActor
enum HUD {
    private static var panel: KeyPanel?
    static func show(_ text: String) {
        panel?.close()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        if IslandStyle.load(.standard).usesIsland(on: screen) { Island.on(screen).toast(text); return }
        let label = NSHostingView(rootView: Text(text).font(.system(size: 14, weight: .medium)).lineLimit(3)
            .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
            .background(.black.opacity(0.8), in: Capsule()))
        let size = label.fittingSize
        let p = KeyPanel.overlay(frame: CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 90,
                                               width: size.width, height: size.height), level: .statusBar)
        p.ignoresMouseEvents = true
        p.contentView = label
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if panel === p { p.close(); panel = nil } }
    }
}
