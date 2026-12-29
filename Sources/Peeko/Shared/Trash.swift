import AppKit

/// 파일을 휴지통으로 옮기는 한곳. 점검할 때는 bin으로 옮겨, 사용자의 휴지통에 시험 파일이 섞이지 않게 한다.
enum Trash {
    nonisolated(unsafe) static var bin: URL?
    static func put(_ u: URL) throws {
        if let bin { _ = try hide(u, bin) } else { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
    }
    /// 여러 개를 한꺼번에. 어디로 갔는지 돌려준다.
    @MainActor static func put(_ all: [URL], done: @escaping @MainActor ([URL: URL], Error?) -> Void) {
        guard let bin else { NSWorkspace.shared.recycle(all) { moved, e in Task { @MainActor in done(moved, e) } }; return }
        var moved: [URL: URL] = [:], bad: Error?
        for u in all { do { moved[u] = try hide(u, bin) } catch { bad = error } }
        Task { @MainActor [moved, bad] in done(moved, bad) }
    }
    private static func hide(_ u: URL, _ bin: URL) throws -> URL {
        let box = bin.appendingPathComponent(UUID().uuidString, isDirectory: true), to = box.appendingPathComponent(u.lastPathComponent)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: u, to: to)
        return to
    }
}
