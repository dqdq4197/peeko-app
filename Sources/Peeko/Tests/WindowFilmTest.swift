@testable import PeekoCore
import AppKit
import CoreImage

/// 창 하나만 녹화하기: 고르는 화면, 창을 따라가는 셈, 장면 만들기.
@MainActor
enum WindowFilmTest {
    static func run(image: CGImage, dir: URL, check: (String, Bool, String) -> Void) async {
        seat(check)
        eye(check)
        crowd(check)
        watch(check)
        mix(dir, check)
        await pick(image, dir, check)
        await signs(dir, check)
    }

    // MARK: 자리

    private static func seat(_ check: (String, Bool, String) -> Void) {
        let s = FilmSeat(CGSize(width: 401, height: 300.5), density: 2)
        check("영상 크기는 짝수", s.canvas == CGSize(width: 802, height: 600), "\(s.canvas)")
        check("처음 크기는 줄이지 않음", s.place(CGSize(width: 401, height: 300.5)).width == 802, "\(s.place(CGSize(width: 401, height: 300.5)))")
        let big = s.place(CGSize(width: 802, height: 400)), small = s.place(CGSize(width: 200, height: 100))
        check("커지면 비율을 지켜 줄임", abs(big.width - 802) < 2 && abs(big.height - 400) < 2 && abs(big.midY - 300) < 2, "\(big)")
        check("작아지면 제 크기로 가운데", small.size == CGSize(width: 400, height: 200) && abs(small.midX - 401) < 1 && small.midY == 300, "\(small)")
        let w = CGRect(x: 100, y: 200, width: 401, height: 300)
        let a = s.spot(CGPoint(x: 100, y: 500), window: w), b = s.spot(CGPoint(x: 100 + 200.5, y: 350), window: w)
        check("누른 자리는 창 안의 자리", abs(a.x) < 0.01 && abs(a.y) < 0.01 && abs(b.x - 0.5) < 0.01 && abs(b.y - 0.5) < 0.01, "\(a) \(b)")
        let half = s.spot(CGPoint(x: 100, y: 200), window: CGRect(x: 100, y: 200, width: 200, height: 100))
        check("작아진 창에서 누른 자리", abs(half.x - small.minX / 802) < 0.01 && abs(half.y - small.maxY / 600) < 0.01, "\(half)")
        let screen = CGSize(width: 1000, height: 800)
        func find(_ b: CGRect, _ a: CGRect, _ p: Bool = false) -> CGRect { FilmSeat.find(b, asked: a, popups: p, screen: screen) }
        let me = CGRect(x: 300, y: 300, width: 400, height: 200)
        check("끄는 동안에는 장면의 자리를 믿음", find(me.offsetBy(dx: 30, dy: 5), me) == me.offsetBy(dx: 30, dy: 5), "")
        check("화면 끝에 걸친 창", find(CGRect(x: 0, y: 700, width: 300, height: 100), CGRect(x: -98, y: 702, width: 400, height: 200)) == CGRect(x: -100, y: 700, width: 400, height: 200)
              && find(CGRect(x: 800, y: 300, width: 200, height: 200), CGRect(x: 799, y: 300, width: 400, height: 200)) == CGRect(x: 800, y: 300, width: 400, height: 200), "")
        check("메뉴가 창 밖으로 나가도 창의 자리", find(CGRect(x: 300, y: 300, width: 400, height: 320), me, true) == me, "")
    }

    // MARK: 비켜서기

