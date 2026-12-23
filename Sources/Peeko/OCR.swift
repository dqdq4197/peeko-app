import AppKit
import SwiftUI
import Vision

/// 기기 안에서만 동작하는 텍스트/QR 인식.
enum OCR {
    struct Found {
        var codes: [String] = [], lines: [String] = []
        /// 줄바꿈을 빼면 한 문단으로 잇는다.
        func text(breaks: Bool) -> String {
            breaks ? (codes + lines).joined(separator: "\n") : (codes + [OCR.flow(lines)]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        /// 브라우저로 열 수 있는 주소만. 다른 종류의 주소는 앱을 멋대로 실행할 수 있어 글로만 다룬다.
        var links: [URL] {
            codes.compactMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { ["http", "https"].contains($0.scheme?.lowercased()) && !($0.host ?? "").isEmpty }
        }
    }

    static func read(_ image: CGImage) async throws -> Found {
        try await Task.detached(priority: .userInitiated) {
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.recognitionLanguages = ["ko-KR", "en-US", "ja-JP", "zh-Hans"]
            text.automaticallyDetectsLanguage = true
            text.usesLanguageCorrection = true
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.qr]
            try VNImageRequestHandler(cgImage: image).perform([text, codes])
            let boxes = (codes.results ?? []).filter { $0.payloadStringValue != nil }.map(\.boundingBox)
            // QR 무늬를 글자로 잘못 읽은 것은 뺀다.
            let lines = (text.results ?? []).filter { t in !boxes.contains { $0.contains(CGPoint(x: t.boundingBox.midX, y: t.boundingBox.midY)) } }
                .compactMap { $0.topCandidates(1).first?.string }
            return Found(codes: (codes.results ?? []).compactMap(\.payloadStringValue), lines: lines)
        }.value
    }

    /// 화면 폭 때문에 나뉜 줄을 잇는다. 줄 끝에서 끊긴 영어 낱말은 붙이고, 띄어 쓰지 않는 한자와 가나 사이에는 빈칸을 넣지 않는다.
    static func flow(_ lines: [String]) -> String {
        func solid(_ c: Character?) -> Bool {
            guard let v = c?.unicodeScalars.first?.value else { return false }
            return (0x3001...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xFF01...0xFF60).contains(v)
        }
        var out = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if out.isEmpty { out = line; continue }
            let first = line.first!
            if out.last == "-", out.dropLast().last?.isLetter == true, first.isLowercase { out.removeLast(); out += line }
            else if solid(out.last) && solid(first) { out += line }
            else { out += " " + line }
        }
        return out
    }

    @MainActor static func copyText(from url: URL, breaks: Bool = true) {
        guard let image = Library.loadImage(url)?.image else { return }
        Task { await copyText(from: image, breaks: breaks) }
    }

    @MainActor static func copyText(from image: CGImage, breaks: Bool = true) async {
        do {
            let found = try await read(image), text = found.text(breaks: breaks)
            guard !text.isEmpty else { HUD.show("텍스트를 찾지 못했습니다"); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            if found.links.isEmpty { HUD.show("텍스트를 복사했습니다: \(text.prefix(60))") } else { LinkPrompt.show(found.links) }
        } catch { HUD.show("텍스트 인식 실패: \(error.localizedDescription)") }
    }
}

/// QR에서 찾은 링크를 보여 주고, 누르면 브라우저로 연다. 저절로 열지는 않는다.
@MainActor
enum LinkPrompt {
    private(set) static var panel: KeyPanel?
    private static var timer: Timer?
    static func show(_ links: [URL], open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        panel?.close(); timer?.invalidate()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let host = FirstMouseHost(rootView: LinkCard(links: Array(links.prefix(3)), open: { open($0); close() }, close: { close() }, hover: { $0 ? timer?.invalidate() : wait() }))
        let size = host.fittingSize
        let rest = CGRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.visibleFrame.minY + 90, width: size.width, height: size.height)
        let p = KeyPanel.overlay(frame: rest.offsetBy(dx: 0, dy: -10), level: .statusBar)
        p.contentView = host
        p.becomesKeyOnlyIfNeeded = true
        p.alphaValue = 0
        p.orderFrontRegardless()
        panel = p
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.28
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            p.animator().alphaValue = 1
            p.animator().setFrame(rest, display: true)
        }
        wait()
    }
    /// 마우스를 올려 읽는 동안에는 사라지지 않는다.
    private static func wait() {
        timer?.invalidate()
        let t = Timer(timeInterval: 8, repeats: false) { _ in MainActor.assumeIsolated { close() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    static func close() {
        timer?.invalidate(); timer = nil
        guard let p = panel else { return }
        panel = nil
        p.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; p.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { p.close() } })
    }
}

struct LinkCard: View {
    let links: [URL], open: (URL) -> Void, close: () -> Void, hover: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("QR 링크를 복사했습니다").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 20)
                LinkClose(run: close)
            }
            ForEach(links, id: \.self) { url in
                HStack(spacing: 12) {
                    Image(systemName: "qrcode").font(.system(size: 20)).foregroundStyle(.white.opacity(0.85))
                    VStack(alignment: .leading, spacing: 2) {
                        // 어디로 가는지 헷갈리지 않게 실제로 연결될 사이트를 크게 보여 준다.
                        Text(url.host ?? "").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.head)
                        Text(url.absoluteString).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(width: 230, alignment: .leading)
                    LinkOpen { open(url) }
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.top, 11).padding(.bottom, 14)
        .background(Color(white: 0.11).opacity(0.98), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .onHover(perform: hover)
    }
}
private struct LinkOpen: View {
    let run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            Text("브라우저로 열기").font(.system(size: 12.5, weight: .semibold)).fixedSize().foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 12).frame(height: 28)
                .background(.white.opacity(over ? 1 : 0.88), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
    }
}
private struct LinkClose: View {
    let run: () -> Void
    @LocalState private var over = false
    var body: some View {
        Button(action: run) {
            Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(over ? 1 : 0.6))
                .frame(width: 20, height: 20).background(.white.opacity(over ? 0.18 : 0), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel("닫기")
    }
}
