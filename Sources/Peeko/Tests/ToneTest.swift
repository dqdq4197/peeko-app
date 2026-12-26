import AppKit
import SwiftUI

/// 사진 보정: 색 셈, 표시와 가린 곳, 저장, 실행 취소, 견주기, 빠르기.
@MainActor
enum ToneTest {
    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    /// 하늘과 산이 있는 그림 사진. dim을 낮추면 어둡게 찍힌 사진이 된다.
    static func photo(_ w: Int, _ h: Int, dim: CGFloat = 1, warm: CGFloat = 0) -> CGImage {
        let c = Renderer.bitmap(w, h)!, W = CGFloat(w), H = CGFloat(h)
        func k(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { color(min(1, r * dim * (1 + warm)), g * dim, b * dim * (1 - warm)) }
        let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [k(0.86, 0.8, 0.74), k(0.36, 0.52, 0.74)] as CFArray, locations: nil)!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: H * 0.35), end: CGPoint(x: 0, y: H), options: [.drawsBeforeStartLocation])
        c.setFillColor(k(0.98, 0.94, 0.82)); c.fillEllipse(in: CGRect(x: W * 0.66, y: H * 0.66, width: H * 0.12, height: H * 0.12))
        for i in 0..<5 {
            let f = CGFloat(i) / 5, y = H * (0.56 - f * 0.42)
            c.move(to: CGPoint(x: 0, y: 0))
            for x in stride(from: 0, through: W, by: max(1, W / 160)) { c.addLine(to: CGPoint(x: x, y: y + sin(x / W * (7 + f * 9) + f * 11) * H * 0.07 + sin(x / W * 31 + f * 5) * H * 0.014)) }
            c.addLine(to: CGPoint(x: W, y: 0)); c.closePath()
            c.clip(using: .winding)
            let hill = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [k(0.42 - f * 0.34, 0.5 - f * 0.32, 0.5 - f * 0.4), k(0.6 - f * 0.4, 0.62 - f * 0.3, 0.58 - f * 0.42)] as CFArray, locations: nil)!
            c.drawLinearGradient(hill, start: .zero, end: CGPoint(x: 0, y: y + H * 0.08), options: [.drawsAfterEndLocation])
            c.resetClip()
        }
        return c.makeImage()!
    }
    private static func solid(_ c: CGColor, _ n: Int = 64) -> CGImage { let x = Renderer.bitmap(n, n)!; x.setFillColor(c); x.fill(CGRect(x: 0, y: 0, width: n, height: n)); return x.makeImage()! }
    private static func px(_ i: CGImage?, _ x: Int = 32, _ y: Int = 32) -> [Int] { i.map { EditorTest.pixel($0, x, y).map(Int.init) } ?? [] }
    private static func rgb(_ c: CGColor) -> [Int] { c.components!.prefix(3).map { Int(($0 * 255).rounded()) } }
    private static func close(_ a: [Int], _ b: [Int], _ d: Int) -> Bool { !a.isEmpty && zip(a, b).allSatisfy { abs($0 - $1) <= d } }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 색 셈: 어떤 값에서도 밝기의 순서가 뒤집히지 않고, 검정과 하양은 밝기를 바꿔도 제자리다.
        var bad: [String] = []
        for k in Tone.all { for v in [-1, -0.5, 0.5, 1] as [CGFloat] {
            var t = Tone(); t[keyPath: k] = v
            for c in 0..<3 { let line = (0...200).map { t.curve(Float($0) / 200, c) }; if zip(line, line.dropFirst()).contains(where: { $1 < $0 - 0.0005 }) { bad.append("\(v) \(c)") } }
        } }
        let bright = Tone(light: 1)
        check("보정해도 밝기의 순서가 그대로", bad.isEmpty && bright.curve(0, 0) == 0 && bright.curve(1, 0) == 1 && bright.curve(0.3, 0) > 0.45, bad.joined(separator: ", "))

        // 화면과 저장본이 쓰는 이미지가 셈과 같은 색인지. 투명한 곳도 지킨다.
        var far = 0
        for l in Tone.looks.dropFirst() { for c in [color(0.2, 0.5, 0.8), color(0.9, 0.3, 0.1), color(0.5, 0.5, 0.5), color(0.05, 0.1, 0.08), color(1, 1, 1)] {
            far = max(far, zip(px(l.tone.flat.render(solid(c))), rgb(l.tone.apply(c))).map { abs($0 - $1) }.max()!)
        } }
        let glass = px(Tone(light: 0.5).render(solid(color(0.4, 0.4, 0.4, 0.5)))), none = px(Tone(light: 1, sharp: 1).render(solid(color(0, 0, 0, 0))))
        check("이미지의 색이 셈과 같음", far <= 2 && abs(glass[3] - 128) <= 1 && none[3] == 0, "가장 큰 차이 \(far), 투명 \(glass) \(none)")
        let gray = px(Tone(color: -1).render(solid(color(0.9, 0.3, 0.1))))
        check("흑백은 색이 남지 않음", abs(gray[0] - gray[1]) <= 1 && abs(gray[1] - gray[2]) <= 1, "\(gray)")

        // 이미지만 바뀌고 그 위의 표시는 그대로다.
        let base = photo(800, 500), r = Renderer(base), red = color(0.95, 0.2, 0.2)
        var d = Drawing()
        d.marks = [Mark(tool: .rect, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 200, y: 200), color: red, width: 4, filled: true),
                   Mark(tool: .pixelate, start: CGPoint(x: 400, y: 100), end: CGPoint(x: 600, y: 300), color: red, width: 4)]
        let plain = r.export(d)!
        d.tone = Tone(color: -1)
        let mono = r.export(d)!
        let mosaic = px(mono, 500, 200), sky = px(mono, 50, 480), mark = px(mono, 150, 150)
        check("표시의 색은 그대로, 가린 곳은 함께", close(mark, rgb(red), 1) && abs(mosaic[0] - mosaic[2]) <= 1 && abs(sky[0] - sky[2]) <= 1 && px(plain, 50, 480)[2] > px(plain, 50, 480)[0] + 10, "표시 \(mark), 가린 곳 \(mosaic)")
        var p = Drawing(); p.tone = Tone(light: 0.6)
        var ink = Mark(tool: .text, start: CGPoint(x: 50, y: 50), end: .zero, color: color(0.3, 0.3, 0.3), width: 8, text: "글")
        ink.patch = Patch(rect: CGRect(x: 300, y: 300, width: 64, height: 64), image: solid(color(0.4, 0.5, 0.6)))
        p.marks = [ink]
        check("고친 글자의 바탕도 함께 바뀜", close(px(r.export(p), 330, 330), rgb(p.tone.apply(color(0.4, 0.5, 0.6))), 2) && rgb(ink.inked(p.tone).color)[0] > 90, "\(px(r.export(p), 330, 330))")

        // 보정하는 동안 배경 위의 자리가 움직이지 않는다.
        let page = solid(color(0.95, 0.95, 0.95), 400), pr = Renderer(page)
        var s = Drawing(stage: Stage(backdrop: 0)); s.stage.balance = true; s.stage.inset = 0.08
        let was = pr.layout(s); var moved = false
        for t in Tone.looks { s.tone = t.tone; if pr.layout(s) != was { moved = true } }
        s.tone = Tone(light: -0.6)
        let content = pr.contentRect(s)
        check("보정해도 이미지의 자리가 그대로", !moved && close(rgb(pr.edge(content, s).color), rgb(s.tone.apply(color(0.95, 0.95, 0.95))), 2), "")

        // 저장하고 다시 열기
        do {
            let file = dir.appendingPathComponent("tone.peeko")
            d.tone = Tone(light: 0.2, contrast: -0.1, shadows: 0.3, highlights: -0.4, color: 0.5, warmth: -0.6, sharp: 0.7)
            try Project(scale: 1, png: Project.png(base)!, drawing: d).write(to: file)
            let back = try Project.load(file).drawing
            d.tone = Tone(); try Project(scale: 1, png: Project.png(base)!, drawing: d).write(to: file)
            let clean = try Project.load(file).drawing, wild = Tone(light: 9, color: .nan, sharp: -1).checked
            check("보정을 저장하고 다시 엶", back.tone.warmth == -0.6 && back.tone.sharp == 0.7 && clean.tone.plain && wild == Tone(light: 1), "\(back.tone)")
        } catch { check("보정을 저장하고 다시 엶", false, "\(error)") }

        // 알아서 맞추기
        let dark = photo(800, 500, dim: 0.4), warm = photo(800, 500, warm: 0.16)
        func middle(_ i: CGImage) -> Int { let c = Renderer.bitmap(1, 1)!; c.interpolationQuality = .high; c.draw(Renderer.shrunk(i, to: 100)!, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return px(c.makeImage(), 0, 0)[1] }
        let up = Tone.auto(dark), cool = Tone.auto(warm)
        check("어두운 사진은 밝게", (up?.light ?? 0) > 0.15 && up.map { middle($0.render(dark)) > middle(dark) + 15 } == true, "\(middle(dark)) → \(up.map { middle($0.render(dark)) } ?? 0), \(up.map { "\($0)" } ?? "없음")")
        check("누렇게 찍힌 사진은 차갑게", (cool?.warmth ?? 0) < -0.05, "\(cool?.warmth ?? 0)")
        check("화면 캡처는 건드리지 않음", Tone.auto(page) == nil && Tone.auto(SelfTest.pageImage(width: 800, height: 600)) == nil, "")

        await window(base: base, dir: dir, check: check)
    }

    private static func window(base: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        let big = photo(5120, 2880), store = UserDefaults(suiteName: "peeko-tone-\(getpid())")!
        defer { store.removePersistentDomain(forName: "peeko-tone-\(getpid())") }
        let e = Editor(image: big, scale: 2, defaults: store), c = CanvasView(editor: e), size = CGSize(width: 1040, height: 720)
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: 60, y: 60), size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: EditorView(editor: e, canvas: c, copy: {}, save: {}, pin: {}, saveProject: {}))
        w.contentView = host; w.setContentSize(size); w.orderFrontRegardless(); w.makeFirstResponder(c)
        defer { w.close() }
        func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func key(_ code: UInt16, _ s: String, up: Bool = false) {
            guard let v = NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) else { return }
            if up { c.keyUp(with: v) } else { c.keyDown(with: v) }
        }
        await nap(400)
        key(14, "ㄷ"); await nap(600)
        let opened = e.showsTone && !e.showsBackdrop && c.bounds.width < size.width - PanelSize.width + 1
        key(11, "ㅠ"); await nap(200); let swapped = e.showsBackdrop && !e.showsTone
        key(14, "ㄷ"); await nap(200); let again = e.showsTone && !e.showsBackdrop
        check("E로 열고 배경 패널과 자리를 바꿈", opened && swapped && again, "\(opened) \(swapped) \(again)")

        // 막대를 끄는 동안의 빠르기. 5K 이미지에서도 손을 바로 따라간다.
        e.sliding(true)
        var cost: [Double] = []
        for i in 1...40 {
            e.setTone(Tone(light: CGFloat(i) / 60, contrast: CGFloat(i) / 120)); c.refresh()
            let t = CACurrentMediaTime(); c.display(); cost.append((CACurrentMediaTime() - t) * 1000)
            await nap(4)
        }
        let rough = e.renderer.tuning, steps = e.canUndo
        e.sliding(false)
        let sorted = cost.dropFirst().sorted(), usual = sorted[sorted.count / 2], worst = sorted.last!
        // 원본 크기에 바로 입힐 때와 견준다. 그리기를 미루는 일이 없게 화소까지 읽는다.
        func full(_ i: Int) -> Double { let t = CACurrentMediaTime(); _ = Tone(light: 0.3, contrast: CGFloat(i) / 90).render(big).dataProvider?.data; return (CACurrentMediaTime() - t) * 1000 }
        let whole = (1...3).map(full).sorted()[1]
        check("끄는 동안 바로 따라옴", rough && usual < SelfTest.slack(16, or: whole * 0.4) && worst < SelfTest.slack(33, or: whole * 0.6), String(format: "처음 %.0fms, 보통 %.1fms, 가장 느린 %.1fms, 원본 크기로는 %.0fms", cost[0], usual, worst, whole))
        for _ in 0..<SelfTest.patient(40) where e.renderer.tuning { await nap(50) }
        let t = CACurrentMediaTime(); c.display(); let sharp = (CACurrentMediaTime() - t) * 1000
        check("멈추면 원본 크기로 다시 그림", !e.renderer.tuning && e.renderer.tones.contains { $0.image.width == 5120 }, String(format: "%.0fms", sharp))
        let made = e.drawing.tone
        e.undo(); let once = e.drawing.tone.plain; e.redo()
        check("한 번 끈 것은 한 번에 취소", steps && once && !e.canRedo && e.drawing.tone == made, "")

        // 느낌을 고르면 서서히 바뀌고, 원본과 견주는 것은 바로 바뀐다.
        e.setTone(Tone.looks[5].tone); c.refresh(); await nap(30); let melting = c.isMoving
        for _ in 0..<SelfTest.patient(40) where c.isMoving { await nap(50) }
        check("느낌은 서서히 바뀜", (melting || SelfTest.still) && !c.isMoving, "\(melting)")
        key(42, "\\"); await nap(50); let held = e.comparing && !c.isMoving, safe = px(e.renderer.export(e.drawing), 100, 100)
        key(42, "\\", up: true); await nap(50)
        check("누르고 있는 동안만 원본", held && !e.comparing && abs(safe[0] - safe[2]) <= 1, "저장본 \(safe)")

        // 누르기 전에 미리 보기. 그림은 그대로이고, 지나가기만 하면 바뀌지 않는다.
        let kept = e.drawing, undo = e.canUndo
        func corner() -> [Int] { let i = NSImage(size: c.bounds.size); if let b = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: b); i.addRepresentation(b); return px(b.cgImage, b.pixelsWide / 2, b.pixelsHigh * 3 / 4) }; return [] }
        let before = corner()
        e.look(.tone(Tone.looks[3].tone)); await nap(250); let early = e.trial == nil; e.look(nil); await nap(350); let passed = early && e.trial == nil
        e.look(.tone(Tone.looks[3].tone)); await nap(800); let seen = corner(), saved = px(e.renderer.export(e.drawing), 100, 100)
        e.look(.tone(Tone.looks[1].tone)); let next = e.trial == .tone(Tone.looks[1].tone)
        e.look(nil); await nap(700); let after = corner()
        check("마우스를 올리면 미리 보이고 떼면 돌아옴", passed && next && e.drawing == kept && e.canUndo == undo && !close(before, seen, 6) && close(before, after, 2) && saved == safe, "\(before) → \(seen) → \(after)")
        var frame = e.stage; frame.backdrop = 2
        e.glance(frame); await nap(700); let framed = e.trial == .stage(frame) && e.drawing.backdrop == nil
        e.changeStage { $0 = frame }
        check("미리 본 배경을 누르면 정해짐", framed && e.trial == nil && e.drawing.backdrop == 2, "")
        e.undo(); await nap(300)

        // 실제 칸에 마우스 이벤트를 보내 본다. 사용자의 포인터는 움직이지 않는다.
        func over(_ x: CGFloat, _ y: CGFloat) async {
            let v = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            host.mouseMoved(with: v); await nap(650)
        }
        e.showsTone = true; await nap(500)
        await over(825, 247); let warmer = e.trial
        await over(400, 300); let left = e.trial == nil
        e.showsBackdrop = true; await nap(500)
        await over(size.width - PanelSize.width + PanelSize.inset + 17 + 40 * 3, 47 + 40 + 17); let stage = e.trial
        await over(400, 300); let clear = e.trial == nil
        var framedBy = false; if case .stage(let s) = stage { framedBy = s.backdrop != nil }
        if !(await SelfTest.hovers()) { check("칸에 마우스를 올리면 비춰 봄 (마우스를 전하지 않는 환경이라 건너뜀)", true, "") } else { check("칸에 마우스를 올리면 비춰 봄", warmer == .tone(Tone.looks[3].tone) && left && framedBy && clear, "\(String(describing: warmer)) \(left) \(framedBy) \(clear)") }
        e.showsTone = true; let one = !e.showsBackdrop; await nap(300)
        check("패널은 늘 하나만 열림", one && e.showsTone, "")

        // 패널과 도구 막대의 모습
        func shot(_ n: String) async { host.layoutSubtreeIfNeeded(); await nap(600); EditorTest.snapshot(host, dir.appendingPathComponent("tone-\(n).png")) }
        await shot("mono")
        e.setTone(e.autoTone ?? Tone()); await shot("auto")
        w.appearance = NSAppearance(named: .darkAqua); e.setTone(Tone.looks[3].tone); await shot("dark"); w.appearance = NSAppearance(named: .aqua)
        let last = e.lastTone
        e.setTone(Tone()); await shot("plain")
        check("마지막 보정을 기억함", last == Tone.looks[3].tone && Editor(image: base, scale: 1, defaults: store).lastTone == last, "")
        key(53, "\u{1b}"); await nap(400)
        check("Esc로 보정 패널 닫기", !e.showsPanel, "")
        e.showsTone = true; e.tool = .arrow
        check("그리는 도구를 고르면 패널이 닫힘", !e.showsPanel, "")
    }
}
