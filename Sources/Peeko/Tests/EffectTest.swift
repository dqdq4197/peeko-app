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
        let kept = Sfx.defaults; Sfx.defaults = .box("peeko-sfx-\(getpid())"); defer { Sfx.defaults = kept }
        sounds(check); kit(check)
        do { try await mixing(dir, check) } catch { check("효과음 섞기", false, "\(error)") }
        do { try await shaping(dir, check) } catch { check("효과음 다듬기", false, "\(error)") }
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
    private static func tone(_ id: String) -> Sfx { Sfx.of(Sfx.mark + id)! }
    private static func kit(_ check: (String, Bool, String) -> Void) {
        let all = Sfx.all
        var bad: [String] = []
        for s in all {
            let f = try? AVAudioFile(forReading: s.url), long = f.map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
            if f == nil || long < s.seconds || long > s.seconds + 0.2 || s.hit < 0 || s.hit > s.seconds || s.wave.count != 24 || f?.fileFormat.channelCount != 2 || f?.fileFormat.sampleRate != 48_000 { bad.append(s.id) }
        }
        check("새 소리 119개가 모두 앱에 들어 있음", all.count == 119 && bad.isEmpty && Set(all.map(\.id)).count == 119, "\(all.count) \(bad)")
        check("이름이 겹치지 않고 묶음마다 소리가 있음", Set(all.map(\.name)).count == 119 && Sfx.groups.count == 8 && Sfx.groups.allSatisfy { g in all.contains { $0.group == g } }, "\(Dictionary(grouping: all, by: \.name).filter { $1.count > 1 }.keys)")
        if L("휙") == "휙" { check("이름과 쓰임새로 찾음", Sfx.find("휙").count == 3 && Sfx.find("빨려들기").count == 2 && Sfx.find("전환").count >= 15 && Sfx.find("없는 소리").isEmpty && Sfx.find("", in: Sfx.groups[1]).allSatisfy { $0.group == Sfx.groups[1] } && Sfx.find("", only: ["pop-medium-out"]).map(\.id) == ["pop-medium-out"], "\(Sfx.find("휙").map(\.name))") }
        let u = tone("pop-medium-out").url; check("파일로 넘어와도 알아봄", Sfx.of(u)?.id == "pop-medium-out" && Effect.file(u) == "tone-pop-medium-out" && Song.isShort(u) && Sfx.of("tone-../x") == nil, "")
        let kept = StarTones.all; StarTones.all = ["pop-medium-out", "whoosh-medium-medium"]; check("즐겨 쓰는 소리를 기억함", StarTones.all == ["pop-medium-out", "whoosh-medium-medium"], ""); StarTones.all = kept
        var e = Effect(file: "tone-pop-medium-out", name: "", at: 1); let plain = String(decoding: (try? JSONEncoder().encode(e)) ?? Data(), as: UTF8.self)
        check("그대로인 설정은 적지 않음", !["level", "pitch", "rise", "fall"].contains { plain.contains($0) }, plain)
        check("전에 적은 효과음도 읽음", (try? JSONDecoder().decode(Effect.self, from: Data(#"{"id":"\#(UUID().uuidString)","file":"peeko-ding","name":"딩동","at":2}"#.utf8)))?.checked(10)?.shape == .init(), "")
        e.pitch = 40; e.level = .nan; e.rise = 0.3; e.fall = -1; let c = e.checked(10); check("벗어난 설정만 버림", c != nil && c?.pitch == nil && c?.level == nil && c?.rise == 0.3 && c?.fall == nil, "")
        e = Effect(file: "tone-whoosh-medium-medium", name: "", at: 1, level: 0.5, pitch: 12, rise: 0.1); let d = Listen.bake((try? Effect.url(e.source)) ?? URL(fileURLWithPath: "/없음"), e.shape), pl = d.flatMap { try? AVAudioPlayer(data: $0) }, raw = (try? AVAudioPlayer(contentsOf: tone("whoosh-medium-medium").url))?.duration ?? 0
        check("들어 볼 때도 높낮이가 바뀜", pl.map { abs($0.duration - raw / 2) < 0.02 } == true, "\(pl?.duration ?? -1) \(raw)")
        check("짧은 소리는 서서히도 짧게", Effect.Shape(level: 1, rise: 1, fall: 1).gain(0.1, 0.2) == 1 && Effect.Shape(level: 2, rise: 0.1).gain(0.05, 1) == 1, "")
    }
    /// 소리 하나의 크기와 높낮이, 서서히가 저장한 소리에 그대로 남는지, 세게 울리는 순간이 제자리인지.
    private static func shaping(_ dir: URL, _ check: (String, Bool, String) -> Void) async throws {
        let url = try await MusicTest.film(dir, "effect-shape.mov"), a = dir.appendingPathComponent("음.wav"), out = dir.appendingPathComponent("effect-shape-out.mov"); MovieNote.setClicks([ClickSpot(t: 2.5, x: 0.5, y: 0.5), ClickSpot(t: 6, x: 0.4, y: 0.5)], url)
        try MusicTest.tone(a, 2000, 1) { _ in 0.4 }
        guard let m = await MovieModel.load(url) else { check("다듬기 점검용 영상", false, ""); return }
        defer { m.close() }
        for _ in 0..<SelfTest.patient(200) where !m.listened { await nap(20) }
        m.addEffect(a, at: 4); await settle(m, 1); m.addEffect(a, at: 7); await settle(m, 2)
        let one = m.effects[0].id, n = m.done.count
        m.beginEdit(); m.changeEffect(one) { $0.pitch = 5 }; m.changeEffect(one) { $0.pitch = 12 }; m.endEdit(); check("막대를 끄는 동안은 한 번의 일", m.done.count == n + 1 && m.effects[0].pitch == 12, "")
        var f: AVAsset = AVURLAsset(url: out)
        func save() async throws { try await MovieExport.run(url, to: out, trim: m.trim, quality: .tiny, muted: m.muted, levels: m.levels, plan: m.reel.plan, music: m.backing); f = AVURLAsset(url: out) }
        func size(_ hz: Double, _ x: Double, _ y: Double) async throws -> Double { try await MusicTest.loud(f, hz, x, y) }
        try await save(); let up = try await size(4000, 4.05, 4.4), old = try await size(2000, 4.05, 4.4), gone = try await size(4000, 4.6, 5), next = try await size(2000, 7.1, 7.9)
        check("높이면 한 옥타브 위로, 길이는 절반으로", abs(up - 0.4) < 0.05 && old < 0.02 && gone < 0.01 && abs(next - 0.4) < 0.04, String(format: "%.3f %.3f %.3f %.3f", up, old, gone, next))
        if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 4000, 4.05, 4.4, mix: i.audioMix); check("미리 듣기에서도 높낮이가 같음", abs(p - up) < 0.05, String(format: "%.3f", p)) }
        m.undo(); let two = m.effects[1].id, was = m.player.currentItem
        m.changeEffect(two) { $0.level = 0.5; $0.fall = 0.5 }
        if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 2000, 7.1, 7.4, mix: i.audioMix) * 2.0.squareRoot(); check("크기는 동영상을 다시 잇지 않고 바로 들림", i === was && abs(p - 0.2) < 0.03, String(format: "%.3f", p)) }
        try await save(); let half = try await size(2000, 7.1, 7.4), low = try await size(2000, 7.85, 7.95), other = try await size(2000, 4.1, 4.9)
        m.undo(); if let i = m.player.currentItem { let p = try await MusicTest.loud(i.asset, 2000, 7.1, 7.4, mix: i.audioMix) * 2.0.squareRoot(); check("되돌리면 미리 듣기의 크기도 돌아옴", m.effects.first { $0.id == two }?.level == nil && abs(p - 0.4) < 0.05, String(format: "%.3f", p)) }; m.redo()
        check("고른 소리만 작아지고 끝이 서서히 사라짐", abs(half - 0.2) < 0.03 && low < 0.07 && abs(other - 0.4) < 0.04, String(format: "%.3f %.3f %.3f", half, low, other)); m.undo()
        // 세게 울리는 순간
        let w = tone("whoosh-slow-medium"); m.addEffect(w, at: 5); await settle(m, 3); let id = m.effects[2].id
        func spot() -> (at: Double, length: Double, hit: Double) { m.place(m.effects.first { $0.id == id }!) ?? (-1, -1, -1) }
        check("세게 울리는 순간이 그 장면에 놓임", abs(spot().hit - 5) < 1e-6 && abs(spot().at - (5 - w.hit)) < 1e-6, "\(spot())")
        m.changeEffect(id) { $0.pitch = 12 }; check("높낮이를 바꿔도 그 순간은 그대로", abs(spot().hit - 5) < 1e-6 && abs(spot().at - (5 - w.hit / 2)) < 1e-6, "\(spot())"); m.undo()
        m.setStart(4.9); let cut = m.shots.first { $0.id == id }; check("앞을 자르면 남은 뒤쪽만", cut.map { abs($0.at - 4.9) < 1e-6 && abs($0.skip - (w.hit - 0.1)) < 1e-4 } == true, "\(cut?.skip ?? -1)"); try await save(); check("걸친 소리도 저장됨", (try? await f.load(.duration).seconds).map { abs($0 - 5.1) < 0.1 } == true, ""); m.undo()
        m.addEffect(w, at: 0); await settle(m, 4); check("맨 앞에 넣어도 앞이 잘리지 않음", m.effects.last.map { abs($0.at - w.hit) < 0.02 } == true && m.shots.allSatisfy { $0.skip < 1e-6 }, "\(m.effects.last?.at ?? -1)"); m.undo()
        // 바꾸기
        m.changeEffect(id) { $0.level = 0.6 }; let at = m.effects.first { $0.id == id }!.at
        m.replace(m.effects.first { $0.id == id }!); check("다른 소리를 고르는 화면으로", m.choosing && m.swapping == id && m.side == .sound, ""); m.addEffect(tone("pop-large-out")); for _ in 0..<SelfTest.patient(100) where m.swapping != nil { await nap(20) }
        check("자리와 크기는 두고 소리만 바뀜", m.effects.count == 3 && m.effects.first { $0.id == id }.map { $0.file == "tone-pop-large-out" && $0.at == at && $0.level == 0.6 } == true && !m.choosing, "")
        m.replace(m.effects.first { $0.id == id }!); m.choosing = false; check("그만두면 바꾸기도 끝", m.swapping == nil, "")
        // 장면과 함께 들어 보기
        m.choosing = false; m.seek(2.2); m.choosing = true; check("가까운 클릭에 어울리는 소리를 권함", m.spotlight == Beat(kind: .click, at: 2.5), "\(String(describing: m.spotlight))")
        let many = m.effects, did = m.done.count, pop = tone("click-button-medium"), clock = Date(); m.audition(pop)
        for _ in 0..<SelfTest.patient(150) where !m.playing || m.time < 2.06 { await nap(10) }
        let wait = Date().timeIntervalSince(clock); var span = [m.time, m.time]
        check("누르면 바로 장면이 재생됨", m.sample != nil && m.playing && wait < SelfTest.slack(0.6), String(format: "%.2f초", wait))
        let heard = (m.rehearsal?.rows.joined().first { $0.file == pop.file }).map { $0.at + pop.hit } ?? -1; check("소리가 클릭에 맞게 울림", abs(heard - 2.5) < 1e-6, "\(heard)")
        check("저장할 것에는 들어가지 않음", m.effects == many && m.done.count == did && m.backing?.rows.joined().contains { $0.file == pop.file } != true, "")
        for _ in 0..<SelfTest.patient(400) where m.sample != nil { span[1] = max(span[1], m.playing ? m.time : 0); await nap(10) }
        await nap(100); check("앞뒤만 들려주고 재생선은 제자리로", m.sample == nil && !m.playing && span[1] > 2.5 && span[1] < 4.2 && abs(m.time - 2.2) < 0.01, "\(span) \(m.time)")
        m.audition(pop); for _ in 0..<SelfTest.patient(100) where !m.playing { await nap(10) }; m.audition(tone("click-tap-medium")); for _ in 0..<SelfTest.patient(150) where m.sample?.file != "tone-click-tap-medium" { await nap(10) }; check("이어서 들으면 새 소리로 바뀜", m.sample?.file == "tone-click-tap-medium", ""); m.seek(4.4); await nap(200); check("듣다가 재생선을 옮기면 거기 머묾", m.sample == nil && abs(m.time - 4.4) < 0.3, "\(m.time)")
        // 읽는 동안 재생선을 옮기면 뒤늦게 울리지 않고, 듣다가 끊어도 지나가던 자리의 장면을 잡지 않는다.
        m.stopPlaying(); let late = tone("bass-sub-drop-short"); m.songs[late.file] = nil; m.audition(late); m.seek(4.4); for _ in 0..<60 { await nap(10) }; check("읽는 동안 재생선을 옮기면 울리지 않음", m.sample == nil && !m.playing && abs(m.time - 4.4) < 0.01, "\(m.time)")
        m.seek(3.3); m.audition(pop); for _ in 0..<SelfTest.patient(150) where !m.playing || m.time < 2.87 || m.time > 3.05 { await nap(5) }; m.endSample(); check("듣다가 끊어도 재생선의 장면을 봄", m.spotlight == nil && abs(m.time - 3.3) < 0.01, "\(m.time) \(String(describing: m.spotlight))")
        m.stopPlaying(); m.seek(2.3); m.choose(pop); await settle(m, many.count + 1); check("넣으면 들은 그 자리에", m.effects.last.map { $0.file == pop.file && abs($0.at - 2.5) < 1e-6 } == true && RecentTones.all.first == pop.id, "\(m.effects.last?.at ?? -1)"); m.undo()
        m.seek(8.8); check("가까이에 아무것도 없으면 재생선에", m.spotlight == nil, ""); m.choose(pop); await settle(m, many.count + 1); check("재생선 자리에 놓임", m.effects.last.map { abs($0.at - 8.8) < 0.02 } == true, ""); m.undo()
        func look(_ n: String) async {
            let v = NSHostingView(rootView: SoundSide(model: m).frame(height: 640)); v.appearance = NSAppearance(named: .darkAqua); v.frame = CGRect(origin: .zero, size: v.fittingSize)
            await nap(300); EditorTest.snapshot(v, dir.appendingPathComponent("effect-side-\(n).png"))
        }
        m.seek(2.4); await look("home"); m.shelf = Sfx.groups[6]; await look("shelf"); m.shelf = nil
        m.replace(m.effects.first { $0.id == id }!); await look("swap"); m.choosing = false
        m.replace(m.effects.first { $0.id == id }!); m.audition(pop); await nap(150); check("바꿀 때는 그 자리의 소리 대신 들림", m.sample.map { $0.at == at && $0.level == 0.6 } == true && m.rehearsal?.rows.joined().contains { $0.id == id } == false, ""); m.choosing = false; await nap(150); check("그만두면 들어 보던 것도 사라짐", m.sample == nil && !m.playing, "")
        check("비슷한 소리는 같은 묶음에서 네 개", Sfx.all.allSatisfy { s in s.alike.count == 4 && s.alike.allSatisfy { $0 != s && $0.group == s.group } } && [Beat.Kind.click, .near, .away, .words, .sign].allSatisfy { Beat.picks($0).allSatisfy { Sfx.of(Sfx.mark + $0) != nil } }, "")
        // 바꾸려던 것을 지우면 새로 넣는다.
        let left = m.effects.count; m.seek(8.8); m.replace(m.effects.first { $0.id == id }!); m.removeEffect(id); check("바꾸려던 것을 지우면 바꾸기도 끝", m.swapping == nil && m.choosing && m.effects.count == left - 1, ""); m.choose(pop); await settle(m, left); check("지운 뒤에 고르면 새로 들어감", m.effects.count == left && m.effects.last?.file == pop.file, "\(m.effects.count)"); m.undo(); m.undo()
        // 들어 보다가 저장해도 넣지 않은 소리가 남지 않는다.
        m.choosing = true; m.seek(2.2); m.audition(pop); for _ in 0..<SelfTest.patient(150) where !m.playing { await nap(10) }
        let made = try? await m.deliver(); check("들어 보다가 저장해도 남지 않음", made != nil && m.sample == nil && abs(m.time - 2.2) < 0.01 && m.placed?.rows.joined().contains { $0.file == pop.file } != true, "\(m.time)")
        // 장면을 지우면 권하는 것도 바뀐다.
        m.seek(8.8); m.edit { m.notes = [Note(start: 8.9, end: 9.5)] }; let seen = m.spotlight?.kind; m.edit { m.notes = [] }; check("글을 지우면 재생선을 봄", seen == .words && m.spotlight == nil, "\(String(describing: seen))"); m.choosing = false
        // 장면에 맞는 소리
        m.edit { m.effects = [] }; m.edit { m.zooms = [Zoom(start: 3, end: 5, stops: [.init(t: 5, x: 0.5, y: 0.5)])] }; m.setZoom(true); let steps = m.done.count
        for k in m.songs.keys where k.hasPrefix(Sfx.mark) { m.songs[k] = nil }
        m.fitEffects(); m.fitEffects(); await settle(m, 4); await nap(200); let z = m.zooms.first
        func has(_ id: String, _ t: Double) -> Bool { m.effects.contains { $0.file == Sfx.mark + id && abs($0.at - t) < 0.02 } }
        check("클릭과 줌에 어울리는 소리가 놓임", m.effects.count == 4 && has("click-mouse-medium", 2.5) && has("click-mouse-medium", 6) && z.map { has("move-zoom-in", ($0.approach.lowerBound + $0.approach.upperBound) / 2) && has("move-zoom-out", $0.end - $0.fall / 2) } == true, "\(m.effects.map { "\($0.file)@\($0.at)" })")
        m.fitEffects(); await nap(150); check("두 번 눌러도 겹쳐 놓지 않음", m.effects.count == 4 && m.fitting.isEmpty, "\(m.effects.count)"); check("한 번에 되돌림", m.done.count == steps + 1, ""); m.undo(); check("모두 사라짐", m.effects.isEmpty, "")
        m.edit { m.reel.split(2); m.reel.split(3); m.reel.remove(m.reel.clips[1].id) }; check("잘라 낸 장면에는 놓지 않음", !m.fitting.contains { abs($0.at - 2.5) < 0.1 } && m.fitting.count == 3, "\(m.fitting.map(\.at))")
        while m.canUndo { m.undo() }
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
        check("가리킨 때에 자리가 보임", m.landing.map { abs($0.at - 7) < 0.05 && abs($0.length - 1.6) < 0.05 } == true && m.incoming == Chime.ding.name && m.tune == nil, "\(m.landing?.at ?? -1)"); snap("drop")
        drag.spot = CGPoint(x: x(2.54), y: 84); _ = d.draggingUpdated?(drag); check("클릭한 때에 붙음", m.landing?.at == 2.5, "\(m.landing?.at ?? -1)")
        drag.spot = CGPoint(x: 450, y: 450); _ = d.draggingUpdated?(drag); check("영상 위에서는 재생선 자리", m.landing?.at == 0, "\(m.landing?.at ?? -1)")
        drag.spot = CGPoint(x: x(2.54), y: 84); _ = d.draggingUpdated?(drag); _ = d.prepareForDragOperation?(drag); _ = d.performDragOperation?(drag); d.concludeDragOperation?(drag); await settle(m, 1); board.clearContents()
        // 앞이 긴 소리를 맨 앞에 끌면, 앞이 잘리지 않게 밀려 놓일 자리를 미리 보여 준다.
        let slow = tone("riser-4s-strong"); board.writeObjects([slow.url as NSURL]); let far = FakeDrag(board, CGPoint(x: x(1), y: 84)); _ = d.draggingEntered?(far); await nap(200); far.spot = CGPoint(x: x(1.2), y: 84); _ = d.draggingUpdated?(far); await nap(100)
        check("앞이 긴 소리는 놓일 자리 그대로 보임", m.landing.map { abs($0.at - slow.hit) < 1e-6 } == true, "\(m.landing?.at ?? -1) \(slow.hit)"); d.draggingExited?(far); await nap(100); board.clearContents()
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
        for (n, v, dark) in [("panel", AnyView(SoundPanel(model: m).frame(width: 235).padding(18)), true), ("picker", AnyView(ScrollView { TonePicker(model: m).font(.system(size: 12.5)).padding(10) }.frame(width: 290, height: 560)), true), ("picker-light", AnyView(ScrollView { TonePicker(model: m).font(.system(size: 12.5)).padding(10) }.frame(width: 290, height: 560)), false), ("tune", AnyView(EffectTune(model: m, effect: m.effects[0]).frame(width: 235).padding(18)), true)] {
            let p = FirstMouseHost(rootView: AnyView(v.background(Color(nsColor: .windowBackgroundColor)))), pw = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 290, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); let size = p.fittingSize; pw.setContentSize(size); pw.contentView = p; pw.orderFrontRegardless(); await nap(200); EditorTest.snapshot(p, dir.appendingPathComponent("effect-\(n).png"))
            if n == "picker" {
                func tap(_ px: CGFloat, _ py: CGFloat, rest: Int = 250) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { pw.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: size.height - py), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pw.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(40) }; await nap(rest) }
                // 맨 위 추천의 첫 칸. 이름을 누르면 들리고, 오른쪽 아래 +를 누르면 들어간다.
                let k = m.effects.count; m.seek(3.3); m.choosing = true; await nap(250); Listen.note("")
                await tap(50, 90); let first = Listen.last ?? ""; check("이름을 누르면 들리기만 함", Sfx.of(first) != nil && m.effects.count == k, first)
                m.endSample(); await tap(128, 113); await settle(m, k + 1); check("+를 누르면 재생선 자리에 들어감", m.effects.last.map { $0.file == first && abs($0.at - 3.3) < 0.05 } == true, "\(m.effects.last?.at ?? -1) \(m.effects.count - k)")
                await nap(550); await tap(50, 90, rest: 0); await tap(50, 90); await settle(m, k + 2); check("두 번 누르면 들어감", m.effects.count == k + 2, "\(m.effects.count - k)"); m.choosing = false
            }
            pw.close()
        }
        while m.canUndo { m.undo() }
    }

    /// 실제 창에서 소리 단추를 눌러 효과음을 고르고 넣는다: open build/Peeko.app --args --effect-test <폴더>
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("effect.txt"), atomically: true, encoding: .utf8) }
        let kept = Sfx.defaults; Sfx.defaults = .box("peeko-sfx-\(getpid())"); defer { Sfx.defaults = kept }
        let real = MusicStore.folder, made = Chime.folder
        MusicStore.folder = dir.appendingPathComponent("store", isDirectory: true); Chime.folder = dir.appendingPathComponent("chimes", isDirectory: true); Listen.silent = true
        defer { MusicStore.folder = real; Chime.folder = made; Listen.silent = false }
        guard let url = try? await MusicTest.film(dir, "effect-live.mov") else { check("동영상", false, ""); return }
        MovieEditor.open(url)
        for _ in 0..<SelfTest.patient(60) where MovieEditor.open[url] == nil { await nap(50) }
        guard let m = MovieEditor.open[url]?.model, let w = NSApp.windows.first(where: { $0.title == url.lastPathComponent }) else { check("편집 창", false, ""); return }
        await nap(900); m.seek(5.5); await nap(300)
        func shot(_ v: NSWindow) async -> CGImage? { OwnWindow.image(CGWindowID(v.windowNumber)) }
        func save(_ v: NSWindow, _ n: String) async { if let i = await shot(v) { try? Library.writePNG(i, to: dir.appendingPathComponent("live-\(n).png"), scale: 2) } }
        func tap(_ v: NSWindow, _ px: CGFloat, _ top: CGFloat) async {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { v.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: px, y: v.frame.height - top), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); await nap(40) }
        }
        for t in [NSEvent.EventType.keyDown, .keyUp] { w.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!) }
        await nap(900); check("A로 소리 패널이 옆에 열림", m.side == .sound && !m.choosing, "\(w.frame.size)"); await save(w, "panel")
        m.choosing = true; await nap(900); await save(w, "picker")
        check("효과음 고르기가 화면 안에 있음", w.screen.map { $0.frame.contains(w.frame) } == true, "\(w.frame)")
        // 추천 첫 칸의 +. 그 칸이 있는 높이를 이름을 눌러 찾는다.
        let edge = w.frame.width - SideRail.width - PanelSize.width + PanelSize.inset, wide = (PanelSize.width - PanelSize.inset * 2 - 6) / 2; var row: CGFloat = 170; Listen.note("peeko-tap")
        while row < 420, Listen.last == "peeko-tap" { await tap(w, edge + 30, row); await nap(60); if Listen.last == "peeko-tap" { row += 14 } }
        await save(w, "hearing"); m.endSample(); await nap(500)
        // 누르기 조금 전부터 화면에 나오는 그대로 쉬지 않고 찍는다. 영상이 비거나 어두워지면 밝기가 떨어진다.
        let film = OwnWindow.Film(CGWindowID(w.windowNumber), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.3))
        await nap(200); film.note("넣기"); await tap(w, edge + wide - 14, row + 22); await settle(m, 1); await nap(700)
        film.note("듣기"); await tap(w, edge + 30, row); for _ in 0..<SelfTest.patient(100) where !m.playing { await nap(10) }; await nap(500)
        film.note("끊기"); m.endSample(); await nap(600); let seen = await film.stop()
        check("+를 누르면 들어가고 고르기는 남음", m.effects.first.map { abs($0.at - 5.5) < 0.05 } == true && m.side == .sound && m.choosing, "\(m.effects.first?.name ?? "없음") \(m.effects.first?.at ?? -1)"); await save(w, "added")
        let still = seen.first?.light ?? 0, low = seen.map(\.light).min() ?? 0, high = seen.map(\.light).max() ?? 0, gaps = zip(seen, seen.dropFirst()).map { $1.at - $0.at }.max() ?? 9
        check("넣고 듣는 동안 영상이 깜빡이지 않음", seen.count > 60 && still > 20 && low > still - 6 && high < still + 6, "\(seen.count)장, 밝기 \(still) → \(low)~\(high), 가장 벌어진 간격 \(Int(gaps * 1000))ms, 어긋난 때 \(seen.filter { abs($0.light - still) >= 6 }.prefix(12).map { "\($0.part)+\(Int($0.since * 1000))ms:\($0.light)" })")
        m.follow(.sound); await nap(500); check("시간 줄에서 고르면 그 효과음의 설정이 나옴", !m.choosing && m.pickedEffect == m.effects.first?.id, ""); await save(w, "picked")
        m.toggle(.sound); await nap(700); check("닫힘", m.side == nil, "")
        m.addEffect(.click, at: 7); await settle(m, 2); m.muted = true; m.seek(5); await nap(300); m.togglePlay(); var times: [Double] = [], ahead = 0.0; let left = Deck.clock; for _ in 0..<100 { await nap(16); let t = m.time; times.append(t); ahead = max(ahead, t - 5 - (Deck.clock - left)) }; m.togglePlay()
        check("효과음을 지나며 멈칫하지 않음", (times.last ?? 0) > 6.2 && zip(times, times.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < SelfTest.slack(0.2) } && ahead < 0.05, String(format: "%.2f초까지, 앞선 때 %.3f", times.last ?? 0, ahead))
        while m.canUndo { m.undo() }; w.close()
    }
}

