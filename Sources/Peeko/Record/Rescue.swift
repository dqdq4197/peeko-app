import AVFoundation
import AppKit

/// 녹화 중에 앱이 꺼지거나 저장에 실패했을 때 그때까지의 영상을 되살린다.
/// 녹화하는 동안 표시 파일을 두고, 정상으로 끝나면 지운다. 다음에 열었을 때 표시가 남아 있으면 끊긴 녹화다.
enum Rescue {
    struct Note: Codable { var file: String, pid: Int32, path: String? }
    enum Outcome: Equatable { case none, busy, saved(URL, Double), lost(URL) }

    static func note(for movie: URL) -> URL {
        let folder = movie.deletingLastPathComponent()
        // 고른 폴더에 표시 파일이 보이지 않게 앱 폴더에 둔다.
        return ([Vault.folder, Vault.inside].contains { $0.path == folder.real.path } ? Vault.home : folder).appendingPathComponent("recording.json")
    }
    static func begin(_ movie: URL) {
        try? JSONEncoder().encode(Note(file: movie.lastPathComponent, pid: getpid(), path: movie.path)).write(to: note(for: movie), options: .atomic)
    }
    /// 아직 찍거나 마무리하는 중인지.
    static func pending(_ movie: URL) -> Bool { (try? JSONDecoder().decode(Note.self, from: Data(contentsOf: note(for: movie))))?.file == movie.lastPathComponent }
    static func end(_ movie: URL) { try? FileManager.default.removeItem(at: note(for: movie)) }

    /// folder에서 끊긴 녹화를 찾아 되살린다. 다른 Peeko가 녹화하는 중이면 건드리지 않는다.
    static func check(_ folder: URL, alive: (Int32) -> Bool = isRunning) async -> Outcome {
        let mark = note(for: folder.appendingPathComponent("x.mov"))
        guard let data = try? Data(contentsOf: mark), let n = try? JSONDecoder().decode(Note.self, from: data) else { return .none }
        if alive(n.pid) { return .busy }
        // 보관함 안의 파일만 다룬다. 그 디스크가 빠져 있으면 다시 연결될 때까지 표시를 남겨 둔다.
        var movie = folder.appendingPathComponent((n.file as NSString).lastPathComponent)
        if let p = n.path, mark.deletingLastPathComponent().path == Vault.home.path {
            movie = URL(fileURLWithPath: p)
            guard FileManager.default.fileExists(atPath: movie.deletingLastPathComponent().path) else { return .none }
        }
        try? FileManager.default.removeItem(at: mark)
        guard FileManager.default.fileExists(atPath: movie.path) else { return .none }
        if let s = await repair(movie) { return .saved(movie, s) }
        return .lost(movie)
    }
    static func isRunning(_ pid: Int32) -> Bool {
        pid != getpid() && NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// 읽을 수 있으면 보통 동영상으로 다시 묶고 길이를 돌려준다. 화질은 바뀌지 않는다. 묶지 못하면 원래 파일을 그대로 둔다.
    static func repair(_ movie: URL) async -> Double? {
        let asset = AVURLAsset(url: movie)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0.1 else { return nil }
        let temp = movie.deletingLastPathComponent().appendingPathComponent(".rescue-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
            session.outputURL = temp
            session.outputFileType = .mov
            await session.export()
            if session.status == .completed, let made = try? await AVURLAsset(url: temp).load(.duration).seconds, abs(made - seconds) < 0.5 {
                let tie = Ties.find(movie)
                _ = try? FileManager.default.replaceItemAt(movie, withItemAt: temp)
                Ties.renew(tie, movie)
            }
        }
        return seconds
    }

    static func length(_ seconds: Double) -> String { let s = Int(seconds.rounded()); return String(format: "%d:%02d", s / 60, s % 60) }

    /// 앱을 열 때 한 번 부른다.
    @MainActor static func atLaunch() {
        Task {
            switch await check(Library.folder) {
            case .none, .busy: break
            case let .saved(url, s):
                QuickAccess.shared.show(url)
                HUD.show("중간에 끊긴 녹화를 되살렸습니다 (\(length(s)))")
            case let .lost(url):
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                HUD.show("끊긴 녹화가 너무 짧거나 손상되어 되살리지 못했습니다")
            }
        }
    }
}

/// 녹화를 담을 디스크의 남은 공간.
enum DiskRoom {
    enum Level { case fine, low, full }
    /// 가장 높은 화질로도 1분쯤 여유가 있을 때 끝낸다.
    static func level(_ bytes: Int64) -> Level { bytes < 300_000_000 ? .full : bytes < 2_000_000_000 ? .low : .fine }
    static func free(at url: URL) -> Int64? {
        let v = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return v?.volumeAvailableCapacity.map(Int64.init)
    }
    static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// 오래 걸리는 일을 하는 동안 macOS에 알린다. 알리지 않으면 창이 가려졌을 때 앱이 느려지고, 몇 시간 걸리는 저장 도중에 Mac이 잠든다.
final class Busy {
    private var token: NSObjectProtocol?
    init(_ why: String) { token = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: why) }
    func end() { if let token { ProcessInfo.processInfo.endActivity(token) }; token = nil }
    deinit { end() }
}
