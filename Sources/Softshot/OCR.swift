import AppKit
import Vision

/// 기기 안에서만 동작하는 텍스트/QR 인식.
enum OCR {
    static func recognize(_ image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.recognitionLanguages = ["ko-KR", "en-US", "ja-JP", "zh-Hans"]
            text.automaticallyDetectsLanguage = true
            text.usesLanguageCorrection = true
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.qr]
            try VNImageRequestHandler(cgImage: image).perform([text, codes])
            let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let qr = (codes.results ?? []).compactMap(\.payloadStringValue)
            return (qr + lines).joined(separator: "\n")
        }.value
    }

    @MainActor static func copyText(from url: URL) {
        guard let image = Library.loadImage(url)?.image else { return }
        Task { await copyText(from: image) }
    }

    @MainActor static func copyText(from image: CGImage) async {
        do {
            let text = try await recognize(image)
            guard !text.isEmpty else { HUD.show("텍스트를 찾지 못했습니다"); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            HUD.show("텍스트를 복사했습니다: \(text.prefix(60))")
        } catch { HUD.show("텍스트 인식 실패: \(error.localizedDescription)") }
    }
}
