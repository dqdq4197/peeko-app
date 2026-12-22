import AppKit
import SwiftUI

/// 영역 둘레 표시. 영역 바깥에만 그리고 마우스를 통과시킨다.
@MainActor
func makeFrameIndicator(_ rect: CGRect, color: NSColor) -> KeyPanel {
    let p = KeyPanel.overlay(frame: rect.insetBy(dx: -3, dy: -3), level: .statusBar)
    p.ignoresMouseEvents = true
    let v = NSView()
    v.wantsLayer = true
    v.layer?.borderColor = color.cgColor
    v.layer?.borderWidth = 3
    p.contentView = v
    p.orderFrontRegardless()
    return p
}

/// 조작 패널을 영역 바로 아래(자리가 없으면 위, 그래도 없으면 화면 안쪽 하단)에 놓는다.
@MainActor
func makeControlPanel<V: View>(_ view: V, near rect: CGRect, on screen: NSScreen) -> KeyPanel {
    let host = NSHostingView(rootView: view)
    let size = host.fittingSize, area = screen.visibleFrame
    var y = rect.minY - size.height - 12
    if y < area.minY { y = rect.maxY + 12 }
    if y + size.height > area.maxY { y = area.minY + 16 }
    let x = min(max(rect.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
    let p = KeyPanel.overlay(frame: CGRect(x: x, y: y, width: size.width, height: size.height), level: .statusBar)
    p.contentView = host
    p.isMovableByWindowBackground = true
    p.orderFrontRegardless()
    return p
}

@MainActor
final class ScrollCapture: ObservableObject {
    private static var current: ScrollCapture?
    static var isRunning: Bool { current != nil }

    @Published var status = "천천히 아래로 스크롤하세요"
    @Published var pixels = 0
    @Published var auto = false
    private let rect: CGRect
    private let screen: NSScreen
    private var panels: [KeyPanel] = []
    private var loop: Task<Void, Never>?
    private var stitcher: Stitcher?

    static func start(_ rect: CGRect, on screen: NSScreen) {
        guard current == nil else { return }
        let c = ScrollCapture(rect: rect, screen: screen)
        current = c
        c.begin()
    }
    static func stop() { current?.finish(save: true) }

    private init(rect: CGRect, screen: NSScreen) { self.rect = rect; self.screen = screen }

    private func begin() {
        panels = [makeFrameIndicator(rect, color: .systemBlue),
                  makeControlPanel(ScrollPanel(model: self), near: rect, on: screen)]
        loop = Task { [weak self] in
            // 패널이 화면에 올라온 뒤 목록을 받아야 우리 앱을 캡처에서 뺄 수 있다.
            try? await Task.sleep(for: .milliseconds(250))
            do {
                let content = try await Capture.content()
                while !Task.isCancelled {
                    guard let self else { return }
                    let image = try await Capture.image(of: self.screen, rect: self.rect, content: content)
                    if Task.isCancelled { return }
                    if await self.add(image) { return }
                    if self.auto { self.scroll() }
                    try await Task.sleep(for: .milliseconds(self.auto ? 260 : 90))
                }
            } catch is CancellationError {
            } catch {
                HUD.show("스크롤 캡처 오류: \(error.localizedDescription)")
                self?.finish(save: true)
            }
        }
    }

    /// 더 이어 붙일 수 없으면 true.
    private func add(_ image: CGImage) async -> Bool {
        let s = stitcher ?? Stitcher(width: image.width, height: image.height)
        stitcher = s
        let outcome = await Task.detached { s.add(image) }.value
        pixels = s.totalHeight
        switch outcome {
        case .first, .unchanged: break
        case .appended: status = "이어 붙이는 중"
        case .noMatch: status = "겹치는 부분이 없습니다. 조금 위로 되돌려 주세요"
        case .limit:
            HUD.show("최대 길이에 도달했습니다")
            finish(save: true)
            return true
        }
        return false
    }

    func toggleAuto() {
        if auto { auto = false; return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            status = "자동 스크롤에는 손쉬운 사용 권한이 필요합니다"
            return
        }
        let primary = NSScreen.screens[0].frame.maxY
        CGWarpMouseCursorPosition(CGPoint(x: rect.midX, y: primary - rect.midY))
        auto = true
    }
    private func scroll() {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: -Int32(min(400, rect.height * 0.35)), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    func finish(save: Bool) {
        guard Self.current === self else { return }
        Self.current = nil
        let running = loop
        running?.cancel()
        panels.forEach { $0.close() }
        panels = []
        guard save else { return }
        let scale = screen.backingScaleFactor, s = stitcher
        Task {
            // finish가 loop 안에서 불릴 수 있어 loop를 기다리지 않고, 진행 중인 합성만 끝나게 둔다.
            try? await Task.sleep(for: .milliseconds(150))
            guard let image = s?.result() else { HUD.show("캡처된 내용이 없습니다"); return }
            Actions.deliver(image, scale: scale)
        }
    }
}

private struct ScrollPanel: View {
    @ObservedObject var model: ScrollCapture
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text("\(model.pixels) px").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }.frame(width: 270, alignment: .leading)
            Button(model.auto ? "자동 끄기" : "자동 스크롤") { model.toggleAuto() }
            Button("취소") { model.finish(save: false) }
            Button("완료") { model.finish(save: true) }.buttonStyle(.borderedProminent)
        }
        .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
