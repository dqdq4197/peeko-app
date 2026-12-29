@testable import PeekoCore
import AppIntents
import AppKit

/// 단축어 앱에서 부르는 동작.
@MainActor
enum IntentTest {
    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        // 빌드할 때 넣은 목록이 코드와 맞는지. 이것이 빠지면 단축어 앱에 아무것도 나오지 않는다.
        let list = Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let names = ["ShotIntent", "ReadIntent", "FilmIntent", "FilmEndIntent", "EditIntent"], acts = list?["actions"] as? [String: [String: Any]] ?? [:]
        check("단축어 동작이 모두 앱에 들어 있음", Set(acts.keys) == Set(names) && (list?["autoShortcuts"] as? [Any])?.count == PeekoShortcuts.appShortcuts.count, "\(acts.keys.sorted())")
        let lost = acts.values.compactMap { $0["mangledTypeName"] as? String }.filter { _typeByName($0) == nil }
        check("목록의 이름으로 코드를 찾음", !acts.isEmpty && lost.isEmpty, "\(lost)")

        // 허용을 기다리는 일은 어떤 길로 끝나도 답을 받는다. 답이 없으면 단축어가 멈춘 채 남는다.
        let suite = "peeko-intent-\(getpid())".box, d = UserDefaults(suiteName: suite)!; defer { d.removePersistentDomain(forName: suite) }
        let book = UrlBook(d), gate = UrlGate(book: book, hidden: true, recording: { false }), c = AppDelegate.Command(title: "전체 화면 캡처", url: "capture-fullscreen", key: nil, run: {})
        func until(_ ok: () -> Bool) async { for _ in 0..<200 where !ok() { await Moment.pass(16) } }
        func asked(_ act: () async -> Void) async -> Bool? {
            var got: Bool?; Task { got = await gate.ask(c) }
            await until { gate.panel != nil }; await Moment.pass(600); await act(); await until { got != nil }; return got
        }
        let no = await asked { gate.press(false, keep: false) }
        var twice: Bool?; let yes = await asked { twice = await gate.ask(c); gate.press(true, keep: true) }
        check("단축어의 요청을 묻고 답을 돌려줌", no == false && yes == true && twice == false, "\(String(describing: no)) \(String(describing: yes)) \(String(describing: twice))")
        await until { gate.panel == nil }; let kept = await gate.ask(c)
        check("허용해 둔 동작은 묻지 않음", kept && gate.panel == nil, "")
        book.forget(c.url); let off = await asked { book.turn(false) }
        check("묻는 사이에 요청 받기를 끄면 하지 않음", off == false && gate.panel == nil, "\(String(describing: off))")
        var shut = false; do { try await IntentDoor.open(book) } catch { shut = true }
        check("요청 받기를 끄면 단축어도 막음", shut, "")

        // 단축어가 부르는 그대로. 화면을 찍는 동작은 사용자의 화면이 담기므로 여기서 부르지 않는다.
        func said(_ i: some AppIntent) async -> String { do { _ = try await i.perform(); return "" } catch { return error.localizedDescription } }
        let end = await said(FilmEndIntent()), edit = EditIntent(); edit.file = IntentFile(data: Data([1]), filename: "글.txt"); let wrong = await said(edit)
        check("할 수 없는 까닭을 단축어에 알림", end == "녹화하고 있지 않습니다." && wrong == "이미지나 동영상만 열 수 있습니다.", "\(end) \(wrong)")

        // 받은 파일.
        let png = dir.appendingPathComponent("intent-\(getpid()).png"), bytes = Data([1, 2, 3]); try? bytes.write(to: png)
        let a = try? IntentDoor.keep(IntentFile(fileURL: png)), b = try? IntentDoor.keep(IntentFile(data: bytes, filename: "사진.jpg")), bad = try? IntentDoor.keep(IntentFile(data: bytes, filename: "글.txt"))
        try? FileManager.default.removeItem(at: png)
        check("받은 파일은 보관함에 옮겨 둠", a != nil && a != b && a?.pathExtension == "png" && b?.pathExtension == "jpg" && [a, b].allSatisfy { $0.flatMap { try? Data(contentsOf: $0) } == bytes } && bad == nil, "\(String(describing: a?.lastPathComponent)) \(String(describing: b?.lastPathComponent))")
        for u in [a, b] { if let u { try? FileManager.default.removeItem(at: u) } }
        let out = IntentDoor.file(URL(fileURLWithPath: "/a/b.mov"))
        check("찍은 파일은 이름과 형식까지 넘김", out.filename == "b.mov" && out.type == .quickTimeMovie, "\(out.filename)")
    }
}
