@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 홈페이지의 첫 장면. 꾸며 낸 바탕화면을 창 하나에 그리고, 그 위에 진짜 선택 화면과 녹화 막대, 캡처 카드를 올려 찍는다.
/// 사용자의 화면은 담기지 않는다. 폴더에 wall.jpg(바탕화면), screen.mov(앱 화면), snap.png(캡처할 화면), pointer.json을 둔다.
@MainActor
enum ShowStage {
    private final class Root: NSView {
        weak var aim: SelectionView?
        override func mouseMoved(with event: NSEvent) { aim?.point(at: event.locationInWindow) }
    }
    private final class Board: NSWindow { override var canBecomeKey: Bool { true } }
    private struct Path: Decodable { var spots: [[Double]], presses: [[Double]] }
    private static let size = CGSize(width: 1440, height: 900), app = CGRect(x: 200, y: 188, width: 1040, height: 650)

    static func run(_ name: String, _ dir: URL, _ frames: URL) async {
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        // 사용자가 켜 둔 카메라나 마이크가 막대에 보이거나 켜지지 않게 한다.
        let suite = "peeko-film"; UserDefaults().removePersistentDomain(forName: suite); FaceCam.defaults = UserDefaults(suiteName: suite)!
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true); try? FileManager.default.removeItem(at: RawStore.folder)
        PictureStore.folder = dir.appendingPathComponent("pictures", isDirectory: true)
        guard let screen = NSScreen.main else { say("화면 없음"); return }
        let w = Board(contentRect: CGRect(origin: CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.title = "무대"; w.appearance = NSAppearance(named: .aqua)
        let root = Root(frame: CGRect(origin: .zero, size: size)); root.wantsLayer = true; w.contentView = root
        let wall = CALayer(); wall.frame = root.bounds; wall.contents = NSImage(contentsOf: frames.appendingPathComponent("wall.jpg")); wall.contentsGravity = .resizeAspectFill; root.layer?.addSublayer(wall)
        let shade = CALayer(); shade.frame = app; shade.backgroundColor = .white; shade.cornerRadius = 12; shade.shadowOpacity = 0.35; shade.shadowRadius = 34; shade.shadowOffset = CGSize(width: 0, height: -16); root.layer?.addSublayer(shade)
        let player = AVPlayer(url: frames.appendingPathComponent("screen.mov")), film = AVPlayerLayer(player: player)
        film.frame = app; film.cornerRadius = 12; film.masksToBounds = true; film.videoGravity = .resize; root.layer?.addSublayer(film); player.isMuted = true; player.actionAtItemEnd = .pause
        if name == "snap" { await player.seek(to: CMTime(seconds: 14.2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        w.orderFrontRegardless()
        do {
            try await Task.sleep(for: .seconds(1.2))
            let path = try JSONDecoder().decode(Path.self, from: Data(contentsOf: frames.appendingPathComponent("pointer.json")))
            let s = Set(w: w, root: root, screen: screen, player: player, path: path, dir: dir, frames: frames, say: say)
            try await ShowFilm.roll(w, dir, color: 0, chrome: false, dress: { $0.backdrop = nil; $0.ratio = nil; $0.padding = 0; $0.corner = 0; $0.shadow = 0 }, say, play: { hand, _, _ in
                hand.hovers = true
                if name == "snap" { await snap(s, hand) } else { await open(s, hand) }
            }, after: {})
        } catch { say("오류 \(error)") }
    }

    @MainActor private struct Set {
        let w: NSWindow, root: Root, screen: NSScreen, player: AVPlayer, path: Path, dir: URL, frames: URL, say: (String) -> Void
        /// 앱 화면 속 자리(0~1)를 무대의 왼쪽 위에서 잰 자리로.
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: app.minX + x * app.width, y: size.height - app.maxY + y * app.height) }
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: size.height - p.y) }
        func shot(_ n: String) async { if let i = try? await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 1) { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(n).png"), scale: 1) } }
        /// 지금 무대를 찍어 진짜 선택 화면을 올린다.
        func aim(_ mode: SelectionOverlay.Mode, _ hint: String) async throws -> SelectionView {
            let image = try await Capture.image(ofWindow: CGWindowID(w.windowNumber), scale: 2)
            let v = SelectionView(screen: screen, image: image, mode: mode, windows: [(id: 1, frame: app.offsetBy(dx: w.frame.minX, dy: w.frame.minY))], hint: hint, loupe: true, place: w.frame)
            root.addSubview(v); root.aim = v; w.makeFirstResponder(v); return v
        }
        /// 영상이 흐르는 동안 녹화해 둔 포인터의 길을 따라간다.
        func follow(_ hand: ShowFilm.Hand, from a: Double, to b: Double) async {
            hand.hovers = false; player.play(); let t0 = hand.now; var left = path.presses.filter { $0[0] >= a && $0[0] < b }
            while true {
                let t = a + hand.now - t0; if t >= b { break }
                if let p = path.spots.last(where: { $0[0] <= t }) { hand.at = place(p[1], p[2]); hand.spots.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, shape: 0)) }
                if let p = left.first, p[0] <= t { left.removeFirst(); hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1)) }
                try? await Task.sleep(for: .milliseconds(7))
            }
            player.pause(); hand.hovers = true
        }
        /// 찍은 뒤 구석에 뜨는 카드. 진짜 카드처럼 왼쪽 밖에서 들어온다.
        func card(_ thumb: NSImage, movie: Bool) -> CardView {
            func a(_ t: String, _ s: String) -> CardView.Action { .init(title: t, symbol: s, run: {}) }
            let c = CardView(url: dir.appendingPathComponent(movie ? "녹화.mov" : "캡처.png"), thumbnail: thumb, hint: "더블클릭해서 편집", corner: [a("닫기", "xmark")] + (movie ? [] : [a("화면에 고정", "pin.fill")]),
                             bar: [a("편집", movie ? "scissors" : "pencil"), a("복사", "doc.on.doc.fill"), a("데스크탑에 저장", "square.and.arrow.down.fill"), movie ? a("GIF로 변환", "photo.stack.fill") : a("텍스트 복사", "text.viewfinder")], size: CardView.normalSize)
            // 카드는 스스로 모서리를 자르므로 그림자는 뒤에 따로 둔다.
            let holder = NSView(frame: CGRect(origin: CGPoint(x: 40, y: 40), size: c.frame.size)); holder.wantsLayer = true
            holder.shadow = { let s = NSShadow(); s.shadowBlurRadius = 24; s.shadowOffset = CGSize(width: 0, height: -8); s.shadowColor = .black.withAlphaComponent(0.4); return s }()
            holder.addSubview(c); root.addSubview(holder)
            let m = CASpringAnimation(keyPath: "transform.translation.x"); m.fromValue = -300; m.toValue = 0; m.damping = 22; m.stiffness = 210; m.duration = m.settlingDuration; holder.layer?.add(m, forKey: "in")
            return c
        }
        func edit(_ c: CardView, _ hand: ShowFilm.Hand) async {
            await hand.wait(0.7); await hand.go(CGPoint(x: 150, y: size.height - 120), 0.8)
            if let e = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
                c.mouseEntered(with: e); await hand.wait(0.45); await hand.go(CGPoint(x: 40 + 53, y: size.height - 40 - 25), 0.5); c.buttons.first { $0.frame.minX < 60 && $0.frame.minY < 40 }?.mouseEntered(with: e)
            }
            await hand.wait(0.5); await shot("card"); hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1)); await hand.wait(0.7)
        }
    }

    /// 창을 골라 녹화하고, 구석에 뜬 카드에서 편집을 누른다.
    private static func open(_ s: Set, _ hand: ShowFilm.Hand) async {
        s.say("MARK open \(hand.now)"); await hand.wait(0.5)
        guard let v = try? await s.aim(.record, "녹화할 영역을 드래그하거나 창을 클릭하세요") else { s.say("선택 화면 없음"); return }
        var picked: CGRect?; v.onFinish = { switch $0 { case let .adjusted(_, r, _, _, _)?: picked = r; case let .film(_, _, r, _)?: picked = r; default: break } }
        await hand.go(CGPoint(x: 720, y: 430), 0.9); await hand.wait(0.4); await s.shot("aim"); await hand.click(CGPoint(x: 700, y: 440), 0.3); await hand.wait(0.7); await s.shot("bar")
        guard let bar = v.subviews.first(where: { !($0 is RecordPopupHost) }), let f = v.recording.frames[.video] else { s.say("막대 없음"); return }
        await hand.click(s.flip(CGPoint(x: bar.frame.minX + f.midX, y: bar.frame.maxY - f.midY)), 0.9); await hand.wait(0.25)
        guard let picked else { s.say("고른 곳 없음"); return }
        let rect = picked.offsetBy(dx: -s.w.frame.minX, dy: -s.w.frame.minY), marks = AreaMarks(picked), r = Recorder.shown(picked, on: s.screen)
        s.root.aim = nil; v.removeFromSuperview()
        if let m = marks.panel?.contentView { marks.panel?.contentView = nil; m.frame = rect.insetBy(dx: -24, dy: -24); s.root.addSubview(m) }; marks.close()
        let panel = FirstMouseHost(rootView: RecorderPanel(model: r)); panel.frame.size = panel.fittingSize; panel.frame.origin = CGPoint(x: (rect.midX - panel.frame.width / 2).rounded(), y: rect.minY - panel.frame.height - 12); s.root.addSubview(panel)
        await hand.wait(0.35); marks.set(.active); r.ready = true
        let clock = Task { @MainActor in while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { r.elapsed += 1 } } }
        await hand.go(s.place(s.path.spots[0][1], s.path.spots[0][2]), 0.7); s.say("MARK play \(hand.now)"); await s.follow(hand, from: 0, to: 5.2); await s.shot("rec")
        // 기다리는 동안은 건너뛴다. 이 사이는 잘라 낸다.
        s.say("MARK cut \(hand.now)"); await s.player.seek(to: CMTime(seconds: 11, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); r.elapsed = 12; await hand.wait(0.3)
        s.say("MARK back \(hand.now)"); await s.follow(hand, from: 11, to: 14.4)
        let p = panel.frame; await hand.click(CGPoint(x: p.minX + 5 + 8 + 57 + 4 + 2 + 28 + 2 + 15, y: size.height - p.midY), 0.9); await s.shot("stop"); clock.cancel(); await hand.wait(0.12)
        panel.removeFromSuperview(); s.root.subviews.forEach { $0.removeFromSuperview() }
        if let i = NSImage(contentsOf: s.frames.appendingPathComponent("snap.png")) { await s.edit(s.card(i, movie: true), hand) }
        s.say("MARK end \(hand.now)")
    }

    /// 화면의 한 곳만 끌어서 캡처한다.
    private static func snap(_ s: Set, _ hand: ShowFilm.Hand) async {
        s.say("MARK snap \(hand.now)"); await hand.wait(0.4)
        guard let v = try? await s.aim(.area, "캡처할 영역을 드래그하거나 창을 클릭하세요") else { s.say("선택 화면 없음"); return }
        var cut: CGImage?; v.onFinish = { if case let .area(_, _, i)? = $0 { cut = i } }
        let a = s.place(766.0 / 1120, 100.0 / 700), b = s.place(1036.0 / 1120, 352.0 / 700)
        await hand.go(a, 1); await hand.wait(0.35); await s.shot("loupe"); hand.press(); await hand.go(b, 1.1, bend: 0); await hand.wait(0.25); await s.shot("drag"); hand.lift(); await hand.wait(0.1)
        s.root.aim = nil; v.removeFromSuperview()
        guard let cut else { s.say("캡처 없음"); return }
        try? Library.writePNG(cut, to: s.dir.appendingPathComponent("cut.png"), scale: 2)
        await s.edit(s.card(NSImage(cgImage: cut, size: CGSize(width: cut.width / 2, height: cut.height / 2)), movie: false), hand); s.say("MARK end \(hand.now)")
    }
}
