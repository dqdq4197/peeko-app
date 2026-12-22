import AppKit
import AVFoundation
import SwiftUI

/// 카드 자동 닫기 시간. 만지는 동안은 멈추고, 손을 떼면 처음부터 다시 센다.
struct AutoClose {
    let limit: TimeInterval
    private(set) var passed: TimeInterval = 0
    init(limit: TimeInterval) { self.limit = limit }
    /// 닫을 때가 되면 true.
    mutating func advance(_ dt: TimeInterval, inUse: Bool) -> Bool {
        passed = inUse ? 0 : passed + dt
        return limit > 0 && passed >= limit
    }
}

/// 최근에 닫은 카드. 마지막에 닫은 것부터 꺼낸다.
struct ClosedCards {
    private var urls: [URL] = []
    mutating func push(_ url: URL) {
        urls.removeAll { $0 == url }
        urls.append(url)
        if urls.count > 20 { urls.removeFirst() }
    }
    mutating func pop(where usable: (URL) -> Bool) -> URL? {
        while let u = urls.popLast() { if usable(u) { return u } }
        return nil
    }
}

/// 화면 왼쪽 아래에 쌓이는 캡처 카드.
@MainActor
final class QuickAccess: NSObject, NSWindowDelegate {
    static let shared = QuickAccess()
    private struct Item { let panel: KeyPanel, card: CardView, mover: CardMover; var timer = AutoClose(limit: 0) }
    private var items: [Item] = []
    private(set) var screen: NSScreen?
    /// 카드를 놓을 때의 활성 화면. 이것이 바뀔 때만 옮겨서, 마우스가 있던 화면에 띄운 카드가 바로 튀어 가지 않는다.
    private var activeID: CGDirectDisplayID?
    private var moving = 0
    /// 점검할 때만 바꾼다.
    var active: () -> NSScreen? = { ActiveScreen.current() }
    var frames: [CGRect] { items.map(\.panel.frame) }
    var cards: [CardView] { items.map(\.card) }
    private var stashed = false
    private var tab: KeyPanel?
    private let limit = 4
    private var closed = ClosedCards()
    private var clock: Timer?

    private override init() {
        super.init()
        let space = NSWorkspace.shared.notificationCenter
        for (center, name) in [(space, NSWorkspace.didActivateApplicationNotification), (space, NSWorkspace.activeSpaceDidChangeNotification),
                               (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let screens = n.name == NSApplication.didChangeScreenParametersNotification
                // 앱이 바뀐 직후에는 창 순서가 아직 옛것일 수 있다.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { if screens { self?.screensChanged() } else { self?.follow() } }
            }
        }
    }

    // MARK: 활성 화면 따라가기

