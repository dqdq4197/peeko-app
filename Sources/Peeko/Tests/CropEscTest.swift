@testable import PeekoCore
import AppKit
import SwiftUI

/// 자르는 중의 Esc는 어디에 커서가 있든 고른 영역을 버리고, 자르지 않는다.
@MainActor
enum CropEscTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        for kind in ["그냥", "자른 적 있음", "크기 칸을 누름", "비율을 누름", "기울임"] {
            let store = UserDefaults(suiteName: "peeko.esc.\(getpid())".box)!; defer { store.removePersistentDomain(forName: "peeko.esc.\(getpid())".box) }
            let e = Editor(image: AgentTest.page(1200, 800), scale: 2, defaults: store), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 700)
            let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
            let w = NSWindow(contentRect: CGRect(x: -20000, y: 60, width: size.width, height: size.height), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = host; w.setContentSize(size); w.orderFrontRegardless(); w.makeFirstResponder(c); defer { w.close() }
            func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { let v = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!; switch t { case .leftMouseDown: c.mouseDown(with: v); case .leftMouseDragged: c.mouseDragged(with: v); default: c.mouseUp(with: v) } }
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { c.convert(CGPoint(x: x, y: y).applying(c.transform), to: nil) }
            func esc() { w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!) }
            func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(fields) }
            func pull() async { mouse(.leftMouseDown, at(1200, 800)); mouse(.leftMouseDragged, at(900, 600)); mouse(.leftMouseDragged, at(700, 500)); mouse(.leftMouseUp, at(700, 500)); await Moment.pass(300) }
            await Moment.pass(400)
            if kind == "자른 적 있음" { e.tool = .crop; e.cropDraft = CGRect(x: 100, y: 100, width: 900, height: 600); e.settleCrop(); await Moment.pass(600) }
            let was = e.drawing.crop
            e.tool = .crop; await Moment.pass(700); await pull()
            let chosen = e.cropDraft; if chosen == nil || chosen == e.paper || chosen == was { check("영역을 고름 \(kind)", false, "\(chosen as Any)") }
            if kind == "크기 칸을 누름", let f = fields(host).first(where: { $0.isEditable }) { w.makeFirstResponder(f); await Moment.pass(200) }
            if kind == "비율을 누름" { e.setCropRatio(2); await Moment.pass(200) }
            if kind == "기울임" { e.setTilt(5); await Moment.pass(400) }
            let who = w.firstResponder.map { String(describing: type(of: $0)) } ?? "-"
            EditorTest.snapshot(host, dir.appendingPathComponent("\(kind)-전.png"))
            esc(); await Moment.pass(900)
            EditorTest.snapshot(host, dir.appendingPathComponent("\(kind)-후.png"))
            check("자르기의 Esc: \(kind)", w.firstResponder === c && e.tool == .select && e.drawing.crop == was && e.drawing.tilt == 0, "초점 \(who), 고른 곳 \(chosen as Any), 앞 \(was as Any), 뒤 \(e.drawing.crop as Any), 도구 \(e.tool), 틀 \(e.cropDraft as Any)")
        }
    }
}
