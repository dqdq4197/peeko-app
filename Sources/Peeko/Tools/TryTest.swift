@testable import PeekoCore
import AppKit
import SwiftUI

/// 배포 전에 사람이 쓰듯 이어서 써 보는 점검. 실제 클립보드와 다른 프로그램, 시스템의 공유 창까지 오간다.
/// open -n -W build/Peeko.app --args --try-test <폴더> <클립보드 도구>
@MainActor
enum TryTest {
    private static func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private static func mark(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat = 8, _ change: (inout Mark) -> Void = { _ in }) -> Mark {
        var m = Mark(tool: t, start: a, end: b, color: CGColor(srgbRed: 0.9, green: 0.15, blue: 0.2, alpha: 1), width: w); change(&m); return m
    }
    private static func set() -> [Mark] {
        [mark(.arrow, CGPoint(x: 200, y: 250), CGPoint(x: 420, y: 420), 12), mark(.rect, CGPoint(x: 440, y: 400), CGPoint(x: 760, y: 560)),
         mark(.counter, CGPoint(x: 160, y: 620), .zero, 12) { $0.number = 1 }, mark(.counter, CGPoint(x: 300, y: 620), .zero, 12) { $0.number = 2 },
         mark(.text, CGPoint(x: 700, y: 250), .zero, 8) { $0.text = "여기를 누르세요"; $0.style = 2; $0.tail = CGPoint(x: -40, y: 90) }]
    }
    /// 다른 프로그램에서 클립보드를 읽거나 쓴다.
    private static func tool(_ path: String, _ args: [String]) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit(); return p.terminationStatus == 0
    }
    private static func windows() -> [Int: String] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Dictionary(all.compactMap { w in (w["kCGWindowNumber"] as? Int).map { ($0, "\(w["kCGWindowOwnerName"] ?? "") \(((w["kCGWindowBounds"] as? [String: Any])?["Width"]) ?? 0)×\(((w["kCGWindowBounds"] as? [String: Any])?["Height"]) ?? 0)") } }, uniquingKeysWith: { a, _ in a })
    }

    static func run(dir: URL, tool path: String) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ note: String) { lines.append("\(ok ? "PASS" : "FAIL")  \(name)  \(note)"); try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("try.txt"), atomically: true, encoding: .utf8) }
        let suite = "try-\(getpid())", store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        func load(_ name: String) -> Editor { let (i, s) = Library.loadImage(dir.appendingPathComponent(name))!; let e = Editor(image: i, scale: s, defaults: store); e.tool = .select; return e }
        func put(_ e: Editor, _ name: String) -> CGImage? { let i = e.renderer.export(e.drawing); if let i { try? Library.writePNG(i, to: dir.appendingPathComponent(name), scale: e.scale) }; return i }
        let general = NSPasteboard.general

        // 1. 실제 클립보드로 복사해 크기가 다른 이미지에
        var a: Editor? = load("시험-A-원본.png")
        a!.drawing.marks = set(); a!.pick(Set(a!.drawing.marks.map(\.id)))
        let out = dir.appendingPathComponent("복사한-이미지.png")
        try? Library.writePNG(a!.renderer.export(a!.drawing)!, to: out, scale: 2)
        Library.copyToPasteboard(out); MarkClip.put(a!.pickedMarks, from: a!, on: general)
        guard let clip = MarkClip.ready(on: general) else { check("클립보드 준비", false, ""); return }
        for n in ["B-크게", "C-작게", "D-길게"] {
            let e = load("시험-\(n).png"), count = e.paste(clip), view = e.renderer.contentRect(e.drawing).insetBy(dx: -1, dy: -1)
            let boxes = e.pickedMarks.map(\.bounds), k = boxes[1].width / set()[1].bounds.width
            check("붙여넣기 \(n)", count == 5 && boxes.allSatisfy { view.contains($0) }, String(format: "배율 %.2f, 굵기 %.1f, 글자 %.1f", k, e.pickedMarks[1].width, e.pickedMarks[4].fontSize))
            _ = put(e, "결과-\(n).png")
        }

        // 2. 반복
        for n in ["B-크게", "C-작게"] {
            let e = load("시험-\(n).png"), view = e.renderer.contentRect(e.drawing).insetBy(dx: -1, dy: -1), began = Date()
            var spots: [String] = []
            for _ in 0..<40 { e.paste(clip); let r = e.pickedMarks[0].bounds; spots.append("\(Int(r.minX)),\(Int(r.minY))") }
            let took = Date().timeIntervalSince(began), numbers = e.drawing.marks.filter { $0.tool == .counter }.map(\.number)
            check("40번 이어 붙여넣기 \(n)", e.drawing.marks.count == 200 && e.drawing.marks.allSatisfy { view.intersects($0.bounds) } && numbers == Array(1...80), String(format: "%.2f초, 번호 %d까지", took, numbers.last ?? 0))
            check("40번 모두 다른 자리 \(n)", Set(spots).count == 40, "서로 다른 자리 \(Set(spots).count)곳, 끝 \(spots.suffix(3))")
            _ = put(e, "반복-\(n).png")
            var undone = 0
            while e.canUndo, undone < 100 { e.undo(); undone += 1 }
            check("취소로 모두 되돌림 \(n)", undone == 40 && e.drawing.marks.isEmpty, "\(undone)번")
        }

        // 3. 복사한 창을 닫은 뒤, 새로 연 창들에 한 번씩
        a = nil
        var first: [CGRect] = []
        for _ in 0..<30 { await autoreleased { let e = load("시험-A-원본.png"); e.paste(clip); first.append(e.pickedMarks[1].rect) } }
        let off = first.filter { $0 != set()[1].rect }
        check("새로 연 창에는 늘 같은 자리", off.isEmpty, "어긋난 창 \(off.count)/30 \(off.first.map { "\($0.origin)" } ?? "")")

        // 4. 다른 프로그램으로, 다른 프로그램에서
        let read = dir.appendingPathComponent("다른-프로그램이-읽음.png")
        let ok = tool(path, ["png", read.path]), i = Library.loadImage(read)
        check("다른 프로그램에는 완성된 이미지", ok && i?.image.width == 1200 && i?.scale == 2 && general.types?.contains { $0.rawValue.contains("mark") } == false, "\(i?.image.width ?? 0)×\(i?.image.height ?? 0) @\(i?.scale ?? 0)")
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 700, height: 500)); text.isRichText = true; text.importsGraphics = true; text.paste(nil)
        check("글 편집기에 붙이면 그림 한 장", text.textStorage?.containsAttachments == true && text.textStorage!.length <= 2, "글자 수 \(text.textStorage?.length ?? 0)")
        let plain = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100)); plain.isRichText = false; plain.importsGraphics = false; plain.paste(nil)
        lines.append("INFO  글만 받는 칸에 붙이면: \(plain.string.isEmpty ? "아무것도 안 들어감" : "파일 주소 \(plain.string.count)글자")")
        for kind in ["tiff", "jpeg", "fileurl"] {
            check("다른 프로그램이 복사(\(kind))", tool(path, [kind, dir.appendingPathComponent("시험-C-작게.png").path]) && MarkClip.ready(on: general) == nil, "표시 대신 이미지를 넣을 차례")
            let e = load("시험-A-원본.png"), c = CanvasView(editor: e)
            let took = c.paste(asImage: false)
            for _ in 0..<SelfTest.patient(100) where e.drawing.marks.isEmpty { await nap(20) }
            check("그것을 Peeko에 붙여넣기(\(kind))", took && e.drawing.marks.map(\.tool) == [.image], "\(e.drawing.marks.map(\.tool)) \(e.drawing.marks.first?.rect.size ?? .zero)")
        }
        // 같은 파일을 여러 번: 어쩌다 한 번 안 되는 일이 없는지
        var missed: [String] = []
        for i in 0..<20 {
            _ = tool(path, ["fileurl", dir.appendingPathComponent("시험-C-작게.png").path])
            let e = load("시험-A-원본.png"), c = CanvasView(editor: e), began = Date(), took = c.paste(asImage: false), types = general.types?.map(\.rawValue) ?? []
            for _ in 0..<SelfTest.patient(50) where e.drawing.marks.isEmpty { await nap(20) }
            if e.drawing.marks.isEmpty { missed.append("\(i): 받음 \(took), \(types), \(Int(Date().timeIntervalSince(began) * 1000))ms") }
        }
        check("파일 붙여넣기 20번", missed.isEmpty, "실패 \(missed)")
        _ = tool(path, ["text", "글자만"])
        let e = load("시험-A-원본.png")
        check("글자를 복사한 뒤 ⌘V는 아무 일 없음", !CanvasView(editor: e).paste(asImage: false) && e.drawing.marks.isEmpty, "")

        // 5. AirDrop: 시스템 창이 뜨는 데까지. 받는 사람을 고르지 않으므로 아무것도 보내지지 않는다.
        let x = Exporter(defaults: store), s = Sharer(exporter: x)
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.title = "공유 점검"; w.center(); w.contentView!.addSubview(s.anchor); s.anchor.frame = CGRect(x: 300, y: 380, width: 40, height: 24); AppWindows.present(w); s.window = w; s.frame = { w.frame }
        var shared = false; s.shared = { shared = true }
        let shot = load("시험-A-원본.png"); x.open(shot.renderer.export(shot.drawing), scale: 2, name: "공유 점검")
        await nap(500)
        for way in [Sharer.Way.airdrop, .more] {
            let before = windows(), sheets = w.sheets.count; var closed = false, new: [String] = [], looked = false
            // 공유 목록은 메뉴처럼 떠 있는 동안 앱을 붙잡으므로, 그동안에도 도는 타이머에서 살핀다.
            let t = Timer(timeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated {
                let now = windows().filter { before[$0.key] == nil }.map(\.value)
                if now.count >= new.count { new = now }
                if way == .more, !now.isEmpty { if looked { s.closePicker(); NSApp.windows.forEach { if $0 !== w, $0.level.rawValue > 0 { $0.orderOut(nil) } } }; looked = true }
            } }
            RunLoop.main.add(t, forMode: .common)
            s.send(way) { closed = true }
            await nap(way == .airdrop ? 4000 : 2500)
            if way == .airdrop {
                Capture.visibleWindows.formUnion(NSApp.windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
                do { try Library.writePNG(try await Capture.image(of: w.screen ?? .main!, rect: w.frame.insetBy(dx: -40, dy: -40)), to: dir.appendingPathComponent("share-airdrop.png"), scale: 2) }
                catch { lines.append("INFO  공유 창을 찍지 못함: \(error.localizedDescription)") }
                Capture.visibleWindows = []
            }
            t.invalidate()
            check("\(way.name) 창이 뜸", closed && (!new.isEmpty || w.sheets.count > sheets) && !shared, "새 창 \(new), 시트 \(w.sheets.count), 보냄 \(shared)")
            w.sheets.forEach { w.endSheet($0) }
        }
        w.close()
    }
    private static func autoreleased(_ run: () -> Void) async { autoreleasepool { run() }; await nap(5) }
}
