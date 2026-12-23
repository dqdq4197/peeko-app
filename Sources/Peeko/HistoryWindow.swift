import AppKit
import AVFoundation
import ImageIO
import SwiftUI

/// 지금까지 캡처한 것을 썸네일로 보는 창.
@MainActor
enum HistoryWindow {
    private static let single = SingleWindow {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 860, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "캡처 기록"
        w.contentMinSize = CGSize(width: 520, height: 360)
        w.contentView = NSHostingView(rootView: HistoryView(model: HistoryModel(folder: Library.folder)))
        return w
    }
    static func show() { single.show() }
}

struct HistoryItem: Identifiable, Equatable {
    let url: URL, date: Date, bytes: Int
    var id: URL { url }
    var isImage: Bool { url.pathExtension == "png" }
    var isMovie: Bool { url.pathExtension == "mov" }
}

@MainActor
final class HistoryModel: ObservableObject {
    enum Kind: String, CaseIterable { case all = "모두", image = "이미지", movie = "동영상과 GIF" }

    @Published private(set) var items: [HistoryItem] = []
    @Published var kind = Kind.all
    private let folder: URL
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?

    init(folder: URL) {
        self.folder = folder
        reload()
        // 창이 열려 있는 동안 새로 찍거나 지운 것을 바로 반영한다.
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        w.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.pending?.cancel()
                self?.pending = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    if !Task.isCancelled { self?.reload() }
                }
            }
        }
        w.setCancelHandler { Darwin.close(fd) }
        w.resume()
        watcher = w
    }
    deinit { watcher?.cancel() }

    func reload() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        let found = files.filter { ["png", "mov", "gif"].contains($0.pathExtension) }.map { u -> HistoryItem in
            let v = try? u.resourceValues(forKeys: keys)
            return HistoryItem(url: u, date: v?.creationDate ?? .distantPast, bytes: v?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
        if found != items { items = found }
    }

    /// 날짜별로 묶은 목록.
    func sections(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, items: [HistoryItem])] {
        let shown = items.filter { kind == .all || (kind == .image) == $0.isImage }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        var out: [(title: String, items: [HistoryItem])] = []
        for item in shown {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.date), to: calendar.startOfDay(for: now)).day ?? 0
            f.dateFormat = calendar.isDate(item.date, equalTo: now, toGranularity: .year) ? "M월 d일 EEEE" : "yyyy년 M월 d일"
            let title = days == 0 ? "오늘" : days == 1 ? "어제" : f.string(from: item.date)
            if out.last?.title == title { out[out.count - 1].items.append(item) } else { out.append((title, [item])) }
        }
        return out
    }

    /// 휴지통으로 옮긴다. 되돌릴 수 있도록 바로 지우지 않는다.
    func trash(_ item: HistoryItem) {
        // 가리기 전 원본이 남지 않도록 편집 정보도 함께 옮긴다.
        let side = Project.sidecar(for: item.url).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        NSWorkspace.shared.recycle([item.url] + [side].compactMap { $0 }) { _, error in
            Task { @MainActor in
                if let error { HUD.show("휴지통으로 옮기지 못했습니다: \(error.localizedDescription)") } else { self.reload() }
            }
        }
    }
}

/// 원본을 통째로 읽지 않고 작은 그림만 만든다.
enum Thumbnails {
    private static let cache: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 400; return c }()

    static func load(_ url: URL) async -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let image: CGImage?
        if url.pathExtension == "mov" {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            image = try? await gen.image(at: .zero).image
        } else {
            image = await Task.detached(priority: .userInitiated) {
                CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary)
                }
            }.value
        }
        guard let image else { return nil }
        let out = NSImage(cgImage: image, size: .zero)
        cache.setObject(out, forKey: url as NSURL)
        return out
    }
}

struct HistoryView: View {
    @StateObject var model: HistoryModel

    var body: some View {
        let sections = model.sections()
        VStack(spacing: 0) {
            HStack {
                Picker("종류", selection: $model.kind) { ForEach(HistoryModel.Kind.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Text("\(sections.reduce(0) { $0 + $1.items.count })개").foregroundStyle(.secondary).monospacedDigit()
                Button("Finder에서 보기") { NSWorkspace.shared.open(Library.folder) }
            }.padding(12)
            Divider()
            if sections.isEmpty {
                ContentUnavailableView(model.items.isEmpty ? "아직 캡처한 것이 없습니다" : "이 종류의 캡처가 없습니다", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 16)], alignment: .leading, spacing: 18) {
                        ForEach(sections, id: \.title) { s in
                            Section {
                                ForEach(s.items) { HistoryCell(item: $0, trash: model.trash) }
                            } header: { Text(s.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                    }.padding(16)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HistoryCell: View {
    let item: HistoryItem
    let trash: (HistoryItem) -> Void
    @LocalState private var image: NSImage?
    @LocalState private var hovering = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5))
                if let image { Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 5)).padding(6) }
                else { Image(systemName: item.isImage ? "photo" : "film").font(.title).foregroundStyle(.tertiary) }
                if !item.isImage {
                    Image(systemName: item.isMovie ? "play.circle.fill" : "photo.stack.fill").font(.system(size: 26))
                        .foregroundStyle(.white).shadow(radius: 4).accessibilityHidden(true)
                }
                if hovering {
                    HStack(spacing: 8) {
                        icon("rectangle.stack.badge.plus", "카드로 꺼내기", toCard)
                        icon("doc.on.doc.fill", "복사", copy)
                        icon("trash.fill", "휴지통으로 옮기기") { trash(item) }
                    }.frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10)
                }
            }
            .frame(height: 130)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering ? Color.accentColor : .clear, lineWidth: 2))
            Text("\(item.date.formatted(date: .omitted, time: .shortened))  ·  \(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onTapGesture(count: 2, perform: open)
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button(item.isImage || item.isMovie ? "편집" : "열기", action: open)
            Button("카드로 꺼내기", action: toCard)
            Button("복사", action: copy)
            if item.isMovie { Button("재생") { NSWorkspace.shared.open(item.url) } }
            if item.isImage { Button("화면에 고정") { PinWindow.show(item.url) } }
            Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("휴지통으로 옮기기", role: .destructive) { trash(item) }
        }
        .help(item.isImage || item.isMovie ? "더블클릭해서 편집" : "더블클릭해서 열기")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.isImage ? "이미지" : "동영상") \(item.url.lastPathComponent)")
        .accessibilityAction(named: item.isImage || item.isMovie ? "편집" : "열기", open)
        .task(id: item.url) { image = await Thumbnails.load(item.url) }
    }
    private func open() { if item.isImage { AnnotateWindow.open(item.url) } else if item.isMovie { MovieEditor.open(item.url) } else { NSWorkspace.shared.open(item.url) } }
    private func toCard() { QuickAccess.shared.show(item.url) }
    private func copy() { Library.copyToPasteboard(item.url); HUD.show("복사했습니다") }
    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.94), in: Circle()).foregroundStyle(.primary).shadow(radius: 2)
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}