    func follow() {
        guard !items.isEmpty, UserDefaults.standard.bool(forKey: Pref.cardFollows), let to = active(), to.displayID != activeID,
              !items.contains(where: { $0.card.inUse }) else { return }
        activeID = to.displayID
        if to.displayID != screen?.displayID { move(to: to) }
    }
    /// 모니터 사이를 가로지르지 않고, 옅어진 뒤 새 화면의 왼쪽에서 다시 들어온다.
    private func move(to next: NSScreen) {
        moving += 1
        let mine = moving
        if stashed {
            screen = next
            tab?.setFrameOrigin(base)
            for item in items { item.mover.follow(CGPoint(x: base.x, y: base.y - 110 - Self.margin), alpha: 0) }
            return
        }
        for item in items {
            let p = item.panel.frame.origin
            item.mover.go(to: CGPoint(x: p.x - 24, y: p.y), alpha: 0, response: 0.3, damping: 1, fade: 26)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16)) { [weak self] in
            guard let self, moving == mine else { return }
            screen = next
            for (i, item) in items.reversed().enumerated() {
                item.card.setHover(false)
                item.mover.follow(CGPoint(x: base.x - (leftEdge == nil ? 90 : 30), y: target(i).y), alpha: 0)
            }
            layout()
        }
    }
    /// 카드가 있던 모니터를 뽑거나 배치를 바꿨을 때.
    private func screensChanged() {
        guard !items.isEmpty else { return }
        let id = screen?.displayID
        if let same = NSScreen.screens.first(where: { $0.displayID == id }) { screen = same; tab?.setFrameOrigin(base); layout() }
        else if let to = active() ?? NSScreen.main { activeID = to.displayID; move(to: to) }
    }

    /// 마지막에 닫은 카드를 다시 꺼낸다. 앱을 새로 켠 뒤라면 가장 최근 캡처를 꺼낸다.
    func restoreLast() {
        let shown = Set(items.map(\.card.url))
        let usable = { (u: URL) in !shown.contains(u) && FileManager.default.fileExists(atPath: u.path) }
        if let url = closed.pop(where: usable) ?? Library.recent(limit + 1).first(where: usable) { show(url) }
        else if stashed { unstash() }
        else { HUD.show("다시 보여 줄 캡처가 없습니다") }
    }

    func show(_ url: URL) {
        if items.contains(where: { $0.card.url == url }) { if stashed { unstash() }; return }
        moving += 1
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        activeID = active()?.displayID
        let card = makeCard(url)
        let panel = KeyPanel.overlay(frame: card.frame, level: .floating)
        CardView.softShadow(panel)
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.contentView = card
        panel.initialFirstResponder = card
        panel.delegate = self
        let mover = CardMover(panel, at: CGPoint(x: base.x - (leftEdge == nil ? 90 : 30), y: base.y), alpha: 0)
        items.append(Item(panel: panel, card: card, mover: mover, timer: AutoClose(limit: UserDefaults.standard.double(forKey: Pref.cardSeconds))))
        startClock()
        if items.count > limit { close(items[0].card) }
        panel.orderFrontRegardless()
        if stashed { unstash() } else { layout() }
    }

    private func makeCard(_ url: URL) -> CardView {
        let isImage = url.pathExtension == "png", isMovie = url.pathExtension == "mov"
        let ref = WeakCard()
        let close = { [weak self] in if let c = ref.card { self?.close(c) } }
        let open = {
            if isImage { if AnnotateWindow.open(url) { close() } }
            else if isMovie { MovieEditor.open(url, opened: close) }
            else { NSWorkspace.shared.open(url) }
        }
        let copy = { Library.copyToPasteboard(url); HUD.show("복사했습니다"); close() }
        let save = {
            do { _ = try Library.saveToDesktop(url); HUD.show("데스크탑에 저장했습니다"); close() }
            catch { HUD.show(error.localizedDescription) }
        }
        let pin = { PinWindow.show(url); close() }
        let read = { OCR.copyText(from: url) }
        let gif = { [weak self] in self?.convert(url, close: close) ?? () }
        let preview = { if isImage { PreviewWindow.toggle(url) } else { NSWorkspace.shared.open(url) } }

        var corner = [CardView.Action(title: "닫기", symbol: "xmark", run: close)]
        if isImage { corner.append(.init(title: "화면에 고정", symbol: "pin.fill", run: pin)) }
        var bar = [CardView.Action(title: isImage || isMovie ? "편집" : "열기", symbol: isImage ? "pencil" : isMovie ? "scissors" : "play.fill", run: open),
                   .init(title: "복사", symbol: "doc.on.doc.fill", run: copy),
                   .init(title: "데스크탑에 저장", symbol: "square.and.arrow.down.fill", run: save)]
        if isImage { bar.append(.init(title: "텍스트 복사", symbol: "text.viewfinder", run: read)) }
        if isMovie { bar.append(.init(title: "GIF로 변환", symbol: "photo.stack.fill", run: gif)) }

        let card = CardView(url: url, thumbnail: Self.thumbnail(url), hint: isImage || isMovie ? "더블클릭해서 편집" : "더블클릭해서 열기",
                            corner: corner, bar: bar, size: CardView.size)
        ref.card = card
        card.onOpen = open; card.onClose = close; card.onPreview = preview; card.onCopy = copy; card.onSave = save
        card.onSwipe = { [weak self] d in self?.drag(ref.card, d) }
        card.leftScreenEdge = { [weak self] in self?.leftEdge }
        card.onSwipeEnd = { [weak self] result, velocity in
            guard let self, let c = ref.card else { return }
            switch result {
            case .dismiss: self.close(c, velocity: velocity)
            case .stash: self.stash()
            case .none: self.layout(released: c, velocity: velocity)
            }
        }
        card.makeMenu = { [weak self] in
            let menu = NSMenu()
            for a in bar { menu.addItem(BlockItem(a.title, a.run)) }
            if isMovie { menu.addItem(BlockItem("재생", preview)) }
            if isImage {
                menu.addItem(BlockItem("화면에 고정", pin))
                menu.addItem(BlockItem("크게 보기", preview))
            }
            menu.addItem(BlockItem("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
            menu.addItem(.separator())
            menu.addItem(BlockItem("카드 잠시 숨기기") { self?.stash() })
            menu.addItem(BlockItem("모두 데스크탑에 저장") { self?.saveAll() })
            menu.addItem(BlockItem("모두 닫기") { self?.closeAll() })
            return menu
        }
        return card
    }

    // MARK: 배치

    /// 화면 가장자리에서 띄우는 거리.
    static let margin: CGFloat = 40
    private var base: CGPoint {
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        return CGPoint(x: area.minX + Self.margin, y: area.minY + Self.margin)
    }
    /// 아래에서 i번째 자리. 최근 카드가 맨 아래에 오고, 크기가 섞여 있어도 겹치지 않는다.
    private func target(_ i: Int) -> CGPoint {
        CGPoint(x: base.x, y: base.y + items.reversed().prefix(i).reduce(0) { $0 + $1.card.frame.height + 12 })
    }
    /// 왼쪽에 이어진 모니터가 있으면 그 경계. 없으면 화면 밖으로 마음껏 내보내도 된다.
    private var leftEdge: CGFloat? {
        guard let f = (screen ?? NSScreen.main)?.frame else { return nil }
        return NSScreen.screens.contains { $0.frame.maxX <= f.minX + 1 && $0.frame.minY < f.maxY && $0.frame.maxY > f.minY } ? f.minX : nil
    }
    /// 왼쪽 모니터로 넘어가 보이지 않게, 카드의 절반이 넘게 경계를 지나지 못하게 한다.
    private func held(_ x: CGFloat, _ card: CardView) -> CGFloat {
        guard let edge = leftEdge else { return x }
        let stop = edge - card.frame.width * 0.3
        return x >= stop ? x : stop - card.frame.width * 0.15 * (1 - exp((x - stop) / 60))
    }
    private func layout(released: CardView? = nil, velocity: CGVector = .zero) {
        guard !stashed else { return }
        for (i, item) in items.reversed().enumerated() {
            // 위쪽 카드일수록 조금 늦게 따라와 줄지어 움직이는 느낌을 준다.
            item.mover.go(to: target(i), alpha: 1, velocity: item.card === released ? velocity : nil,
                          response: 0.44 + CGFloat(i) * 0.05) {
                // 카드가 움직여 마우스 아래로 들어오거나 빠져나간 경우를 맞춘다.
                item.card.setHover(item.panel.isVisible && item.panel.frame.contains(NSEvent.mouseLocation))
            }
        }
    }
    private func drag(_ card: CardView?, _ d: CGSize) {
        guard let i = items.reversed().map(\.card).firstIndex(where: { $0 === card }) else { return }
        let item = Array(items.reversed())[i], p = target(i)
        item.mover.follow(CGPoint(x: held(p.x + d.width, item.card), y: p.y - d.height), alpha: max(0.35, 1 - max(-d.width, d.height, 0) / 320))
    }

    // MARK: 닫기와 숨기기

    /// 밀던 속도를 이어받아 왼쪽으로 빠져나간다.
    private func close(_ card: CardView, velocity: CGVector = .zero) {
        guard let i = items.firstIndex(where: { $0.card === card }) else { return }
        let item = items.remove(at: i), from = item.panel.frame.origin
        closed.push(card.url)
        item.panel.ignoresMouseEvents = true
        let beside = leftEdge != nil
        item.mover.go(to: CGPoint(x: held(from.x - card.frame.width - Self.margin - 20, card), y: from.y), alpha: 0,
                      velocity: CGVector(dx: max(beside ? -500 : -2600, min(0, velocity.dx)), dy: 0),
                      response: beside ? 0.36 : 0.5, damping: 1, fade: beside ? 18 : 13) { item.panel.close() }
        layout()
    }
    private func closeAll() { items.map(\.card).forEach { close($0) } }
    private func saveAll() {
        var saved = 0
        for item in items { if (try? Library.saveToDesktop(item.card.url)) != nil { saved += 1; close(item.card) } }
        HUD.show(items.isEmpty ? "데스크탑에 \(saved)개 저장했습니다" : "\(items.count)개는 저장하지 못했습니다")
    }

    /// 카드를 아래로 내려 두고 작은 탭만 남긴다.
    private func stash() {
        guard !stashed, !items.isEmpty else { return }
        stashed = true
        for item in items {
            item.card.setHover(false)
            let p = item.panel.frame.origin
            item.mover.go(to: CGPoint(x: p.x, y: p.y - 110 - Self.margin), alpha: 0, response: 0.5, damping: 1, fade: 14) { [weak self] in
                if self?.stashed == true { item.panel.orderOut(nil) }
            }
        }
        let button = NSHostingView(rootView: Button { [weak self] in self?.unstash() } label: {
            Label("카드 \(items.count)장", systemImage: "chevron.up").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.75), in: Capsule())
        }.buttonStyle(.plain).accessibilityLabel("숨긴 카드 다시 보기"))
        let p = KeyPanel.overlay(frame: CGRect(origin: base, size: button.fittingSize), level: .floating)
        p.contentView = button
        p.orderFrontRegardless()
        tab = p
    }
    private func unstash() {
        stashed = false
        tab?.close(); tab = nil
        items.forEach { $0.panel.orderFrontRegardless() }
        layout()
    }

    // MARK: 자동 닫기

    private func startClock() {
        guard clock == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick(0.5) } }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }
    private func tick(_ dt: TimeInterval) {
        if items.isEmpty { clock?.invalidate(); clock = nil; return }
        follow()   // 같은 앱의 다른 창으로 옮긴 것은 알림이 오지 않는다
        var expired: [CardView] = []
        for i in items.indices where items[i].timer.advance(dt, inUse: stashed || converting.contains(items[i].card.url) || items[i].card.inUse) {
            expired.append(items[i].card)
        }
        for card in expired {
            if UserDefaults.standard.bool(forKey: Pref.cardSaves) {
                do { _ = try Library.saveToDesktop(card.url) } catch {
                    HUD.show("자동 저장 실패: \(error.localizedDescription)")
                    continue   // 저장하지 못한 카드는 남겨 둔다.
                }
            }
            close(card)
        }
    }
    /// 설정을 바꾸면 떠 있는 카드에도 새 시간을 적용한다.
    func updateTimers() {
        let limit = UserDefaults.standard.double(forKey: Pref.cardSeconds)
        for i in items.indices { items[i].timer = AutoClose(limit: limit) }
    }

    func windowDidBecomeKey(_ n: Notification) { ((n.object as? NSWindow)?.contentView as? CardView)?.refreshColors() }
    func windowDidResignKey(_ n: Notification) { ((n.object as? NSWindow)?.contentView as? CardView)?.refreshColors() }

    private var converting: Set<URL> = []
    private func convert(_ url: URL, close: @escaping () -> Void) {
        guard converting.insert(url).inserted else { return }
        HUD.show("GIF로 변환하는 중…")
        Task {
            do {
                let out = Library.newURL("gif")
                try await GIF.convert(url, to: out)
                show(out)
                close()
            } catch { HUD.show("GIF 변환 실패: \(error.localizedDescription)") }
            converting.remove(url)
        }
    }

    static func thumbnail(_ url: URL) -> NSImage {
        if ["mov", "mp4"].contains(url.pathExtension) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 600, height: 600)
            if let image = try? gen.copyCGImage(at: .zero, actualTime: nil) { return NSImage(cgImage: image, size: .zero) }
        }
        return NSImage(contentsOf: url) ?? NSWorkspace.shared.icon(forFile: url.path)
    }
}

