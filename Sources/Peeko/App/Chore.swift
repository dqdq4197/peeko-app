import AppKit

/// 지금 다시 켜면 잃는 것이 있는 일. 저절로 끝나거나 곧 끝낼 일만 넣는다. 끝나지 않는 일을 넣으면 영영 다시 켜지 않는다.
/// 저장하지 않은 이미지 편집은 꺼질 때 남겨 두었다가 켜질 때 그대로 여니(Draft) 기다리지 않는다.
enum Chore: CaseIterable {
    case record, scroll, save, voice, caption, asking

    @MainActor static var now: Chore? {
        if Recorder.current != nil { return .record }
        if ScrollCapture.isRunning { return .scroll }
        if MovieEditor.open.values.contains(where: { $0.model.progress != nil }) { return .save }
        if MovieEditor.open.values.contains(where: { $0.model.take != nil }) { return .voice }
        if MovieEditor.open.values.contains(where: { $0.model.scribing != nil }) { return .caption }
        // 묻는 창이 떠 있으면 macOS가 앱을 끄지 않아, 껐다 켜기가 말없이 사라진다.
        if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) { return .asking }
        return nil
    }
    /// 새 버전을 받아 두고 기다릴 때.
    var update: String {
        switch self {
        case .record: L("녹화가 끝나면 새 버전으로 다시 켭니다")
        case .scroll: L("스크롤 캡처가 끝나면 새 버전으로 다시 켭니다")
        case .save: L("저장이 끝나면 새 버전으로 다시 켭니다")
        case .voice: L("목소리 녹음이 끝나면 새 버전으로 다시 켭니다")
        case .caption: L("자막 만들기가 끝나면 새 버전으로 다시 켭니다")
        case .asking: L("열어 둔 창에서 고르기가 끝나면 새 버전으로 다시 켭니다")
        }
    }
    /// 언어를 바꾸고 기다릴 때. 고른 말로 적는다.
    func tongue(_ t: String) -> String {
        switch self {
        case .record: L("녹화가 끝나면 다시 켭니다", in: t)
        case .scroll: L("스크롤 캡처가 끝나면 다시 켭니다", in: t)
        case .save: L("저장이 끝나면 다시 켭니다", in: t)
        case .voice: L("목소리 녹음이 끝나면 다시 켭니다", in: t)
        case .caption: L("자막 만들기가 끝나면 다시 켭니다", in: t)
        case .asking: L("열어 둔 창에서 고르기가 끝나면 다시 켭니다", in: t)
        }
    }
}

/// 하던 일이 끝나기를 기다렸다가 한 번만 부른다.
@MainActor
final class Patience {
    private var timer: Timer?
    /// 바로 해도 되면 기다리지 않고 false. told에는 기다리는 까닭을, 다 기다렸으면 nil을 준다.
    func hold(every s: Double = 1, busy: @escaping @MainActor () -> String?, told: @escaping @MainActor (String?) -> Void, _ go: @escaping () -> Void) -> Bool {
        let waited = timer != nil; stop()
        guard let what = busy() else { if waited { told(nil) }; return false }
        told(what)
        let t = Timer(timeInterval: s, repeats: true) { [weak self] t in
            MainActor.assumeIsolated { if let what = busy() { told(what); return }; t.invalidate(); self?.timer = nil; told(nil); go() }
        }
        timer = t; RunLoop.main.add(t, forMode: .common)
        return true
    }
    func stop() { timer?.invalidate(); timer = nil }
}

/// 권한을 적용하려고 앱을 다시 연다. 저장이나 녹음을 하고 있으면 끝난 뒤에 연다.
@MainActor
enum Reopen {
    private static let patience = Patience()
    private static var told: String?
    /// 바로 열었으면 true.
    @discardableResult
    static func run(every s: Double = 1, busy: @escaping @MainActor () -> String? = { Chore.now?.tongue(Tongue.shared.now) }, tell: @escaping @MainActor (String) -> Void = { HUD.show($0) },
                    _ go: @escaping @MainActor () -> Void = { WelcomeWindow.relaunch() }) -> Bool {
        told = nil   // 다시 눌렀으면 까닭도 다시 알린다
        if patience.hold(every: s, busy: busy, told: { if $0 != told { told = $0; if let w = $0 { tell(w) } } }, { go() }) { return false }
        go(); return true
    }
}