/// 이 앱의 창을 화면에 나오는 그대로 찍는다. 자기 창이라 화면 기록 권한이 없어도 된다.
enum OwnWindow {
    private typealias Make = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let make = dlopen(nil, RTLD_LAZY).flatMap { dlsym($0, "CGWindowListCreateImage") }.map { unsafeBitCast($0, to: Make.self) }
    /// 창 하나만(8), 그림자 없이(1).
    static func image(_ id: CGWindowID) -> CGImage? { make?(.null, 8, id, 1)?.takeRetainedValue() }

    /// 창의 한 곳이 얼마나 밝은지를 멈출 때까지 쉬지 않고 적는다.
    final class Film: @unchecked Sendable {
        struct Shot { var at: Double, part: String, since: Double, light: Int }
        private let lock = NSLock(), done = DispatchSemaphore(value: 0)
        private var shots: [Shot] = [], part = "처음", from = ProcessInfo.processInfo.systemUptime, live = true
        init(_ id: CGWindowID, _ area: CGRect) {
            Thread.detachNewThread { [self] in
                while lock.withLock({ live }) {
                    autoreleasepool {
                        let t = ProcessInfo.processInfo.systemUptime
                        if let i = OwnWindow.image(id), let c = i.cropping(to: CGRect(x: area.minX * CGFloat(i.width), y: area.minY * CGFloat(i.height), width: area.width * CGFloat(i.width), height: area.height * CGFloat(i.height)).integral) {
                            let v = Self.light(c); lock.withLock { shots.append(Shot(at: t, part: part, since: t - from, light: v)) }
                        }
                    }
                    usleep(4000)
                }
                done.signal()
            }
        }
        func note(_ s: String) { lock.withLock { part = s; from = ProcessInfo.processInfo.systemUptime } }
        func stop() async -> [Shot] { lock.withLock { live = false }; while done.wait(timeout: .now()) != .success { try? await Task.sleep(for: .milliseconds(5)) }; return lock.withLock { shots } }
        private static func light(_ i: CGImage) -> Int {
            var p: UInt8 = 0
            guard let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
            c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return Int(p)
        }
    }
}
