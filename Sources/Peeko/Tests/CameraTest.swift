@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI
import ScreenCaptureKit

/// 녹화할 때의 내 모습. 진짜 카메라는 켜지 않고 그린 장면을 쓴다.
@MainActor
enum CameraTest {
    private static func nap(_ ms: Int) async { await Moment.pass(ms) }
    /// 왼쪽은 빨강, 오른쪽은 초록. 켠 뒤 1초마다 밝기가 바뀐다.
    nonisolated private static func colors(_ t: Double) -> CVPixelBuffer? {
        FaceTest.picture { c in
            let v = t.truncatingRemainder(dividingBy: 2) < 1 ? 1.0 : 0.4
            c.setFillColor(CGColor(srgbRed: v, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 240, height: 270))
            c.setFillColor(CGColor(srgbRed: 0, green: v, blue: 0, alpha: 1)); c.fill(CGRect(x: 240, y: 0, width: 240, height: 270))
        }
    }
    private static func red(_ p: [Int]) -> Bool { p[0] > 60 && p[1] < p[0] / 2 && p[2] < p[0] / 2 }
    private static func green(_ p: [Int]) -> Bool { p[1] > 60 && p[0] < p[1] * 2 / 3 && p[2] < p[1] * 2 / 3 }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko.camera.\(getpid())", store = UserDefaults.box(suite), was = FaceCam.defaults
        store.removePersistentDomain(forName: suite)
        FaceCam.defaults = store; CameraFeed.fake = colors; CameraAccess.forced = false
        defer { FaceCam.end(); store.removePersistentDomain(forName: suite); FaceCam.defaults = was; CameraFeed.fake = nil; CameraAccess.forced = nil }
        var list = [CameraDevice(id: "face", name: "FaceTime HD 카메라"), CameraDevice(id: "phone", name: "iPhone 카메라")]
        let m = RecordBarModel(defaults: store, microphones: [], cameras: { list })
        check("처음에는 꺼져 있음", m.camera == nil && RecordOptions.load(store).camera == nil && m.mirror && m.label(.camera) == "내 모습 끔", "")
        var lowered: [Bool] = []; m.onLower = { lowered.append($0) }
        m.toggle(.camera); await m.pick(camera: "phone")
        check("권한이 없으면 켜지 않고 까닭을 보임", m.camera == nil && m.refused && m.drawer == .camera && lowered == [true, false], "\(lowered)")
        let host = NSHostingView(rootView: VStack(spacing: 8) { RecordBar(model: m, run: { _ in }, cancel: {}); RecordPopup(model: m).frame(width: 336, height: RecordPopup.height) }.padding(16).background(Color(white: 0.35)))
        let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 368, height: 440), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.orderFrontRegardless(); defer { w.close() }
        m.place(.init(x: 0, width: 336, above: false))
        await nap(500); EditorTest.snapshot(host, dir.appendingPathComponent("camera-refused.png"))
        CameraAccess.forced = true; await m.pick(camera: "phone")
        check("고르면 켜지고 녹화에 전달", m.camera == "phone" && !m.refused && m.drawer == nil && RecordOptions.load(store).camera == "phone" && m.label(.camera) == "내 모습: iPhone 카메라", m.label(.camera))
        // 막대가 때마다 권한을 다시 묻는다. 겹쳐 물어도 기다린 쪽은 방금 물은 답을 봐야 한다.
        var stale = 0
        for _ in 0..<20 {
            CameraAccess.forced = false; await m.look(); CameraAccess.forced = true
            let other = Task { await m.look() }
            await m.look(); if m.blocked(.camera) { stale += 1 }
            await other.value
        }
        check("권한을 겹쳐 물어도 옛 답이 남지 않음", stale == 0, "\(stale)")
        m.toggle(.camera); await nap(500); EditorTest.snapshot(host, dir.appendingPathComponent("camera-popup.png")); m.toggle(.camera)
        // 켜 두었는데 권한이 꺼져 있으면 녹화하기 전에 보인다.
        CameraAccess.forced = false; MicAccess.forced = false; KeyAccess.forced = false; m.microphone = ""; m.keys = .shortcuts; await m.look()
        let marked = [.camera, .microphone, .keys].allSatisfy(m.blocked), words = m.label(.microphone); await nap(300); EditorTest.snapshot(host, dir.appendingPathComponent("camera-blocked.png"))
        // 스스로 꺼 둔 것과 권한이 막은 것이 나란히 있어도 갈려 보이고, 팝업을 열어도 색이 남는다.
        m.microphone = nil; m.toggle(.camera); await nap(500); EditorTest.snapshot(host, dir.appendingPathComponent("camera-blocked-open.png")); m.toggle(.keys); await nap(500); EditorTest.snapshot(host, dir.appendingPathComponent("keys-blocked-open.png")); m.toggle(.keys); m.microphone = ""
        m.microphone = nil; m.keys = .off; let idle = !m.blocked(.microphone) && !m.blocked(.keys) && !m.blocked(.sound)
        MicAccess.forced = true; KeyAccess.forced = true; CameraAccess.forced = true; m.microphone = ""; m.keys = .all; await m.look(); let fine = ![.camera, .microphone, .keys].contains(where: m.blocked)
        // 막대를 그리는 동안에는 macOS에 묻지 않으므로, 묻기 전에는 그대로다.
        KeyAccess.forced = false; let still = !m.blocked(.keys); await m.look(); let after = m.blocked(.keys)
        check("권한은 따로 물어 적어 둠", still && after, "\(still) \(after)")
        MicAccess.forced = nil; KeyAccess.forced = nil; m.microphone = nil; m.keys = .off
        check("권한이 없는 것은 막대에서 미리 보임", marked && idle && fine && words == "마이크 권한이 꺼져 있어 담기지 않음", "\(marked) \(idle) \(fine) \(words)")
        // 카메라가 많고 안내까지 나와도 팝업이 제 자리를 넘지 않는다.
        let few = list; CameraAccess.forced = false; list += [CameraDevice(id: "c3", name: "카메라 3"), CameraDevice(id: "c4", name: "카메라 4")]; m.toggle(.camera); await nap(500)
        check("카메라가 많아도 안내가 잘리지 않음", m.cameras.count == 4 && m.refused && m.popupFrame.height > 200 && m.popupFrame.height <= RecordPopup.height, "\(m.popupFrame)")
        m.toggle(.camera); list = few; CameraAccess.forced = true
        list.removeLast(); m.toggle(.camera); check("빠진 카메라 대신 있는 것", m.camera == "face" && m.cameras.count == 1, "\(m.camera ?? "")")
        list = []; m.toggle(.camera); m.toggle(.camera); check("카메라가 하나도 없음", m.camera == nil && m.cameras.isEmpty, ""); await m.pick(camera: nil); check("끄기", RecordOptions.load(store).camera == nil, "")

        // 떠 있는 얼굴
        let owner = NSObject(), other = NSObject(), area = CGRect(x: -20000, y: -20000, width: 800, height: 500)
        var cover: [CGRect] = []
        FaceCam.show(area, camera: "face", for: owner) { cover }
        guard let c = FaceCam.current else { check("얼굴 창", false, ""); return }
        var mouse = CGPoint(x: -100, y: -100); c.locate = { mouse }
        check("첫 장면을 기다림", await c.wait() && c.size?.width == 480, ""); c.tick()
        let g = 500 * 0.045
        check("오른쪽 아래 구석에 뜸", c.spot.map { abs($0.maxX - (area.maxX - g)) < 0.5 && abs($0.minY - (area.minY + g)) < 0.5 && abs($0.width - 140) < 0.5 } == true && c.look.flipped, "\(c.spot ?? .zero)")
        check("얼굴 밖은 아래로 눌림", !c.catches, ""); mouse = CGPoint(x: c.spot!.midX, y: c.spot!.midY); c.tick(); check("얼굴 위에서만 잡힘", c.catches, "")
        func settle() async { for _ in 0..<45 { c.tick(); await nap(9) } }
        func pull(_ a: CGPoint, _ b: CGPoint) async {
            mouse = a; c.tick(); c.send(.leftMouseDown, a)
            for i in 1...8 { let k = CGFloat(i) / 8; mouse = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k); c.send(.leftMouseDragged, mouse); c.tick(); await nap(8) }
        }
        await pull(mouse, CGPoint(x: area.minX + 160, y: area.maxY - 140)); let held = c.spot!
        check("끄는 동안 손을 따라감", abs(held.midX - mouse.x) < 1 && abs(held.midY - mouse.y) < 1, "\(held) \(mouse)")
        c.send(.leftMouseUp, mouse); await settle()
        check("놓으면 가까운 구석에 앉음", c.look.corner == .topLeft && abs(c.spot!.minX - area.minX - g) < 0.5 && abs(c.spot!.maxY - (area.maxY - g)) < 0.5, "\(c.look.corner) \(c.spot!)")
        mouse = CGPoint(x: c.spot!.midX, y: c.spot!.midY); c.tick(); let k = c.grip!; await pull(k, CGPoint(x: k.x + 40, y: k.y - 40)); await settle(); let now = c.grip ?? .zero; c.send(.leftMouseUp, mouse); await settle()
        check("손잡이가 손을 따라 커짐", c.look.size > 0.32 && hypot(now.x - k.x - 40, now.y - k.y + 40) < 2, "\(c.look.size) \(now)")
        cover = [c.spot!]; mouse = CGPoint(x: c.spot!.midX, y: c.spot!.midY); await settle(); check("막대를 가리면 비켜 줌", !c.catches, ""); cover = []
        c.hide(for: other); check("다른 화면이 치우지 못함", c.spot != nil, ""); c.hide(for: owner); check("영역을 다시 그리는 동안 치움", c.spot == nil, "")
        let look = c.look; c.leave(); FaceCam.record(area, camera: "face"); check("녹화로 이어져도 같은 카메라와 같은 자리", FaceCam.current === c && c.recording && c.look == look && Capture.visibleWindows.contains(c.window), "")
        // 얼굴은 왼쪽 위에 앉아 있다.
        let gap = c.spot.map { area.maxY - $0.maxY }, taller = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height * 1.5)
        c.move(to: taller); let near = c.spot.map { taller.maxY - $0.maxY }
        check("창이 커지면 그 자리에서 바로 새 구석으로", gap != nil && near != nil && abs(near! - gap!) < 14, "\(gap ?? -1) → \(near ?? -1)")
        c.move(to: area)
        FaceCam.end(); check("끄면 남지 않음", FaceCam.current == nil && !Capture.visibleWindows.contains(c.window), "")
        FaceCam.show(area, camera: "face", for: owner) { [] }; check("다음에도 같은 자리와 크기", FaceCam.current?.look == look, ""); FaceCam.current?.leave(); await nap(2300); check("쓰지 않으면 곧 꺼짐", FaceCam.current == nil, "")
    }

    /// 실제로 화면을 녹화한다: open build/Peeko.app --args --camera-test <폴더>
    static func live(dir: URL) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("camera.txt"), atomically: true, encoding: .utf8) }
        let suite = "peeko.camera.live.\(getpid())", store = UserDefaults.box(suite)
        defer { store.removePersistentDomain(forName: suite) }
        store.set(false, forKey: Pref.cameraMirror); store.set(true, forKey: Pref.cameraMoved)
        FaceCam.defaults = store; CameraFeed.fake = colors; CameraAccess.forced = true; MovieModel.defaults = nil
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        let screen = NSScreen.main!, f = screen.frame, rect = CGRect(x: f.midX - 320, y: f.midY - 200, width: 640, height: 400).integral
        let back = NSWindow(contentRect: rect.insetBy(dx: -30, dy: -30), styleMask: .borderless, backing: .buffered, defer: false)
        back.isReleasedWhenClosed = false; back.backgroundColor = NSColor(white: 0.5, alpha: 1); back.level = .floating; back.orderFrontRegardless(); Capture.visibleWindows.insert(CGWindowID(back.windowNumber))
        defer { back.close() }
        func frame(_ u: URL, _ t: Double) async -> CGImage? { let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; return try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
        func at(_ i: CGImage?, _ x: Double, _ y: Double) -> [Int] { guard let i else { return [0, 0, 0] }; return EditorTest.pixel(i, Int(x * Double(i.width)), Int((1 - y) * Double(i.height)) - 1).prefix(3).map { Int($0) } }
        func length(_ u: URL) async -> Double { (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0 }
        let url = dir.appendingPathComponent("camera.mov"); try? FileManager.default.removeItem(at: url)
        var o = RecordOptions(); o.raw = true; o.camera = "face"; o.countdown = 1
        await Recorder.start(rect, on: screen, options: o, url: url)
        guard let r = Recorder.current, r.ready, let c = FaceCam.current else { check("녹화 시작", false, ""); return }
        var mouse = CGPoint(x: f.minX, y: f.minY); c.locate = { mouse }
        await nap(2600)
        r.togglePause(); await nap(800); r.togglePause(); await nap(1500)
        // 녹화하면서 왼쪽 위로 옮긴다.
        let from = CGPoint(x: c.spot!.midX, y: c.spot!.midY), to = CGPoint(x: rect.minX + 100, y: rect.maxY - 100)
        mouse = from; await nap(100); c.send(.leftMouseDown, from)
        for i in 1...12 { let k = CGFloat(i) / 12; mouse = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k); c.send(.leftMouseDragged, mouse); await nap(16) }
        c.send(.leftMouseUp, to); mouse = CGPoint(x: f.minX, y: f.minY); await nap(1500)
        await r.stop()
        guard let raw = RawStore.find(url) else { check("원본", false, ""); return }
        // 처음 자리: 오른쪽 아래(높이 112, 틈 18). 가운데는 (566, 326).
        let x = 566.0 / 640, y = 326.0 / 400, d = 24.0 / 640, a = await frame(url, 1), b = await frame(raw.screen, 1), end = await length(url)
        if let a { try? Library.writePNG(a, to: dir.appendingPathComponent("camera-main.png"), scale: 2) }; if let b { try? Library.writePNG(b, to: dir.appendingPathComponent("camera-clean.png"), scale: 2) }
        check("영상에 얼굴이 찍힘", red(at(a, x - d, y)) && green(at(a, x + d, y)), "\(at(a, x - d, y)) \(at(a, x + d, y))")
        let plain = at(b, x, y); check("원본 화면에는 얼굴이 없음", !red(at(b, x - d, y)) && !green(at(b, x + d, y)) && plain.max()! - plain.min()! < 12, "\(plain)")
        let last = await frame(url, end - 0.3); check("옮긴 자리가 영상에 남음", red(at(last, 74.0 / 640 - d, 74.0 / 400)) && at(last, x, y).max()! - at(last, x, y).min()! < 12, "\(at(last, 74.0 / 640 - d, 74.0 / 400))"); if let last { try? Library.writePNG(last, to: dir.appendingPathComponent("camera-moved.png"), scale: 2) }
        let l1 = await length(raw.screen), l2 = await length(raw.face); check("세 영상의 길이가 같음", abs(end - l1) < 0.03 && abs(end - l2) < 0.05, String(format: "%.3f %.3f %.3f", end, l1, l2))
        let look = (try? Data(contentsOf: raw.faceLook)).flatMap { try? PropertyListDecoder().decode(FaceLook.self, from: $0) }; check("마지막 자리로 편집을 시작", look?.corner == .topLeft && look?.flipped == false, "\(look?.corner.rawValue ?? "")")
        // 밝기가 바뀌는 때를 두 영상에서 견준다.
        func turns(_ u: URL, _ x: Double, _ y: Double) async -> [Double] { var out: [Double] = [], was: Bool?; for i in 0..<Int(4 * 30) { let t = Double(i) / 30, v = at(await frame(u, t), x, y)[0] > 170; if let w = was, w != v { out.append(t) }; was = v }; return out }
        async let one = turns(url, x - d, y), two = turns(raw.face, 0.25, 0.5); let (p, q) = await (one, two)
        check("찍힌 얼굴과 따로 녹화한 얼굴의 때가 맞음", p.count >= 3 && p.count == q.count && zip(p, q).allSatisfy { abs($0 - $1) < 0.12 }, "\(p.map { ($0 * 100).rounded() / 100 }) \(q.map { ($0 * 100).rounded() / 100 })")
        let m = await MovieModel.load(url); check("편집 창에서 내 모습을 고칠 수 있음", m?.raw?.face != nil && m?.sides.contains(.face) == true && m?.changed == false, ""); m?.close()
        // GIF에도 보이는 그대로
        let g = dir.appendingPathComponent("camera-gif.mov"); o.gif = true; o.countdown = 0; await Recorder.start(rect, on: screen, options: o, url: g); await nap(900); await Recorder.current?.stop()
        let gif = CGImageSourceCreateWithURL(g.deletingPathExtension().appendingPathExtension("gif") as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 3, nil) }
        check("GIF에도 보이는 그대로", red(at(gif, 74.0 / 640 - d, 74.0 / 400)), "\(at(gif, 74.0 / 640 - d, 74.0 / 400))")
        check("끝나면 카메라도 꺼짐", await { await nap(2300); return FaceCam.current == nil }(), "")
    }

    /// 영역을 고르는 화면에서 얼굴과 막대, 팝업이 함께 보이는 모습: --camera-look-test <폴더>
    static func look(dir: URL) async {
        let suite = "peeko.camera.look.\(getpid())", store = UserDefaults.box(suite); defer { store.removePersistentDomain(forName: suite) }
        FaceCam.defaults = store; CameraAccess.forced = true
        store.set(true, forKey: Pref.camera); store.set("face", forKey: Pref.cameraID)
        CameraFeed.fake = { t in FaceTest.picture { FaceTest.draw($0, t) } }
        let screen = NSScreen.main!, f = screen.frame, stage = CGRect(x: f.midX - 520, y: f.midY - 400, width: 1040, height: 800), rect = CGRect(x: f.midX - 400, y: f.midY - 120, width: 800, height: 480)
        let back = NSWindow(contentRect: stage, styleMask: .borderless, backing: .buffered, defer: false); back.isReleasedWhenClosed = false; back.level = .floating
        back.contentView = NSHostingView(rootView: ZStack { LinearGradient(colors: [.indigo, .orange], startPoint: .top, endPoint: .bottom); RoundedRectangle(cornerRadius: 10).fill(.white).frame(width: 800, height: 480).overlay(Text(String(repeating: "녹화할 문서의 글 ", count: 200)).font(.system(size: 14)).foregroundStyle(.gray).frame(width: 740, height: 420)).offset(y: -120) })
        back.orderFrontRegardless(); Capture.visibleWindows.insert(CGWindowID(back.windowNumber)); await nap(300)
        async let picked = SelectionOverlay.pick(.record, hint: "", initial: rect)
        func find(_ v: NSView?) -> SelectionView? { v as? SelectionView }
        var view: SelectionView?
        for _ in 0..<60 where view == nil { await nap(50); view = NSApp.windows.compactMap { find($0.contentView) }.first { !$0.selection.isEmpty } }
        guard let v = view else { return }
        guard let c = FaceCam.current else { return }
        var mouse = CGPoint.zero; c.locate = { mouse }
        func shot(_ n: String) async {
            guard let all = try? await Capture.content(), let d = all.displays.first(where: { $0.displayID == screen.displayID }) else { return }
            let s = SCStreamConfiguration(); s.sourceRect = CGRect(x: stage.minX - f.minX, y: f.maxY - stage.maxY, width: stage.width, height: stage.height); s.width = 2080; s.height = 1600; s.showsCursor = false
            let mine = all.windows.filter { $0.owningApplication?.processID == getpid() }
            if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: mine), configuration: s) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(n).png"), scale: 2) }
        }
        await nap(700); await shot("rest")
        mouse = CGPoint(x: c.spot!.midX, y: c.spot!.midY); await nap(400); await shot("hover")
        c.send(.leftMouseDown, mouse); mouse.x -= 260; mouse.y += 90; c.send(.leftMouseDragged, mouse); await nap(350); await shot("drag")
        mouse = CGPoint(x: rect.minX + 100, y: rect.minY + 100); c.send(.leftMouseDragged, mouse); await nap(100); c.send(.leftMouseUp, mouse); mouse = .zero; await nap(700); await shot("left")
        v.recording.drawer = .camera; await nap(600); await shot("popup")
        v.onFinish(nil); _ = try? await picked; FaceCam.end(); back.close()
    }
}
