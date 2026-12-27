@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 보관함, 이어서 편집, 되살리기, 정리를 보여 주는 영상. 꾸며 낸 바탕화면과 폴더 창 위에 진짜 설정 창과 편집 창을 올려 찍는다.
/// 사용자의 보관함을 건드리지 않게 CFFIXED_USER_HOME을 준 채로만 켠다. 폴더에 wall.jpg, share.png, snap.png, screen.mov, take.mov, pointer.json을 둔다.
@MainActor
enum ShowVault {
    private final class Board: NSWindow { override var canBecomeKey: Bool { true } }
    private struct Path: Decodable { var spots: [[Double]], presses: [[Double]] }
    static let size = CGSize(width: 1440, height: 900)

    /// 이 앱의 창만 보이는 화면. 사용자가 켜 둔 Peeko와 다른 앱은 빠진다.
    static func filter() async throws -> (SCContentFilter, CGRect) {
        let c = try await Capture.content(), id = (NSScreen.main!.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
        guard let app = c.applications.first(where: { $0.processID == getpid() }), let d = c.displays.first(where: { $0.displayID == id }) else { throw CaptureError("찍을 화면 없음") }
        return (SCContentFilter(display: d, including: [app], exceptingWindows: []), NSScreen.main!.frame)
    }

    // MARK: 폴더 창

    final class Folder: ObservableObject {
        @Published var url: URL { didSet { look() } }
        @Published var files: [URL] = []
        @Published var picked: String?
        @Published var pen: String?
        private var faces: [String: NSImage] = [:]
        init(_ u: URL) { url = u; look() }
        func look() {
            let now = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if now.map(\.path) != files.map(\.path) { withAnimation(.snappy(duration: 0.35)) { files = now } }
        }
        func face(_ u: URL) -> NSImage {
            if let i = faces[u.path] { return i }
            var i: NSImage?
            if u.pathExtension == "png" { i = NSImage(contentsOf: u) }
            if u.pathExtension == "mov" { let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.maximumSize = CGSize(width: 400, height: 400); i = (try? g.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil)).map { NSImage(cgImage: $0, size: .zero) } }
            let out = i ?? { let n = NSWorkspace.shared.icon(for: u.hasDirectoryPath ? .folder : .data); n.size = CGSize(width: 128, height: 128); return n }()
            faces[u.path] = out; return out
        }
        /// 폴더 창 안에서 그 파일이 놓인 자리.
        func place(_ name: String) -> CGPoint? { files.firstIndex { $0.lastPathComponent == name }.map { CGPoint(x: 20 + 150 * CGFloat($0 % 4) + 75, y: 24 + 150 * CGFloat($0 / 4) + 48) } }
    }
    private struct FolderView: View {
        @ObservedObject var f: Folder
        var body: some View {
            ZStack(alignment: .topLeading) {
                Color(nsColor: .textBackgroundColor)
                ForEach(Array(f.files.enumerated()), id: \.element.path) { i, u in
                    let on = f.picked == u.lastPathComponent, art = u.pathExtension == "png" || u.pathExtension == "mov"
                    VStack(spacing: 6) {
                        Group {
                            if u.pathExtension == "peeko" {
                                ZStack { RoundedRectangle(cornerRadius: 10).fill(.white).shadow(color: .black.opacity(0.25), radius: 3, y: 1); Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52) }.frame(width: 66, height: 84)
                            } else { Image(nsImage: f.face(u)).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: art ? 4 : 0)).shadow(color: .black.opacity(art ? 0.25 : 0), radius: 2, y: 1) }
                        }.frame(width: 112, height: 84).padding(5).background(on ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        if on, let p = f.pen {
                            Text(p + "|").font(.system(size: 12)).lineLimit(1).padding(.horizontal, 4).padding(.vertical, 1).background(.white).overlay { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) }.foregroundStyle(.black).fixedSize()
                        } else {
                            Text(u.lastPathComponent).font(.system(size: 12)).multilineTextAlignment(.center).lineLimit(2).truncationMode(.middle).padding(.horizontal, 5).padding(.vertical, 1)
                                .foregroundStyle(on ? .white : .primary).background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }.frame(width: 140).offset(x: 25 + 150 * CGFloat(i % 4), y: 24 + 150 * CGFloat(i / 4)).transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: 끌어다 놓기

    /// 사용자의 마우스를 움직이지 않고, 폴더를 끌고 온 것과 똑같은 신호를 설정 창에 보낸다.
    private final class Drag: NSObject, NSDraggingInfo {
        let window: NSWindow, board: NSPasteboard; var spot = CGPoint.zero
        init(_ w: NSWindow, _ u: URL) { window = w; board = NSPasteboard(name: .init("peeko-film-drag")); board.clearContents(); board.writeObjects([u as NSURL]) }
        var draggingDestinationWindow: NSWindow? { window }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic, .move] }
        var draggingLocation: NSPoint { spot }
        var draggedImageLocation: NSPoint { spot }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { board }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 77 }
        func slideDraggedImage(to p: NSPoint) {}
        override func namesOfPromisedFilesDropped(atDestination u: URL) -> [String]? { nil }
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for v: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// 화면이 잠겨 있으면 앱이 앞에 나올 수 없어 창이 흐려진다. 찍는 동안만 고른 창이 앞에 있다고 알린다.
    @MainActor enum Front {
        static weak var window: NSWindow?
        private static var ready = false; static var names: [String] = []
        static func set(_ w: NSWindow) {
            if !ready {
                ready = true
                let key: @convention(block) (NSWindow) -> Bool = { $0 === Front.window }, app: @convention(block) (NSApplication) -> NSWindow? = { _ in Front.window }, on: @convention(block) (NSApplication) -> Bool = { _ in true }
                for n in ["isKeyWindow", "isMainWindow"] { method_setImplementation(class_getInstanceMethod(NSWindow.self, NSSelectorFromString(n))!, imp_implementationWithBlock(key)) }
                for n in ["keyWindow", "mainWindow"] { method_setImplementation(class_getInstanceMethod(NSApplication.self, NSSelectorFromString(n))!, imp_implementationWithBlock(app)) }
                method_setImplementation(class_getInstanceMethod(NSApplication.self, NSSelectorFromString("isActive"))!, imp_implementationWithBlock(on))
                for n in ["_hasActiveAppearance", "_hasKeyAppearance", "_hasMainAppearance", "hasKeyAppearance", "hasMainAppearance", "_hasActiveControls", "_hasActiveAppearanceIgnoringKeyFocus"] { if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(n)) { method_setImplementation(m, imp_implementationWithBlock(key)); names.append(n) } }
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            }
            guard window !== w else { return }
            let old = window; window = w; old?.resignKey(); old?.resignMain(); w.becomeKey(); w.becomeMain()
        }
    }

    // MARK: 무대

    @MainActor final class Set {
        let desk: NSWindow, dir: URL, frames: URL, say: (String) -> Void
        private let words = CATextLayer(), small = CATextLayer()
        var tick: Timer?
        /// 창 단추를 숨기면 제목이 그 자리로 오므로 밀어 둔다.
        private static let gap = String(repeating: "\u{2003}", count: 6)
        init(_ dir: URL, _ frames: URL, _ say: @escaping (String) -> Void) {
            self.dir = dir; self.frames = frames; self.say = say
            let f = NSScreen.main!.frame
            desk = Board(contentRect: CGRect(x: (f.midX - size.width / 2).rounded(), y: (f.midY - size.height / 2).rounded(), width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
            desk.isReleasedWhenClosed = false; desk.title = "무대"
            let root = NSView(frame: CGRect(origin: .zero, size: size)); root.wantsLayer = true; desk.contentView = root
            let wall = CALayer(); wall.frame = root.bounds; wall.contents = NSImage(contentsOf: frames.appendingPathComponent("wall.jpg")); wall.contentsGravity = .resizeAspectFill; wall.masksToBounds = true; root.layer?.addSublayer(wall)
            for (l, size, y, h, w) in [(words, 30.0, 828.0, 42.0, NSFont.Weight.bold), (small, 17.0, 798, 26, .medium)] {
                l.frame = CGRect(x: 0, y: y, width: ShowVault.size.width, height: h); l.alignmentMode = .center; l.contentsScale = 2; l.font = NSFont.systemFont(ofSize: size, weight: w); l.fontSize = size
                l.foregroundColor = .white; l.shadowOpacity = 0.5; l.shadowRadius = 8; l.shadowOffset = .zero; root.layer?.addSublayer(l)
            }
        }
        func title(_ a: String, _ b: String) { words.string = a; small.string = b }
        /// 무대의 왼쪽 위에서 잰 자리에 창을 놓는다.
        func put(_ w: NSWindow, _ r: CGRect) { w.setFrame(CGRect(x: desk.frame.minX + r.minX, y: desk.frame.maxY - r.maxY, width: r.width, height: r.height), display: true) }
        /// 창을 찍는 동안 macOS가 창 단추 자리에 공유 표시를 넣으므로, 진짜 단추를 숨기고 같은 자리에 그려 넣는다.
        func cover(_ w: NSWindow) async {
            w.styleMask.remove([.closable, .miniaturizable]); for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
            w.childWindows?.filter { $0.title == "단추" }.forEach { w.removeChildWindow($0); $0.close() }
            let p = NSPanel(contentRect: CGRect(x: w.frame.minX + 4, y: w.frame.maxY - 30, width: 74, height: 26), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false; p.title = "단추"; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            let v = NSView(frame: CGRect(x: 0, y: 0, width: 74, height: 26)); v.wantsLayer = true;
            for (k, rgb) in [(1.0, 0.373, 0.341), (0.996, 0.737, 0.18), (0.157, 0.784, 0.251)].enumerated() {
                let l = CALayer(); l.frame = CGRect(x: 8 + CGFloat(k) * 20, y: 7, width: 12, height: 12); l.cornerRadius = 6; l.backgroundColor = CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1); v.layer?.addSublayer(l)
            }
            p.contentView = v; w.addChildWindow(p, ordered: .above)
        }
        func finder(_ u: URL, _ r: CGRect) -> (NSWindow, Folder) {
            let f = Folder(u), w = NSWindow(contentRect: r, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.title = Self.gap + u.lastPathComponent; w.appearance = NSAppearance(named: .aqua); w.contentView = NSHostingView(rootView: FolderView(f: f)); put(w, r); w.orderFront(nil)
            tick = .scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in MainActor.assumeIsolated { f.look(); w.title = Self.gap + f.url.lastPathComponent } }
            return (w, f)
        }
        func point(_ w: NSWindow, _ p: CGPoint) -> CGPoint { CGPoint(x: w.frame.minX - desk.frame.minX + p.x, y: desk.frame.maxY - w.frame.maxY + p.y) }
        /// 창 안의 단추 자리.
        func button(_ w: NSWindow, _ title: String) -> (at: CGPoint, button: NSButton)? {
            func find(_ v: NSView) -> NSButton? { (v as? NSButton).flatMap { $0.title == title ? $0 : nil } ?? v.subviews.lazy.compactMap { find($0) }.first }
            guard let b = w.contentView.flatMap(find) else { return nil }
            let r = b.convert(b.bounds, to: nil); return (point(w, CGPoint(x: r.midX, y: w.frame.height - r.midY)), b)
        }
        func icon(_ w: NSWindow, _ f: Folder, _ n: String) -> CGPoint { let p = f.place(n) ?? .zero; return point(w, CGPoint(x: p.x, y: p.y + (w.frame.height - w.contentLayoutRect.height))) }
        func shot(_ n: String) async { if let i = await picture() { try? Library.writePNG(i, to: dir.appendingPathComponent("look-\(n).png"), scale: 2) } }
        func picture() async -> CGImage? {
            guard let (f, s) = try? await ShowVault.filter() else { return nil }
            let c = SCStreamConfiguration(); c.width = Int(size.width * 2); c.height = Int(size.height * 2); c.showsCursor = false
            c.sourceRect = CGRect(x: desk.frame.minX - s.minX, y: s.maxY - desk.frame.maxY, width: size.width, height: size.height)
            return try? await SCScreenshotManager.captureImage(contentFilter: f, configuration: c)
        }
        func twice(_ hand: ShowFilm.Hand, _ p: CGPoint, _ f: Folder, _ n: String) async {
            await hand.go(p, 0.8); await hand.wait(0.15); f.picked = n
            for _ in 0..<2 { hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.07)); await hand.wait(0.14) }
        }
        func window(_ t: String) async -> NSWindow? { for _ in 0..<200 { if let w = NSApp.windows.first(where: { $0.title == t && $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }) { return w }; try? await Task.sleep(for: .milliseconds(20)) }; say("창 없음 \(t)"); return nil }
    }

    private static func show(_ s: Set, _ w: NSWindow) async { w.makeKeyAndOrderFront(nil); Front.set(w); try? await Task.sleep(for: .milliseconds(60)); await s.cover(w) }

    // MARK: 준비

    private static let names = ["Peeko 2026-12-27 10.12.08.png", "Peeko 2026-12-27 10.14.31.mov", "Peeko 2026-12-27 10.21.55.png", "Peeko 2026-12-27 10.40.02.png"]
    private static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }
    private static var work: URL { home.appendingPathComponent("여행 앱", isDirectory: true) }
    private static var shelf: URL { work.appendingPathComponent("캡처", isDirectory: true) }
    /// 화살표와 글이 있는 캡처. 저장할 때와 똑같이 완성한 그림과 편집 정보를 따로 둔다.
    private static func marked(_ to: URL, _ frames: URL) throws {
        guard let (image, _) = Library.loadImage(frames.appendingPathComponent("snap.png")) else { throw CaptureError("그림 없음") }
        let red = CGColor(srgbRed: 1, green: 0.23, blue: 0.26, alpha: 1)
        var word = Mark(tool: .text, start: CGPoint(x: 700, y: 560), end: CGPoint(x: 700, y: 560), color: red, width: 10); word.text = "새로 생겼어요"; word.rim = true
        let d = Drawing(marks: [Mark(tool: .arrow, start: CGPoint(x: 720, y: 610), end: CGPoint(x: 560, y: 965), color: red, width: 12), word])
        let e = Editor(image: image, scale: 2, defaults: UserDefaults(suiteName: "peeko-film")!); e.drawing = d
        guard let out = e.renderer.export(d), let png = Project.png(image) else { throw CaptureError("그리지 못함") }
        try Library.writePNG(out, to: to, scale: 2); try Project(scale: 2, png: png, drawing: d).write(to: Ties.make(to).image)
    }
    private static func fill(_ folder: URL, _ frames: URL) throws {
        let fm = FileManager.default; try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try marked(folder.appendingPathComponent(names[0]), frames)
        try fm.copyItem(at: frames.appendingPathComponent("take.mov"), to: folder.appendingPathComponent(names[1]))
        try fm.copyItem(at: frames.appendingPathComponent("share.png"), to: folder.appendingPathComponent(names[2])); try fm.copyItem(at: frames.appendingPathComponent("snap.png"), to: folder.appendingPathComponent(names[3]))
    }

    static func run(_ name: String, _ dir: URL, _ frames: URL) async {
        var log: [String] = []
        func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, Library.home.path.contains("/film-home"), NSHomeDirectory().contains("/film-home") else { say("따로 둔 홈이 아님 \(Library.home.path)"); return }
        let suite = "peeko-film"; UserDefaults().removePersistentDomain(forName: suite); let store = UserDefaults(suiteName: suite)!; FaceCam.defaults = store; Editor.store = store; MovieModel.defaults = nil; MovieModel.board = NSPasteboard(name: .init("peeko-film"))
        NSApp.appearance = NSAppearance(named: .aqua)
        do {
            let s = Set(dir, frames, say); AppWindows.present(s.desk)
            let play: @MainActor (ShowFilm.Hand) async -> Void
            switch name {
            case "vault": play = try await vault(s)
            case "room": play = try await room(s)
            case "name": play = try await rename(s)
            case "lost": play = try await lost(s)
            case "found": play = await found(s)
            case "send": play = try await send(s)
            default: play = try await take(s)
            }
            try await Task.sleep(for: .seconds(1.2))
            try await ShowFilm.roll(s.desk, dir, color: 0, chrome: false, stage: s.desk.frame, dress: { $0.backdrop = nil; $0.ratio = nil; $0.padding = 0; $0.corner = 0; $0.shadow = 0 }, say, play: { hand, _, _ in hand.many = true; await play(hand) }, after: { s.tick?.invalidate() })
        } catch { say("오류 \(error)") }
    }

    // MARK: 이야기

    private static func vault(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("캡처를 둘 폴더를 고릅니다", "폴더를 설정에 끌어다 놓으면 끝")
        try fill(Vault.inside, s.frames)
        for n in ["캡처", "기획", "디자인"] { try FileManager.default.createDirectory(at: work.appendingPathComponent(n), withIntermediateDirectories: true) }
        let (fw, f) = s.finder(work, CGRect(x: 770, y: 170, width: 640, height: 430)); await s.cover(fw)
        SettingsWindow.last = .file; SettingsWindow.show(); guard let w = await s.window("Peeko 설정") else { throw CaptureError("설정 없음") }
        s.put(w, CGRect(x: 50, y: 130, width: 680, height: 640)); await show(s, w)
        return { hand in
            await hand.wait(0.6); await s.shot("a")
            let from = s.icon(fw, f, "캡처"); await hand.go(from, 0.9); f.picked = "캡처"; await hand.wait(0.2)
            let ghost = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 96, height: 96), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            ghost.isReleasedWhenClosed = false; ghost.isOpaque = false; ghost.backgroundColor = .clear; ghost.level = .floating; ghost.ignoresMouseEvents = true; ghost.alphaValue = 0.8; let iv = NSImageView(frame: CGRect(x: 0, y: 0, width: 96, height: 96)); iv.image = f.face(shelf); iv.imageScaling = .scaleProportionallyUpOrDown; ghost.contentView = iv
            @MainActor func drop() -> CGPoint { w.convertPoint(fromScreen: s.desk.convertPoint(toScreen: CGPoint(x: hand.at.x, y: size.height - hand.at.y))) }
            let d = Drag(w, shelf); s.say("모습 \(Front.names)"); s.say("앞 \(NSApp.isActive) \(NSApp.keyWindow?.title ?? "없음") \(w.isKeyWindow)");  func takers(_ v: NSView) -> [NSView] { (v.registeredDraggedTypes.isEmpty ? [] : [v]) + v.subviews.flatMap(takers) }
            let list = w.contentView.map(takers) ?? []; for v in list { s.say("받는 곳 \(v.className) \(v.frame) \(v.responds(to: NSSelectorFromString("draggingEntered:"))) \(v.responds(to: NSSelectorFromString("draggingUpdated:"))) \(v.registeredDraggedTypes.count)") }
            guard let host = list.last(where: { $0.responds(to: NSSelectorFromString("draggingUpdated:")) }) ?? w.contentView?.subviews.first else { s.say("설정 화면 없음"); return }
            hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 1.6)); let end = CGPoint(x: 590, y: 272); var inside = false
            let follow = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated {
                let p = s.desk.convertPoint(toScreen: CGPoint(x: hand.at.x, y: size.height - hand.at.y)); ghost.setFrameOrigin(CGPoint(x: p.x - 48, y: p.y - 52)); ghost.orderFront(nil)
                d.spot = drop(); if w.frame.contains(p) { if !inside { inside = true; _ = host.draggingEntered(d) } else { _ = host.draggingUpdated(d) } }
            } }; RunLoop.main.add(follow, forMode: .common)
            hand.many = false; await hand.go(end, 1.4); await hand.wait(0.9); await s.shot("b"); follow.invalidate(); ghost.close()
            let ok = host.prepareForDragOperation(d) && host.performDragOperation(d); host.concludeDragOperation(d); host.draggingEnded(d); s.say("놓음 \(ok) 들어옴 \(inside)"); hand.many = true
            for _ in 0..<100 where w.attachedSheet == nil { await hand.wait(0.03) }
            if let a = w.attachedSheet { Front.set(a) }; await hand.wait(0.9); await s.shot("c")
            guard let sheet = w.attachedSheet, let yes = s.button(sheet, "옮기기") else { s.say("확인 창 없음 \(Vault.isSet)"); return }
            await hand.go(yes.at, 0.8); await hand.wait(0.15); hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1)); yes.button.performClick(nil); Front.set(w); await hand.wait(1.8); s.say("보관함 \(Vault.folder.path) \(Vault.items().count)"); await s.shot("d")
            await s.twice(hand, s.icon(fw, f, "캡처"), f, "캡처"); f.picked = nil; f.url = shelf; await hand.wait(1.4); await s.shot("e")
            // 새로 찍은 것이 바로 생긴다.
            w.orderOut(nil); s.title("찍으면 그 폴더에 바로 생깁니다", "저장 단추를 누르지 않아도 됩니다")
            let app = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 425), styleMask: .borderless, backing: .buffered, defer: false); app.isReleasedWhenClosed = false; app.isOpaque = false; app.backgroundColor = .clear; app.hasShadow = true; app.title = "여행"
            let pic = NSImageView(frame: CGRect(x: 0, y: 0, width: 680, height: 425)); pic.image = NSImage(contentsOf: s.frames.appendingPathComponent("snap.png")); pic.imageScaling = .scaleProportionallyUpOrDown; pic.wantsLayer = true; pic.layer?.cornerRadius = 11; pic.layer?.masksToBounds = true; app.contentView = pic
            let at = CGRect(x: 50, y: 170, width: 680, height: 425); app.setFrame(CGRect(x: s.desk.frame.minX + at.minX, y: s.desk.frame.maxY - at.maxY, width: at.width, height: at.height), display: true); app.orderFront(nil); await hand.wait(0.9)
            guard let image = await s.picture() else { s.say("무대 그림 없음"); return }
            let over = Board(contentRect: s.desk.frame, styleMask: .borderless, backing: .buffered, defer: false); over.isReleasedWhenClosed = false; over.level = .floating
            let v = SelectionView(screen: NSScreen.main!, image: image, mode: .area, windows: [], hint: "캡처할 영역을 드래그하거나 창을 클릭하세요", loupe: true, place: over.frame); over.contentView = v; over.acceptsMouseMovedEvents = true
            var cut: CGImage?; v.onFinish = { if case let .area(_, _, i)? = $0 { cut = i } }
            hand.hovers = false; over.makeKeyAndOrderFront(nil); over.makeFirstResponder(v)
            func tail(_ p: CGPoint) -> CGPoint { CGPoint(x: at.minX + p.x * at.width, y: at.minY + p.y * at.height) }
            let a = tail(CGPoint(x: 0.68, y: 0.20)), b = tail(CGPoint(x: 0.93, y: 0.515)); let aim = Timer(timeInterval: 1.0 / 90, repeats: true) { _ in MainActor.assumeIsolated { if !hand.down { v.point(at: CGPoint(x: hand.at.x, y: size.height - hand.at.y)) } } }; RunLoop.main.add(aim, forMode: .common)
            await hand.go(a, 0.9); await hand.wait(0.3); hand.press(); await hand.go(b, 1, bend: 0); await hand.wait(0.25); await s.shot("f"); hand.lift(); aim.invalidate(); await hand.wait(0.05); over.orderOut(nil)
            guard let cut else { s.say("캡처 없음"); return }
            let u = Library.newURL("png", app: nil); try? Library.writePNG(cut, to: u, scale: 2); s.say("새 캡처 \(u.path)"); f.look(); f.picked = u.lastPathComponent
            await hand.wait(0.5); await hand.go(s.icon(fw, f, u.lastPathComponent), 0.9); await hand.wait(1.6); await s.shot("g")
        }
    }

    private static func room(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("저장 공간을 보고 정리합니다", "오래된 캡처는 휴지통으로, 직접 켤 때만")
        let fm = FileManager.default; try? fm.removeItem(at: Vault.inside); try fill(Vault.inside, s.frames)
        let old = Date(timeIntervalSinceNow: -130 * 86400)
        for i in 0..<12 { let u = Vault.inside.appendingPathComponent("Peeko 2026-08-\(10 + i) 09.30.00.png"); try fm.copyItem(at: s.frames.appendingPathComponent(i % 2 == 0 ? "share.png" : "snap.png"), to: u); try fm.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: u.path) }
        for u in Vault.items() where u.pathExtension == "mov" { let r = try RawStore.make(); try fm.copyItem(at: s.frames.appendingPathComponent("screen.mov"), to: r.screen); try RawStore.seal(r, PointerTrack(width: 1120, height: 700), to: u) }
        UserDefaults.standard.set(0, forKey: Pref.tidyDays)
        SettingsWindow.last = .file; SettingsWindow.show(); guard let w = await s.window("Peeko 설정") else { throw CaptureError("설정 없음") }
        s.put(w, CGRect(x: 350, y: 120, width: 740, height: 690)); await show(s, w)
        return { hand in
            await hand.wait(0.6); await s.shot("a")
            func find(_ v: NSView) -> [NSPopUpButton] { (v as? NSPopUpButton).map { [$0] } ?? v.subviews.flatMap { find($0) } }
            let all = w.contentView.map(find) ?? []; s.say("고르는 칸 \(all.map { $0.itemTitles })")
            await hand.go(s.point(w, CGPoint(x: 470, y: 268)), 0.9); await hand.wait(1.3)
            guard let b = all.first else { s.say("고르는 칸 없음"); return }
            let r = b.convert(b.bounds, to: nil); await hand.go(s.point(w, CGPoint(x: r.midX, y: w.frame.height - r.midY)), 0.9); await hand.wait(0.2)
            hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1))
            // 펼친 메뉴는 고를 때까지 다른 일을 멈추므로, 고르는 손은 그 안에서도 도는 시계로 움직인다.
            var n = 0; let from = hand.at, to = CGPoint(x: from.x - 40, y: from.y + 50)
            let t = Timer(timeInterval: 0.02, repeats: true) { t in MainActor.assumeIsolated {
                n += 1; let k = min(1, max(0, Double(n - 15) / 40)), e = Zoom.ease(k); hand.at = CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e); hand.spots.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, shape: 0))
                if n == 70 { hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1)) }
                if n == 74 { t.invalidate(); let names = b.menu?.items.map(\.title) ?? []; s.say("고를 것 \(names)"); b.menu?.cancelTracking(); if let i = names.firstIndex(of: "90일이 지나면") { DispatchQueue.main.async { b.menu?.performActionForItem(at: i) } } }
            } }; RunLoop.main.add(t, forMode: .common)
            RunLoop.main.perform { MainActor.assumeIsolated { b.performClick(nil) } }
            await hand.wait(0.9); await s.shot("b"); await hand.wait(1)
            for _ in 0..<100 where w.attachedSheet == nil { await hand.wait(0.03) }
            if let a = w.attachedSheet { Front.set(a) }; await hand.wait(0.8); await s.shot("c"); s.say("확인 창 \(w.attachedSheet != nil)")
            // 휴지통은 사용자의 것이라 실제로 옮기지는 않는다.
            if let sheet = w.attachedSheet, let on = s.button(sheet, "정리 켜기") { await hand.go(on.at, 0.8) }
            await hand.wait(1.4)
        }
    }

    private static func shelved(_ s: Set) throws { let fm = FileManager.default; try? fm.removeItem(at: shelf); try? fm.removeItem(at: Ties.folder); try fill(shelf, s.frames); try Vault.choose(shelf, bringing: false) }
    private static func frame(_ w: NSWindow, _ s: Set) { w.appearance = NSAppearance(named: .aqua); s.put(w, CGRect(x: 110, y: 122, width: 1220, height: 740)) }

    private static func rename(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("이름을 바꿔도 이어서 편집합니다", "화살표와 글이 그대로 살아 있습니다")
        try shelved(s); let (fw, f) = s.finder(shelf, CGRect(x: 400, y: 190, width: 640, height: 430)); await s.cover(fw)
        return { hand in
            await hand.wait(0.4); let p = s.icon(fw, f, names[0]); await hand.go(CGPoint(x: p.x, y: p.y + 66), 0.9); f.picked = names[0]; hand.presses.append(.init(t: hand.now, x: hand.at.x, y: hand.at.y, end: hand.now + 0.1)); await hand.wait(0.6)
            f.pen = ""; for c in "동선 짜기 안내" { f.pen! += String(c); await hand.wait(0.11) }; await hand.wait(0.4); await s.shot("a")
            let new = "동선 짜기 안내.png"; try? FileManager.default.moveItem(at: shelf.appendingPathComponent(names[0]), to: shelf.appendingPathComponent(new)); f.pen = nil; f.picked = new; f.look(); await hand.wait(0.9); await s.shot("b")
            await s.twice(hand, s.icon(fw, f, new), f, new); AnnotateWindow.open(shelf.appendingPathComponent(new)); guard let w = await s.window(new) else { return }
            frame(w, s); await show(s, w); fw.orderOut(nil); await hand.wait(1.2); await s.shot("c")
            await move(s, hand, w); await hand.wait(1.2)
        }
    }
    /// 그림 속 자리(점 단위)가 화면에 보이는 자리.
    private static func canvas(_ s: Set, _ w: NSWindow, _ p: CGPoint) -> CGPoint? {
        func find(_ v: NSView) -> CanvasView? { v as? CanvasView ?? v.subviews.lazy.compactMap { find($0) }.first }
        guard let c = w.contentView.flatMap(find) else { s.say("그림 없음"); return nil }
        let q = c.convert(p.applying(c.transform), to: nil); return s.point(w, CGPoint(x: q.x, y: w.frame.height - q.y))
    }
    /// 화살표의 끝을 잡아 다른 단추를 가리키게 한다.
    private static func move(_ s: Set, _ hand: ShowFilm.Hand, _ w: NSWindow) async {
        guard let a = canvas(s, w, CGPoint(x: 640, y: 787)), let head = canvas(s, w, CGPoint(x: 560, y: 965)), let to = canvas(s, w, CGPoint(x: 905, y: 1195)) else { return }
        s.say("자리 \(a) \(head) \(to)"); await hand.click(a, 0.9); await hand.wait(0.7); await s.shot("d")
        await hand.go(head, 0.6); await hand.wait(0.15); hand.press(); await hand.go(to, 1.3, bend: 0); await hand.wait(0.2); hand.lift(); await hand.wait(0.8); await s.shot("e")
    }

    private static func lost(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("저장하지 않은 편집도 남습니다", "편집하다가 앱이 갑자기 꺼져도")
        try shelved(s); try? FileManager.default.removeItem(at: Draft.folder); 
        return { hand in
            AnnotateWindow.open(shelf.appendingPathComponent(names[0])); guard let w = await s.window(names[0]) else { return }
            frame(w, s); await show(s, w); await hand.wait(0.8); s.say("손 밑 \(hand.under().title)"); await move(s, hand, w); await hand.wait(1); Draft.flush(); s.say("남긴 것 \((try? FileManager.default.contentsOfDirectory(atPath: Draft.folder.path)) ?? [])") }
    }
    private static func found(_ s: Set) async -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("다시 켜면 하던 데서 이어집니다", "마지막으로 옮긴 화살표까지 그대로")
        // 앱을 켤 때 스스로 되살린 창이다. 찍기 시작한 뒤에 보여 준다.
        let w = await s.window(names[0]); w?.orderOut(nil)
        return { hand in await hand.wait(0.7); if let w { frame(w, s); await show(s, w) }; await hand.wait(2.4); await s.shot("a") }
    }

    private static let stage = CGRect(x: 60, y: 122, width: 1320, height: 750)
    private static func film(_ s: Set, _ url: URL) async -> (MovieModel, NSWindow)? {
        for _ in 0..<200 where MovieEditor.open[url] == nil { try? await Task.sleep(for: .milliseconds(30)) }
        guard let m = MovieEditor.open[url]?.model, let w = await s.window(url.lastPathComponent) else { s.say("영상 편집기 없음"); return nil }
        w.appearance = NSAppearance(named: .darkAqua); m.player.volume = 0; s.put(w, CGRect(x: 60, y: 122, width: 1048, height: 750)); return (m, w)
    }
    private static func send(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("공유할 때 둘 중에 고릅니다", "완성본, 또는 이어서 편집할 파일")
        let fm = FileManager.default; try? fm.removeItem(at: shelf); try? fm.removeItem(at: Ties.folder); try fm.createDirectory(at: shelf, withIntermediateDirectories: true); try Vault.choose(shelf, bringing: false)
        let url = shelf.appendingPathComponent("여행 앱 새 기능.mov"), raw = try RawStore.make(); try fm.copyItem(at: s.frames.appendingPathComponent("screen.mov"), to: raw.screen); try fm.copyItem(at: s.frames.appendingPathComponent("take.mov"), to: url)
        let path = try JSONDecoder().decode(Path.self, from: Data(contentsOf: s.frames.appendingPathComponent("pointer.json")))
        var track = PointerTrack(width: 1120, height: 700); track.shapes = DemoFilm.track().shapes; track.spots = path.spots.map { .init(t: $0[0], x: $0[1], y: $0[2], shape: 0) }
        track.presses = path.presses.map { p in let s = track.spots.last { $0.t <= p[0] }!; return .init(t: p[0], x: s.x, y: s.y, end: p[1]) }
        try RawStore.seal(raw, track, to: url); MovieNote.setClicks(track.presses.map { ClickSpot(t: $0.t, x: $0.x, y: $0.y) }, url)
        var w = MovieNote.Work(); w.captions = [("둘째 날 일정을 열어볼게요", 0.4, 2.4), ("길이 이리저리 엉켜 있죠", 2.5, 4.6), ("동선 짜기를 누르면", 4.7, 7.0), ("걷는 길이 짧아집니다", 10.0, 12.4), ("장소를 누르면 시간도 보여요", 12.6, 15.4), ("이제 친구들에게 보내면 끝이에요", 15.8, 18.8)].map { t in
            let a = t.0.split(separator: " ").map(String.init), d = (t.2 - t.1) / Double(a.count); return Caption(words: a.enumerated().map { .init($1, t.1 + d * Double($0), t.1 + d * Double($0 + 1)) }) }
        w.captionLook = CaptionLook(style: .spot, tint: 3); w.on = true; w.zooms = [Zoom(start: 0.5, end: 6.3, stops: [.init(t: 6.3, x: 0.3, y: 0.3)]), Zoom(start: 12, end: 18.5, stops: [.init(t: 18.5, x: 0.78, y: 0.3)])]
        MovieNote.setWork(w, url); MovieNote.flush(); MovieEditor.open(url); guard let (m, win) = await film(s, url) else { throw CaptureError("편집기 없음") }
        m.open(.note); m.captionTab = true; m.seek(14.2); try? await Task.sleep(for: .milliseconds(500)); s.put(win, stage); await show(s, win); s.say("줄 \(m.captions.count) 줌 \(m.zooms.count)")
        var sent: URL?; let box = home.appendingPathComponent("보낼 것.peeko"); try? fm.removeItem(at: box); m.sharer.perform = { sent = $1; try? fm.copyItem(at: $1, to: box) }
        return { hand in
            await hand.wait(0.5); await s.shot("a"); await hand.click(s.point(win, CGPoint(x: win.frame.width - 124, y: 23)), 0.9); await hand.wait(1); await s.shot("b")
            guard let pop = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") }) else { s.say("공유 창 없음"); return }
            await hand.click(s.point(pop, CGPoint(x: 157, y: 255)), 0.8); await hand.wait(1.8); await s.shot("c"); s.say("고른 것 \(m.sharer.what)")
            await hand.click(s.point(pop, CGPoint(x: 57, y: 365)), 0.8); for _ in 0..<150 where sent == nil { await hand.wait(0.03) }
            await hand.wait(0.9); await s.shot("d"); s.say("보낸 것 \(sent?.lastPathComponent ?? "없음") \(FilmPack.isFilm(box))")
        }
    }
    private static func take(_ s: Set) async throws -> @MainActor (ShowFilm.Hand) async -> Void {
        s.title("받은 Mac에서 그대로 이어집니다", "자막, 줌, 원본까지 파일 하나에")
        let down = home.appendingPathComponent("다운로드", isDirectory: true), n = "여행 앱 새 기능.peeko", fm = FileManager.default; try? fm.removeItem(at: down); try fm.createDirectory(at: down, withIntermediateDirectories: true)
        try fm.copyItem(at: s.frames.appendingPathComponent("sent.peeko"), to: down.appendingPathComponent(n)); s.say("받기 전 \(Ties.all().count) \(Vault.items().count)")
        let (fw, f) = s.finder(down, CGRect(x: 400, y: 190, width: 640, height: 430)); await s.cover(fw)
        return { hand in
            await hand.wait(0.4); await s.shot("a"); await s.twice(hand, s.icon(fw, f, n), f, n)
            // 자리와 색을 맞추기 전의 창이 비치지 않게, 새로 뜨는 창을 가려 둔다.
            let veil = [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification].map { NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { note in
                MainActor.assumeIsolated { if let w = note.object as? NSWindow, w !== fw, w.styleMask.contains(.titled), !(w is NSPanel) { w.alphaValue = 0 } }
            } }
            AnnotateWindow.open(down.appendingPathComponent(n))
            for _ in 0..<200 where MovieEditor.open.isEmpty { await hand.wait(0.03) }
            guard let u = MovieEditor.open.keys.first, let (m, w) = await film(s, u) else { return }
            m.open(.note); m.captionTab = true; m.seek(12.7); await hand.wait(0.6); s.put(w, stage); veil.forEach(NotificationCenter.default.removeObserver); await show(s, w); fw.orderOut(nil); w.alphaValue = 1; await hand.wait(1.3); await s.shot("b"); s.say("받은 뒤 자막 \(m.captions.count) 줌 \(m.zooms.count) 원본 \(m.raw != nil)")
            let line = s.point(w, CGPoint(x: w.frame.width - 210, y: 226)); await hand.click(line, 0.9); await hand.wait(0.8); await s.shot("c")
            if let pen = w.firstResponder as? NSTextView {
                pen.selectAll(nil); await hand.wait(0.4); for c in "장소마다 머무는 시간도 보여요" { pen.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)); await hand.wait(0.08) }
                await hand.wait(0.3); if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { w.sendEvent(e) }
            } else { s.say("글상자 없음 \(String(describing: w.firstResponder))") }
            await hand.wait(0.6); await s.shot("d"); m.seek(12.5); m.togglePlay(); await hand.wait(3); m.stopPlaying(); await s.shot("e"); await hand.wait(0.4)
        }
    }
}
