import AppKit
import AVFoundation
import Combine
import ImageIO
import SwiftUI

/// 지금까지 캡처한 것을 썸네일로 보는 창. 고르고, 크게 보고, 끌어 놓는 조작은 HistoryGrid가 맡는다.
@MainActor
enum HistoryWindow {
    private static let single = SingleWindow { make(folder: Library.folder) }
    static func show() { shown = Library.folder; single.show() }
    private static weak var grid: HistoryController?
    /// 이것들을 골라 보여 준다. 보관함 밖에 있으면 Finder에서 보여 준다.
    static func reveal(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let held = urls.filter(Vault.owns)
        guard !held.isEmpty else { NSWorkspace.shared.activateFileViewerSelecting(urls); return }
        show(); grid?.reveal(held)
    }
    private static var shown: URL?
    /// 보관함이 바뀌면 열려 있던 창도 새 보관함을 보여 준다.
    static func follow() { if single.isOpen, shown != Library.folder { shown = Library.folder; single.remake() } }

    static func make(folder: URL, type: NSWindow.Type = NSWindow.self) -> NSWindow {
        let w = type.init(contentRect: CGRect(x: 0, y: 0, width: 900, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let c = HistoryController(model: HistoryModel(folder: folder))
        grid = c
        w.title = L("캡처 기록")
        w.contentViewController = c
        w.setContentSize(CGSize(width: 900, height: 620))
        w.contentMinSize = CGSize(width: 640, height: 400)
        w.toolbarStyle = .unified
        w.toolbar = c.makeToolbar()
        w.initialFirstResponder = c.grid
        return w
    }
}

struct HistoryItem: Identifiable, Equatable {
    let url: URL, date: Date, bytes: Int
    /// 편집해서 같은 파일에 다시 저장했는지 알아본다.
    var changed = Date.distantPast
    var id: URL { url }
    var isImage: Bool { url.pathExtension == "png" }
    var isMovie: Bool { url.pathExtension == "mov" }
    var opens: String { isImage || isMovie ? L("편집") : L("열기") }
}

/// 썸네일 자리를 미리 잡기 위한 크기와 동영상 길이.
struct HistoryFacts: Equatable {
    var pixels: CGSize, seconds: Double?
    static let unknown = HistoryFacts(pixels: CGSize(width: 1600, height: 1000), seconds: nil)
    var length: String? { seconds.map { let s = max(1, Int($0.rounded())); return String(format: "%d:%02d", s / 60, s % 60) } }
}

@MainActor
final class HistoryModel: ObservableObject {
    enum Kind: CaseIterable {
        case all, image, movie
        var name: String { switch self { case .all: L("모두"); case .image: L("이미지‖여럿"); case .movie: L("동영상과 GIF") } }
    }

    @Published private(set) var items: [HistoryItem] = []
    @Published var kind = Kind.all
    @Published var query = TextQuery("")
    let text: TextIndex
    private let limit: Int?
    private var watchers: [DispatchSourceFileSystemObject] = []
    /// 고른 보관함을 볼 때는 Peeko 안에 남은 것도 함께 보여 준다.
    private let places: [URL]
    private var pending: Task<Void, Never>?
    @Published private(set) var facts: [URL: HistoryFacts] = [:]
    private var known: [URL: Date] = [:]
    /// 원본인지 완성본인지. 지문을 읽어야 하므로 뒤에서 찾는다.
    @Published private(set) var roles: [URL: Role] = [:]
    private var casting: Task<Void, Never>?, tied: Any?
    private func cast() {
        let movies = items.filter(\.isMovie).map(\.url)
        casting?.cancel()
        casting = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { Ties.roles(movies) }.value
            if !Task.isCancelled, let self, found != self.roles { self.roles = found }
        }
    }
    /// ⌘Z로 되돌릴 수 있게 휴지통에 넣은 자리를 기억한다.
    private(set) var trashed: [[(from: URL, trash: URL)]] = []

    /// limit을 주면 최근 것만 그만큼 읽는다.
    init(folder: URL, limit: Int? = nil) {
        self.limit = limit
        places = Vault.isSet && folder == Library.folder && folder != Vault.inside ? [folder, Vault.inside] : [folder]
        text = .beside(places.last!)
        reload()
        places.forEach(watch)
        tied = NotificationCenter.default.publisher(for: Ties.changed).sink { [weak self] _ in MainActor.assumeIsolated { self?.cast() } }
    }
    private func watch(_ folder: URL) {
        // 창이 열려 있는 동안 새로 찍거나 지운 것을 바로 반영한다.
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        w.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.pending?.cancel()
                self?.pending = Task { [weak self] in
                    try? await Moment.wait(0.25)
                    if !Task.isCancelled { self?.reload() }
                }
            }
        }
        w.setCancelHandler { Darwin.close(fd) }
        w.resume()
        watchers.append(w)
    }
    deinit { watchers.forEach { $0.cancel() } }

    func reload() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey, .contentModificationDateKey]
        let files = places.flatMap { d in Vault.ours(((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []).filter { Vault.kinds.contains($0.pathExtension) }, in: d) }
        var found: [HistoryItem] = []
        for u in files {
            let v = try? u.resourceValues(forKeys: keys)
            found.append(HistoryItem(url: u, date: v?.creationDate ?? .distantPast, bytes: v?.fileSize ?? 0, changed: v?.contentModificationDate ?? .distantPast))
        }
        // 같은 때에 찍힌 것은 이름순으로 두어 자리가 흔들리지 않게 한다.
        found.sort { (a: HistoryItem, b: HistoryItem) -> Bool in a.date == b.date ? a.url.path < b.url.path : a.date > b.date }
        if let limit { found = Array(found.prefix(limit)) }
        if found != items { measure(found); items = found; cast() }
    }
    /// 그림은 머리말만 읽으면 되므로 바로, 동영상은 뒤에서 읽는다.
    private func measure(_ list: [HistoryItem]) {
        var next = facts
        for i in list where known[i.url] != i.changed {
            // 클라우드에만 있는 것은 읽지 않는다. 내려받으면 다시 본다.
            if Vault.isAway(i.url) { continue }
            known[i.url] = i.changed
            if i.isMovie {
                let url = i.url
                Task { [weak self] in
                    let asset = AVURLAsset(url: url)
                    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                          let (size, turn) = try? await track.load(.naturalSize, .preferredTransform), let d = try? await asset.load(.duration) else { return }
                    let r = CGRect(origin: .zero, size: size).applying(turn)
                    self?.facts[url] = HistoryFacts(pixels: r.size, seconds: d.seconds)
                }
            } else if let src = CGImageSourceCreateWithURL(i.url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                      let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0 {
                next[i.url] = HistoryFacts(pixels: CGSize(width: w, height: h), seconds: nil)
            }
        }
        if next != facts { facts = next }
    }

    /// 날짜별로 묶은 목록.
    func sections(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, items: [HistoryItem])] {
        let shown = items.filter { (kind == .all || (kind == .image) == $0.isImage) && (query.isEmpty || text.matches($0, query)) }
        let f = DateFormatter()
        f.locale = .words
        var out: [(title: String, items: [HistoryItem])] = []
        for item in shown {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.date), to: calendar.startOfDay(for: now)).day ?? 0
            f.dateFormat = calendar.isDate(item.date, equalTo: now, toGranularity: .year) ? L("M월 d일 EEEE") : L("yyyy년 M월 d일")
            let title = days == 0 ? L("오늘") : days == 1 ? L("어제") : f.string(from: item.date)
            if out.last?.title == title { out[out.count - 1].items.append(item) } else { out.append((title, [item])) }
        }
        return out
    }

    /// 휴지통으로 옮긴다. 되돌릴 수 있도록 바로 지우지 않는다.
    func trash(_ list: [HistoryItem]) {
        guard !list.isEmpty else { return }
        // 가리기 전 원본이 남지 않도록 편집 정보도 함께 옮긴다.
        let sides = Ties.leaving(list.map(\.url))
        Trash.put(list.map(\.url) + sides) { moved, error in
            if !moved.isEmpty { self.trashed.append(moved.map { (from: $0.key, trash: $0.value) }) }
            self.reload()
            if let error { HUD.show(L("휴지통으로 옮기지 못했습니다: \(error.localizedDescription)")) }
            else { HUD.show(list.count == 1 ? L("휴지통으로 옮겼습니다. ⌘Z로 되돌립니다") : L("\(list.count)개를 휴지통으로 옮겼습니다. ⌘Z로 되돌립니다")) }
        }
    }
    /// 마지막에 버린 것을 제자리로 돌려놓고, 돌아온 파일을 알려 준다. 그사이 같은 이름이 생겼으면 덮어쓰지 않는다.
    @discardableResult func restore() -> [URL] {
        guard let last = trashed.popLast() else { return [] }
        var back: [URL] = [], left: [(from: URL, trash: URL)] = []
        for m in last {
            do { try FileManager.default.moveItem(at: m.trash, to: m.from); back.append(m.from) } catch { left.append(m) }
        }
        reload()
        HUD.show(left.isEmpty ? L("되돌렸습니다") : L("\(left.count)개를 되돌리지 못했습니다. Finder의 휴지통에서 꺼내 주세요"))
        return back
    }
}

