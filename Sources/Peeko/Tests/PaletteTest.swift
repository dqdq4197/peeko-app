@testable import PeekoCore
import AppKit
import SwiftUI

/// 색 고르기 팝업과 정보 창.
@MainActor
enum PaletteTest {
    private final class Box: ObservableObject { @Published var c = Color(red: 0.23, green: 0.51, blue: 0.96) }
    private struct Host: View {
        @ObservedObject var box: Box
        let recent: RecentColors
        var body: some View { ColorPalette(color: $box.c, recent: recent).background(Color(nsColor: .windowBackgroundColor)) }
    }
    private static func window(_ v: NSView) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: v.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = v
        w.orderFrontRegardless()
        return w
    }
    private static func shots(_ w: NSWindow, _ name: String, _ dir: URL) async {
        for dark in [false, true] {
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await Moment.pass(150)
            EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        w.appearance = nil
    }

    static func run(dir: URL, check: (String, Bool, String) -> Void) async {
        func wait(_ ms: Int) async { await Moment.pass(ms) }
        let codes = ["3B82F6", "FFFFFF", "000000", "808080", "FF0000", "00FF7F", "E5B80B", "7A00FF"]
        let round = codes.map { HSB.hex(HSB(HSB.color(hex: $0)!).color) }
        check("색 바꾸기", round == codes, "\(round)")
        check("색상 코드 읽기", HSB.color(hex: " #38f ").map(HSB.hex) == "3388FF" && HSB.color(hex: "3b82f6").map(HSB.hex) == "3B82F6"
              && ["", "#12", "GGGGGG", "+12345", "1234567"].allSatisfy { HSB.color(hex: $0) == nil }, "")

        let suite = "peeko-palette-\(getpid())".box, d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let recent = RecentColors(defaults: d)
        (codes + ["FFFFFF"]).forEach(recent.add)
        check("최근 색", recent.all == ["FFFFFF", "7A00FF", "E5B80B", "00FF7F", "FF0000", "808080", "000000"], "\(recent.all)")

        let saved = SavedColors(defaults: d)
        (codes + ["FFFFFF"]).forEach(saved.add); saved.remove("808080")
        let order = saved.all
        (0..<40).forEach { saved.add(String(format: "0000%02X", $0 + 16)) }
        check("내 색 담기와 빼기", order == codes.filter { $0 != "808080" } && saved.all.count == SavedColors.limit && Array(saved.all.prefix(7)) == order, "\(saved.all.count)개")
        saved.all.dropFirst(2).forEach(saved.remove)

        let box = Box(), host = FirstMouseHost(rootView: Host(box: box, recent: recent)), w = window(host), h = host.fittingSize.height
        await wait(200)
        await shots(w, "palette", dir)
        var t = 100.0
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            t += 0.02
            w.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: 14 + x, y: h - 14 - y), modifierFlags: [], timestamp: t, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func drag(_ from: CGPoint, _ to: CGPoint) async { mouse(.leftMouseDown, from.x, from.y); await wait(20); mouse(.leftMouseDragged, to.x, to.y); await wait(20); mouse(.leftMouseUp, to.x, to.y); await wait(40) }
        let y = ColorPalette.field + 12 + ColorPalette.strip / 2
        await drag(CGPoint(x: 60, y: 40), CGPoint(x: 400, y: -50))
        let vivid = HSB(box.c)
        check("칸을 끌어 채도와 밝기 고르기", vivid.s > 0.99 && vivid.b > 0.99 && abs(vivid.h - 0.604) < 0.02, "\(vivid)")
        await drag(CGPoint(x: 100, y: y), CGPoint(x: 7 + 206.0 / 3, y: y))
        check("띠를 끌어 색상 고르기", HSB.hex(box.c) == "00FF00", HSB.hex(box.c))
        await drag(CGPoint(x: 100, y: 40), CGPoint(x: -30, y: -30))
        let white = HSB.hex(box.c)
        await drag(CGPoint(x: 100, y: 40), CGPoint(x: 400, y: -30))
        check("흰색을 거쳐도 색상 유지", white == "FFFFFF" && HSB.hex(box.c) == "00FF00", "\(white) → \(HSB.hex(box.c))")
        box.c = .init(red: 1, green: 0, blue: 0); await wait(60)
        await drag(CGPoint(x: 100, y: 40), CGPoint(x: 400, y: -30))
        check("밖에서 바뀐 색 따라가기", HSB.hex(box.c) == "FF0000", HSB.hex(box.c))
        await drag(CGPoint(x: 45, y: h - 28 - 13), CGPoint(x: 45, y: h - 28 - 13)); await wait(100)
        check("최근 색 누르기", HSB.hex(box.c) == "7A00FF", HSB.hex(box.c))
        // 최근 줄 위에 내 색이 있다. 첫 칸은 담기 단추.
        let mineY = h - 28 - 13 - 26 - 12 - 17, step = 26 + (ColorPalette.width - 26 * 7) / 6
        func tap(_ i: CGFloat) async { let p = CGPoint(x: 13 + step * i, y: mineY); await drag(p, p); await wait(350) }
        await tap(0); let added = saved.all
        await tap(1); let used = HSB.hex(box.c)
        await tap(3); let again3 = HSB.hex(box.c)
        await shots(w, "palette-mine", dir)
        await tap(0); let removed = saved.all
        check("단추로 내 색 담고 고르고 빼기", added == ["3B82F6", "FFFFFF", "7A00FF"] && used == "3B82F6" && again3 == "7A00FF" && removed == ["3B82F6", "FFFFFF"], "\(added), \(used), \(again3), \(removed)")
        // 색을 바꾸고 화면이 새로 그려지기 전에 눌러도 지금 색을 담고 뺀다. 바쁜 Mac에서는 그리기가 늦는다.
        func quick(_ c: Color) { box.c = c; let p = CGPoint(x: 13, y: mineY); mouse(.leftMouseDown, p.x, p.y); mouse(.leftMouseUp, p.x, p.y) }
        let before = saved.all
        quick(.init(red: 1, green: 0, blue: 0)); let fast = saved.all; await wait(350)
        quick(HSB.color(hex: "3B82F6")!); let gone = saved.all; await wait(350)
        check("그리기가 늦어도 지금 색을 담고 빼기", fast == before + ["FF0000"] && gone == ["FFFFFF", "FF0000"], "\(before) \(fast) \(gone)")
        w.close()

        // 글자 크기 목록
        let plain = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let e = Editor(image: plain, scale: 2, defaults: d)
        e.tool = .arrow; let arrow = e.thickness
        e.tool = .text
        let first = e.textSize
        e.textSize = 96
        let big = e.newMark(.zero).fontSize
        e.tool = .arrow; let kept = e.thickness == arrow
        e.tool = .text; let back = e.textSize
        await SelfTest.reading(e)
        let again = Editor(image: plain, scale: 2, defaults: d); again.tool = .arrow; again.tool = .text
        check("글자 크기를 pt로 고르고 기억하기", first == 24 && big == 192 && kept && back == 96 && again.textSize == 96, "처음 \(first), 96pt는 \(big)픽셀, 다시 \(back)·\(again.textSize)")
        await SelfTest.reading(again)
        e.textSize = 3; let low = e.textSize; e.textSize = 999; let high = e.textSize
        e.textSize = 27; e.stepTextSize(true); let up = e.textSize; e.stepTextSize(false); e.stepTextSize(false)
        check("크기 범위와 [ ] 단계", low == 8 && high == 200 && up == 28 && e.textSize == 20, "\(low), \(high), \(up), \(e.textSize)")
        var word = Mark(tool: .text, start: .zero, end: .zero, color: CGColor(gray: 0, alpha: 1), width: 6); word.text = "글"
        e.drawing.marks = [word]; e.tool = .select; e.selected = word.id
        let sizeOf = e.textSize; e.textSize = 48
        check("쓴 글을 고르면 크기가 보이고 바뀜", sizeOf == 18 && e.drawing.marks[0].fontSize == 96, "\(sizeOf) → \(e.drawing.marks[0].fontSize / 2)")
        let list = window(NSHostingView(rootView: TextSizeList(editor: e).background(Color(nsColor: .windowBackgroundColor)))); await wait(150)
        await shots(list, "text-size", dir); list.close()

        var info = AboutInfo(version: "1.2.3", build: "9", path: "/opt/homebrew/Cellar/peeko/1.2.3/Peeko.app", system: "26.4.1", allowed: true)
        check("설치 방식", info.brewed && !AboutInfo(path: "/Applications/Peeko.app", cask: false).brewed && AboutInfo(path: "/Applications/Peeko.app", cask: true).brewed && !AboutInfo(path: "/tmp/build/Peeko.app", cask: true).brewed, "")
        check("복사할 정보", info.report.hasPrefix("Peeko 1.2.3 (9), Homebrew\nmacOS 26.4.1, ") && !info.report.contains("/"), info.report.replacingOccurrences(of: "\n", with: " / "))
        let live = AboutInfo()
        check("앱 버전 읽기", live.version.split(separator: ".").count == 3 && Int(live.build) != nil, "\(live.version) (\(live.build))")
        // 업데이트: 하던 일이 끝날 때까지 다시 켜기를 미루고, 끝나면 한 번만 한다.
        var work: String? = "녹화가", went = 0
        let u = Updates.shared, wait1 = u.hold(every: 0.02, busy: { work }) { went += 1 }
        await wait(120); let early = went, told = u.pending
        work = "저장이"; await wait(200); let next = u.pending
        work = nil; await wait(200)
        let free = u.hold(every: 0.02, busy: { nil }) { went += 1 }
        check("기다리는 까닭이 메뉴에 남고, 끝나면 사라짐", told == "녹화가" && next == "저장이" && u.pending == nil, "\(told ?? "없음"), \(next ?? "없음")")
        check("하던 일이 끝나야 새 버전으로 다시 켬", wait1 && early == 0 && went == 1 && !free, "\(early), \(went)")
        if let icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil) {
            let dot = MenuIcon.dotted(icon)
            check("새 버전 점이 아이콘 크기를 바꾸지 않음", dot.size == icon.size && dot.isTemplate, "\(dot.size)")
        }
        // 바뀐 내용: 제목과 설명을 나누고, 글머리표와 별표는 보이지 않는다.
        let news = UpdateNote.text("\n### 새로워진 것\n\n- **폴더를 고릅니다.** 설정의 `파일`에서 고릅니다.\n- 설명만 있는 줄\n\n### 고친 것\n\n- **글자가 잘리지 않습니다.**\n")
        func font(_ s: String) -> NSFont? { news.attribute(.font, at: (news.string as NSString).range(of: s).location, effectiveRange: nil) as? NSFont }
        check("업데이트 창의 바뀐 내용", news.string == "새로워진 것\n폴더를 고릅니다\n설정의 파일에서 고릅니다.\n설명만 있는 줄\n고친 것\n글자가 잘리지 않습니다", news.string.replacingOccurrences(of: "\n", with: " / "))
        check("제목이 설명보다 큼", (font("폴더를")?.pointSize ?? 0) > (font("설정의")?.pointSize ?? 99) && font("파일")?.isFixedPitch == true && UpdateNote.text("").length == 0, "\(font("폴더를")?.pointSize ?? 0), \(font("설정의")?.pointSize ?? 0)")
        let sheet = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 260)); sheet.textContainerInset = NSSize(width: 4, height: 8); sheet.textStorage?.setAttributedString(news)
        let nw = window(sheet); nw.setContentSize(CGSize(width: 400, height: 260)); await wait(100)
        await shots(nw, "update-note", dir); nw.close()
        let a = window(NSHostingView(rootView: AboutView(info: info, update: {}, open: { _ in }, copy: { _ in }))); await wait(150)
        await shots(a, "about-update", dir); a.close()
        let g = window(NSHostingView(rootView: GeneralSettings(updating: true).frame(width: 520, height: 620))); await wait(200)
        await shots(g, "general-update", dir); g.close()
        for brewed in [true, false] {
            if !brewed { info.path = "/Applications/Peeko.app"; info.cask = false; info.allowed = false }
            let a = window(NSHostingView(rootView: AboutView(info: info, open: { _ in }, copy: { _ in })))
            await wait(150)
            await shots(a, brewed ? "about" : "about-built", dir)
            a.close()
        }
    }
}
