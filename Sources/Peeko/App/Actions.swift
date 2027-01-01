import AppKit

@MainActor
enum Actions {
    /// 만든 파일을 돌려준다. 클립보드에만 넣었거나 저장하지 못했으면 nil.
    @discardableResult
    static func deliver(_ image: CGImage, scale: CGFloat, copyOnly: Bool = false, framed: Bool = false, app: String? = nil, pointer: PointerSnap? = nil) -> URL? {
        Cue.captured()
        let (image, scale) = CaptureSize.fit(image, scale: scale)
        if copyOnly {
            let flat = pointer?.mark(CGSize(width: image.width, height: image.height)).flatMap { Library.stamped(image, $0) } ?? image
            do { try Library.copyImage(flat, scale: scale); HUD.show(L("클립보드에 복사했습니다")) } catch { HUD.show(error.localizedDescription) }
            return nil
        }
        let url = Library.newURL("png", app: app)
        do {
            try Library.write(image, to: url, scale: scale, framed: framed, pointer: pointer)
            if UserDefaults.standard.bool(forKey: Pref.autoCopy) { Library.copyToPasteboard(url) }
            QuickAccess.shared.show(url)
            return url
        } catch { HUD.show(error.localizedDescription); return nil }
    }

    /// 긴 그림은 저장이 오래 걸리므로 뒤에서 쓰고 카드만 앞에서 띄운다.
    static func deliverLong(_ image: CGImage, scale: CGFloat) async {
        Cue.captured()
        let url = Library.newURL("png"), single = CaptureSize.single
        do {
            try await Task.detached(priority: .userInitiated) {
                let (image, scale) = CaptureSize.fit(image, scale: scale, single: single)
                try Library.writePNG(image, to: url, scale: scale)
            }.value
            if UserDefaults.standard.bool(forKey: Pref.autoCopy) { Library.copyToPasteboard(url) }
            QuickAccess.shared.show(url)
        } catch { HUD.show(error.localizedDescription) }
    }

    /// 찍고 나서 카드를 거치지 않고 바로 할 일. 이미지는 캡처 기록에도 남는다.
    enum Next: String, CaseIterable {
        case edit, pin, save
        var hint: String {
            switch self {
            case .edit: L("편집할 영역을 드래그하거나 창을 클릭하세요")
            case .pin: L("화면에 고정할 영역을 드래그하거나 창을 클릭하세요")
            case .save: L("\(Library.shelfName)에 저장할 영역을 드래그하거나 창을 클릭하세요")
            }
        }
    }
    static func area(then next: Next) { perform { _ = try await pick(then: next) } }
    /// 만든 파일을 돌려준다. 취소하면 비어 있다.
    static func pick(then next: Next) async throws -> [URL] {
        switch try await SelectionOverlay.pick(.area, hint: next.hint, takesWindow: true, copies: false, style: next == .save ? .load() : nil, pointer: true) {
        case let .area(rect, screen, image):
            AreaMemory.capture.save(rect, on: screen)
            return try finish(image, scale: screen.backingScaleFactor, next, from: rect, pointer: SelectionOverlay.pointer?.over(rect))
        case let .window(id, screen):
            let frame = Capture.windowsFrontToBack().first { $0.id == id }?.frame
            // 편집기에는 배경 도구가 있고, 고정할 때는 창이 있던 자리에 꼭 맞아야 하므로 창만 찍는다.
            let style = next == .save ? chosenStyle : .plain
            let shot = try await windowShot(id, screen, style)
            return try finish(shot.image, scale: screen.backingScaleFactor, next, from: frame, framed: style != .plain, app: Capture.owner(of: id), pointer: shot.pointer)
        default: return []
        }
    }
    private static func finish(_ image: CGImage, scale: CGFloat, _ next: Next, from rect: CGRect?, framed: Bool = false, app: String? = nil, pointer: PointerSnap? = nil) throws -> [URL] {
        Cue.captured()
        // 고정한 이미지는 화면에 다시 보여 주는 것이라 줄이면 흐려진다.
        let (image, scale) = CaptureSize.fit(image, scale: scale, single: next != .pin && CaptureSize.single)
        let url = Library.newURL("png", app: app)
        try Library.write(image, to: url, scale: scale, framed: framed, pointer: pointer)
        switch next {
        case .edit: AnnotateWindow.open(url)
        case .pin: PinWindow.show(url, over: rect); HUD.show(L("화면에 고정했습니다. 더블클릭하면 닫힙니다"))
        case .save:
            do { let copy = try Library.keep(url); HUD.show(L("\(Library.shelfName)에 저장했습니다")); return copy == url ? [url] : [url, copy] }
            catch { QuickAccess.shared.show(url); throw CaptureError(L("\(Library.shelfName)에 저장하지 못해 카드로 남겼습니다.")) }
        }
        return [url]
    }