/// 원본을 통째로 읽지 않고 작은 그림만 만든다.
enum Thumbnails {
    static let small = 480
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 220 << 20; return c }()

    /// 화면에 필요한 만큼만 크게 만든다.
    static func size(for pixels: CGFloat) -> Int { [small, 960].first { pixels <= CGFloat($0) } ?? 1600 }
    private static func key(_ url: URL, _ version: Date, _ side: Int) -> NSString { "\(url.path)|\(version.timeIntervalSince1970)|\(side)" as NSString }
    static func ready(_ url: URL, version: Date, side: Int) -> NSImage? { cache.object(forKey: key(url, version, side)) }

    static func load(_ url: URL, version: Date = .distantPast, side: Int = small) async -> NSImage? {
        if let hit = ready(url, version: version, side: side) { return hit }
        if Vault.isAway(url) { return nil }
        let image: CGImage?
        if url.pathExtension == "mov" {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: side, height: side)
            image = try? await gen.image(at: .zero).image
        } else {
            image = await Task.detached(priority: .userInitiated) {
                CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
                }
            }.value
        }
        guard let image else { return nil }
        let out = NSImage(cgImage: image, size: .zero)
        cache.setObject(out, forKey: key(url, version, side), cost: image.bytesPerRow * image.height)
        return out
    }
}