    private static func eye(_ check: (String, Bool, String) -> Void) {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112), start = CGRect(x: 353, y: 486, width: 300, height: 260)
        var e = FilmEye(start), t = 0.0
        func see(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ dt: Double = 1 / 60) -> FilmEye.View { t += dt; return e.see(CGRect(x: x, y: y, width: w, height: h), at: t, in: screen) }
        check("옮기기와 손으로 줄이기는 제 모습", see(500, 300, 300, 260) == .live && see(500, 300, 240, 200) == .live && see(560, 330, 180, 170) == .live && see(500, 300, 300, 260) == .live && see(353, 486, 300, 260) == .live, "")
        // 스테이지 매니저가 실제로 옆자리로 보낼 때의 자리들이다.
        let path: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(343, 491, 297, 256), (237, 553, 225, 199), (135, 601, 146, 150), (70, 627, 106, 124), (39, 639, 88, 112), (25, 644, 81, 106), (17, 647, 77, 103), (16, 648, 77, 102)]
        let going = path.map { see($0.0, $0.1, $0.2, $0.3, 0.07) }
        check("비켜서는 동안은 담지 않음", going.allSatisfy { $0 != .live }, "\(going)")
        let there = (0..<20).map { _ in see(16, 648, 76, 102, 0.05) }
        check("옆에 서 있으면 숨은 것", there.last == .stowed && !there.contains(.live), "\(there)")
        let back = path.reversed().dropFirst().map { see($0.0, $0.1, $0.2, $0.3, 0.07) }
        check("돌아오는 동안도 담지 않음", !back.dropLast().contains(.live), "\(back)")
        check("제 크기로 돌아오면 이어짐", see(353, 486, 300, 261) == .live, "")
        // 창 나누기처럼 네 변이 함께 줄어도 자리를 잡으면 받아들인다.
        var first: Double?
        for i in 0..<30 { if see(600, 400, 200, 180, 0.02) == .live, first == nil { first = Double(i) * 0.02 } }
        check("한꺼번에 줄어든 창은 멈춘 뒤에 담음", first.map { $0 > 0.15 && $0 < 0.3 } == true, "\(first ?? -1)")
        check("한꺼번에 커진 창은 바로 담음", see(100, 100, 900, 700) == .live, "")
    }

    // MARK: 뺄 것

    private static func crowd(_ check: (String, Bool, String) -> Void) {
        let me = SeenWindow(id: 1, pid: 50, frame: CGRect(x: 100, y: 100, width: 600, height: 400))
        func at(_ id: CGWindowID, _ pid: pid_t = 50, _ layer: Int = 0, _ x: CGFloat, _ w: CGFloat, shown: Bool = true, titled: Bool = true) -> SeenWindow {
            SeenWindow(id: id, pid: pid, layer: layer, frame: CGRect(x: x, y: 150, width: w, height: 200), shown: shown, titled: titled)
        }
        let c = FilmCrowd.sort([me, at(2, 50, 0, 200, 300), at(3, 50, 0, 650, 700), at(4, 50, 101, 300, 200), at(5, 60, 0, 0, 900), at(6, 50, 0, 250, 200), at(7, 50, 0, 2000, 300, shown: false), at(8, getpid(), 25, 100, 600)], target: 1, first: [1, 6])
        check("같은 앱의 다른 창만 뺌", c.strangers == [3, 6, 7], "\(c.strangers)")
        check("창 안에 뜬 창과 메뉴는 남김", c.popups && !c.strangers.contains(2) && !c.strangers.contains(4), "")
        check("위에 겹친 창을 앎", c.covers == [3, 6], "\(c.covers)")
        check("위에 겹친 다른 앱을 앎", c.guests == [60, getpid()], "\(c.guests)")
        check("창을 띄운 앱을 적음", c.owners == [50, 60, getpid()], "\(c.owners)")
        let ours = FilmCrowd.sort([SeenWindow(id: 1, pid: getpid(), frame: me.frame), at(8, getpid(), 25, 100, 600), at(9, getpid(), 101, 100, 200)], target: 1, first: [1])
        check("Peeko의 창을 녹화할 때 우리 표시는 뺌", ours.strangers == [8], "\(ours.strangers)")
    }

    // MARK: 지켜보기

    private static func watch(_ check: (String, Bool, String) -> Void) {
        var now: SeenWindow? = SeenWindow(id: 7, pid: 9, frame: CGRect(x: 300, y: 300, width: 500, height: 400)), others: [SeenWindow] = []
        guard let w = WindowWatch(FilmTarget(id: 7, pid: 9, name: "여행 노트"), look: { _ in now }, all: { [now].compactMap { $0 } + others }) else { check("창 지켜보기", false, ""); return }
        var said: [String] = [], t = 0.0
        w.onMove = { said.append("옮김 \(Int($0.minX))") }; w.onState = { said.append("\($0)") }; w.onCrowd = { said.append("뺄 창 \($0.strangers.count)") }
        func tick(_ n: Int = 1) { for _ in 0..<n { t += 1 / 30; w.tick(at: t) } }
        tick(3); now?.frame.origin.x = 340; tick()
        others = [SeenWindow(id: 8, pid: 9, frame: CGRect(x: 0, y: 0, width: 900, height: 800))]; tick(3)
        now?.shown = false; tick(3); now?.shown = true; tick()
        now = nil; tick(2); let early = said.last; tick(4)
        check("옮김, 새 창, 숨음, 닫힘을 차례로 알림", said == ["옮김 340", "뺄 창 1", "hidden", "here", "gone"] && early == "here", "\(said)")
    }

    // MARK: 장면

    private static func buffer(_ w: Int, _ h: Int, _ paint: (CGContext) -> Void) -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &b)
        CVPixelBufferLockBaseAddress(b!, []); defer { CVPixelBufferUnlockBaseAddress(b!, []) }
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.clear(CGRect(x: 0, y: 0, width: w, height: h)); c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1); paint(c)
        return b!
    }
    private static func color(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> [Int] {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self) + y * CVPixelBufferGetBytesPerRow(b) + x * 4
        return [Int(p[2]), Int(p[1]), Int(p[0])]
    }
    private static func mix(_ dir: URL, _ check: (String, Bool, String) -> Void) {
        // 화면은 400×300pt, 한 pt에 두 화소. 창은 (100, 50)에 있는 200×120이고 왼쪽 위에 빨간 네모가 있다.
        func screen(_ r: CGRect) -> CVPixelBuffer {
            buffer(800, 600) { c in
                c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: r.minX * 2, y: r.minY * 2, width: r.width * 2, height: r.height * 2))
                c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: r.minX * 2, y: r.minY * 2, width: 20, height: 20))
            }
        }
        let at = CGRect(x: 100, y: 50, width: 200, height: 120), m = FilmMixer(FilmSeat(at.size, density: 2), at: at, dark: false)
        m.screen = CGSize(width: 400, height: 300); m.ask = { m.asked }
        let took = m.take(.init(buffer: screen(at), density: 2), bounds: at, at: 0)
        m.over = .init(buffer: buffer(800, 600) { $0.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); $0.fill(CGRect(x: 400, y: 200, width: 20, height: 20)) }, density: 2)
        guard took, let a = m.mix(clean: true), let clean = a.clean else { check("장면 만들기", false, "\(took)"); return }
        check("창만 꽉 차게 담음", CVPixelBufferGetWidth(a.main) == 400 && CVPixelBufferGetHeight(a.main) == 240 && color(a.main, 2, 2) == [255, 0, 0] && color(a.main, 30, 2) == [0, 0, 255] && color(a.main, 398, 238) == [0, 0, 255], "\(color(a.main, 2, 2)) \(color(a.main, 398, 238))")
        check("포인터는 얹고 원본에서는 뺌", color(a.main, 210, 110) == [0, 255, 0] && color(clean, 210, 110) == [0, 0, 255], "\(color(a.main, 210, 110)) \(color(clean, 210, 110))")
        // 옮기는 중이라 따로 물은 자리가 한 박자 늦어도 그림은 그대로다.
        let moved = at.offsetBy(dx: 37, dy: 21), after = m.take(.init(buffer: screen(moved), density: 2), bounds: moved, at: 0.02) ? m.mix(clean: false) : nil
        check("옮겨도 흔들리지 않음", after.map { color($0.main, 0, 0) == [255, 0, 0] && color($0.main, 19, 19) == [255, 0, 0] && color($0.main, 20, 0) == [0, 0, 255] } == true, "")
        // 같은 앱의 다른 창이 뜨면 테두리가 커진다. 뺄 때까지 담지 않는다.
        m.asked = moved
        check("다른 창이 끼어들면 기다림", !m.take(.init(buffer: screen(moved), density: 2), bounds: moved.insetBy(dx: -30, dy: -30), at: 0.04) && m.retry(at: 0.3), "")
        let small = CGRect(x: moved.minX, y: moved.minY, width: 100, height: 60); m.asked = small; m.over = nil
        let fit = m.take(.init(buffer: screen(small), density: 2), bounds: small, at: 0.4) ? m.mix(clean: false) : nil
        check("작아지면 남는 곳은 바탕", fit.map { color($0.main, 5, 5).allSatisfy { abs($0 - 241) < 3 } && color($0.main, 102, 62) == [255, 0, 0] && color($0.main, 298, 178) == [0, 0, 255] } == true, fit.map { "\(color($0.main, 5, 5)) \(color($0.main, 102, 62))" } ?? "")
        m.frozen = true
        check("숨은 동안은 받지 않음", !m.take(.init(buffer: screen(at), density: 2), bounds: at, at: 1), "")
        m.frozen = false; m.asked = at
        check("돌아오면 미뤄 둔 장면을 담음", m.retry(at: 1.1) && m.window == at, "\(m.window)")
    }

    // MARK: 고르기

    private static func pick(_ image: CGImage, _ dir: URL, _ check: (String, Bool, String) -> Void) async {
        guard let screen = NSScreen.main else { return }
        let place = CGRect(x: 0, y: 0, width: 1440, height: 1000), note = CGRect(x: 380, y: 420, width: 620, height: 420), memo = CGRect(x: 1060, y: 500, width: 300, height: 260)
        let v = SelectionView(screen: screen, image: image, mode: .record, windows: [(1, note), (2, memo), (3, CGRect(x: 60, y: 600, width: 200, height: 200))], hint: "점검", loupe: false, place: place)
        // 셋째 창은 고르기 전에 닫힌 것이다.
        v.targetOf = { $0 == 3 ? nil : FilmTarget(id: $0, pid: getpid(), name: $0 == 1 ? "여행 노트" : "이름이 아주아주 길어서 한 줄에 다 들어가지 않는 앱") }
        let p = KeyPanel.overlay(frame: CGRect(origin: CGPoint(x: -20000, y: -20000), size: place.size), level: .normal)
        p.contentView = v; p.orderFrontRegardless(); defer { p.close() }
        var result: SelectionResult?; v.onFinish = { result = $0 }
        func send(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) { p.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func click(_ x: CGFloat, _ y: CGFloat) { send(.leftMouseDown, x, y); send(.leftMouseUp, x, y) }
        func key(_ c: UInt16) { v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!) }
        click(600, 600); await Moment.pass(300)
        check("클릭하면 창을 고름", v.chosen?.id == 1 && v.selection == note && v.bar?.isHidden == false && v.handleBounds == .zero, "\(v.selection)")
        check("막대에 이름과 영역으로 단추", v.recording.window?.name == "여행 노트" && v.recording.frames[.area] != nil && v.recording.frames[.full] == nil, "\(v.recording.frames.keys)")
        EditorTest.snapshot(v, dir.appendingPathComponent("window-pick.png"))
        let steady = v.bar?.frame.size
        key(124); check("고른 창은 화살표로 옮기지 않음", v.selection == note && v.chosen != nil, "\(v.selection)")
        click(1200, 600); await Moment.pass(250)
        let f = v.recording.frames[.area] ?? .zero, more = v.recording.frames[.more] ?? .zero
        check("다른 창을 한 번 클릭해 바꿈", v.chosen?.id == 2 && v.selection == memo, "\(v.selection)")
        check("긴 이름에도 단추가 잘리지 않음", f.width > 70 && f.maxX < more.minX && v.bar?.frame.size == steady, "\(f) \(more)")
        EditorTest.snapshot(v, dir.appendingPathComponent("window-pick-long.png"))
        v.recording.onArea(); await Moment.pass(200)
        check("영역으로 바꾸면 그 자리 그대로", v.chosen == nil && v.selection == memo && v.handleBounds != .zero && v.recording.frames[.full] != nil && v.recording.width == 300, "\(v.selection)")
        send(.leftMouseDown, 500, 500); send(.leftMouseDragged, 700, 650); send(.leftMouseUp, 700, 650)
        check("끌면 전처럼 영역", v.chosen == nil && v.selection == CGRect(x: 500, y: 500, width: 200, height: 150), "\(v.selection)")
        v.clear(); click(100, 700)
        check("사라진 창은 그 자리를 영역으로", v.chosen == nil && v.selection.width == 200, "\(v.selection)")
        v.choose(1); key(36)
        if case let .film(action, t, r, _)? = result { check("Return으로 그 창을 녹화", action == .record && t.id == 1 && r == note, "\(r)") } else { check("Return으로 그 창을 녹화", false, "") }
    }

    // MARK: 녹화 중 표시

    private static func signs(_ dir: URL, _ check: (String, Bool, String) -> Void) async {
        let t = FilmTarget(id: 1, pid: 1, name: "여행 노트")
        var sizes: [CGSize] = []
        for (i, away) in [false, true].enumerated() {
            let film = dir.appendingPathComponent("window-sign-\(i).mov")
            try? FileManager.default.removeItem(at: film); defer { try? FileManager.default.removeItem(at: film) }
            guard let r = try? Recorder.rehearse(film, hears: false, window: t, away: away) else { check("녹화 표시", false, ""); return }
            r.ready = true; r.elapsed = 31
            check(away ? "숨었다고 알림" : "창 이름을 알림", r.caption == (away ? "창이 숨어 있음" : "여행 노트"), r.caption ?? "")
            let host = FirstMouseHost(rootView: RecorderPanel(model: r)); host.frame.size = host.fittingSize; sizes.append(host.frame.size)
            let p = KeyPanel.overlay(frame: CGRect(origin: CGPoint(x: -20000, y: -20000), size: host.frame.size), level: .normal); p.contentView = host; p.orderFrontRegardless()
            await Moment.pass(250); EditorTest.snapshot(host, dir.appendingPathComponent("window-sign-\(i).png")); p.close()
        }
        check("숨어도 막대 폭은 그대로", sizes.count == 2 && sizes[0] == sizes[1], "\(sizes)")
    }
}
