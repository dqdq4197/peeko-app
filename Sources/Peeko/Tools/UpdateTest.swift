@testable import PeekoCore
import AppKit

/// 시험용 서버에서 새 버전을 찾아 내려받고, 바꿔 끼우고, 다시 켜지는 데까지. 창의 단추를 차례로 누른다.
@MainActor
enum UpdateTest {
    static func live(dir: URL) async {
        func say(_ s: String) { print(s); fflush(stdout) }
        func nap(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        var shot = 0, told = "", hold = CommandLine.arguments.contains("--busy"), until = Date.distantFuture
        say("준비 \(Updates.ready)"); Updates.shared.start()
        if CommandLine.arguments.contains("--quiet") {
            Updates.shared.control?.updater.checkForUpdatesInBackground(); await nap(4000)
            say("저절로 찾음 \(Updates.shared.found ?? "없음"), 보이는 창 \(NSApp.windows.filter { $0.isVisible && $0.title != "" }.map(\.title))")
            Updates.shared.check(); await nap(1200)
            say("메뉴를 고른 뒤 보이는 창 \(NSApp.windows.filter { $0.isVisible && $0.title != "" }.map(\.title)), 남은 알림 \(Updates.shared.found ?? "없음")"); return
        }
        // 꺼질 때 남긴 편집이 다시 열리는지.
        if CommandLine.arguments.contains("--reopen") {
            Draft.folder = dir.appendingPathComponent("drafts", isDirectory: true); AnnotateWindow.reopen(); await nap(700)
            say("다시 열린 편집 \(AnnotateWindow.front.count)개, 그림자 \(AnnotateWindow.front.first?.desk.editor.drawing.stage.shadow ?? -1)"); return
        }
        // 저장하지 않은 이미지를 열어 둔 채로 업데이트한다. 사용자의 초안 폴더는 쓰지 않는다.
        if CommandLine.arguments.contains("--edit") {
            Draft.folder = dir.appendingPathComponent("drafts", isDirectory: true)
            let png = dir.appendingPathComponent("edit.png"); try? Project.png(SelfTest.pageImage(width: 800, height: 500))!.write(to: png)
            AnnotateWindow.open(png); await nap(800)
            if let e = AnnotateWindow.front.first?.desk.editor { e.drawing.stage.shadow = 0.77; e.objectWillChange.send() }
            say("저장 안 한 편집 \(AnnotateWindow.front.count)개, 바쁨 \(Updates.busy ?? "아님")")
        }
        // 이미지와 영상을 열어 둔 채로 다시 켠다. 뒤이어 켜지는 앱은 보통처럼 켜지므로, 시험용 홈에서만 돌린다.
        if CommandLine.arguments.contains("--windows") {
            guard Library.home.path.contains("backlab") else { say("시험용 홈이 아님"); return }
            UserDefaults.standard.set(true, forKey: Pref.welcomed)
            let film = dir.appendingPathComponent("영상.mov"), plain = dir.appendingPathComponent("그대로.png"), edited = dir.appendingPathComponent("고침.png")
            try? await ZoomTest.movie(film)
            for u in [plain, edited] { try? Project.png(SelfTest.pageImage(width: 800, height: 500))!.write(to: u) }
            AnnotateWindow.open(plain); await nap(500); AnnotateWindow.open(edited); await nap(500); MovieEditor.open(film); await nap(2500)
            AnnotateWindow.front.first { $0.title == "고침.png" }?.desk.editor.drawing.stage.shadow = 0.77
            if let m = MovieEditor.open[film]?.model { m.edit { m.notes = [Note(start: 0, end: 6)]; m.notes[0].text = "보던 곳" }; m.seek(3.5) }
            let v = NSScreen.main!.visibleFrame
            for (i, n) in ["그대로.png", "영상.mov", "고침.png"].enumerated() { let w = NSApp.windows.first { $0.title == n }; w?.setFrameOrigin(CGPoint(x: v.minX + 260 + CGFloat(i * 60), y: v.minY + CGFloat(i * 50))); w?.orderFront(nil) }
            await nap(1200)
            if CommandLine.arguments.contains("--relaunch") { say("다시 열기"); WelcomeWindow.relaunch(); await nap(15000); say("꺼지지 않음"); return }
        }
        Updates.shared.check()
        for _ in 0..<400 {
            await nap(100)
            for w in NSApp.windows where w.isVisible && w.contentView != nil {
                let views = all(w.contentView!), text = views.compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }.joined(separator: " / ")
                if text != told, !text.isEmpty { told = text; say("창: \(text.prefix(220))"); shot += 1; EditorTest.snapshot(w.contentView!, dir.appendingPathComponent("update-\(shot).png")) }
                let b = views.compactMap { $0 as? NSButton }.first { ["업데이트 설치", "설치 & 재실행", "Install Update", "Install and Relaunch"].contains($0.title) && $0.isEnabled && !$0.isHidden }
                guard let b else { continue }
                if b.title == "설치 & 재실행" || b.title == "Install and Relaunch", hold { hold = false; Updates.shared.pretend = "시험이 끝나면 새 버전으로 다시 켭니다"; until = Date().addingTimeInterval(4); say("바쁜 척") }
                await nap(500); say("누름: \(b.title)"); b.performClick(nil); await nap(300)
            }
            if Updates.shared.pretend != nil, Date() > until { say("아직 켜져 있음, 이제 한가함"); Updates.shared.pretend = nil }
        }
        say("끝까지 다시 켜지지 않음")
    }
}
