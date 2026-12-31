import AVFoundation
import AppKit
import SwiftUI

/// 초당 장수. 녹화는 화면이 보여 주는 만큼, 저장은 원본에 담긴 만큼만 고르게 한다.
enum Pace {
    static let gifs = [10, 15, 20, 25], usual = 60, usualGIF = 15

    /// 이 화면을 녹화할 때 고를 수 있는 장수.
    static func choices(_ hertz: Int) -> [Int] { hertz >= 100 ? [30, 60, 120] : [30, 60] }
    /// 적어 둔 값이 이 화면에서 안 되면 되는 것 가운데 가장 큰 값.
    static func fit(_ wanted: Int, _ hertz: Int) -> Int { choices(hertz).last { $0 <= max(30, wanted) } ?? usual }
    static func load(_ d: UserDefaults) -> Int { let n = d.integer(forKey: Pref.recordRate); return n > 0 ? n : usual }
    static func loadGIF(_ d: UserDefaults?) -> Int { d.map { $0.integer(forKey: Pref.gifRate) }.flatMap { gifs.contains($0) ? $0 : nil } ?? usualGIF }

    /// 영상에 담긴 초당 장수. 화면 녹화는 멈춘 동안 장면이 없어 평균으로는 알 수 없으므로, 장면 사이가 가장 촘촘한 때를 본다.
    static func measure(_ track: AVAssetTrack) async -> Int {
        let average = Double((try? await track.load(.nominalFrameRate)) ?? 0)
        guard let r = try? await track.load(.timeRange), r.duration.seconds > 0 else { return snap(average) }
        let gaps = await Task.detached(priority: .userInitiated) {
            var gaps: [Double] = []
            for k in 0..<8 {
                let at = r.start + CMTime(seconds: r.duration.seconds * Double(k) / 8, preferredTimescale: 600)
                guard let c = track.makeSampleCursor(presentationTimeStamp: at) else { continue }
                var last = c.presentationTimeStamp.seconds
                for _ in 0..<240 { guard c.stepInPresentationOrder(byCount: 1) == 1 else { break }; let t = c.presentationTimeStamp.seconds; if t - last > 0.0005 { gaps.append(t - last) }; last = t }
            }
            return gaps
        }.value
        return pick(gaps) ?? snap(average)
    }
    /// 어쩌다 바짝 붙은 장면 하나에 속지 않게, 촘촘한 쪽에서 다섯에 하나쯤 되는 간격을 쓴다.
    static func pick(_ gaps: [Double]) -> Int? {
        guard gaps.count > 1 else { return nil }
        let g = gaps.sorted()[gaps.count / 5]; return snap(1 / g)
    }
    private static func snap(_ v: Double) -> Int {
        guard v.isFinite, v > 1 else { return usual }
        return [24, 25, 30, 50, 60, 90, 120, 144, 240].first { abs(Double($0) - v) / Double($0) < 0.035 } ?? (v > 60 && v < 75 ? 60 : Int(v.rounded()))
    }
    /// 원본 그대로와 그보다 뜸한 것.
    static func choices(source: Int) -> [Int] { [source] + [60, 30].filter { $0 < source - 5 } }

    /// 저장할 때 1초를 나누는 칸 수와, 장수가 달라진 만큼 용량을 늘리고 줄이는 정도.
    struct Plan: Equatable, Sendable { var slots: Int, weight = 1.0 }
    static func plan(_ q: MovieExport.Quality, rate: Int, source: Int) -> Plan {
        // 원본의 장수를 그대로 둘 때는 칸을 촘촘히 나눠, 시각이 조금씩 흔들린 장면이 한 칸에 겹쳐 빠지지 않게 한다.
        let slots = rate < source ? rate : q == .original || source > 30 ? max(120, min(240, source)) : 30
        return Plan(slots: slots, weight: q == .original ? rate < source ? (Double(rate) / Double(source)).squareRoot() : 1 : max(1, (Double(rate) / 30).squareRoot()))
    }
}

extension MovieModel {
    /// 이 화질로 저장할 때의 초당 장수. 줄여서 저장할 때는 고르지 않으면 30장이다.
    func rate(_ q: MovieExport.Quality) -> Int { q == quality ? pace ?? usualRate(q) : usualRate(q) }
    private func usualRate(_ q: MovieExport.Quality) -> Int { q == .original ? sourceRate : min(30, sourceRate) }
    var gifRates: [Int] { let a = Pace.gifs.filter { $0 <= sourceRate + 1 }; return a.isEmpty ? [Pace.gifs[0]] : a }
}

/// 화질과 장수를 고르고 크기를 견주는 창. GIF도 같은 짜임이다.
struct SaveChoices: View {
    let model: MovieModel
    let gif: Bool
    var make: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if gif {
                head(L("GIF 초당 장수"))
                VStack(spacing: 1) {
                    ForEach(model.gifRates, id: \.self) { n in
                        row(L("\(n)장"), n == Pace.gifs.first ? L("가볍게") : n == Pace.usualGIF ? L("기본") : n == Pace.gifs.last ? L("부드럽게") : "", model.size(.gif(n)), n == model.gifRate) { model.gifRate = n }
                    }
                }
                Button(action: make) { Text("GIF 만들기").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 28).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }
                    .buttonStyle(BarButtonStyle(fill: 0)).padding(.top, 2)
            } else {
                head(L("화질"))
                VStack(spacing: 1) {
                    ForEach(MovieExport.Quality.allCases) { q in
                        let s = model.frame(q)
                        row(q.name, "\(Int(s.width))×\(Int(s.height))", model.size(.movie(q, model.rate(q))), q == model.quality) { model.quality = q }
                    }
                }
                let all = Pace.choices(source: model.sourceRate)
                if all.count > 1 {
                    head(L("초당 장수")).padding(.top, 4)
                    Segments(count: all.count, selected: all.firstIndex(of: model.rate(model.quality)), tint: .primary, cell: nil, name: { L("초당 \(all[$0])장") }, pick: { model.pace = all[$0] }) { i in
                        Text(i == 0 ? "원본 \(all[i])장" : "\(all[i])장").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    }
                }
            }
        }
        .padding(12).frame(width: gif ? 232 : 300, alignment: .leading)
        // 다른 장수의 크기는 창을 열어 견줄 때만 잰다.
        .onAppear { if gif { model.weighing = true } }.onDisappear { if gif { model.weighing = false } }
    }
    private func head(_ s: String) -> some View { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
    private func row(_ name: String, _ note: String, _ size: String?, _ on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.accentColor).opacity(on ? 1 : 0).frame(width: 12).accessibilityHidden(true)
                Text(name).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(size ?? "").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }.lineLimit(1).monospacedDigit().padding(.horizontal, 8).frame(height: 30)
                .background(on ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle(fill: 0, tint: .primary)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
