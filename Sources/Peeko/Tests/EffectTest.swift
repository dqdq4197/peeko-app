@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 효과음: 든 소리 스물네 개, 겹쳐 섞기, 장면을 따라가는지, 줄과 고르는 패널.
@MainActor
enum EffectTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let real = MusicStore.folder, made = Chime.folder, fm = FileManager.default
        MusicStore.folder = dir.appendingPathComponent("effect-store-\(getpid())", isDirectory: true); Chime.folder = dir.appendingPathComponent("chimes-\(getpid())", isDirectory: true); Listen.silent = true
        defer { try? fm.removeItem(at: MusicStore.folder); try? fm.removeItem(at: Chime.folder); MusicStore.folder = real; Chime.folder = made; Listen.silent = false }
        sounds(check)
        do { try await mixing(dir, check) } catch { check("효과음 섞기", false, "\(error)") }
        do { try await window(dir, check) } catch { check("효과음 줄", false, "\(error)") }
    }
    private static func sounds(_ check: (String, Bool, String) -> Void) {
        var bad: [String] = []
        for c in Chime.allCases {
            let s = c.samples(), top = s.map(abs).max() ?? 0, first = s.firstIndex { abs($0) > top * 0.05 } ?? 0
            // 터지지 않고, 끝이 툭 끊기지 않고, 짧은 소리는 바로 난다.
            if !s.allSatisfy(\.isFinite) || top < 0.15 || top > 0.85 || abs(s.first ?? 1) > 0.02 || s.suffix(30).contains(where: { abs($0) > 0.004 }) || s.count > 88_300 || (Double(first) > 0.05 * 44_100 && ![.swoosh, .riser].contains(c)) { bad.append(c.name) }
            if s != c.samples() { bad.append(c.name + " 다름") }
        }
        check("든 소리 스물네 개가 깨끗함", bad.isEmpty && Chime.allCases.count == 24, bad.joined(separator: ", "))
        check("모두 한 번씩 고를 수 있음", Set(Chime.groups.flatMap(\.all)) == Set(Chime.allCases) && Chime.groups.flatMap(\.all).count == 24 && Set(Chime.allCases.map(\.name)).count == 24, "")
        let u = try? Chime.ding.url(); check("파일로 만들어 두고 다시 씀", u != nil && Chime.of(u!) == .ding && (try? Chime.ding.url()) == u && Chime.of("peeko-ding") == .ding && Chime.of("peeko-../x") == nil && Song.isShort(u!), "")
        check("끌면 파일로 넘어감", u.map { NSItemProvider(object: $0 as NSURL).registeredTypeIdentifiers.contains("public.file-url") } == true, "")
        if let u { try? FileManager.default.removeItem(at: u); check("시스템이 지워도 다시 만듦", (try? Chime.ding.url()).map { FileManager.default.fileExists(atPath: $0.path) } == true, "") }
        func shot(_ f: String, _ at: Double, _ l: Double) -> Backing.Shot { .init(file: f, at: at, length: l) }
        let r = Backing.rows([shot("peeko-tap", 3, 1), shot("peeko-ding", 0, 2), shot("peeko-click", 1, 1), shot("a.wav", 5, 1), shot("peeko-pop", 2, 0.5)])
        check("겹치는 소리는 다른 줄로", r.map { $0.map(\.at) } == [[0, 2, 3], [1], [5]], "\(r.map { $0.map(\.at) })")
        check("손상된 값은 버림", Effect(file: "peeko-ding", name: "", at: 1).checked(10) != nil && Effect(file: "peeko-none", name: "", at: 1).checked(10) == nil && Effect(file: "../a.wav", name: "", at: 1).checked(10) == nil && Effect(file: "peeko-ding", name: "", at: 11).checked(10) == nil && Effect(file: "peeko-ding", name: "", at: .nan).checked(10) == nil, "")
    }
    private static func settle(_ m: MovieModel, _ n: Int) async { for _ in 0..<SelfTest.patient(200) where m.effects.count < n { await nap(20) } }

    private static func mixing(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "effect.mov"), a = dir.appendingPathComponent("삐.wav"), b = dir.appendingPathComponent("뚜.wav"), out = dir.appendingPathComponent("effect-out.mov")
        try MusicTest.tone(a, 2000, 1) { _ in 0.4 }; try MusicTest.tone(b, 3000, 1, channels: 2) { _ in 0.3 }
        guard let m = await MovieModel.load(url) else { check("효과음 점검용 영상", false, ""); return }
        for _ in 0..<SelfTest.patient(200) where !m.listened { await nap(20) }
        m.seek(4); await nap(150); m.addSound(a); await settle(m, 1)
        check("짧은 파일은 재생선 자리에 효과음으로", m.tune == nil && m.effects.first.map { abs($0.at - 4) < 0.05 && $0.name == "삐" } == true && m.pickedEffect == m.effects.first?.id && m.incoming == nil && Listen.last == m.effects.first?.file, "\(m.effects.first?.at ?? -1)")
        m.addEffect(b, at: 4.5); await settle(m, 2); m.addEffect(a, at: 8); await settle(m, 3)
        func save() async throws -> AVAsset { try await MovieExport.run(url, to: out, trim: m.trim, quality: .tiny, muted: m.muted, levels: m.levels, plan: m.reel.plan, music: m.backing); return AVURLAsset(url: out) }
        var f = try await save()
        func size(_ hz: Double, _ from: Double, _ to: Double) async throws -> Double { try await MusicTest.loud(f, hz, from, to) }
        let one = try await size(2000, 4.1, 4.4), both = try await size(2000, 4.6, 4.9), other = try await size(3000, 4.6, 4.9), gap = try await size(2000, 6, 7), late = try await size(2000, 8.2, 8.8), voice = try await size(440, 4.1, 4.9)
        check("겹쳐도 모두 제자리에서 들림", [one, both, late].allSatisfy { abs($0 - 0.4) < 0.04 } && abs(other - 0.3) < 0.04 && gap < 0.005 && abs(voice - 0.2) < 0.02, String(format: "%.3f %.3f %.3f %.3f %.3f %.3f", one, both, other, gap, late, voice))
        if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 3000, 4.6, 4.9, mix: i.audioMix); check("미리 듣기와 저장한 소리가 같음", abs(p - other) < 0.03, String(format: "%.3f", p)) }
        m.setEffectLevel(0.5); f = try await save(); let half = try await size(2000, 8.2, 8.8), own = try await size(440, 4.1, 4.9)
        check("크기는 효과음만 바뀜", abs(half - 0.2) < 0.02 && abs(own - 0.2) < 0.02, String(format: "%.3f %.3f", half, own))
        if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 3000, 4.6, 4.9, mix: i.audioMix); check("크기는 바로 들림", abs(p - 0.15) < 0.02, String(format: "%.3f", p)) }
        m.muted = true; let off = m.effectLevel == 0 && m.muted; m.muted = false; check("M은 효과음도 끄고 켬", off && m.effectLevel == 0.5, "")
        m.setEffectLevel(1)
        // 음악과 함께
        let song = dir.appendingPathComponent("effect-song.wav"); try MusicTest.tone(song, 1000, 11) { _ in 0.3 }; await MusicTest.add(m, song); m.setMusicLevel(1); m.changeTune { $0.ducks = false }
        f = try await save(); let m1 = try await size(1000, 4.1, 4.4), m2 = try await size(2000, 4.1, 4.4), m3 = try await size(3000, 4.6, 4.9)
        check("음악과 함께 들림", abs(m1 - 0.3) < 0.03 && abs(m2 - 0.4) < 0.04 && abs(m3 - 0.3) < 0.04, String(format: "%.3f %.3f %.3f", m1, m2, m3)); m.removeMusic()
        // 앞을 자르고, 가운데를 지우고, 빨리 감아도 장면을 따라간다. 소리 높이는 그대로다.
        let n = m.done.count
        m.edit { m.reel.split(1); m.reel.split(3); m.reel.remove(m.reel.clips[1].id); m.reel.split(6); m.reel.setRate(m.reel.clips[2].id, 2) }
        // 1~3초를 지웠으니 4초는 2초로, 8초는 (6-2)+(8-6)/2 = 5초로 간다.
        f = try await save(); let c1 = try await size(2000, 2.1, 2.4), c2 = try await size(2000, 5.1, 5.9), c3 = try await size(2000, 3.4, 4.8)
        check("자르고 빨리 감아도 그 장면을 따라감", abs(c1 - 0.4) < 0.04 && abs(c2 - 0.4) < 0.04 && c3 < 0.01, String(format: "%.3f %.3f %.3f", c1, c2, c3))
        while m.done.count > n { m.undo() }
        m.edit { m.reel.split(3.5); m.reel.split(5); m.reel.remove(m.reel.clips[1].id) }
        check("지운 장면의 효과음은 숨고 되살리면 돌아옴", m.shots.count == 1 && m.effects.count == 3, "\(m.shots.count)"); m.undo(); check("되살아남", m.shots.count == 3, "")
        m.setStart(5); check("앞을 자르면 앞의 것은 들리지 않음", m.shots.map(\.at) == [8], "\(m.shots.map(\.at))"); m.undo()
        m.setEnd(8.4); check("영상 끝을 넘지 않음", m.shots.last.map { abs($0.length - 0.4) < 0.01 } == true, "\(m.shots.last?.length ?? -1)"); m.undo()
        // 든 소리, 다시 열기
        m.addEffect(.ding, at: 1); await settle(m, 4); m.setEffectLevel(1.4)
        try FileManager.default.removeItem(at: a); try FileManager.default.removeItem(at: b)
        let again = await MovieModel.load(url)
        check("다시 열어도 그대로", again?.effects == m.effects && again?.effectLevel == 1.4 && again?.shots.count == 4 && again?.player.currentItem?.asset is AVComposition, "\(again?.effects.count ?? -1)"); again?.close()
        check("넣은 파일은 정리하지 않음", Set(MovieNote.songs(url).filter(MusicStore.valid)).count == 2, "")
        // 음악과 바꾸기
        let e = m.effects[0]; m.useAsMusic(e); let asTune = m.tune.map { $0.file == e.file && $0.loops } == true && m.effects.count == 3
        m.useAsEffect(m.tune!); check("배경 음악과 효과음을 서로 바꿈", asTune && m.tune == nil && m.effects.count == 4, "")
        m.removeEffects(); check("모두 빼기", m.effects.isEmpty && m.pickedEffect == nil && m.player.currentItem?.asset is AVURLAsset, ""); m.undo(); check("한 번에 되돌림", m.effects.count == 4 && m.shots.count == 4, "")
        while m.canUndo { m.undo() }; check("처음으로", !m.changed, ""); m.close()
        // 소리 없는 영상
        guard let q = await MovieModel.load(dir.appendingPathComponent("reel-silent.mov")) else { return }
        q.addEffect(.error, at: 9.8); await settle(q, 1)
        try await MovieExport.run(q.url, to: out, trim: q.trim, quality: .tiny, muted: q.muted, levels: q.levels, plan: q.reel.plan, music: q.backing); f = AVURLAsset(url: out)
        let l = try await f.load(.duration).seconds, s1 = try await size(233.08, 9.82, 9.95), s0 = try await size(233.08, 3, 5)
        check("소리 없는 영상에도 넣고 길이는 그대로", s1 > 0.05 && s0 < 0.002 && abs(l - 10) < 0.06, String(format: "%.3f %.4f %.2f초", s1, s0, l)); while q.canUndo { q.undo() }; q.close()
    }

    private static func window(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "effect-window.mov"); MovieNote.setClicks([ClickSpot(t: 2.5, x: 0.5, y: 0.5)], url)
        guard let m = await MovieModel.load(url) else { check("효과음 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(100) where m.thumbs.count < 12 { await nap(30) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("effect-\(n).png")) }
        var per: Double { 10 / (((m.side == nil ? 900 : 900 - PanelSize.width) - SideRail.width) - JoinButton.room - 14 - 12 - left) }
        let left: CGFloat = 14 + PlayButton.width + 10 + 12, y: CGFloat = StripFoot.height + 13
        func x(_ u: Double) -> CGFloat { left + CGFloat(u) / per }
        // 패널에서 시간 줄로 끌기. 줄이 생기기 전이라 시간 줄 위(아래에서 60~108pt)를 가리킨다.
        check("시간 줄의 자리를 앎", abs(m.strip.minX - (left - 12)) < 1 && abs(m.strip.maxX - (886 - JoinButton.room - SideRail.width)) < 1, "\(m.strip)")
        let board = NSPasteboard.withUniqueName(), usual = MusicDrop.board; MusicDrop.board = board; defer { MusicDrop.board = usual; board.releaseGlobally() }; board.clearContents(); board.writeObjects([try Chime.ding.url() as NSURL])
        let drag = FakeDrag(board, CGPoint(x: x(7), y: 84))
        func target(_ v: NSView) -> NSView? { v.registeredDraggedTypes.isEmpty ? v.subviews.lazy.compactMap(target).first : v }
        guard let d = target(host).map({ $0 as NSDraggingDestination }) else { check("끌어 놓을 곳", false, ""); return }
        _ = d.draggingEntered?(drag); _ = d.draggingUpdated?(drag); await nap(300)
        check("가리킨 때에 자리가 보임", m.landing.map { abs($0.at - 7) < 0.05 && abs($0.length - 1.6) < 0.05 } == true && m.incoming == "딩동" && m.tune == nil, "\(m.landing?.at ?? -1)"); snap("drop")
        drag.spot = CGPoint(x: x(2.54), y: 84); _ = d.draggingUpdated?(drag); check("클릭한 때에 붙음", m.landing?.at == 2.5, "\(m.landing?.at ?? -1)")
        drag.spot = CGPoint(x: 450, y: 450); _ = d.draggingUpdated?(drag); check("영상 위에서는 재생선 자리", m.landing?.at == 0, "\(m.landing?.at ?? -1)")
        drag.spot = CGPoint(x: x(2.54), y: 84); _ = d.draggingUpdated?(drag); _ = d.prepareForDragOperation?(drag); _ = d.performDragOperation?(drag); d.concludeDragOperation?(drag); await settle(m, 1); board.clearContents()
        check("놓으면 그 자리에 들어감", m.effects.first.map { $0.at == 2.5 && $0.file == "peeko-ding" } == true && m.landing == nil && m.incoming == nil && !m.pulling, "\(m.effects.first?.at ?? -1)")
        for (c, t) in [(Chime.click, 0.6), (.whoosh, 5.0), (.tada, 6.5), (.sparkle, 7.2)] { m.addEffect(c, at: t); await settle(m, m.effects.count + 1) }
        for _ in 0..<SelfTest.patient(100) where m.effects.count < 5 { await nap(20) }
        await nap(350); snap("dark"); w.appearance = NSAppearance(named: .aqua); await nap(300); snap("light"); w.appearance = NSAppearance(named: .darkAqua)
        func mouse(_ t: NSEvent.EventType, _ px: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func pull(_ a: CGFloat, _ b: CGFloat, _ n: String) async {
            mouse(.leftMouseDown, a); await nap(20); for i in 1...8 { mouse(.leftMouseDragged, a + (b - a) * CGFloat(i) / 8); await nap(16) }
            await nap(180); snap(n); mouse(.leftMouseUp, b); await nap(250)
        }
        let done = m.done.count
        await pull(x(0.6) + 5, x(1.4) + 5, "move"); let c = m.effects.first { $0.file == "peeko-click" }
        check("잡아 끌면 옮겨짐", c.map { abs($0.at - 1.4) < 0.03 } == true && m.done.count == done + 1 && m.pickedEffect == c?.id, "\(c?.at ?? -1)")
        await pull(x(1.4) + 5, x(2.46) + 5, "stick"); check("끌어도 클릭한 때에 붙음", m.effects.first { $0.file == "peeko-click" }?.at == 2.5, "\(m.effects.first { $0.file == "peeko-click" }?.at ?? -1)"); m.undo()
        await pull(x(5) + 5, x(20), "edge"); check("영상 밖으로 나가지 않음", m.effects.first { $0.file == "peeko-whoosh" }.map { abs($0.at - 9.9) < 0.001 } == true, ""); m.undo()
        m.pickedEffect = nil; mouse(.leftMouseDown, x(7.5)); mouse(.leftMouseUp, x(7.5)); await nap(200)
        check("누르면 골라지고 들림", m.effects.first { $0.id == m.pickedEffect }?.file == "peeko-sparkle" && Listen.last == "peeko-sparkle", ""); snap("picked")
        let e = m.effects.first { $0.id == m.pickedEffect }!; m.copyEffect(e); check("하나 더 놓기", m.effects.count == 6 && m.effects.last.map { abs($0.at - 8.7) < 0.01 } == true, "\(m.effects.last?.at ?? -1)"); m.undo(); m.pickedEffect = e.id; await nap(150)
        _ = w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}", isARepeat: false, keyCode: 51)!); await nap(250)
        check("Delete로 뺌", m.effects.count == 4 && m.pickedEffect == nil, "\(m.effects.count)"); m.undo()
        m.pickedEffect = e.id; m.pickedTune = nil; m.pickClip(m.reel.clips[0].id); check("한 번에 하나만 고름", m.pickedEffect == nil && m.pickedClip != nil, ""); m.pickClip(nil)
        // 패널: 시간 줄에서 고르면 그 줄이 펼쳐지고, 한 번에 하나만 펼친다.
        let kept = m.layer; m.open(.sound); m.pickedEffect = e.id; await nap(300); check("고른 효과음의 줄이 펼쳐짐", m.layer == .effect && m.side == .sound, ""); m.pickedEffect = nil; await nap(100); check("놓아도 펼친 채", m.layer == .effect, "")
        check("효과음 목록이 울리는 차례", m.rung.count == m.effects.count && zip(m.rung, m.rung.dropFirst()).allSatisfy { $0.at <= $1.at }, ""); m.layer = kept ?? .effect
        for (n, v) in [("duck", AnyView(PanelHelp(name: "말할 때 작게", text: "목소리가 나오는 동안 음악을 줄였다가, 말이 끝나면 되돌립니다.", show: AnyView(DuckPicture())).card))] {
            let p = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor))); p.appearance = NSAppearance(named: .darkAqua); p.frame = CGRect(origin: .zero, size: p.fittingSize); await nap(150); EditorTest.snapshot(p, dir.appendingPathComponent("effect-help-\(n).png"))
        }
        for (n, v, dark) in [("panel", AnyView(SoundPanel(model: m).frame(width: 235).padding(18)), true), ("picker", AnyView(ChimePicker(model: m).font(.system(size: 12.5)).padding(10).frame(width: 290)), true), ("picker-light", AnyView(ChimePicker(model: m).font(.system(size: 12.5)).padding(10).frame(width: 290)), false)] {
            let p = FirstMouseHost(rootView: AnyView(v.background(Color(nsColor: .windowBackgroundColor)))), pw = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 290, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); let size = p.fittingSize; pw.setContentSize(size); pw.contentView = p; pw.orderFrontRegardless(); await nap(200); EditorTest.snapshot(p, dir.appendingPathComponent("effect-\(n).png"))
            if n == "picker" {
                check("고르는 패널이 작은 화면에도 들어감", size.height < 520, "\(size)")
                func tap(_ px: CGFloat, _ py: CGFloat) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { pw.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: size.height - py), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pw.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(40) }; await nap(250) }
                let k = m.effects.count; await tap(30, 44); check("이름을 누르면 들리기만 함", Listen.last == "peeko-click" && m.effects.count == k, "\(Listen.last ?? "")")
                m.seek(3.3); await nap(120); await tap(83, 44); await settle(m, k + 1); check("+를 누르면 재생선 자리에 들어감", m.effects.last.map { $0.file == "peeko-click" && abs($0.at - 3.3) < 0.05 } == true, "\(m.effects.last?.at ?? -1) \(m.effects.count - k)")
            }
            pw.close()
        }
        while m.canUndo { m.undo() }
    }

    /// 실제 창에서 소리 단추를 눌러 효과음을 고르고 넣는다: open build/Peeko.app --args --effect-test <폴더>
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("effect.txt"), atomically: true, encoding: .utf8) }
        let real = MusicStore.folder, made = Chime.folder
        MusicStore.folder = dir.appendingPathComponent("store", isDirectory: true); Chime.folder = dir.appendingPathComponent("chimes", isDirectory: true); Listen.silent = true
        defer { MusicStore.folder = real; Chime.folder = made; Listen.silent = false }
        guard let url = try? await MusicTest.film(dir, "effect-live.mov") else { check("동영상", false, ""); return }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900); m.seek(5.5); await nap(300)
        func shot(_ v: NSWindow) async -> CGImage? { try? await Capture.image(ofWindow: CGWindowID(v.windowNumber), scale: 2) }
        func save(_ v: NSWindow, _ n: String) async { if let i = await shot(v) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } }
        func tap(_ v: NSWindow, _ px: CGFloat, _ top: CGFloat) async {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { v.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: v.frame.height - top), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(40) }
        }
        for t in [NSEvent.EventType.keyDown, .keyUp] { w.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!) }
        await nap(900); check("A로 소리 패널이 옆에 열림", m.side == .sound && !m.choosing, "\(w.frame.size)"); await save(w, "panel")
        m.choosing = true; await nap(900); await save(w, "picker")
        check("효과음 고르기가 화면 안에 있음", w.screen.map { $0.frame.contains(w.frame) } == true, "\(w.frame)")
        let gray = { (i: CGImage) in Int(EditorTest.pixel(i, i.width / 4, i.height / 3)[0]) }, before = await shot(w).map(gray) ?? 0
        // 첫 줄 첫 칸의 +. 패널 머리 47+40, 묶음 이름 13+5.
        let cell = (PanelSize.width - 1 - PanelSize.inset * 2 - 10) / 3
        await tap(w, w.frame.width - SideRail.width - PanelSize.width + 1 + PanelSize.inset + cell - 15, 47 + 40 + 18 + 15); var seen: [Int] = []; for _ in 0..<12 { if let i = await shot(w) { seen.append(gray(i)) }; await nap(8) }
        await settle(m, 1); await nap(300)
        check("+를 누르면 들어가고 고르기는 남음", m.effects.first.map { abs($0.at - 5.5) < 0.05 } == true && m.side == .sound && m.choosing, "\(m.effects.first?.name ?? "없음") \(m.effects.first?.at ?? -1)"); await save(w, "added")
        check("넣을 때 영상이 깜빡이지 않음", seen.allSatisfy { abs($0 - before) < 6 }, "\(before) → \(seen)")
        m.follow(.sound); await nap(500); check("시간 줄에서 고르면 그 효과음의 설정이 나옴", !m.choosing && m.pickedEffect == m.effects.first?.id, ""); await save(w, "picked")
        m.toggle(.sound); await nap(700); check("닫힘", m.side == nil, "")
        m.addEffect(.click, at: 7); await settle(m, 2); m.muted = true; m.seek(5); await nap(300); m.togglePlay(); var times: [Double] = [], ahead = 0.0; let left = Deck.clock; for _ in 0..<100 { await nap(16); let t = m.time; times.append(t); ahead = max(ahead, t - 5 - (Deck.clock - left)) }; m.togglePlay()
        check("효과음을 지나며 멈칫하지 않음", (times.last ?? 0) > 6.2 && zip(times, times.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < SelfTest.slack(0.2) } && ahead < 0.05, String(format: "%.2f초까지, 앞선 때 %.3f", times.last ?? 0, ahead))
        while m.canUndo { m.undo() }; w.close()
    }
}
