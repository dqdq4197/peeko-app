@testable import PeekoCore
import AppKit
import SwiftUI

/// 이 Mac의 권한은 건드리지 않고, 가짜 시스템으로 권한 안내를 확인한다.
@MainActor
enum PermissionTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        let suite = "peeko-permission-\(getpid())", d = UserDefaults.box(suite)
        defer { d.removePersistentDomain(forName: suite) }
        var allowed = false, half = false, id = "v1", works = true, log: [String] = []
        let s = PermissionModel.System(allowed: { allowed }, turned: { half }, request: { log.append("요청") }, reset: { log.append("지움"); return works },
                                       settings: { log.append("설정") }, relaunch: { log.append("다시") }, identity: { id })
        func model() -> PermissionModel { PermissionModel(system: s, defaults: d) }

        let fresh = model().reason
        d.set(true, forKey: Pref.welcomed)
        let unknown = model().reason, silent = PermissionModel.atLaunch(s, d) == .nothing
        allowed = true; let fine = PermissionModel.atLaunch(s, d) == .nothing
        allowed = false; let off = model().reason, offQuiet = PermissionModel.atLaunch(s, d) == .nothing
        id = "v2"; let updated = model().reason
        check("권한이 없는 까닭 가리기", fresh == .never && unknown == .unknown && off == .off && updated == .updated, "\(fresh) \(unknown) \(off) \(updated)")
        let told = [PermissionModel.atLaunch(s, d), PermissionModel.atLaunch(s, d)]
        check("업데이트 뒤 한 번만 알리기", silent && fine && offQuiet && told == [.show, .nothing] && log.isEmpty, "\(told)")

        // 다시 허용하기 → 앱이 다시 열림 → 아직 꺼짐 → 켜짐
        var m = model()
        await m.repair()
        let first = log == ["지움", "요청"] && m.step == .waiting
        // 몇 번을 다시 열어도 macOS에 또 요청하지 않고, 지우고 다시 허용하는 길을 보여 준다.
        let opens = (0..<3).map { _ in PermissionModel.atLaunch(s, d) }
        m = model(); let resumed = m.step == .explain && m.reason == .stuck && opens == [.show, .show, .show] && log == ["지움", "요청"]
        check("다시 열 때마다 묻지 않기", resumed, "\(opens) \(log)")
        await m.repair(); let again = log == ["지움", "요청", "지움", "요청"] && m.step == .waiting
        m.tick(); let still = m.step == .waiting && !m.turned
        half = true; m.tick(); let knows = m.turned && m.step == .waiting; half = false
        allowed = true; m.tick()
        check("다시 허용하고 이어서 하기", first && again && still && knows && !m.turned && m.step == .done && d.string(forKey: Pref.permissionIdentity) == "v2" && !d.bool(forKey: Pref.permissionPending), "\(log)")
        allowed = false; d.set(true, forKey: Pref.permissionPending); allowed = true
        check("다시 열렸을 때 켜져 있으면 알리기", PermissionModel.atLaunch(s, d) == .back && PermissionModel.atLaunch(s, d) == .nothing, "")

        allowed = false; id = "v3"; works = false; log = []
        m = model(); await m.repair()
        let hand = m.step == .manual && log == ["지움"]
        m.openSettings(); let stays = m.step == .manual; m.closed()
        check("못 지우면 직접 하는 방법", hand && stays && PermissionModel.atLaunch(s, d) == .show, "\(log)")
        check("앱의 서명 읽기", PermissionModel.identity?.isEmpty == false, String((PermissionModel.identity ?? "없음").prefix(24)))

        // 모든 화면
        works = true
        func shot(_ name: String, _ set: () async -> PermissionModel) async {
            for dark in [false, true] {
                let host = NSHostingView(rootView: PermissionView(model: await set(), close: {}))
                let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: PermissionView.size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false; w.titlebarAppearsTransparent = true
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                w.contentView = host; w.orderFrontRegardless()
                await Moment.pass(150)
                EditorTest.snapshot(host, dir.appendingPathComponent("permission-\(name)-\(dark ? "dark" : "light").png"))
                w.close()
            }
        }
        d.removeObject(forKey: Pref.permissionPending)
        await shot("updated") { model() }
        id = "v2"; await shot("off") { model() }
        d.removeObject(forKey: Pref.permissionIdentity); await shot("unknown") { model() }
        await shot("waiting") { let m = model(); m.ask(); return m }
        await shot("stuck") { d.set(true, forKey: Pref.permissionPending); return model() }
        await shot("manual") { let m = model(); m.showManual(); return m }
        allowed = true; await shot("done") { model() }
    }
}