@MainActor private final class WeakCard { weak var card: CardView? }

private final class BlockItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// 카드에서 Space로 여는 크게 보기. 클릭, Space, Esc로 닫는다.
@MainActor
enum PreviewWindow {
    private static var panel: KeyPanel?
    static func toggle(_ url: URL) {
        if panel != nil { close(); return }
        guard let (image, scale) = Library.loadImage(url),
              let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame else { return }
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, area.width * 0.8 / size.width, area.height * 0.8 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        let p = KeyPanel.overlay(frame: frame.insetBy(dx: size.width * 0.04, dy: size.height * 0.04), level: .floating)
        p.hasShadow = true
        let view = PreviewView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.cornerRadius = 8
        view.layer?.masksToBounds = true
        p.contentView = view
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(view)
        panel = p
        Motion.move(p, to: frame, alpha: 1, seconds: 0.2, curve: Motion.smooth)
    }
    static func close() {
        guard let p = panel else { return }
        panel = nil
        Motion.move(p, to: p.frame, alpha: 0, seconds: 0.12, curve: Motion.leave) { p.close() }
    }
}

private final class PreviewView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { PreviewWindow.close() }
    override func keyDown(with event: NSEvent) {
        if [49, 53].contains(event.keyCode) { PreviewWindow.close() } else { super.keyDown(with: event) }
    }
}

