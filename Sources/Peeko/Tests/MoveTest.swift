import AppKit
import SwiftUI

/// 큰 캡처에 넣은 이미지를 끌 때 화면 한 장마다 걸리는 시간을 실제 편집 창에서 잰다.
@MainActor
enum MoveTest {
    /// 캡처처럼 글자와 그림이 섞인 이미지.
    static func capture(_ w: Int, _ h: Int, seed: Int) -> CGImage {
        let c = Renderer.bitmap(w, h)!
        c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for i in 0..<900 {
            let v = (i &* 7919 &+ seed &* 104729) % 100_003
            c.setFillColor(CGColor(srgbRed: CGFloat(v % 97) / 97, green: CGFloat(v % 89) / 89, blue: CGFloat(v % 83) / 83, alpha: 1))
            c.fill(CGRect(x: v * 31 % w, y: v * 17 % h, width: 20 + v % 160, height: 6 + v % 30))
        }
        return c.makeImage()!
    }

    struct Cost { var event = 0.0, panel = 0.0, draw = 0.0, cpu = 0.0, worst = 0.0, press = 0.0, drop = 0.0, drawn = 0 }
    private static func cpu() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }

    static func live(dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("base.png"), b = dir.appendingPathComponent("paste.png")
        try? Library.writePNG(capture(3456, 2234, seed: 1), to: a, scale: 2)
        try? Library.writePNG(capture(2880, 1800, seed: 2), to: b, scale: 2)
        let cases: [(String, (inout Drawing) -> Void)] = [
            ("배경 없음", { _ in }),
            ("그라데이션 배경", { $0.stage = Stage(backdrop: 0, padding: 0.08) }),
            ("이미지를 흐린 배경", { $0.stage = Stage(backdrop: Stage.selfBlur, padding: 0.08) }),
            ("모자이크", { d in d.marks.append(Mark(tool: .pixelate, start: CGPoint(x: 200, y: 200), end: CGPoint(x: 900, y: 700), color: CGColor(gray: 0, alpha: 1), width: 4)) }),
        ]
        for (name, change) in cases {
            for (kind, side) in [("옆에 붙인 것", Side.right), ("위에 얹은 것", .over)] {
                guard let image = Library.loadImage(a)?.image, let insert = Insert.load(b) else { print("FAIL 이미지 읽기"); return }
                let c = await run(image, insert, side, change)
                print(String(format: "%@ / %@: 이벤트 %.1f, 막대 %.1f, 그리기 %.1f, CPU 합 %.1f, 가장 느린 장 %.1f, 누를 때 %.1f, 놓을 때 %.1f ms, 그린 횟수 %d", name, kind, c.event, c.panel, c.draw, c.cpu, c.worst, c.press, c.drop, c.drawn))
            }
        }
    }

    static func run(_ image: CGImage, _ insert: Insert, _ side: Side, _ change: (inout Drawing) -> Void, steps: Int = 40) async -> Cost {
        let editor = Editor(image: image, scale: 2), canvas = CanvasView(editor: editor)
        change(&editor.drawing)
        let host = NSHostingView(rootView: EditorView(editor: editor, canvas: canvas, copy: {}, save: {}, pin: {}, saveProject: {}))
        let w = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1300, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        editor.tool = .select
        editor.insert([insert], side)
        try? await Task.sleep(for: .milliseconds(700))
        guard let m = editor.selectedMark else { return Cost() }
        let from = CGPoint(x: m.rect.midX, y: m.rect.midY)
        func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = from.applying(canvas.transform)
        var cost = Cost()
        let press = CACurrentMediaTime()
        canvas.mouseDown(with: event(.leftMouseDown, start)); w.displayIfNeeded(); CATransaction.flush()
        cost.press = (CACurrentMediaTime() - press) * 1000
        try? await Task.sleep(for: .milliseconds(150))
        let used = cpu(), before = canvas.drawn
        for i in 1...steps {
            let p = CGPoint(x: start.x + CGFloat(i) * 2.5, y: start.y + sin(CGFloat(i) / 5) * 30)
            let t0 = CACurrentMediaTime()
            canvas.mouseDragged(with: event(.leftMouseDragged, p))
            let t1 = CACurrentMediaTime()
            // SwiftUI가 바뀐 상태를 반영하는 것까지 넣는다.
            host.layoutSubtreeIfNeeded()
            let tp = CACurrentMediaTime()
            w.displayIfNeeded(); CATransaction.flush()
            let t2 = CACurrentMediaTime()
            cost.event += (t1 - t0) * 1000 / Double(steps); cost.panel += (tp - t1) * 1000 / Double(steps); cost.draw += (t2 - tp) * 1000 / Double(steps); cost.worst = max(cost.worst, (t2 - t0) * 1000)
            try? await Task.sleep(for: .milliseconds(4))
        }
        cost.cpu = (cpu() - used) / Double(steps); cost.drawn = canvas.drawn - before
        let t = CACurrentMediaTime()
        canvas.mouseUp(with: event(.leftMouseUp, start)); host.layoutSubtreeIfNeeded(); w.displayIfNeeded(); CATransaction.flush()
        cost.drop = (CACurrentMediaTime() - t) * 1000
        w.close()
        return cost
    }
}
