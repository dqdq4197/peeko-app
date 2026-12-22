import AppKit
import SwiftUI

/// 새로 만드는 파일의 이름. 앞 글자, 앱 이름, 날짜나 번호를 차례로 잇는다.
struct FileRule: Equatable {
    enum Stamp: String, CaseIterable {
        case date, compact, number
        var title: String { switch self { case .date: "날짜와 시간"; case .compact: "빈칸 없이"; case .number: "번호" } }
    }
    static let standard = "Softshot"
    var prefix = FileRule.standard, app = false, stamp = Stamp.date

    static func load(_ d: UserDefaults = .standard) -> FileRule {
        FileRule(prefix: d.string(forKey: Pref.namePrefix) ?? standard, app: d.bool(forKey: Pref.nameApp), stamp: d.string(forKey: Pref.nameStamp).flatMap(Stamp.init) ?? .date)
    }

    func name(app owner: String?, date: Date = Date(), number: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = stamp == .compact ? "yyyyMMdd_HHmmss" : "yyyy-MM-dd HH.mm.ss"
        let tail = stamp == .number ? String(format: "%03d", number) : f.string(from: date)
        let parts = [Self.clean(prefix, 40), app ? Self.clean(owner ?? "", 30) : ""].filter { !$0.isEmpty } + [tail]
        guard stamp == .compact else { return parts.joined(separator: " ") }
        return parts.joined(separator: "_").split(whereSeparator: \.isWhitespace).joined(separator: "_")
    }
    /// 파일 이름에 쓸 수 없는 글자를 빼고, 숨은 파일이 되거나 너무 길어지지 않게 한다.
    static func clean(_ s: String, _ limit: Int) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        var t = String(String.UnicodeScalarView(s.unicodeScalars.map { bad.contains($0) ? "-" : $0 })).trimmingCharacters(in: .whitespaces)
        while t.hasPrefix(".") { t.removeFirst() }
        // 이모지처럼 한 글자가 여러 바이트인 경우까지 파일 이름 한도(255바이트) 안에 넣는다.
        t = String(t.prefix(limit))
        while t.decomposedStringWithCanonicalMapping.utf8.count > limit * 3 { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 다음 번호. 쓸 때마다 하나씩 늘어난다.
    static func peek(_ d: UserDefaults = .standard) -> Int { max(1, d.integer(forKey: Pref.nameNumber)) }
    static func take(_ d: UserDefaults = .standard) -> Int { let n = peek(d); d.set(n + 1, forKey: Pref.nameNumber); return n }

    /// 지금 쓰고 있는 앱. Softshot 자신이면 비운다.
    static var frontApp: String? {
        guard let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != getpid() else { return nil }
        return a.localizedName
    }
}

/// 레티나 화면을 찍은 이미지를 화면에서 보던 크기(1배)로 줄인다.
enum CaptureSize {
    static var single: Bool { UserDefaults.standard.bool(forKey: Pref.singleScale) }
    static func fit(_ image: CGImage, scale: CGFloat, single: Bool = single) -> (image: CGImage, scale: CGFloat) {
        guard single, scale > 1 else { return (image, scale) }
        let w = max(1, Int((CGFloat(image.width) / scale).rounded())), h = max(1, Int((CGFloat(image.height) / scale).rounded()))
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (image, scale) }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().map { ($0, 1) } ?? (image, scale)
    }
}

struct FileSettings: View {
    @AppStorage(Pref.namePrefix) private var prefix = FileRule.standard
    @AppStorage(Pref.nameApp) private var app = false
    @AppStorage(Pref.nameStamp) private var stamp = FileRule.Stamp.date.rawValue
    @AppStorage(Pref.nameNumber) private var number = 1
    @AppStorage(Pref.singleScale) private var single = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var rule: FileRule { FileRule(prefix: prefix, app: app, stamp: .init(rawValue: stamp) ?? .date) }

    var body: some View {
        Form {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    HStack(spacing: 12) {
                        Image(systemName: "photo").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 40, height: 40)
                            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text(rule.name(app: "Safari", date: t.date, number: max(1, number)) + ".png")
                            .font(.system(size: 14, weight: .medium)).monospacedDigit().lineLimit(2).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 4).accessibilityElement(children: .combine).accessibilityLabel("이름 예시")
                }
                TextField("앞에 붙일 글자", text: $prefix, prompt: Text("없음"))
                Toggle("찍은 앱 이름 넣기", isOn: $app)
                Picker("구분", selection: $stamp) { ForEach(FileRule.Stamp.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }.pickerStyle(.segmented)
                if rule.stamp == .number {
                    LabeledContent("다음 번호") {
                        HStack(spacing: 10) {
                            Text(String(format: "%03d", max(1, number))).monospacedDigit().foregroundStyle(.secondary)
                            Button("1부터 다시") { number = 1 }.disabled(number <= 1)
                        }
                    }
                }
            } header: { Text("파일 이름") } footer: { note("새로 찍거나 녹화하는 파일부터 적용됩니다. 이름이 겹치면 뒤에 (2)를 붙입니다.") }
            Section {
                HStack(spacing: 12) {
                    choice(false, "원래 크기", "레티나 화면의 선명함을 그대로 남깁니다.")
                    choice(true, "1배로 줄이기", "용량이 작아지고 다른 곳에 붙였을 때 화면에서 본 크기로 나옵니다.")
                }.padding(.vertical, 4)
                Text(single ? "화면에서 본 크기로 줄여 용량이 작아집니다. 원래 크기는 남지 않으니 나중에 되돌릴 수 없습니다." : "레티나 화면의 선명함을 그대로 남깁니다.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
            } header: { Text("캡처 크기") } footer: { note("이미지에만 적용됩니다. 녹화와 찍어서 바로 고정하는 이미지는 원래 크기입니다.") }
        }.formStyle(.grouped)
    }
    private func choice(_ value: Bool, _ title: String, _ hint: String) -> some View {
        PictureChoice(title: title, note: hint, on: single == value) { withAnimation(still ? nil : .snappy(duration: 0.25)) { single = value } } picture: { SizePicture(single: value) }
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 지금 화면을 통째로 찍었을 때의 크기를 견주어 보여 준다.
private struct SizePicture: View {
    let single: Bool
    var body: some View {
        let s = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor }, k = single ? 1 : max(2, s?.backingScaleFactor ?? 2), f = s?.frame.size ?? CGSize(width: 1440, height: 900)
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(single ? 0.2 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(width: 78, height: 50)
                LinearGradient(colors: [Color(red: 0.98, green: 0.72, blue: 0.74), Color(red: 0.66, green: 0.62, blue: 0.93)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(width: single ? 39 : 78, height: single ? 25 : 50).clipShape(RoundedRectangle(cornerRadius: single ? 2.5 : 4))
            }
            Text("\(Int(f.width * k)) × \(Int(f.height * k))").font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
        }.accessibilityHidden(true)
    }
}
