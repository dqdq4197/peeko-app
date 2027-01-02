import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// 배경으로 쓰는 사진. 줄인 사본을 내용으로 정한 이름으로 보관해 같은 사진은 한 번만 저장한다.
enum PictureStore {
    static var folder: URL = Library.home.appendingPathComponent("backdrops", isDirectory: true)
    /// 보관하는 사진의 긴 변. 4K로 내보내도 늘어나지 않게 한다.
    static let most = 4096
    private static let lock = NSLock()
    private static var loaded: [String: CGImage] = [:]
    /// 프로젝트 파일에 들어 있던 사진. 보관함에는 넣지 않는다.
    private static var embedded: [String: Data] = [:]

    /// 파일 이름으로 쓰므로 우리가 만든 이름만 받는다.
    static func valid(_ name: String) -> Bool { name.count == 24 && name.allSatisfy { "0123456789abcdef".contains($0) } }
    private static func file(_ name: String) -> URL { folder.appendingPathComponent(name).appendingPathExtension("jpg") }
    static func name(_ data: Data) -> String { SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined() }

    static func all() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return files.filter { $0.pathExtension == "jpg" }.sorted { date($0) > date($1) }.map { $0.deletingPathExtension().lastPathComponent }.filter(valid)
    }
    static func data(_ name: String) -> Data? {
        guard valid(name) else { return nil }
        lock.lock(); defer { lock.unlock() }
        return embedded[name] ?? (try? Data(contentsOf: file(name)))
    }
    /// 이 사진이 든 파일. 목록에서 뺐으면 편집 정보 곁의 사본을 찾고, 기억에만 있으면 잠깐 쓸 파일로 만든다.
    static func place(_ name: String, or beside: [URL]) -> URL? {
        guard valid(name) else { return nil }
        if let u = ([file(name)] + beside).first(where: { (try? Data(contentsOf: $0)).map(Self.name) == name }) { return u }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("peeko-\(name).jpg")
        guard let d = data(name), (try? d.write(to: u, options: .atomic)) != nil else { return nil }
        return u
    }
    static func image(_ name: String) -> CGImage? {
        lock.lock()
        let had = loaded[name]
        lock.unlock()
        if let had { return had }
        guard let d = data(name), let image = decode(d as CFData, most) else { return nil }
        lock.lock(); defer { lock.unlock() }
        // 사진의 크기가 저마다 다르므로 수가 아니라 화소로 센다(200MB쯤).
        if loaded.values.reduce(image.width * image.height, { $0 + $1.width * $1.height }) > 50_000_000 { loaded = [:] }
        loaded[name] = image
        return image
    }
    private static func decode(_ d: CFData, _ size: Int) -> CGImage? { CGImageSourceCreateWithData(d, nil).flatMap { thumbnail($0, size) } }
    private static func thumbnail(_ s: CGImageSource, _ size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                   kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary)
    }
    /// 사진을 보관하고 이름을 돌려준다.
    static func add(_ url: URL) -> String? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let image = thumbnail(s, most) else { return nil }
        // 잔잔한 하늘이나 그러데이션은 조금만 세게 눌러도 네모난 얼룩이 생긴다.
        // JPEG에는 투명이 없으므로 흰 바탕에 얹는다.
        guard let c = Renderer.bitmap(image.width, image.height) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(r); c.draw(image, in: r)
        guard let flat = c.makeImage(), let d = NSBitmapImageRep(cgImage: flat).representation(using: .jpeg, properties: [.compressionFactor: 0.97]) else { return nil }
        let name = name(d)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file(name).path) { try d.write(to: file(name), options: .atomic) }
        } catch { return nil }
        return name
    }
    /// 목록에서 빼고 파일은 휴지통으로 보낸다. 지금 편집 중인 그림에서는 계속 보인다.
    static func remove(_ name: String) {
        guard valid(name) else { return }
        if let d = data(name) { lock.lock(); embedded[name] = d; lock.unlock() }
        try? Trash.put(file(name))
    }
    /// 기억해 둔 사진을 비운다. 앱을 새로 켠 상태를 점검할 때 쓴다.
    static func forget() { lock.lock(); loaded = [:]; embedded = [:]; lock.unlock() }
    /// 프로젝트에 들어 있던 사진을 이번 실행 동안 쓸 수 있게 한다. 내용과 이름이 맞을 때만 받는다.
    static func embed(_ data: Data, as name: String) -> Bool {
        guard valid(name), Self.name(data) == name, decode(data as CFData, 64) != nil else { return false }
        lock.lock(); defer { lock.unlock() }
        embedded[name] = data
        return true
    }
}

/// 이름 없이 모양으로 고르는 배경 설정 모음.
struct StagePreset: Codable, Identifiable, Equatable { var id = UUID(); var stage: Stage }

@MainActor
final class PresetStore: ObservableObject {
    private struct Saved: Codable { var presets: [StagePreset] = []; var auto: UUID?; var last: Stage? }
    private static let key = "backdropPresets"
    private let defaults: UserDefaults?
    @Published private var saved: Saved { didSet { if let d = try? JSONEncoder().encode(saved) { defaults?.set(d, forKey: Self.key) } } }

    /// 여러 창이 한 모음을 함께 쓴다. 창마다 따로 두면 나중에 저장한 창이 다른 창에서 담은 것을 지운다.
    static func of(_ d: UserDefaults?) -> PresetStore { d === UserDefaults.standard ? shared : PresetStore(defaults: d) }
    private static let shared = PresetStore(defaults: .standard)
    init(defaults: UserDefaults?) {
        self.defaults = defaults
        var s = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        s.presets = s.presets.compactMap { p in p.stage.checked().map { StagePreset(id: p.id, stage: $0) } }
        s.last = s.last?.checked()
        saved = s
    }
    var presets: [StagePreset] { saved.presets }
    /// 마지막에 쓴 설정. 배경을 뺐다가 그대로 되살릴 때 쓴다.
    var last: Stage? { saved.last }
    /// 새 이미지를 열 때 저절로 입힐 설정.
    var auto: StagePreset? { saved.presets.first { $0.id == saved.auto } }

    func remember(_ s: Stage) { if s.backdrop != nil, saved.last != s { saved.last = s } }
    @discardableResult func add(_ s: Stage) -> StagePreset? {
        guard s.backdrop != nil, !saved.presets.contains(where: { $0.stage == s }) else { return nil }
        let p = StagePreset(stage: s)
        saved.presets.append(p)
        return p
    }
    func remove(_ id: UUID) { saved.presets.removeAll { $0.id == id }; if saved.auto == id { saved.auto = nil } }
    func setAuto(_ id: UUID?) { saved.auto = id }
}
