import AVFoundation
import AppKit
import SwiftUI

/// 시간 줄 끝의 +. 누르면 최근에 녹화한 것이 바로 나온다.
struct JoinButton: View {
    static let width = PlayButton.width, gap: CGFloat = 10
    /// 시간 줄 오른쪽에서 차지하는 폭.
    static let room = width + gap
    let model: MovieModel
    @LocalState private var open = false
    @LocalState private var over = false
    @Still private var still
    var body: some View {
        let busy = model.joining != nil
        Button { open.toggle() } label: {
            ZStack {
                Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(open ? Color.accentColor : .primary.opacity(0.8)).opacity(busy ? 0 : 1)
                if busy { ProgressView().controlSize(.small) }
            }.frame(width: Self.width, height: 48)
        }
        .buttonStyle(Press(over: over, open: open)).onHover { over = $0 }.disabled(busy)
        .help("뒤에 영상 이어 붙이기\n파일을 시간 줄로 끌어 오면 원하는 곳에 넣을 수 있습니다").accessibilityLabel("영상 이어 붙이기")
        .popover(isPresented: $open, arrowEdge: .top) { JoinMenu(model: model) { open = false } }
    }
    private struct Press: ButtonStyle {
        let over: Bool, open: Bool
        @Environment(\.isEnabled) private var enabled
        @Still private var still
        func makeBody(configuration c: Configuration) -> some View {
            c.label.scaleEffect(c.isPressed && !still ? 0.88 : 1)
                .background(open ? Color.accentColor.opacity(0.16) : .primary.opacity(c.isPressed ? 0.2 : over && enabled ? 0.14 : 0.09), in: RoundedRectangle(cornerRadius: 8)).contentShape(RoundedRectangle(cornerRadius: 8))
                .opacity(enabled ? 1 : 0.6).animation(.easeOut(duration: 0.12), value: c.isPressed).animation(.easeOut(duration: 0.12), value: over).animation(.easeOut(duration: 0.12), value: open)
        }
    }
}

/// 최근에 녹화한 동영상 하나.
struct Recent: Identifiable {
    let url: URL, seconds: Double, made: Date, image: CGImage?
    var id: URL { url }
    @MainActor static func ago(_ d: Date, now: Date? = nil) -> String {
        let s = max(0, Int((now ?? Moment.date).timeIntervalSince(d)))
        return s < 60 ? L("방금 전") : s < 3600 ? L("\(s / 60)분 전") : s < 86_400 ? L("\(s / 3600)시간 전") : s < 172_800 ? L("어제") : L("\(s / 86_400)일 전")
    }
    static func length(_ s: Double) -> String { let n = max(1, Int(s.rounded())); return n < 60 ? L("\(n)초") : String(format: "%d:%02d", n / 60, n % 60) }
    @MainActor var note: String { "\(Self.length(seconds)) · \(Self.ago(made))" }

    /// 지금 편집하는 것을 빼고 가장 새로운 것부터. 이 Mac에 없는(클라우드에만 있는) 파일은 불러오느라 기다리게 하지 않는다.
    static func load(_ n: Int = 3, but: URL) async -> [Recent] {
        let files = await Task.detached(priority: .userInitiated) { () -> [(URL, Date)] in
            Vault.items().filter { Joined.canAdd($0) && $0.real.path != but.real.path && !Vault.isAway($0) }.compactMap { u in
                (try? u.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])).flatMap { $0.creationDate ?? $0.contentModificationDate }.map { (u, $0) }
            }.sorted { $0.1 > $1.1 }
        }.value
        var out: [Recent] = []
        for (u, d) in files where out.count < n {
            let a = AVURLAsset(url: u)
            guard let s = try? await a.load(.duration).seconds, s.isFinite, s > 0 else { continue }
            let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 240, height: 240)
            out.append(Recent(url: u, seconds: s, made: d, image: try? await g.image(at: CMTime(seconds: min(0.5, s / 2), preferredTimescale: 600)).image))
        }
        return out
    }
}

struct JoinMenu: View {
    let model: MovieModel
    /// 점검할 때 미리 채워 볼 목록.
    var ready: [Recent]?
    var close: () -> Void = {}
    @LocalState private var found: [Recent]?
    init(model: MovieModel, ready: [Recent]? = nil, close: @escaping () -> Void = {}) { self.model = model; self.ready = ready; self.close = close }
    var body: some View {
        let all = ready ?? found
        VStack(alignment: .leading, spacing: 2) {
            Text("뒤에 이어 붙이기").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 6)
            if let all {
                ForEach(all) { r in Row(recent: r) { close(); model.join([r.url]) } }
                if all.isEmpty { Text("다른 녹화가 아직 없습니다").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 6) }
            } else {
                // 읽는 동안에도 팝업의 크기가 튀지 않게 한다.
                Color.clear.frame(height: 48 * 3 + 4)
            }
            Divider().padding(.horizontal, 8).padding(.vertical, 5)
            Choose { close(); model.chooseMovie() }
        }
        .padding(8).frame(width: 264)
        .task { if ready == nil { found = await Recent.load(but: model.film ?? model.url) } }
    }
    private struct Row: View {
        let recent: Recent, run: () -> Void
        @LocalState private var over = false
        var body: some View {
            Button(action: run) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.07))
                        if let i = recent.image { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fit) }
                    }.frame(width: 60, height: 38).clipShape(RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MovieModel.title(recent.url)).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(recent.note).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "plus.circle.fill").font(.system(size: 16)).foregroundStyle(.white, Color.accentColor).opacity(over ? 1 : 0)
                }
                .padding(.horizontal, 8).frame(height: 48).background(.primary.opacity(over ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
            .help(MovieModel.title(recent.url)).accessibilityLabel("\(MovieModel.title(recent.url)), \(recent.note)")
        }
    }
    private struct Choose: View {
        let run: () -> Void
        @LocalState private var over = false
        var body: some View {
            Button(action: run) {
                HStack(spacing: 8) { Image(systemName: "folder").font(.system(size: 12.5)).frame(width: 18); Text("파일 고르기…").font(.system(size: 12.5)); Spacer(minLength: 0) }
                    .padding(.horizontal, 8).frame(height: 32).background(.primary.opacity(over ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        }
    }
}