/// 잠깐 나타났다 사라지는 알림.
@MainActor
enum HUD {
    private static var panel: KeyPanel?
    static func show(_ text: String) {
        panel?.close()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        if IslandStyle.load(.standard).usesIsland(on: screen) { Island.on(screen).toast(text); return }
        let label = NSHostingView(rootView: Text(text).font(.system(size: 14, weight: .medium)).lineLimit(3)
            .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
            .background(.black.opacity(0.8), in: Capsule()))
        let size = label.fittingSize
        let p = KeyPanel.overlay(frame: CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 90,
                                               width: size.width, height: size.height), level: .statusBar)
        p.ignoresMouseEvents = true
        p.contentView = label
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if panel === p { p.close(); panel = nil } }
    }
}

/// 항상 위에 떠 있는 이미지. 드래그로 옮기고, 스크롤로 투명도, 더블클릭으로 닫는다.
@MainActor
enum PinWindow {
    private static var pins: [KeyPanel] = []
    /// rect를 주면 찍은 자리에 원래 크기 그대로 얹는다.
    @discardableResult
    static func show(_ url: URL, over rect: CGRect? = nil) -> NSWindow? {
        guard let (image, scale) = Library.loadImage(url) else { return nil }
        let screen = NSScreen.main!
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, screen.visibleFrame.width * 0.6 / size.width, screen.visibleFrame.height * 0.6 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let p = KeyPanel.overlay(frame: CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                               width: size.width, height: size.height), level: .floating)
        if let rect { p.setFrame(rect, display: false); size = rect.size }
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        let view = PinView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.onClose = { [weak p] in
            guard let p else { return }
            Capture.visibleWindows.remove(CGWindowID(p.windowNumber))
            p.close()
            pins.removeAll { $0 === p }
        }
        p.contentView = view
        p.orderFrontRegardless()
        Capture.visibleWindows.insert(CGWindowID(p.windowNumber))
        pins.append(p)
        return p
    }
}

private final class PinView: NSView {
    var onClose: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func scrollWheel(with event: NSEvent) {
        guard let w = window else { return }
        w.alphaValue = min(1, max(0.2, w.alphaValue + event.scrollingDeltaY * 0.01))
    }
    override func mouseUp(with event: NSEvent) { if event.clickCount == 2 { onClose?() } }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onClose?() } }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: "고정 해제", action: #selector(closePin), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }
    @objc private func closePin() { onClose?() }
}
