import AppKit
import ScreenCaptureKit

/// 메뉴 항목 앞의 아이콘. 상태에 따라 하는 일이 바뀌면 아이콘도 함께 바뀐다.
enum MenuIcon {
    static let names = [
        "capture-area": "rectangle.dashed", "capture-area-next": "bolt", "capture-area-edit": "pencil.and.outline", "capture-area-pin": "pin", "capture-area-save": "square.and.arrow.down", "capture-adjust": "crop", "capture-previous-area": "arrow.counterclockwise",
        "capture-window": "macwindow", "capture-fullscreen": "display", "scrolling-capture": "arrow.up.and.down.text.horizontal",
        "capture-text": "text.viewfinder", "capture-text-line": "text.append", "record-area": "record.circle", "record-screen": "menubar.dock.rectangle.badge.record",
        "toggle-desktop-icons": "eye.slash", "restore-last-capture": "rectangle.stack", "toggle-shelf": "tray.full", "open-history": "clock.arrow.circlepath",
        "edit-clipboard": "doc.on.clipboard", "open-image": "square.and.pencil", "recent": "clock", "pins": "pin", "pin-lock": "lock", "pin-unlock": "lock.open", "pin-close": "pin.slash", "toggle-pins": "pin", "settings": "gearshape", "about": "info.circle", "update": "arrow.down.circle",
        "stop": "stop.circle", "scrolling-done": "checkmark.circle", "show-desktop-icons": "eye",
    ]
    /// 새 버전이 있을 때 오른쪽 위에 점을 찍은 메뉴 막대 아이콘. 메뉴 막대의 밝기를 따르도록 색은 넣지 않는다.
    static func dotted(_ icon: NSImage) -> NSImage {
        let out = NSImage(size: icon.size, flipped: false) { r in
            icon.draw(in: r)
            let d = r.height * 0.36, dot = CGRect(x: r.maxX - d, y: r.maxY - d, width: d, height: d)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill(); NSBezierPath(ovalIn: dot).fill()
            return true
        }
        out.isTemplate = true
        out.accessibilityDescription = L("Peeko, 새 버전이 있습니다")
        return out
    }
    /// 그림마다 너비가 달라도 글자가 한 줄로 서도록 같은 크기의 칸 가운데에 그린다.
    static func image(_ id: String) -> NSImage? {
        guard let name = names[id], let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) else { return nil }
        let cell = CGSize(width: 20, height: 16), k = min(1, cell.width / symbol.size.width, cell.height / symbol.size.height)
        let size = CGSize(width: symbol.size.width * k, height: symbol.size.height * k)
        let image = NSImage(size: cell, flipped: false) { _ in
            symbol.draw(in: CGRect(x: (cell.width - size.width) / 2, y: (cell.height - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 실제 메뉴를 밝은 모양과 어두운 모양으로 펼쳐 찍는다: open build/Peeko.app --args --menu-test <폴더>
    @MainActor static func look(_ menu: NSMenu, dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let screen = NSScreen.screens.first else { return }
        let f = screen.visibleFrame, area = CGRect(x: f.midX - 190, y: f.midY - 260, width: 380, height: 520)
        for dark in [false, true] {
            let back = KeyPanel.overlay(frame: area, level: .floating)
            back.backgroundColor = NSColor(white: dark ? 0.2 : 0.85, alpha: 1)
            back.orderFrontRegardless()
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            menu.appearance = NSApp.appearance
            // 메뉴가 열려 있으면 메인 작업이 멈추므로, 타이머로 찍고 다른 곳에서 저장한다.
            let r = CGRect(x: area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
            let url = dir.appendingPathComponent("menu-\(dark ? "dark" : "light").png")
            let snap = Timer(timeInterval: 0.7, repeats: false) { _ in
                guard #available(macOS 15.2, *) else { return }
                SCScreenshotManager.captureImage(in: r) { i, _ in if let i { try? Library.writePNG(i, to: url, scale: 2) } }
            }
            let end = Timer(timeInterval: 2, repeats: false) { _ in MainActor.assumeIsolated { menu.cancelTracking() } }
            [snap, end].forEach { RunLoop.main.add($0, forMode: .common) }
            let began = CACurrentMediaTime()
            menu.popUp(positioning: nil, at: CGPoint(x: area.minX + 40, y: area.maxY - 20), in: nil)
            print(L("메뉴가 열려 있던 시간"), CACurrentMediaTime() - began)
            try? await Task.sleep(for: .milliseconds(300))
            [snap, end].forEach { $0.invalidate() }
            back.close()
        }
        NSApp.appearance = nil
    }
}
