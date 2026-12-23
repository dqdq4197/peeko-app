import AppKit
import CoreGraphics

/// 마지막에 고른 영역을 모니터마다 따로 기억한다. 모니터 안에서의 자리로 적어 두어 배치를 바꿔도 어긋나지 않는다.
struct AreaMemory {
    /// 화면 하나. 연결할 때마다 바뀔 수 있는 번호 대신 모니터 고유의 이름으로 알아본다.
    struct Place { let id: String, frame: CGRect }
    /// 모니터별 기억과, 모니터를 가리지 않고 가장 마지막에 고른 영역.
    let key: String, latest: String
    var defaults = UserDefaults.standard

    static let capture = AreaMemory(key: Pref.lastAreas, latest: Pref.lastArea)
    static let record = AreaMemory(key: Pref.lastRecordAreas, latest: Pref.lastRecordArea)

    func save(_ rect: CGRect, on p: Place) {
        var all = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        all[p.id] = NSStringFromRect(rect.offsetBy(dx: -p.frame.minX, dy: -p.frame.minY))
        defaults.set(all, forKey: key)
        defaults.set(NSStringFromRect(rect), forKey: latest)
    }
    /// 이 모니터에서 고른 적이 없으면 nil. 모니터별로 적기 전 버전의 기록은 그 자리가 이 모니터일 때만 쓴다.
    func recall(on p: Place) -> CGRect? {
        if let s = (defaults.dictionary(forKey: key) as? [String: String])?[p.id] {
            let r = NSRectFromString(s)
            guard r.width >= 4, r.height >= 4 else { return nil }
            // 그사이 해상도가 작아졌으면 화면 안으로 들인다.
            let fit = CGRect(origin: .zero, size: p.frame.size)
            return (fit.contains(r) ? r : AreaMath.carry(r.size, hold: .zero, at: r.origin, in: fit)).offsetBy(dx: p.frame.minX, dy: p.frame.minY)
        }
        guard let r = defaults.string(forKey: latest).map(NSRectFromString), r.width >= 4, r.height >= 4, p.frame.contains(r) else { return nil }
        return r
    }
}

extension AreaMemory {
    @MainActor func save(_ rect: CGRect, on s: NSScreen) { save(rect, on: Place(id: s.steadyID, frame: s.frame)) }
    /// 마우스가 있는 모니터에서 마지막에 고른 영역.
    @MainActor func recallHere() -> CGRect? {
        let mouse = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
        return recall(on: Place(id: s.steadyID, frame: s.frame))
    }
}

extension NSScreen {
    /// 다시 연결해도 바뀌지 않는 모니터 이름.
    var steadyID: String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(), let s = CFUUIDCreateString(nil, u) else { return "\(displayID)" }
        return s as String
    }
}
