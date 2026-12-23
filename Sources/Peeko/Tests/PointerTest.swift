import AppKit
import SwiftUI

/// 포인터 강조의 모양과 움직임, 설정을 점검한다. 사용자의 설정은 건드리지 않는다.
@MainActor
enum PointerTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        let suite = "pointer-test-\(getpid())", d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set(true, forKey: Pref.recordClicks)
        let old = PointerStyle.load(d)
        d.set(false, forKey: Pref.recordClicks)
        check("쓰던 켜고 끄기를 이어받음", old == PointerStyle() && PointerStyle.load(d).mode == .off, "\(old)")
        let mine = PointerStyle(mode: .always, shape: .ring, tint: .blue, size: .large)
        mine.save(d)
        var off = mine; off.mode = .off; off.save(d)
        d.set("없는 색", forKey: Pref.pointerTint)
        let kept = PointerStyle.load(d)
        check("저장하고 꺼도 모양은 남음", kept.mode == .off && kept.shape == .ring && kept.size == .large && kept.tint == .yellow && d.bool(forKey: Pref.pointerAlways), "\(kept)")

        // 화면 밖의 창에 그려 눌림과 놓임을 본다.
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let v = NSView(); w.contentView = v; v.wantsLayer = true; w.orderFrontRegardless()
        func mark(_ s: PointerStyle) -> PointerMark { let m = PointerMark(style: s); v.layer!.addSublayer(m.layer); return m }
        let a = mark(PointerStyle(mode: .always)), c = mark(PointerStyle(mode: .click))
        a.move(to: CGPoint(x: 50, y: 50)); c.move(to: CGPoint(x: 50, y: 50))
        let idle = a.shown && !c.shown
        a.move(to: CGPoint(x: 400, y: 50), inside: false)
        check("항상은 늘 보이고, 클릭할 때는 숨음, 밖에서는 사라짐", idle && !a.shown, "")
        c.down(at: CGPoint(x: 80, y: 60)); let pressed = c.shown && c.held && c.layer.sublayers!.count == 2
        c.up(); let still = c.held; await nap(260); let gone = !c.held && !c.shown
        c.down(at: CGPoint(x: 80, y: 60), right: true); let two = c.layer.sublayers!.count >= 3
        c.up(); c.down(at: CGPoint(x: 90, y: 60)); await nap(260); let again = c.held
        c.up(); await nap(900)
        check("짧은 클릭도 보이고 끝나면 치워짐", pressed && still && gone && c.layer.sublayers!.count == 1, "눌림 \(pressed) 머묾 \(still) 사라짐 \(gone) 남은 \(c.layer.sublayers!.count)")
        check("오른쪽 클릭은 물결 두 번, 이어 누르면 눌린 채로", two && again, "")
        w.close()

        // 모양마다 밝은 바탕과 어두운 바탕에서 가만히 있을 때와 눌렸을 때.
        let cell: CGFloat = 110, all = PointerStyle.Shape.allCases, tints = PointerStyle.Tint.allCases
        let size = CGSize(width: cell * CGFloat(tints.count), height: cell * CGFloat(all.count * 2)), sheet = CALayer()
        sheet.frame = CGRect(origin: .zero, size: size)
        for (row, s) in all.enumerated() { for dark in 0..<2 {
            let back = CALayer(), y = CGFloat(row * 2 + dark) * cell
            back.frame = CGRect(x: 0, y: y, width: size.width, height: cell); back.backgroundColor = CGColor(gray: dark == 1 ? 0.15 : 0.97, alpha: 1)
            sheet.addSublayer(back)
            for (i, t) in tints.enumerated() {
                let m = PointerMark(style: PointerStyle(mode: .always, shape: s, tint: t)), p = CGPoint(x: (CGFloat(i) + 0.5) * cell, y: y + cell / 2)
                m.move(to: p); if i % 2 == 1 { m.down(at: p) }
                sheet.addSublayer(m.layer)
            }
        } }
        let g = CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.scaleBy(x: 2, y: 2); sheet.render(in: g)
        if let i = g.makeImage() { try? Library.writePNG(i, to: dir.appendingPathComponent("pointer-shapes.png"), scale: 2) }

        // 설정 칸
        mine.save(d); d.set("pink", forKey: Pref.pointerTint)
        for name in ["light", "dark"] {
            let host = NSHostingView(rootView: Form { PointerSettings(defaults: d) }.formStyle(.grouped).frame(width: 520, height: 500))
            let n = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 520, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
            n.isReleasedWhenClosed = false; n.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
            n.contentView = host; n.orderFrontRegardless(); await nap(400)
            EditorTest.snapshot(host, dir.appendingPathComponent("pointer-settings-\(name).png"))
            func stages(_ v: NSView) -> [PointerStage.Stage] { (v as? PointerStage.Stage).map { [$0] } ?? v.subviews.flatMap(stages) }
            if name == "light" {
                let all = stages(host), s = all.max { $0.bounds.width < $1.bounds.width }
                var next = mine; next.tint = .green; next.save(d); await nap(300)
                check("다른 곳에서 바꾸면 미리보기도 바뀜", s?.style.tint == .green, "\(String(describing: s?.style))")
                if let s {
                    func e(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: s.convert(CGPoint(x: 60, y: 40), to: nil), modifierFlags: [], timestamp: 0, windowNumber: n.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                    s.mouseEntered(with: e(.mouseMoved)); s.mouseDown(with: e(.leftMouseDown))
                    let near = s.mark.map { abs($0.spot.x - 60) < 1 && abs($0.spot.y - 40) < 1 && $0.held } ?? false
                    s.mouseUp(with: e(.leftMouseUp)); s.mouseExited(with: e(.mouseMoved))
                    let small = all.filter { $0 !== s }, calm = small.allSatisfy { !$0.playing }
                    if let t = small.first {
                        let from = t.mark?.spot
                        t.mouseEntered(with: e(.mouseMoved)); await nap(600)
                        let runs = t.playing && t.mark?.spot != from && small.dropFirst().allSatisfy { !$0.playing }, pressed = t.mark?.held == true
                        EditorTest.snapshot(host, dir.appendingPathComponent("pointer-hover.png"))
                        t.mouseExited(with: e(.mouseMoved)); await nap(50)
                        check("모양 칸은 올린 것만 움직이고 비키면 멈춤", small.count == 3 && calm && runs && pressed && !t.playing && t.mark?.spot == from && t.hitTest(CGPoint(x: 5, y: 5)) == nil, "\(small.count) \(calm) \(runs) \(pressed)")
                    } else { check("모양 칸은 올린 것만 움직이고 비키면 멈춤", false, "썸네일 없음") }
                    check("미리보기에서 눌러 보기", near && !s.hovering, "\(String(describing: s.mark?.spot))")
                }
            }
            n.close()
        }
    }
}
