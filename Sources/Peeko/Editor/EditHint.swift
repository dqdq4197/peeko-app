import AppKit

/// 텍스트 도구로 이미지 속 글자 위에 머물면 누르면 무엇이 되는지 알려 주는 작은 알약. 클릭은 받지 않는다.
final class EditHint: NSView {
    private let label = NSTextField(labelWithString: "")
    private var waiting: DispatchWorkItem?
    private(set) var shown = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 11; layer?.cornerCurve = .continuous
        layer?.backgroundColor = CGColor(gray: 0.13, alpha: 0.97)
        let text = NSMutableAttributedString(string: "클릭해서 고치기", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white])
        text.append(NSAttributedString(string: "   ⌥ 새 글", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.6)]))
        label.attributedStringValue = text
        label.sizeToFit()
        setFrameSize(CGSize(width: label.frame.width + 18, height: 22))
        label.setFrameOrigin(CGPoint(x: 9, y: (22 - label.frame.height) / 2))
        addSubview(label)
        alphaValue = 0
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 글자 바로 위에 둔다. 위가 막히면 아래로 내린다.
    static func spot(_ size: CGSize, over r: CGRect, in room: CGRect) -> CGPoint {
        let up = r.maxY + 6
        let y = up + size.height > room.maxY - 6 ? r.minY - 6 - size.height : up
        return CGPoint(x: min(max(r.minX, room.minX + 6), max(room.maxX - size.width - 6, room.minX + 6)).rounded(), y: max(y, room.minY + 6).rounded())
    }
    /// 지나가기만 할 때는 번쩍이지 않게, 잠깐 머물러야 나온다. 이미 나와 있으면 옆 글로 미끄러진다.
    func show(over r: CGRect, in room: CGRect) {
        let spot = Self.spot(frame.size, over: r, in: room)
        waiting?.cancel()
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shown {
            guard spot != frame.origin else { return }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = still ? 0 : 0.16
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                animator().setFrameOrigin(spot)
            }
            return
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.shown = true
            self.setFrameOrigin(CGPoint(x: spot.x, y: spot.y - (still ? 0 : 4)))
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.14
                c.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1
                self.animator().setFrameOrigin(spot)
            }
        }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }
    func hide() {
        waiting?.cancel(); waiting = nil
        guard shown else { return }
        shown = false
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.1; animator().alphaValue = 0 }
    }
}
