import AppKit

/// 앱 이름이 Softshot이던 때의 캡처와 설정을 이어받는다. 옛 이름은 여기와 예전 파일을 여는 곳에만 남긴다.
enum Handover {
    static let oldID = "local.softshot.app", oldName = "Softshot", oldExtension = "softshot"
    private static let done = "movedFromSoftshot"

    /// 켤 때 가장 먼저 부른다. 옛 앱이 꺼지지 않으면 false. 두 앱이 같은 단축키와 파일을 함께 쓰지 않게 한다.
    @MainActor
    static func atLaunch() -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: oldID)
        running.forEach { $0.terminate() }
        let limit = Date().addingTimeInterval(5)
        while running.contains(where: { !$0.isTerminated }), Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        guard running.allSatisfy(\.isTerminated) else {
            let a = NSAlert()
            a.messageText = "Softshot이 아직 켜져 있습니다"
            a.informativeText = "Peeko는 Softshot의 새 이름입니다. Softshot을 종료한 뒤 Peeko를 다시 열면 캡처와 설정이 이어집니다."
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            return false
        }
        settings(UserDefaults.standard.persistentDomain(forName: oldID) ?? [:], into: .standard)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        files(from: support.appendingPathComponent(oldName, isDirectory: true), to: support.appendingPathComponent("Peeko", isDirectory: true))
        return true
    }

    /// 처음 한 번만 옮기고, 새 앱에서 이미 정한 값은 건드리지 않는다. 권한을 다시 받아야 하므로 시작 안내는 다시 보여 준다.
    static func settings(_ old: [String: Any], into d: UserDefaults) {
        guard !old.isEmpty, !d.bool(forKey: done) else { return }
        for (k, v) in old where k != Pref.welcomed && k != Pref.welcomeStep && d.object(forKey: k) == nil { d.set(v, forKey: k) }
        d.set(true, forKey: done)
    }

    /// 파일을 하나씩 옮긴다. 같은 이름이 있으면 덮어쓰지 않고 옛 폴더에 남긴다. 중간에 멈춰도 다음에 이어서 옮긴다.
    @discardableResult
    static func files(from old: URL, to new: URL) -> Int {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        var moved = 0
        for item in items where item.lastPathComponent != ".DS_Store" {
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                moved += files(from: item, to: new.appendingPathComponent(item.lastPathComponent, isDirectory: true))
                continue
            }
            let name = item.pathExtension == oldExtension ? item.deletingPathExtension().appendingPathExtension(Project.ext).lastPathComponent : item.lastPathComponent
            let target = new.appendingPathComponent(name)
            if !fm.fileExists(atPath: target.path), (try? fm.moveItem(at: item, to: target)) != nil { moved += 1 }
        }
        // 남은 것이 없을 때만 빈 폴더를 치운다.
        if let left = try? fm.contentsOfDirectory(atPath: old.path), left.allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(at: old) }
        return moved
    }
}
