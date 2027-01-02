@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 영상 이어 붙이기를 실제 창에서 본다: Peeko --join-try <폴더> <첫 영상> <둘째> <셋째>. 보관함은 폴더 안에 따로 둔다.
@MainActor
enum JoinTry {
    static func run(dir: URL, movies: [URL]) async {
        setvbuf(stdout, nil, _IONBF, 0); MovieModel.defaults = nil; Listen.silent = true
        let fm = FileManager.default, home = dir.appendingPathComponent("home", isDirectory: true)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true); Vault.home = home.real
        Ties.folder = home.appendingPathComponent("notes"); RawStore.folder = home.appendingPathComponent("originals"); MusicStore.folder = home.appendingPathComponent("music"); Joined.folder = home.appendingPathComponent("joined")
        // 보관함에 있는 것처럼 둔다. 첫 영상이 편집하는 것이다.
        let all = movies.enumerated().map { i, f -> URL in
            let to = Vault.inside.appendingPathComponent(f.lastPathComponent); try? fm.removeItem(at: to); try? fm.copyItem(at: f, to: to)
            try? fm.setAttributes([.creationDate: Date().addingTimeInterval([-86_400 * 1.2, -20, -320][min(i, 2)])], ofItemAtPath: to.path); try? ReelTest.own(to); return to
        }
        guard let m = await MovieModel.load(all[0]) else { print("FAIL  열지 못함"); return }
        let bar = TitleBar(), f = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: CGRect(x: f.minX + 40, y: f.minY + 40, width: min(1100, f.width - 80), height: min(740, f.height - 80)), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; bar.attach(w, content: MovieEditorView(model: m, bar: bar)); defer { bar.detach() }; let host = w.contentView!; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ n: String) async {
            guard let c = try? await SCShareableContent.current, let d = c.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { print("FAIL  창을 찍지 못함"); return }
            let mine = Set(NSApp.windows.filter(\.isVisible).compactMap { CGWindowID(exactly: $0.windowNumber) }), top = NSScreen.main!.frame.height
            let k = SCStreamConfiguration(); k.width = Int(w.frame.width * 2); k.height = Int(w.frame.height * 2); k.showsCursor = false
            k.sourceRect = CGRect(x: w.frame.minX, y: top - w.frame.maxY, width: w.frame.width, height: w.frame.height)
            if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: c.windows.filter { mine.contains($0.windowID) }), configuration: k) { try? Library.writePNG(i, to: dir.appendingPathComponent("real-\(n).png"), scale: 2) } else { print("FAIL  \(n)") }
        }
        func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        var y: CGFloat { host.bounds.height - m.strip.midY }
        func x(_ u: Double) -> CGFloat { m.strip.minX + m.ruler(m.strip.width).x(u) }
        await nap(1.5)
        m.edit { m.stage = Stage(backdrop: 3, padding: 0.09, corner: 0.03, shadow: 0.5); m.zoomOn = true; m.zooms = [Zoom(start: 1.4, end: 4.2, scale: 1.7, stops: [.init(t: 1.4, x: 0.3, y: 0.5)])] }
        m.seek(6); await nap(1)
        mouse(.leftMouseDown, m.strip.maxX + JoinButton.gap + JoinButton.width / 2, y); mouse(.leftMouseUp, m.strip.maxX + JoinButton.gap + JoinButton.width / 2, y); await nap(1.5); await shot("1")
        mouse(.leftMouseDown, m.strip.maxX + JoinButton.gap + JoinButton.width / 2, y); mouse(.leftMouseUp, m.strip.maxX + JoinButton.gap + JoinButton.width / 2, y); await nap(0.7)
        m.gate = m.gate(7, near: 0.2); await nap(0.7); await shot("2"); m.gate = m.gate(12, near: 0.2); await nap(0.7); await shot("2-end"); m.gate = nil
        m.join([all[1], all[2]]); await m.joinWork?.value; await nap(2.5); m.edit { m.zooms.append(Zoom(start: 14, end: 17, scale: 1.7, stops: [.init(t: 14, x: 0.6, y: 0.4)])) }
        m.seek(27); m.pickClip(m.reel.clips[2].id); m.side = .clip; await nap(1.2); await shot("3")
        m.setFills(2, true); await nap(1); await shot("3-fill"); m.undo()
        m.seek(15.5); m.pickClip(m.reel.clips[1].id); m.side = nil; await nap(1)
        let a = x(18), b = x(24.5); mouse(.leftMouseDown, a, y); for i in 1...20 { mouse(.leftMouseDragged, a + (b - a) * CGFloat(i) / 20, y); await nap(0.016) }
        await nap(0.6); await shot("4"); mouse(.leftMouseUp, b, y); await nap(1); await shot("5")
        // 이음매를 지나며 재생해 본다.
        m.seek(11.3); m.togglePlay(); var seen: [Double] = []; for _ in 0..<16 { await nap(0.1); seen.append(m.time) }; await shot("6"); m.stopPlaying()
        print(zip(seen, seen.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.35 } && seen.last! > 12.3 ? "PASS" : "FAIL", " 이음매를 끊김 없이 재생", seen.map { String(format: "%.2f", $0) }.joined(separator: " "))
        // 시간 눈금: 필름 위의 장면, 줄 위의 때, 끄는 칸.
        m.edit { m.notes = [] }; m.insertNote(at: 20); m.finishWriting(); m.addEffect(Sfx.of("tone-props-doorbell")!, at: 8); m.addEffect(Sfx.of("tone-whoosh-medium-medium")!, at: 22); m.roomy = true; m.dropPick(); m.side = nil; m.seek(9); await nap(1.2)
        let wide = m.strip.width, r = m.ruler(wide), lane = TimeRule.film + 8 + TimeRule.room + 13
        await shot("rule-rest")
        m.aim(CGPoint(x: r.x(18.4), y: 24)); await nap(0.7); await shot("rule-film")
        m.aim(CGPoint(x: r.x(m.trim.end) - 2, y: 24)); await nap(0.7); await shot("rule-film-end")
        m.aim(CGPoint(x: r.x(18.4), y: lane)); await nap(0.4); await shot("rule-lane"); m.aim(nil)
        let low = y - (lane - TimeRule.film / 2), z = m.joinedZooms.last!, from = r.x((z.start + z.end) / 2) + m.strip.minX
        mouse(.leftMouseDown, from, low); for i in 1...20 { mouse(.leftMouseDragged, from + CGFloat(i) * 2.5, low); await nap(0.016) }
        await nap(0.3); await shot("rule-drag"); mouse(.leftMouseUp, from + 50, low); await nap(0.6)
        w.appearance = NSAppearance(named: .darkAqua); m.dropPick(); m.side = nil; m.aim(CGPoint(x: m.ruler(m.strip.width).x(12.5), y: 24)); await nap(0.9); await shot("rule-dark"); m.aim(nil)
        // 늘리기 단추와 보는 구간 막대.
        w.appearance = NSAppearance(named: .aqua); m.seek(14); await nap(0.6); await shot("rail-off"); m.stretchIn(); await nap(0.9); await shot("rail-on")
        let foot = StripFoot.height / 2, q = m.rail(m.strip.width - MovieModel.grip * 2), edge = m.strip.minX + MovieModel.grip + q.x + q.own - 3
        mouse(.leftMouseDown, edge, foot); for i in 1...20 { mouse(.leftMouseDragged, edge - CGFloat(i) * 3, foot); await nap(0.016) }
        await nap(0.5); await shot("rail-drag"); mouse(.leftMouseUp, edge - 60, foot); await nap(0.4)
        w.appearance = NSAppearance(named: .darkAqua); await nap(0.5); await shot("rail-dark")
        m.stretchNone(); m.edit { m.zooms = [] }; m.setZoom(false); m.effects = []; m.dropPick(); m.side = nil; await nap(0.9); await shot("rail-bare")
        w.appearance = NSAppearance(named: .aqua); m.setZoom(true); m.dropPick(); m.side = nil; await nap(0.8); await shot("side-off"); m.toggle(.backdrop); await nap(1); await shot("side-on")
        m.toggle(.backdrop); await nap(0.6); w.setContentSize(CGSize(width: 720, height: 380)); await nap(1); await shot("side-small")
        w.close(); m.close()
    }
}