    /// 창과, 고르기 시작할 때 그 창을 짚고 있던 포인터.
    private static func windowShot(_ id: CGWindowID, _ screen: NSScreen, _ style: WindowStyle) async throws -> (image: CGImage, pointer: PointerSnap?) {
        let windows = Capture.windowsFrontToBack(), image = try await Capture.image(ofWindow: id, on: screen, style: style)
        return (image, SelectionOverlay.pointer?.over(window: id, in: windows, pixels: CGSize(width: image.width, height: image.height), scale: screen.backingScaleFactor))
    }
    private static func perform(_ work: @escaping () async throws -> Void) {
        guard Capture.ensurePermission() else { return }
        Task { do { try await work() } catch { HUD.show(L("캡처 실패: \(error.localizedDescription)")) } }
    }

    private static func pickArea(_ hint: String) async throws -> (CGRect, NSScreen, CGImage)? {
        guard case let .area(rect, screen, image)? = try await SelectionOverlay.pick(.area, hint: hint) else { return nil }
        return (rect, screen, image)
    }

    /// 방금 창을 고를 때 정해진 모양. ⇧를 누르고 있었으면 설정과 반대다.
    private static var chosenStyle: WindowStyle { let s = WindowStyle.load(); return SelectionOverlay.swaps ? s.swapped : s }

