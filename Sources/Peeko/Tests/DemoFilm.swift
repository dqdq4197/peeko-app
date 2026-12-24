import AVFoundation
import AppKit
import SwiftUI

/// 점검과 소개 영상에 쓰는 꾸며 낸 녹화. 가게 관리 화면에서 네 곳을 차례로 누른다. 실제 사람이나 회사의 내용은 없다.
@MainActor
enum DemoFilm {
    static let size = CGSize(width: 960, height: 600), length = 14.0
    static let clicks: [ClickSpot] = [(2, 95, 172), (5, 560, 175), (8, 675, 420), (11, 868, 92)].map { ClickSpot(t: $0.0, x: $0.1 / 960, y: $0.2 / 600) }

    struct Page: View {
        let t: Double
        var body: some View {
            let page = t >= 2, card = t >= 5 && t < 8, bar = t >= 8, sent = t >= 11, grow = Zoom.ease((t - 2) / 0.6)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(white: 0.78)).frame(width: 12) }
                    Spacer(); Text("shop.example").font(.system(size: 12)).foregroundStyle(.gray).frame(width: 360, height: 24).background(.white, in: RoundedRectangle(cornerRadius: 8)); Spacer(); Spacer().frame(width: 40)
                }.padding(.horizontal, 16).frame(height: 44).background(Color(red: 0.91, green: 0.92, blue: 0.94))
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(["홈", "주문", "매출", "손님", "설정"], id: \.self) { n in
                            let on = n == (page ? "매출" : "홈")
                            Text(n).font(.system(size: 15, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color(red: 0.14, green: 0.39, blue: 0.85) : Color(white: 0.35)).padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).background(on ? Color(red: 0.86, green: 0.91, blue: 1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer()
                    }.padding(16).padding(.top, 4).frame(width: 190).background(Color(red: 0.96, green: 0.965, blue: 0.972))
                    VStack(alignment: .leading, spacing: 18) {
                        HStack { Text(page ? "이번 달 매출" : "어서 오세요").font(.system(size: 26, weight: .bold)); Spacer()
                            Text(sent ? "보냈습니다 ✓" : "내보내기").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(width: 128, height: 38).background(sent ? Color(red: 0.18, green: 0.66, blue: 0.38) : Color(red: 0.2, green: 0.47, blue: 0.96), in: RoundedRectangle(cornerRadius: 9)) }
                        HStack(spacing: 14) {
                            ForEach(Array([("매출", "1,284만"), ("주문", "326건"), ("새 손님", "58명")].enumerated()), id: \.offset) { i, v in
                                VStack(alignment: .leading, spacing: 6) { Text(v.0).font(.system(size: 13)).foregroundStyle(.gray); Text(v.1).font(.system(size: 25, weight: .bold)) }
                                    .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading).background(Color(red: 0.95, green: 0.96, blue: 0.976), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(red: 0.2, green: 0.47, blue: 0.96), lineWidth: 2).opacity(card && i == 1 ? 1 : 0))
                            }
                        }
                        HStack(alignment: .bottom, spacing: 14) {
                            ForEach(Array([40, 62, 50, 78, 66, 96, 84, 58].enumerated()), id: \.offset) { i, h in
                                UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6).fill(bar && i == 5 ? Color(red: 0.2, green: 0.47, blue: 0.96) : Color(red: 0.66, green: 0.77, blue: 0.98)).frame(height: 8 + 190 * CGFloat(h) / 100 * grow)
                                    .overlay(alignment: .top) { if bar, i == 5 { Text("312만").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).fixedSize().padding(.top, 10) } }
                            }
                        }.padding(18).frame(height: 236, alignment: .bottom).frame(maxWidth: .infinity).background(Color(red: 0.95, green: 0.96, blue: 0.976), in: RoundedRectangle(cornerRadius: 12))
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 32).padding(.top, 28)
                }
            }.frame(width: 960, height: 600).background(.white).foregroundStyle(Color(white: 0.12)).environment(\.colorScheme, .light)
        }
    }

    private static func pointer() -> PointerTrack.Shape {
        // 화면 포인트의 네 배로 그려 크게 키워도 또렷하다.
        let c = Renderer.bitmap(68, 92)!, p = CGMutablePath()
        c.translateBy(x: 6, y: 86); c.scaleBy(x: 4, y: -4)
        p.addLines(between: [(0, 0), (0, 16.2), (3.9, 12.5), (6.4, 18.4), (9, 17.3), (6.5, 11.5), (11.7, 11.4)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath()
        c.setLineJoin(.round); c.addPath(p); c.setStrokeColor(.white); c.setLineWidth(2.4); c.strokePath(); c.addPath(p); c.setFillColor(.black); c.fillPath()
        return .init(png: NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!, width: 17, height: 23, hotX: 1.5, hotY: 1.5)
    }
    /// 손으로 움직인 듯한 길.
    static func track(_ clicks: [ClickSpot] = clicks, _ size: CGSize = size, from first: CGPoint = CGPoint(x: 400, y: 330), shaky: Double = 0) -> PointerTrack {
        var t = PointerTrack(width: size.width, height: size.height); t.shapes = [pointer()]
        var from = first
        let taps = clicks.map { (t: $0.t, p: CGPoint(x: $0.x * size.width, y: $0.y * size.height)) }
        var n = 0, spots: [PointerTrack.Spot] = []
        for f in 0..<Int(length * 60) {
            let u = Double(f) / 60
            while n < taps.count, u > taps[n].t { from = taps[n].p; n += 1 }
            var p = from
            if n < taps.count { let k = Zoom.ease((u - (taps[n].t - 1.15)) / 0.9), a = sin(k * .pi) * 26; p = CGPoint(x: from.x + (taps[n].p.x - from.x) * k, y: from.y + (taps[n].p.y - from.y) * k + a) }
            // 손이 떨리는 녹화. 누르는 순간에는 멈춰 있다.
            if shaky > 0, n < taps.count, u < taps[n].t - 0.2, u > (n > 0 ? taps[n - 1].t + 0.3 : 0) {
                let calm = min(1, (taps[n].t - 0.2 - u) / 0.15), go = sin(Zoom.ease((u - (taps[n].t - 1.15)) / 0.9) * .pi), much = shaky * calm * (0.1 + go)
                p.x += (sin(u * 41) * 6 + sin(u * 67 + 1) * 5) * much; p.y += (sin(u * 53 + 2) * 7 + sin(u * 31) * 5) * much
            }
            let q = CGPoint(x: p.x / size.width, y: p.y / size.height)
            if spots.last.map({ $0.x != q.x || $0.y != q.y }) ?? true { spots.append(.init(t: u, x: q.x, y: q.y, shape: 0)) }
        }
        t.spots = spots; t.presses = taps.map { .init(t: $0.t, x: $0.p.x / size.width, y: $0.p.y / size.height, end: $0.t + 0.1) }
        return t
    }
    /// 편집할 수 있는 녹화를 url에 만든다. RawStore.folder는 부르는 쪽에서 점검용으로 바꿔 둔다.
    static func make(_ url: URL, scale: CGFloat = 2) async throws {
        try? FileManager.default.removeItem(at: url)
        let raw = try RawStore.make(); try await write(raw.screen, scale)
        try FileManager.default.copyItem(at: raw.screen, to: url)
        try RawStore.seal(raw, track(), to: url); MovieNote.setClicks(clicks, url)
    }
    /// 미리 그려 둔 화면(이름이 1/60초인 png)으로 만든다. 소개 영상에서 쓴다.
    /// baked면 실제 녹화처럼 포인터가 찍혀 있다. shaky는 손떨림.
    static func make(_ url: URL, frames: URL, size: CGSize, clicks: [ClickSpot], baked: Bool = false, shaky: Double = 0) async throws {
        try? FileManager.default.removeItem(at: url)
        let raw = try RawStore.make(), files = try FileManager.default.contentsOfDirectory(at: frames, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }
        let writer = try MovieWriter(url: raw.screen, width: Int(size.width * 2), height: Int(size.height * 2), fps: 60, tracks: [])
        for f in files {
            guard let n = Int(f.deletingPathExtension().lastPathComponent), let image = NSImage(contentsOf: f)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            writer.appendVideo(try buffer(image, Int(size.width * 2), Int(size.height * 2)), at: CMTime(value: CMTimeValue(n), timescale: 60)); try await Task.sleep(for: .milliseconds(12))
        }
        try await writer.finish(at: CMTime(seconds: length, preferredTimescale: 600))
        var track = track(clicks, size, from: CGPoint(x: 900, y: 420), shaky: shaky)
        if baked {
            track.look = PointerLook(PointerStyle(mode: .off))
            let images = track.shapes.map { NSBitmapImageRep(data: $0.png)?.cgImage }
            let film = PointerFilm(show: PointerShow(track: track, images: images, look: track.look!), screen: raw.screen, reel: Reel(duration: length, clips: nil))
            try await MovieExport.run(raw.screen, to: url, trim: Trim(duration: length), quality: .original, muted: true, plate: nil, pointer: film)
        } else { try FileManager.default.copyItem(at: raw.screen, to: url) }
        try RawStore.seal(raw, track, to: url); MovieNote.setClicks(clicks, url)
    }
    static func buffer(_ image: CGImage, _ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &b)
        guard let b else { throw CaptureError("꾸며 낸 화면을 그리지 못했습니다.") }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return b
    }
    private static func write(_ url: URL, _ scale: CGFloat) async throws {
        let w = Int(size.width * scale), h = Int(size.height * scale), writer = try MovieWriter(url: url, width: w, height: h, fps: 60, tracks: [])
        for i in 0..<Int(length * 30) {
            let u = Double(i) / 30
            // 바뀌는 동안만 촘촘히 그린다.
            guard i % 15 == 0 || (u > 1.95 && u < 2.7) || clicks.contains(where: { abs($0.t - u) < 0.05 }) else { continue }
            let r = ImageRenderer(content: Page(t: u)); r.scale = scale
            guard let image = r.cgImage else { throw CaptureError("꾸며 낸 화면을 그리지 못했습니다.") }
            let b = try buffer(image, w, h)
            writer.appendVideo(b, at: CMTime(value: CMTimeValue(i), timescale: 30)); try await Task.sleep(for: .milliseconds(8))
        }
        try await writer.finish(at: CMTime(seconds: length, preferredTimescale: 600))
    }
}
