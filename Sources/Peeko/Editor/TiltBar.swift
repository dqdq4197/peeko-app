import AppKit
import SwiftUI

/// 자르는 동안 수평을 맞추는 막대. 눈금을 끌면 사진이 그만큼 돈다.
struct TiltBar: View {
    @ObservedObject var editor: Editor
    let focus: () -> Void

    var body: some View {
        let deg = editor.drawing.tilt
        HStack(spacing: 8) {
            Button { editor.level(); focus() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars").font(.system(size: 12, weight: .medium))
                    Text("수평 맞추기")
                }.padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(BarButtonStyle(fill: 0.1)).disabled(editor.levels)
                .help("사진에서 지평선이나 곧은 선을 찾아 바로 세웁니다")
            TiltDial(value: deg, change: { editor.setTilt($0) }, hold: { editor.leaning($0) }, reset: { editor.setTilt(0, step: true) })
                .frame(width: 232, height: 36)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .help("끌거나 스크롤해서 기울기 맞추기\n두 번 누르면 0°")
            Button { editor.setTilt(0, step: true); focus() } label: {
                HStack(spacing: 4) {
                    Text(Tilt.text(deg)).monospacedDigit().frame(width: 40, alignment: .trailing)
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .semibold)).opacity(deg == 0 ? 0 : 0.7)
                }.padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(BarButtonStyle(fill: 0)).allowsHitTesting(deg != 0)
                .help("기울이기 전으로").accessibilityLabel("기울이기 전으로").accessibilityValue(Tilt.text(deg)).accessibilityHidden(deg == 0)
        }
    }
}

struct TiltDial: NSViewRepresentable {
    let value: CGFloat
    let change: (CGFloat) -> Void, hold: (Bool) -> Void, reset: () -> Void
    func makeNSView(context: Context) -> DialView { DialView() }
    func updateNSView(_ v: DialView, context: Context) { v.change = change; v.hold = hold; v.reset = reset; v.show(value) }
}

/// 가운데 바늘 아래로 눈금이 지나가는 다이얼. 눈금은 손을 그대로 따라오고, 0°에는 살짝 붙는다.
final class DialView: NSView {
    /// 1°가 차지하는 폭. 화면의 한 점이 0.1°쯤이라 손으로도 곱게 맞춘다.
    static let pitch: CGFloat = 9
    var change: (CGFloat) -> Void = { _ in }, hold: (Bool) -> Void = { _ in }, reset: () -> Void = {}
    private var value: CGFloat = 0
    /// 화면에 보이는 각도. 단추로 바뀔 때는 눈금도 미끄러져 간다.
    private(set) var shown: CGFloat = 0
    /// 0°에 붙기 전, 손이 가리키는 각도.
    private var raw: CGFloat?, last = CGFloat.zero, moved = false, rolled: CGFloat = 0
    private var link: CADisplayLink?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true); setAccessibilityRole(.slider); setAccessibilityLabel("기울기")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { (raw == nil ? NSCursor.openHand : .closedHand).set() }

    func show(_ v: CGFloat) {
        guard v != value else { return }
        value = v
        setAccessibilityValue(Tilt.text(v))
        if raw != nil || abs(shown - v) < 0.6 || window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { settle() } else if link == nil {
            link = displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common)
        }
        needsDisplay = true
    }
    private func settle() { link?.invalidate(); link = nil; shown = value; needsDisplay = true }
    @objc private func tick(_ l: CADisplayLink) {
        shown += (value - shown) * (1 - exp(-CGFloat(min(0.05, max(0.004, l.targetTimestamp - l.timestamp))) * 17))
        if abs(value - shown) < 0.02 { settle() }
        needsDisplay = true
    }
    override func viewWillMove(toWindow w: NSWindow?) {
        super.viewWillMove(toWindow: w)
        if w == nil { settle(); if raw != nil { raw = nil; hold(false) } }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { reset(); return }
        settle()
        raw = value; moved = false; last = event.locationInWindow.x
        NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let r = raw else { return }
        let x = event.locationInWindow.x
        if !moved { guard abs(x - last) >= 2 else { return }; moved = true; last = x; hold(true); return }
        raw = min(Tilt.most, max(-Tilt.most, r - (x - last) / Self.pitch)); last = x
        turn(to: raw!)
    }
    override func mouseUp(with event: NSEvent) {
        guard raw != nil else { return }
        raw = nil
        if moved { hold(false) }
        NSCursor.openHand.set()
    }
    override func scrollWheel(with event: NSEvent) {
        let d = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        if event.phase == .began { rolled = 0 }
        guard event.momentumPhase.isEmpty, d != 0 else { return }   // 손을 뗀 뒤 저절로 더 돌지 않는다.
        if !event.hasPreciseScrollingDeltas { pass(value - (d > 0 ? 0.1 : -0.1)); return }
        rolled -= d / Self.pitch / 2
        let step = (rolled * 10).rounded(.towardZero) / 10
        if step != 0 { rolled -= step; pass(value + step) }
    }
    private func turn(to v: CGFloat) {
        let to = abs(v) < 0.35 ? 0 : (v * 10).rounded() / 10
        guard to != value else { return }
        if to == 0 || (value < 0) != (to < 0) && value != 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        pass(to)
    }
    /// 화면이 다시 그려지기를 기다리지 않고 바로 반영해, 빠르게 끌어도 한 박자 늦은 값을 보지 않는다.
    private func pass(_ v: CGFloat) {
        let to = min(Tilt.most, max(-Tilt.most, (v * 10).rounded() / 10))
        change(to); show(to)
    }
    override func accessibilityPerformIncrement() -> Bool { pass(value + 0.5); return true }
    override func accessibilityPerformDecrement() -> Bool { pass(value - 0.5); return true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let mid = bounds.midX, reach = Int((bounds.width / 2 / Self.pitch).rounded(.up)) + 1, near = Int(shown.rounded())
        for d in max(-Int(Tilt.most), near - reach)...min(Int(Tilt.most), near + reach) {
            let x = mid + (CGFloat(d) - shown) * Self.pitch, big = d % 5 == 0
            ctx.setFillColor(CGColor(gray: 1, alpha: d == 0 ? 0.95 : big ? 0.6 : 0.28))
            ctx.fill(CGRect(x: x - 0.5, y: 6, width: 1, height: big ? 9 : 6))
            guard big else { continue }
            let s = NSAttributedString(string: "\(abs(d))", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: d == 0 ? 0.95 : 0.55)])
            s.draw(at: CGPoint(x: x - s.size().width / 2, y: 20))
        }
        ctx.setFillColor(NSColor.controlAccentColor.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: mid - 1, y: 3, width: 2, height: 15), cornerWidth: 1, cornerHeight: 1, transform: nil)); ctx.fillPath()
    }
}
