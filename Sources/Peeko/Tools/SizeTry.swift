@testable import PeekoCore
import AVFoundation
import AppKit
import SwiftUI

/// 예상 크기가 실제와 얼마나 맞는지, 재는 데 얼마나 걸리는지 본다: Peeko --size-try <폴더> <동영상> <끝(초)>
@MainActor
enum SizeTry {
    static func run(dir: URL, movie: URL, upTo: Double) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setvbuf(stdout, nil, _IONBF, 0); let only = ProcessInfo.processInfo.environment["PEEKO_SIZE"]
        MovieModel.defaults = nil; Listen.silent = true
        guard let m = await MovieModel.load(movie) else { print("열지 못함"); return }
        if m.trim.end > upTo { m.setEnd(upTo) }
        for edit in ["그대로", "줌과 배경"] {
            if edit != "그대로" {
                m.zooms = stride(from: 2.0, to: m.trim.end - 4, by: 7).map { Zoom(start: $0, end: $0 + 3, scale: 2, stops: [.init(t: $0, x: 0.35, y: 0.6)]) }; m.zoomOn = true
                m.changeStage { $0.backdrop = Stage.autoColor; $0.padding = 0.08; $0.shadow = 0.5 }
            }
            if let only, only != edit { continue }
            let a = Date(); await m.measure(); print("\(edit) 재는 데 \(String(format: "%.1f", Date().timeIntervalSince(a)))초")
            for q in MovieExport.Quality.allCases {
                let to = dir.appendingPathComponent("out.mov"), b = Date(); m.quality = q
                do { try await m.render(to: to) } catch { print("실패 \(error)"); continue }
                let n = Double((try? to.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                print("\(edit) \(q.rawValue) 예상 \(m.size(.movie(q, m.rate(q))) ?? "없음") 실제 \(DiskRoom.text(Int64(n))) 비율 \(m.guess.rates[.movie(q, m.rate(q))].map { String(format: "%.2f", $0 * m.trim.length / n) } ?? "-") 저장 \(String(format: "%.1f", Date().timeIntervalSince(b)))초")
                try? FileManager.default.removeItem(at: to)
            }
            let g = dir.appendingPathComponent("out.gif"), c = Date(); _ = await { m.guess.seen[.gif(m.gifRate)] = nil; await m.measure() }(); print("GIF만 재는 데 \(Date().timeIntervalSince(c))"); try? await m.gifRecipe()(g)
            let n = Double((try? g.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0); print("\(edit) GIF 예상 \(m.size(.gif(m.gifRate)) ?? "없음") 실제 \(DiskRoom.text(Int64(n))) 비율 \(String(format: "%.2f", (m.guess.rates[.gif(m.gifRate)] ?? 0) * m.trim.length / n))"); try? FileManager.default.removeItem(at: g)
            m.quality = .original
        }
    }
}

/// 편집기를 화면 밖 창에 띄워 저절로 재는지, 숫자가 어떻게 보이는지 본다: Peeko --size-look <폴더> <동영상>
extension SizeTry {
    static func look(dir: URL, movie: URL) async {
        setvbuf(stdout, nil, _IONBF, 0); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        MovieModel.defaults = nil; Listen.silent = true
        guard let m = await MovieModel.load(movie) else { print("열지 못함"); return }
        for (wide, dark) in [(1240.0, false), (900.0, true)] {
            let host = NSHostingView(rootView: MovieEditorView(model: m)); host.frame = CGRect(x: 0, y: 0, width: wide, height: 760)
            let w = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host; w.setFrameOrigin(CGPoint(x: -20000, y: -20000)); w.orderBack(nil)
            func say(_ n: String) { print("\(n)\t" + MovieExport.Quality.allCases.map { m.size(.movie($0, m.rate($0))) ?? "없음" }.joined(separator: " / ") + " / GIF " + (m.size(.gif(m.gifRate)) ?? "없음")) }
            func wait(_ n: String) async {
                let a = Date(); say(n + " 바로"); EditorTest.snapshot(host, dir.appendingPathComponent("\(n)-\(Int(wide))-전.png"))
                while Date().timeIntervalSince(a) < 25, MovieExport.Quality.allCases.contains(where: { m.size(.movie($0, m.rate($0))) == "재는 중" }) || m.size(.gif(m.gifRate)) == "재는 중" { try? await Task.sleep(for: .milliseconds(200)) }
                try? await Task.sleep(for: .milliseconds(300)); say(n + String(format: " %.1f초 뒤", Date().timeIntervalSince(a))); EditorTest.snapshot(host, dir.appendingPathComponent("\(n)-\(Int(wide))-뒤.png"))
            }
            await wait("열기"); m.quality = .small; m.changeStage { $0.backdrop = Stage.autoColor; $0.padding = dark ? 0.1 : 0.06 }; await wait("배경")
            let share = NSHostingView(rootView: FilmSharePanel(model: m, sharer: m.sharer) {}.background(Color(nsColor: .windowBackgroundColor))); share.frame = CGRect(origin: .zero, size: share.fittingSize)
            let p = NSWindow(contentRect: share.frame, styleMask: [.borderless], backing: .buffered, defer: false); p.isReleasedWhenClosed = false; p.appearance = w.appearance; p.contentView = share; p.setFrameOrigin(CGPoint(x: -20000, y: -20000)); p.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(500)); EditorTest.snapshot(share, dir.appendingPathComponent("공유-\(Int(wide)).png")); p.close(); w.close()
        }
        m.close()
    }
}
