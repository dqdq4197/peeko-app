@testable import PeekoCore
import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 화면 자르기를 실제 창에서 본다: Peeko --crop-try <폴더> <동영상>. 창에 보이는 것과 저장한 것이 같은 곳인지도 견준다.
@MainActor
enum CropTry {
    static func run(dir: URL, movie: URL) async {
        setvbuf(stdout, nil, _IONBF, 0); MovieModel.defaults = nil; Listen.silent = true
        RawStore.folder = dir.appendingPathComponent("originals", isDirectory: true)
        guard let m = await MovieModel.load(movie) else { print("FAIL  열지 못함"); return }
        let host = NSHostingView(rootView: MovieEditorView(model: m)), f = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: CGRect(x: f.minX + 40, y: f.minY + 40, width: min(1240, f.width - 80), height: min(800, f.height - 80)), styleMask: [.titled, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.titlebarAppearsTransparent = true; w.contentView = host; w.appearance = NSAppearance(named: .aqua); w.orderFrontRegardless()
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, t) }.first }
        func shot(_ n: String) async -> CGImage? {
            guard let c = try? await SCShareableContent.current, let s = c.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { print("FAIL  창을 찍지 못함"); return nil }
            let k = SCStreamConfiguration(); k.width = Int(w.frame.width * 2); k.height = Int(w.frame.height * 2); k.showsCursor = false; k.ignoreShadowsSingleWindow = true
            let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: s), configuration: k)
            if let i { try? Library.writePNG(i, to: dir.appendingPathComponent("real-\(n).png"), scale: 2) }
            return i
        }
        await nap(2); m.seek(5); await nap(0.8); _ = await shot("0")
        guard let s = find(host, MovieStage.Screen.self) else { print("FAIL  화면"); return }
        m.toggle(.crop); await nap(0.8)
        m.setCropRatio(4); m.putCrop(CGRect(x: 470, y: 640, width: 1536, height: 864)); await nap(0.5); _ = await shot("1")
        w.appearance = NSAppearance(named: .darkAqua); await nap(0.4); _ = await shot("1-dark"); w.appearance = NSAppearance(named: .aqua)
        m.toggle(.crop); await nap(1.2)
        // 창에 보이는 영상과 저장한 영상을 같은 크기로 줄여 견준다.
        func compare(_ name: String) async {
            guard let i = await shot(name) else { return }
            let r = s.convert(s.room, to: nil), out = dir.appendingPathComponent("saved-\(name).mov"), k = CGFloat(i.width) / w.frame.width
            do { try await m.render(to: out) } catch { print("FAIL  저장 \(error)"); return }
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: out)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            guard let made = try? await g.image(at: CMTime(seconds: 5, preferredTimescale: 600)).image, let seen = i.cropping(to: CGRect(x: r.minX * k, y: (w.frame.height - r.maxY) * k, width: r.width * k, height: r.height * k).integral) else { print("FAIL  장면"); return }
            // 저장할 때 쓴 판에서 영상이 놓인 자리(왼쪽 아래 기준)
            let all = CGSize(width: made.width, height: made.height), card = m.plate()?.card ?? CGRect(origin: .zero, size: all)
            let part = made.cropping(to: CGRect(x: card.minX, y: all.height - card.maxY, width: card.width, height: card.height).integral)!
            let W = 640, H = 360, a = Renderer.bitmap(W, H)!, b = Renderer.bitmap(W, H)!; a.interpolationQuality = .high; b.interpolationQuality = .high
            a.draw(seen, in: CGRect(x: 0, y: 0, width: W, height: H)); b.draw(part, in: CGRect(x: 0, y: 0, width: W, height: H))
            let x = a.data!.assumingMemoryBound(to: UInt8.self), y = b.data!.assumingMemoryBound(to: UInt8.self), row = a.bytesPerRow
            // 몇 화소씩 밀어 보아 제자리일 때가 가장 비슷해야 한다.
            func off(_ dx: Int, _ dy: Int) -> Double {
                var sum = 0, n = 0
                for v in 20..<H - 20 { for u in 20..<W - 20 { let p = v * row + u * 4 + 1, q = (v + dy) * row + (u + dx) * 4 + 1; sum += abs(Int(x[p]) - Int(y[q])); n += 1 } }
                return Double(sum) / Double(n)
            }
            var best = (d: Double.infinity, x: 0, y: 0); for dy in -4...4 { for dx in -4...4 { let d = off(dx, dy); if d < best.d { best = (d, dx, dy) } } }
            print("\(best.x == 0 && best.y == 0 && best.d < 5 ? "PASS" : "FAIL")  \(name): 창과 저장한 것이 같음, 어긋남 (\(best.x), \(best.y)), 평균 차이 \(String(format: "%.2f", best.d)), 저장 크기 \(made.width)×\(made.height)")
        }
        await compare("2")
        m.stage = Stage(backdrop: 3, padding: 0.07, corner: 0.03, shadow: 0.5); await nap(1); await compare("3")
        m.stage = Stage(); m.zooms = [Zoom(start: 3, end: 8, scale: 1.8, stops: [.init(t: 4, x: 0.3, y: 0.5)])]; m.zoomOn = true; await nap(1); await compare("4")
        w.close(); m.close()
    }
}
