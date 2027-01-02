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
    private let patience = Patience()
    #if TOOLS
    var pretend: String?
    #endif

    func start() {
        guard Self.ready, control == nil else { return }
        control = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }
    /// 메뉴나 설정에서 직접 고른 때. 그것으로 새 버전을 본 것이므로 알림을 지운다.
    /// Sparkle은 창이 맨 앞에 와야만 봤다고 알려 주는데, 다른 앱이 앞을 내주지 않으면 그때가 오지 않아 알림이 남는다.
    func check() { NSApp.activate(ignoringOtherApps: true); AppWindows.expect(); control?.checkForUpdates(nil); found = nil }
    var automatic: Bool {
        get { control?.updater.automaticallyChecksForUpdates ?? false }
        set { objectWillChange.send(); control?.updater.automaticallyChecksForUpdates = newValue }
    }

    static var busy: String? {
        #if TOOLS
        if let p = shared.pretend { return p }
        #endif
        return Chore.now?.update
    }
    /// 하던 일이 끝나면 부른다. 바로 해도 되면 기다리지 않고 false.
    func hold(every s: Double = 1, busy: @escaping @MainActor () -> String? = { Updates.busy }, _ go: @escaping () -> Void) -> Bool {
        // 새 버전으로 켜질 때 언어도 바뀌므로 언어 때문에 따로 켜지 않는다.
        Tongue.shared.cancel()
        let held = patience.hold(every: s, busy: busy, told: { [weak self] in if self?.pending != $0 { self?.pending = $0 } }, go)
        if held, let pending { HUD.show(pending) }
        return held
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
