import AppKit
import Sparkle

/// 앱 안에서 새 버전을 찾아 설치한다. 실제 일은 Sparkle이 한다.
///
/// 우리 키로 서명한 파일만 설치하므로, 공개 키가 없는 빌드에서는 켜지 않고 메뉴와 설정에도 나오지 않는다.
@MainActor
final class Updates: NSObject, ObservableObject {
    static let shared = Updates()
    static let key = "SUPublicEDKey"
    static var ready: Bool { (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.isEmpty == false }

    /// 저절로 찾은 새 버전. 일하는 중에 창을 띄우지 않고 메뉴에 적어 둔다.
    @Published private(set) var found: String? { didSet { if found != oldValue { onFound?() } } }
    var onFound: (() -> Void)?
    private(set) var control: SPUStandardUpdaterController?
    /// 새 버전을 받아 두고 기다리는 까닭. 안내는 곧 사라지므로 메뉴와 설정에도 적어 둔다.
    @Published private(set) var pending: String?
    private var waiting: Timer?
    #if TOOLS
    var pretend: String?
    #endif

    func start() {
        guard Self.ready, control == nil else { return }
        control = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }
    /// 메뉴나 설정에서 직접 고른 때. 그것으로 새 버전을 본 것이므로 알림을 지운다.
    /// Sparkle은 창이 맨 앞에 와야만 봤다고 알려 주는데, 다른 앱이 앞을 내주지 않으면 그때가 오지 않아 알림이 남는다.
    func check() { NSApp.activate(ignoringOtherApps: true); control?.checkForUpdates(nil); found = nil }
    var automatic: Bool {
        get { control?.updater.automaticallyChecksForUpdates ?? false }
        set { objectWillChange.send(); control?.updater.automaticallyChecksForUpdates = newValue }
    }

    /// 지금 다시 켜면 잃는 것이 있는 일. 저절로 끝나거나 곧 끝낼 일만 넣는다. 끝나지 않는 일을 넣으면 새 버전이 켜지지 않는다.
    /// 저장하지 않은 이미지 편집은 꺼질 때 남겨 두었다가 켜질 때 그대로 여니(Draft) 기다리지 않는다.
    static var busy: String? {
        #if TOOLS
        if let p = shared.pretend { return p }
        #endif
        if Recorder.current != nil { return L("녹화가 끝나면 새 버전으로 다시 켭니다") }
        if ScrollCapture.isRunning { return L("스크롤 캡처가 끝나면 새 버전으로 다시 켭니다") }
        if MovieEditor.open.values.contains(where: { $0.model.progress != nil }) { return L("저장이 끝나면 새 버전으로 다시 켭니다") }
        if MovieEditor.open.values.contains(where: { $0.model.take != nil }) { return L("목소리 녹음이 끝나면 새 버전으로 다시 켭니다") }
        if MovieEditor.open.values.contains(where: { $0.model.scribing != nil }) { return L("자막 만들기가 끝나면 새 버전으로 다시 켭니다") }
        // 묻는 창이 떠 있으면 macOS가 앱을 끄지 않아, 껐다 켜기가 말없이 사라진다.
        if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) { return L("열어 둔 창에서 고르기가 끝나면 새 버전으로 다시 켭니다") }
        return nil
    }
    /// 하던 일이 끝나면 부른다. 바로 해도 되면 기다리지 않고 false.
    func hold(every s: Double = 1, busy: @escaping @MainActor () -> String? = { Updates.busy }, _ go: @escaping () -> Void) -> Bool {
        guard let what = busy() else { return false }
        pending = what; HUD.show(what)
        waiting?.invalidate()
        waiting = Timer(timeInterval: s, repeats: true) { [weak self] t in
            MainActor.assumeIsolated { if let what = busy() { if self?.pending != what { self?.pending = what }; return }; t.invalidate(); self?.waiting = nil; self?.pending = nil; go() }
        }
        RunLoop.main.add(waiting!, forMode: .common)
        return true
    }
}

extension Updates: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock go: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated { hold(go) }
    }
    /// 곧 꺼졌다가 새 버전으로 켜진다.
    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) { MainActor.assumeIsolated { Comeback.due = true } }
}

extension Updates: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    /// 저절로 찾은 것은 창을 띄우지 않는다. 메뉴 막대 아이콘의 점과 메뉴 항목으로만 알리고, 고르면 그때 창을 연다.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus now: Bool) -> Bool { false }
    nonisolated func standardUserDriverWillHandleShowingUpdate(_ shown: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let v = update.displayVersionString
        MainActor.assumeIsolated { if !state.userInitiated { found = v } }
    }
    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { MainActor.assumeIsolated { found = nil } }
    /// 바뀐 내용을 읽기 좋은 모양으로 바꿔 보여 준다.
    nonisolated func standardUserDriverWillShowReleaseNotesText(_ text: NSAttributedString, forUpdate update: SUAppcastItem, withBundleDisplayVersion v: String, bundleVersion: String) -> NSAttributedString? {
        update.itemDescription.map(UpdateNote.text)
    }
    nonisolated func standardUserDriverWillFinishUpdateSession() { MainActor.assumeIsolated { found = nil } }
}
