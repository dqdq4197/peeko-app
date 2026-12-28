@testable import PeekoCore
import AppKit

/// Softshot에서 쓰던 캡처와 설정을 이어받는지 임시 폴더에서 확인한다.
@MainActor
enum HandoverTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) {
        let fm = FileManager.default, root = dir.appendingPathComponent("handover-\(getpid())"), old = root.appendingPathComponent("Softshot"), new = root.appendingPathComponent("Peeko")
        for p in ["media", "projects", "backdrops"] { try? fm.createDirectory(at: old.appendingPathComponent(p), withIntermediateDirectories: true) }
        try? fm.createDirectory(at: new.appendingPathComponent("media"), withIntermediateDirectories: true)
        func put(_ base: URL, _ path: String, _ text: String) { try? Data(text.utf8).write(to: base.appendingPathComponent(path)) }
        func read(_ base: URL, _ path: String) -> String? { (try? Data(contentsOf: base.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }
        put(old, "media/a b.png", "1"); put(old, "media/same.png", "old"); put(new, "media/same.png", "new")
        put(old, "projects/a b.softshot", "2"); put(old, "backdrops/c.jpg", "3"); put(old, ".DS_Store", "")
        let n = Handover.files(from: old, to: new)
        check("캡처와 편집 정보 이어받기", n == 3 && read(new, "media/a b.png") == "1" && read(new, "projects/a b.peeko") == "2" && read(new, "backdrops/c.jpg") == "3", "\(n)개")
        check("같은 이름은 덮어쓰지 않음", read(new, "media/same.png") == "new" && read(old, "media/same.png") == "old", "")
        try? fm.removeItem(at: old.appendingPathComponent("media/same.png"))
        let again = Handover.files(from: old, to: new)
        check("다 옮기면 빈 폴더만 치움", again == 0 && !fm.fileExists(atPath: old.path) && Handover.files(from: old, to: new) == 0, "")
        try? fm.removeItem(at: root)

        let suite = "peeko-handover-\(getpid())".box, d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set("mine", forKey: "cardSize")
        Handover.settings(["cardSize": "old", "recentColors": ["FF0000"], Pref.welcomed: true], into: d)
        let first = d.string(forKey: "cardSize") == "mine" && d.stringArray(forKey: "recentColors") == ["FF0000"] && d.object(forKey: Pref.welcomed) == nil
        d.removeObject(forKey: "recentColors"); Handover.settings(["recentColors": ["00FF00"]], into: d)
        check("설정은 한 번만 이어받기", first && d.object(forKey: "recentColors") == nil, "")
        check("예전 프로젝트 파일 열기", Project.opens(URL(fileURLWithPath: "/a.softshot")) && Project.opens(URL(fileURLWithPath: "/a.peeko")) && !Project.opens(URL(fileURLWithPath: "/a.png")), "")
    }
}
