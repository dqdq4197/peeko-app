@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 영상 뒤의 배경: 놓는 셈, 내보내기, 패널의 조작.
@MainActor
enum SheetTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    private static func frame(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    /// 두 그림의 가장 큰 차이와 평균 차이. 동영상은 짝수로 맞추느라 한 화소쯤 다를 수 있다.
    private static func gap(_ a: CGImage, _ b: CGImage) -> (most: Int, mean: Double) {
        guard abs(a.width - b.width) < 3, abs(a.height - b.height) < 3, let x = Renderer.bitmap(a.width, a.height), let y = Renderer.bitmap(a.width, a.height) else { return (999, 999) }
        let r = CGRect(x: 0, y: 0, width: a.width, height: a.height); x.draw(a, in: r); y.draw(b, in: r)
        let p = x.data!.assumingMemoryBound(to: UInt8.self), q = y.data!.assumingMemoryBound(to: UInt8.self); var most = 0, sum = 0
        for i in 0..<x.bytesPerRow * a.height { let d = abs(Int(p[i]) - Int(q[i])); most = max(most, d); sum += d }
        return (most, Double(sum) / Double(x.bytesPerRow * a.height))
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let url = dir.appendingPathComponent("sheet.mov"), out = dir.appendingPathComponent("sheet-out.mov"); try? FileManager.default.removeItem(at: url)
        do { try await ZoomTest.movie(url) } catch { check("배경 점검용 동영상", false, "\(error)"); return }
        guard let m = await MovieModel.load(url) else { check("배경 점검용 동영상", false, ""); return }
        let trim = { () -> Trim in var t = Trim(duration: 8); t.setStart(2); t.setEnd(3); return t }()
        do {
            let still = try await frame(url, 2.5), r = Renderer(still)
            // 이미지 편집기에서 같은 장면에 같은 배경을 입힌 것과 비교한다.
            for (name, s) in [("그라데이션", Stage(backdrop: 5, padding: 0.1, corner: 0.05)), ("오른쪽 아래, 16:9", Stage(backdrop: 0, corner: 0.08, ratio: 16.0 / 9, align: 8)), ("단색, 9:16", Stage(backdrop: Drawing.solid, solidColor: [0.2, 0.6, 0.4, 1], ratio: 9.0 / 16))] {
                m.stage = s
                try await MovieExport.run(url, to: out, trim: trim, quality: .original, muted: true, plate: m.plate())
                let made = try await frame(out, 0.5); var d = Drawing(); d.stage = s
                let g = r.export(d).map { gap(made, $0) } ?? (most: 999, mean: 999.0)
                try? Library.writePNG(made, to: dir.appendingPathComponent("sheet-\(name).png"), scale: 1)
                check("이미지 편집기와 같은 모습: \(name)", g.mean < 1.6, "\(made.width)×\(made.height), 평균 \(String(format: "%.2f", g.mean)), 최대 \(g.most)")
            }
            // 배경이 있어도 화면은 원래 화소 그대로
            m.stage = Stage(backdrop: 3, padding: 0.07, corner: 0)
            let p = m.plate()!
            check("화면은 줄이지 않음", p.card.size == m.size && p.card.minX == p.card.minX.rounded() && Int(p.size.width) % 2 == 0, "\(p.card) / \(p.size)")
            m.stage = Stage(backdrop: 1, padding: 0, corner: 0.05)
            check("여백이 0이어도 됨", m.plate()?.card == CGRect(origin: .zero, size: m.size), "\(m.plate()?.card ?? .zero)")
            let big = CGSize(width: 3456, height: 2234)
            check("다른 기기에서도 볼 수 있는 크기까지만", MovieExport.limit(CGSize(width: 3950, height: 7022), source: big).height == 4096 && MovieExport.limit(CGSize(width: 3940, height: 2718), source: big).width == 3940 && MovieExport.limit(CGSize(width: 5800, height: 3000), source: CGSize(width: 5120, height: 2880)).width == 5120, "")
            // 줌은 배경 안에서만 다가간다
            m.stage = Stage(backdrop: Drawing.solid, solidColor: [0, 0, 0, 1], padding: 0.1, corner: 0, shadow: 0)
            let zooms = [Zoom(start: 0, end: 8, scale: 2.5, stops: [.init(t: 0, x: 0.1, y: 0.1)])]
            try await MovieExport.run(url, to: out, trim: trim, quality: .original, muted: true, zooms: zooms, plate: m.plate())
            let z = try await frame(out, 0.5), c = m.plate()!.card
            let edge = EditorTest.pixel(z, 8, 8), inside = [(0.05, 0.05), (0.95, 0.95), (0.05, 0.95)].map { EditorTest.pixel(z, Int(c.minX + c.width * $0.0), Int(c.minY + c.height * $0.1)) }
            check("줌은 배경 안에서만 다가감", edge[0] < 12 && inside.allSatisfy { $0[0] > 180 && $0[1] < 90 }, "\(edge) \(inside)")
            let gif = dir.appendingPathComponent("sheet.gif"); m.stage = Stage(backdrop: 5, padding: 0.1)
            try await GIF.convert(url, to: gif, fps: 12, trim: trim, zooms: zooms, plate: m.gifPlate())
            let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(gif as CFURL, nil)!, 6, nil)!, corner = EditorTest.pixel(i, 6, i.height - 6), mid = EditorTest.pixel(i, i.width / 2, i.height / 2)
            check("GIF에도 들어감", i.width == 768 && corner[2] > 200 && corner[0] < 170 && mid[0] > 180 && mid[1] < 90, "\(i.width)×\(i.height) \(corner) \(mid)")
            try? Library.writePNG(i, to: dir.appendingPathComponent("sheet-gif.png"), scale: 1)
            // Retina 화면 전체를 녹화한 크기
            let large = dir.appendingPathComponent("sheet-large.mov"); try? FileManager.default.removeItem(at: large); try await ZoomTest.movie(large, 3456, 2234)
            if let b = await MovieModel.load(large) {
                b.stage = Stage(backdrop: 5); let p = b.plate()!, began = Date()
                try await MovieExport.run(large, to: out, trim: Trim(duration: 8), quality: .original, muted: true, zooms: Zoom.auto(ZoomTest.clicks, duration: 8), plate: p)
                let took = Date().timeIntervalSince(began), a = AVURLAsset(url: out), reader = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: nil)
                reader.add(o); reader.startReading(); var n = 0; while let s = o.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s) }
                check("큰 영상도 화소 그대로, 금방 저장", p.card.size == b.size && took / Double(max(1, n)) < SelfTest.slack(0.05), "\(p.size), \(n)장에 \(String(format: "%.1f초", took))"); b.close()
            } else { check("큰 영상도 화소 그대로, 금방 저장", false, "") }
            // 돌려 찍은 동영상
            let source = AVURLAsset(url: url), mix = AVMutableComposition(), track = mix.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 4, timescale: 1)), of: try await source.loadTracks(withMediaType: .video)[0], at: .zero)
            track.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 400, ty: 0)
            let turned = dir.appendingPathComponent("sheet-turned.mov"); try? FileManager.default.removeItem(at: turned)
            let e = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!; e.outputURL = turned; e.outputFileType = .mov; await e.export()
            if let t = await MovieModel.load(turned) {
                t.stage = Stage(backdrop: 5, padding: 0.1); var short = Trim(duration: 4); short.setStart(1); short.setEnd(2)
                try await MovieExport.run(turned, to: out, trim: short, quality: .original, muted: true, plate: t.plate())
                let made = try await frame(out, 0.5); var d = Drawing(); d.stage = t.stage
                let g = Renderer(try await frame(turned, 1.5)).export(d).map { gap(made, $0) } ?? (most: 999, mean: 999.0)
                check("돌려 찍은 동영상도 바로 세워 놓음", made.width < made.height && g.mean < 1.6, "\(made.width)×\(made.height), 평균 \(String(format: "%.2f", g.mean))"); t.close()
            } else { check("돌려 찍은 동영상도 바로 세워 놓음", false, "") }
        } catch { check("배경 내보내기", false, "\(error)") }
        m.close()
        await window(url, dir: dir, check: check)
    }

    private static func window(_ url: URL, dir: URL, check: (String, Bool, String) -> Void) async {
        MovieNote.setClicks(ZoomTest.clicks, url)
        guard let m = await MovieModel.load(url) else { check("배경 편집 창", false, ""); return }
        let host = FirstMouseHost(rootView: MovieEditorView(model: m)), w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1000, height: 860), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.orderFrontRegardless()
        defer { w.close(); m.close() }
        for _ in 0..<SelfTest.patient(40) where m.thumbs.count < 12 { await nap(50) }
        func snap(_ n: String) { EditorTest.snapshot(host, dir.appendingPathComponent("sheet-\(n).png")) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        guard let s = find(host, MovieStage.Screen.self) else { check("미리보기", false, ""); return }
        func ticks(_ n: Int) async { for _ in 0..<n { s.tick(); await nap(8) } }
        func key(_ c: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = []) async { _ = w.press(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!); await nap(60) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await nap(20); mouse(.leftMouseUp, p); await nap(300) }
        let wide = s.bounds.width; await ticks(3); let plain = s.room
        await key("b", 11); await nap(450); await ticks(30); snap("open")
        check("B로 패널이 옆에 열림", m.showsBackdrop && abs(wide - s.bounds.width - PanelSize.width) < 1 && !m.changed, "\(wide) → \(s.bounds.width)")
        check("열기만 해서는 영상이 그대로", s.spot == m.layout && s.air == 0 && abs(s.room.width - min(s.bounds.width, s.bounds.height * 1.6)) < 1.5, "\(plain) → \(s.room)")
        // 배경 칸을 눌러 고른다: 첫 줄은 없음, 영상 색, 흐리게, 그다음부터 색
        let left = 1000 - SideRail.width - PanelSize.width + 1 + PanelSize.inset, top = CGFloat(860) - TitleBar.height - 1 - 40 - 89 // 맨 위의 비율 칸
        func cell(_ i: Int) -> CGPoint { CGPoint(x: left + CGFloat(i % 6) * 40 + 17, y: top - CGFloat(i / 6) * 40 - 17) }
        // 화면은 앱의 시계로 저절로 흐른다. 놓은 뒤 처음 달라진 한 걸음을 본다.
        let first = s.room.width; mouse(.leftMouseDown, cell(8)); await nap(20); mouse(.leftMouseUp, cell(8))
        for _ in 0..<60 where s.room.width >= first { await nap(8) }
        let step = first - s.room.width; await nap(300); await ticks(60); snap("picked")
        check("눌러 고르면 영상이 부드럽게 줄어듦", m.stage.backdrop == 5 && step > 0 && (step < 30 || SelfTest.still) && s.spot == m.layout && s.air == 1 && s.room.width < first - 40, "\(m.stage.backdrop ?? -1), \(Int(first)) → \(Int(s.room.width)), 첫 걸음 \(String(format: "%.1f", step))")
        let ratio = s.room.width / s.room.height
        check("영상 비율은 그대로", abs(ratio - 1.6) < 0.01 && m.changed && m.frame(.original).width > m.size.width, "\(ratio), \(m.frame(.original))")
        // 이어서 끄는 동안은 취소 한 번
        await nap(850); let steps = m.done.count
        for i in 0..<12 { m.changeStage { $0.padding = 0.07 + CGFloat(i) * 0.015 }; await ticks(1) }
        check("막대를 끄는 동안은 취소 한 번", m.done.count == steps + 1, "\(steps) → \(m.done.count)")
        await ticks(60); snap("wide"); m.undo(); await ticks(60)
        check("되돌리면 여백도 돌아감", m.stage.padding == 0.07 && s.spot == m.layout, "\(m.stage.padding)")
        // 줌과 함께: 끌어서 맞추기와 자리
        m.setZoom(true); m.pick(m.zooms.first?.id); await ticks(80); snap("zoom")
        check("줌은 배경 안에서", s.shown.width < 0.6 && s.spot == m.layout, "\(s.shown)")
        m.picked = nil
        await nap(850); m.changeStage { $0.align = 8; $0.ratio = 1 }; await ticks(4); snap("moving"); await ticks(70); snap("corner")
        check("오른쪽 아래에 붙임", abs(s.room.maxX - (s.bounds.width + (s.bounds.width < s.bounds.height ? s.bounds.width : s.bounds.height)) / 2 + 16) < 2, "\(s.room) / \(s.bounds)")
        await key("\u{1b}", 53); await nap(400); await ticks(10)
        check("Esc로 닫아도 배경은 남음", !m.showsBackdrop && m.stage.backdrop == 5, "")
        w.appearance = NSAppearance(named: .aqua); await key("b", 11); await nap(500); await ticks(40); snap("light")
        // 13인치 화면에 들어가는 높이와 가장 좁은 폭
        func hidden() -> CGFloat { find(host, NSScrollView.self).map { ($0.documentView?.frame.height ?? 0) - $0.contentView.bounds.height } ?? 999 }
        w.setContentSize(CGSize(width: MovieEditor.narrowest + PanelSize.width, height: 790)); await nap(400); await ticks(20); let small = hidden()
        m.edit { m.reel.split(4) }; m.pickClip(m.reel.clips[0].id); await nap(400); snap("narrow-clip"); m.pick(m.zooms.first?.id); await nap(400); snap("narrow-zoom")
        check("13인치에서도 스크롤 없이 다 보임", small <= 0, "모자란 높이 \(small)")
        w.setContentSize(CGSize(width: 992, height: 600)); await nap(500); snap("short"); let much = hidden()
        find(host, NSScrollView.self).map { $0.contentView.scroll(to: CGPoint(x: 0, y: $0.documentView!.isFlipped ? much : 0)); $0.reflectScrolledClipView($0.contentView) }; await nap(500); snap("short-end")
        check("더 낮으면 아래가 흐려짐", much > 50, "모자란 높이 \(much)")
        w.setContentSize(CGSize(width: 1000, height: 860)); m.picked = nil; m.undo(); await nap(300)
        let kept = m.stage, again = await MovieModel.load(url)
        check("다시 열어도 배경 그대로", again?.stage == kept && again?.changed == true, ""); again?.close()
        await nap(850); m.changeStage { $0.backdrop = nil }; await ticks(70)
        check("배경을 빼도 고른 비율은 남음", s.spot == m.layout && m.frame(.original).width == m.frame(.original).height && m.changed, "\(m.frame(.original))")
        m.changeStage { $0.ratio = nil }; await ticks(70)
        check("없음을 고르면 원래대로", s.air == 0 && s.spot.card == s.spot.out && m.frame(.original) == m.size, "\(s.spot.out)")
        while m.canUndo { m.undo() }
        check("모두 되돌리면 원본", !m.changed && m.stage == Stage(), "")
        // 이미지에서만 쓰는 설정은 영상에 오지 않는다
        m.changeStage { $0 = Stage(backdrop: 2, inset: 0.1, balance: true) }
        check("이미지에서 담은 설정도 쓸 수 있음", m.stage.backdrop == 2 && m.stage.inset == 0 && !m.stage.balance, "")
        m.undo()
    }

    /// 실제 화면에서 미리보기와 저장한 영상을 비교한다: open build/Peeko.app --args --sheet-test <폴더> <동영상>
    static func live(dir: URL, movie: URL) async {
        MovieModel.defaults = nil
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("sheet.txt"), atomically: true, encoding: .utf8) }
        let url = dir.appendingPathComponent("sheet-live.mov"); try? FileManager.default.removeItem(at: url); try? FileManager.default.copyItem(at: movie, to: url)
        MovieNote.setWork(.init(), url); MovieNote.setClicks([ClickSpot(t: 1.3, x: 0.25, y: 0.33)], url)
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900)
        func find(_ v: NSView) -> MovieStage.Screen? { v as? MovieStage.Screen ?? v.subviews.lazy.compactMap { find($0) }.first }
        guard let s = find(w.contentView!) else { check("미리보기", false, ""); return }
        func shot(_ n: String) async -> CGImage? {
            do { let i = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2); try Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2); return i } catch { check("찍기 \(n)", false, error.localizedDescription); return nil }
        }
        // 한글 입력 상태에서 B와 S 자리를 누른 것
        func hangul(_ c: String, _ code: UInt16) async {
            for t in [NSEvent.EventType.keyDown, .keyUp] { NSApp.postEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false) }
            await nap(900)
        }
        m.seek(1); await nap(300); await hangul("ㅠ", 11); let b = m.showsBackdrop; await hangul("ㅠ", 11); await hangul("ㄴ", 1)
        check("한글 입력 상태에서도 단축키", b && !m.showsBackdrop && m.reel.clips.count == 2, "\(b) \(m.showsBackdrop) \(m.reel.clips.count)"); m.undo(); await nap(300)
        let before = w.frame, plain = s.room.width; m.toggleBackdrop(); await nap(700); _ = await shot("open"); let tall = w.frame
        check("패널을 열어도 영상이 작아지지 않음", s.room.width > plain - 1 && w.screen!.visibleFrame.contains(w.frame), "\(Int(plain)) → \(Int(s.room.width)), 창 \(Int(before.width)) → \(Int(tall.width))")
        // 비율을 바꾼 뒤에도 왼쪽 영상과 재생 단추가 클릭을 받는지. 화면 밖의 창에서는 드러나지 않는다.
        m.changeStage { $0.ratio = 9.0 / 16; $0.fills = true }; await nap(1200)
        func hit(_ p: CGPoint) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(60) }; await nap(250) }
        await hit(CGPoint(x: 30, y: 48)); let byButton = m.playing; m.stopPlaying(); await nap(200); await hit(s.convert(CGPoint(x: s.room.midX, y: s.room.midY), to: nil)); let byFilm = m.playing; m.stopPlaying()
        check("비율을 바꿔도 영상과 재생 단추가 눌림", byFilm && byButton, "\(byFilm) \(byButton)"); while m.canUndo { m.undo() }; m.seek(1); await nap(500)
        m.changeStage { $0.backdrop = 5 }
        var widths: [CGFloat] = []; for _ in 0..<40 { await nap(16); widths.append(s.room.width) }
        let steps = zip(widths, widths.dropFirst()).map { $0 - $1 }
        check("배경을 고르면 끊기지 않고 줄어듦", (steps.min() ?? -1) > -0.6 && (steps.max() ?? 99) < 40 && Set(widths.map { Int($0) }).count > 8, "\(stride(from: 0, to: 40, by: 5).map { Int(widths[$0]) })")
        await nap(300); let shown = await shot("picked")
        // 저장한 영상의 같은 장면과 미리보기를 겹쳐 본다.
        do {
            m.seek(2); await nap(400); let live = await shot("same") ?? shown
            let out = dir.appendingPathComponent("sheet-made.mov"), began = Date()
            try await MovieExport.run(url, to: out, trim: Trim(duration: m.duration), quality: .original, muted: true, plate: m.plate())
            let took = Date().timeIntervalSince(began), made = try await frame(out, 2), k = w.backingScaleFactor, r = s.convert(s.room, to: nil), l = m.layout, u = s.room.width / l.card.width
            let sheet = CGRect(x: r.minX - (l.card.minX - l.out.minX) * u, y: w.frame.height - r.maxY - (l.out.maxY - l.card.maxY) * u, width: l.out.width * u, height: l.out.height * u)
            if let live, let part = live.cropping(to: CGRect(x: (sheet.minX * k).rounded(), y: (sheet.minY * k).rounded(), width: (sheet.width * k).rounded(.down), height: (sheet.height * k).rounded(.down))), let c = Renderer.bitmap(part.width, part.height) {
                c.interpolationQuality = .high; c.draw(made, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
                let g = gap(part, c.makeImage()!); try? Library.writePNG(part, to: dir.appendingPathComponent("a.png"), scale: 1); try? Library.writePNG(c.makeImage()!, to: dir.appendingPathComponent("b.png"), scale: 1)
                check("미리보기와 저장한 영상이 같음", g.mean < 3, "평균 \(String(format: "%.2f", g.mean)), \(made.width)×\(made.height), \(String(format: "%.1f초 영상에 %.1f초", m.duration, took))")
            } else { check("미리보기와 저장한 영상이 같음", false, "찍지 못함") }
        } catch { check("저장", false, "\(error)") }
        m.setZoom(true); m.seek(0); await nap(400); m.togglePlay(); await nap(1300); _ = await shot("playing"); m.togglePlay()
        m.toggleBackdrop(); await nap(900)
        check("패널을 닫으면 창 크기도 돌아옴", abs(w.frame.height - before.height) < 1 && abs(w.frame.width - before.width) < 1 && abs(w.frame.minY - before.minY) < 1, "\(Int(before.height)) → \(Int(tall.height)) → \(Int(w.frame.height))")
        w.close()
    }
}
