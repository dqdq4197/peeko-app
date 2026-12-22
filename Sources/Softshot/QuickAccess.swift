import AppKit
import AVFoundation
import SwiftUI

/// 화면 왼쪽 아래에 쌓이는 캡처 미리보기.
@MainActor
final class QuickAccess {
    static let shared = QuickAccess()
    private var panels: [KeyPanel] = []
    private let size = CGSize(width: 220, height: 146)

    func show(_ url: URL) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let panel = KeyPanel.overlay(frame: CGRect(origin: .zero, size: size), level: .floating)
        panel.hasShadow = true
        let close: () -> Void = { [weak self, weak panel] in if let panel { self?.close(panel) } }
        let host = NSHostingView(rootView: QuickAccessView(url: url, thumbnail: Self.thumbnail(url), close: close))
        host.sizingOptions = []
        panel.contentView = host
        panels.append(panel)
        if panels.count > 4 { close2(panels[0]) }
        layout(on: screen)
        panel.orderFrontRegardless()
    }

    private func close2(_ panel: KeyPanel) { panel.close(); panels.removeAll { $0 === panel } }
    private func close(_ panel: KeyPanel) {
        let screen = panel.screen ?? NSScreen.main!
        close2(panel)
        layout(on: screen)
    }
    private func layout(on screen: NSScreen) {
        for (i, p) in panels.reversed().enumerated() {
            p.setFrame(CGRect(x: screen.visibleFrame.minX + 20,
                              y: screen.visibleFrame.minY + 20 + CGFloat(i) * (size.height + 12),
                              width: size.width, height: size.height), display: true)
        }
    }

    static func thumbnail(_ url: URL) -> NSImage {
        if ["mov", "mp4"].contains(url.pathExtension) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 600, height: 600)
            if let image = try? gen.copyCGImage(at: .zero, actualTime: nil) { return NSImage(cgImage: image, size: .zero) }
        }
        return NSImage(contentsOf: url) ?? NSWorkspace.shared.icon(forFile: url.path)
    }
}

private struct QuickAccessView: View {
    let url: URL
    let thumbnail: NSImage
    let close: () -> Void
    @State private var hovering = false
    @State private var busy = false
    private var isImage: Bool { url.pathExtension == "png" }
    private var isMovie: Bool { url.pathExtension == "mov" }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            Image(nsImage: thumbnail).resizable().scaledToFit().padding(4)
            if hovering || busy {
                Color.black.opacity(0.55)
                VStack(spacing: 8) {
                    Button("복사") { Library.copyToPasteboard(url); HUD.show("복사했습니다"); close() }
                    Button("데스크탑에 저장") {
                        do { _ = try Library.saveToDesktop(url); HUD.show("데스크탑에 저장했습니다"); close() }
                        catch { HUD.show(error.localizedDescription) }
                    }
                    if isMovie {
                        Button(busy ? "변환 중…" : "GIF로 변환") { convert() }.disabled(busy)
                    }
                }
                .buttonStyle(.borderedProminent)
                VStack {
                    HStack {
                        icon("xmark", "닫기", close)
                        Spacer()
                        if isImage { icon("pin.fill", "화면에 고정") { PinWindow.show(url); close() } }
                    }
                    Spacer()
                    HStack {
                        if isImage {
                            icon("pencil", "편집") { AnnotateWindow.open(url); close() }
                            Spacer()
                            icon("text.viewfinder", "텍스트 복사") { OCR.copyText(from: url) }
                        } else {
                            icon("play.fill", "열기") { NSWorkspace.shared.open(url) }
                            Spacer()
                        }
                    }
                }.padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.25)))
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                .background(.white.opacity(0.9), in: Circle()).foregroundStyle(.black)
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func convert() {
        busy = true
        Task {
            do {
                let out = Library.newURL("gif")
                try await GIF.convert(url, to: out)
                QuickAccess.shared.show(out)
                close()
            } catch { HUD.show("GIF 변환 실패: \(error.localizedDescription)") }
            busy = false
        }
    }
}

/// 잠깐 나타났다 사라지는 알림.
@MainActor
enum HUD {
    private static var panel: KeyPanel?
    static func show(_ text: String) {
        panel?.close()
        let label = NSHostingView(rootView: Text(text).font(.system(size: 14, weight: .medium)).lineLimit(3)
            .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
            .background(.black.opacity(0.8), in: Capsule()))
        let size = label.fittingSize
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let p = KeyPanel.overlay(frame: CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 90,
                                               width: size.width, height: size.height), level: .statusBar)
        p.ignoresMouseEvents = true
        p.contentView = label
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if panel === p { p.close(); panel = nil } }
    }
}

/// 항상 위에 떠 있는 이미지. 드래그로 옮기고, 스크롤로 투명도, 더블클릭으로 닫는다.
@MainActor
enum PinWindow {
    private static var pins: [KeyPanel] = []
    static func show(_ url: URL) {
        guard let (image, scale) = Library.loadImage(url) else { return }
        let screen = NSScreen.main!
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, screen.visibleFrame.width * 0.6 / size.width, screen.visibleFrame.height * 0.6 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let p = KeyPanel.overlay(frame: CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                               width: size.width, height: size.height), level: .floating)
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        let view = PinView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.onClose = { [weak p] in
            guard let p else { return }
            Capture.visibleWindows.remove(CGWindowID(p.windowNumber))
            p.close()
            pins.removeAll { $0 === p }
        }
        p.contentView = view
        p.orderFrontRegardless()
        Capture.visibleWindows.insert(CGWindowID(p.windowNumber))
        pins.append(p)
    }
}

private final class PinView: NSView {
    var onClose: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func scrollWheel(with event: NSEvent) {
        guard let w = window else { return }
        w.alphaValue = min(1, max(0.2, w.alphaValue + event.scrollingDeltaY * 0.01))
    }
    override func mouseUp(with event: NSEvent) { if event.clickCount == 2 { onClose?() } }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onClose?() } }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: "고정 해제", action: #selector(closePin), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }
    @objc private func closePin() { onClose?() }
}