    /// 찍은 결과. none은 파일이 없는 것으로, 클립보드에만 넣었거나 저장하지 못했다.
    enum Shot { case cancelled, none, file(URL)
        init(_ url: URL?) { self = url.map(Shot.file) ?? .none }
    }
    /// 영역을 드래그하거나 창을 클릭해 찍는다.
    static func shootArea(_ hint: String = L("드래그해서 영역을 고르거나 창을 클릭하세요"), copies: Bool = true) async throws -> Shot {
        let picked = try await SelectionOverlay.pick(.area, hint: hint, takesWindow: true, copies: copies, style: .load(), pointer: true), copy = SelectionOverlay.copies
        switch picked {
        case let .area(rect, screen, image):
            AreaMemory.capture.save(rect, on: screen)
            return Shot(deliver(image, scale: screen.backingScaleFactor, copyOnly: copy, pointer: SelectionOverlay.pointer?.over(rect)))
        case let .window(id, screen):
            let style = chosenStyle
            let shot = try await windowShot(id, screen, style)
            return Shot(deliver(shot.image, scale: screen.backingScaleFactor, copyOnly: copy, framed: style != .plain, app: Capture.owner(of: id), pointer: shot.pointer))
        default: return .cancelled
        }
    }
    static func area() { if WelcomeWindow.takes() { return }; perform { _ = try await shootArea() } }
    /// 첫 실행 안내에서 한 장 찍는다. 취소하면 false.
    static func firstArea() async -> Bool { if case .cancelled = (try? await shootArea(L("찍고 싶은 곳을 드래그하거나 창을 클릭하세요"))) ?? .cancelled { false } else { true } }
    /// 영역을 놓고 크기, 비율, 타이머를 맞춘 뒤 할 일을 고른다.
    static func adjust() {
        if Countdown.cancel() { HUD.show(L("타이머를 취소했습니다")); return }
        perform {
            let last = AreaMemory.capture.recallHere()
            guard case let .adjusted(action, rect, screen, image, delay)? =
                    try await SelectionOverlay.pick(.adjust, hint: L("드래그하거나 창을 클릭해 영역을 고른 뒤 크기를 맞추세요"), initial: last, pointer: true) else { return }
            let copy = SelectionOverlay.copies
            if action == .record || action == .recordGIF, Recorder.current != nil { HUD.show(L("이미 녹화 중입니다")); return }
            if action == .scroll, ScrollCapture.isRunning { HUD.show(L("이미 스크롤 캡처 중입니다")); return }
            AreaMemory.capture.save(rect, on: screen)
            if delay > 0, !(await Countdown.run(delay, over: rect)) { return }
            // 타이머를 쓰면 고를 때가 아니라 끝난 순간의 화면을 찍는다.
            func shot() async throws -> CGImage { delay > 0 ? try await Capture.image(of: screen, rect: rect) : image }
            switch action {
            case .capture:
                let pointer = delay > 0 ? PointerSnap.take() : SelectionOverlay.pointer
                deliver(try await shot(), scale: screen.backingScaleFactor, copyOnly: copy, pointer: pointer?.over(rect))
            case .record, .recordGIF:
                // 이미 타이머를 기다렸으면 카운트다운을 또 하지 않는다.
                var options = RecordOptions.current
                if delay > 0 { options.countdown = 0 }
                await Recorder.start(rect, on: screen, options: options)
            case .scroll: ScrollCapture.start(rect, on: screen)
            case .text: await OCR.copyText(from: try await shot())
            }
        }
    }
    static func previousArea() {
        guard let s = UserDefaults.standard.string(forKey: Pref.lastArea) else { area(); return }
        let rect = NSRectFromString(s)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(rect) }) else { area(); return }
        let pointer = PointerSnap.take()?.over(rect)
        perform { deliver(try await Capture.image(of: screen, rect: rect), scale: screen.backingScaleFactor, pointer: pointer) }
    }
    static func window() { perform { _ = try await shootWindow() } }
    static func shootWindow(copies: Bool = true) async throws -> Shot {
        guard case let .window(id, screen)? = try await SelectionOverlay.pick(.window, hint: L("캡처할 창을 클릭하세요"), copies: copies, style: .load(), pointer: true) else { return .cancelled }
        let copy = SelectionOverlay.copies
        let style = chosenStyle
        let shot = try await windowShot(id, screen, style)
        return Shot(deliver(shot.image, scale: screen.backingScaleFactor, copyOnly: copy, framed: style != .plain, app: Capture.owner(of: id), pointer: shot.pointer))
    }
    static func fullscreen() {
        let pointer = PointerSnap.take()
        perform { _ = try await shootScreen(pointer) }
    }
    static func shootScreen(_ pointer: PointerSnap?) async throws -> Shot {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        return Shot(deliver(try await Capture.image(of: screen), scale: screen.backingScaleFactor, pointer: pointer?.over(screen.frame)))
    }
    static func scrolling() {
        if ScrollCapture.isRunning { ScrollCapture.stop(); return }
        perform {
            guard let (rect, screen, _) = try await pickArea(L("스크롤되는 영역을 드래그하거나 창을 클릭하세요")) else { return }
            ScrollCapture.start(rect, on: screen)
        }
    }
    static func text(breaks: Bool = true) {
        perform {
            guard let image = try await areaToRead() else { return }
            await OCR.copyText(from: image, breaks: breaks)
        }
    }
    static func areaToRead() async throws -> CGImage? { try await pickArea(L("텍스트를 읽을 영역을 드래그하거나 창을 클릭하세요"))?.2 }
    static func record() {
        if let r = Recorder.current { Task { await r.stop() }; return }
        perform { try await filmArea() }
    }
    /// 영역이나 창을 골라 녹화를 시작한다. 시작했거나 취소하면 돌아온다.
    static func filmArea() async throws {
        guard UserDefaults.standard.bool(forKey: Pref.recordBar) else {
            switch try await SelectionOverlay.pick(.area, hint: filmHint, takesWindow: true, copies: false) {
            case let .area(rect, screen, _): await Recorder.start(rect, on: screen)
            case let .window(id, screen): if let t = FilmTarget.of(id), let w = SeenWindow.one(id) { await Recorder.start(WindowWatch.cocoa(w.frame), on: screen, window: t) }
            default: break
            }
            return
        }
        // 지난번에 창을 녹화했으면 영역을 미리 놓지 않는다. 그래야 창을 한 번 클릭해 고를 수 있다.
        let d = UserDefaults.standard
        try await recordPicked(initial: d.bool(forKey: Pref.lastRecordWindow) ? nil : AreaMemory.record.recallHere(), picked: {
            d.set($2, forKey: Pref.lastRecordWindow)
            if !$2 { AreaMemory.record.save($0, on: $1) }
        })
    }
    /// 영역과 설정을 고르고 녹화한다. 카운트다운에서 취소하면 고른 영역 그대로 다시 고르는 화면으로 돌아간다.
    static func recordPicked(initial: CGRect?, options current: () -> RecordOptions = { .current }, url: URL? = nil,
                             picked: (CGRect, NSScreen, _ window: Bool) -> Void = { _, _, _ in }) async throws {
        var area = initial, resume = false, window: FilmTarget?
        while let result = try await SelectionOverlay.pick(.record, hint: filmHint, initial: area, window: window?.id, resume: resume) {
            let action: AreaAction, rect: CGRect, screen: NSScreen
            switch result {
            case let .adjusted(a, r, s, _, _): (action, rect, screen, window) = (a, r, s, nil)
            case let .film(a, t, r, s): (action, rect, screen, window) = (a, r, s, t)
            default: return
            }
            picked(rect, screen, window != nil)
            var options = current()
            options.gif = action == .recordGIF
            if await Recorder.start(rect, on: screen, options: options, url: url, returning: true, window: window) { return }
            area = window == nil ? rect : nil; resume = true
        }
    }
    private static let filmHint = L("녹화할 영역을 드래그하거나, 녹화할 창을 클릭하세요")
    static func recordScreen() {
        if let r = Recorder.current { Task { await r.stop() }; return }
        perform { await filmScreen() }
    }
    static func filmScreen() async {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        await Recorder.start(screen.frame, on: screen)
    }
}
