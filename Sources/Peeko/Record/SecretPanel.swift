import AVFoundation
import SwiftUI

/// 찾은 개인정보를 보는 패널. 찾는 동안에도 같은 자리에 결과가 하나씩 채워져, 다 찾아도 화면이 바뀌지 않는다.
struct SecretPanel: View {
    let model: MovieModel
    var needs: (CGFloat) -> Void = { _ in }
    @LocalState private var wide = false
    @Still private var still

    var body: some View {
        let busy = model.hunt != nil, s = model.shownSecrets
        SidePanel(title: L("개인정보"), key: "", close: { model.closeSecrets() }, needs: needs) {} content: {
            VStack(alignment: .leading, spacing: 14) {
                if let s, busy || !s.spots.isEmpty {
                    head(s, busy)
                    if !s.kinds.isEmpty { VStack(spacing: 0) { ForEach(s.kinds, id: \.self) { kind($0, s, busy) } } }
                    if !model.secretShots.isEmpty { scenes(busy) }
                    if busy { PanelButton(title: L("그만두기"), symbol: "xmark", quiet: true) { model.stopHunt() } } else { rest(s) }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.secretNone ? "찾지 못했습니다" : "개인정보 찾기").font(.system(size: 17, weight: .semibold))
                        PanelHint(model.secretNone ? L("가릴 곳이 없는지 직접 확인해 주세요. 이름과 주소는 찾지 않습니다. 가릴 곳은 영상 위를 끌어 덮으세요.") : L("이메일, 전화번호, 카드번호, 비밀 키 등을 찾아 가립니다."))
                    }
                    if !model.secretNone { PanelButton(title: L("개인정보 찾기"), symbol: "sparkle.magnifyingglass", main: true) { model.findSecrets() } }
                }
            }.padding(.top, 2).font(.system(size: 12.5))
        }
        .animation(still ? nil : .snappy(duration: 0.24), value: busy).animation(still ? nil : .snappy(duration: 0.24), value: s?.kinds)
    }

    private func head(_ s: Secrets, _ busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(busy ? s.count == 0 ? "찾는 중" : "\(s.count)곳 찾음" : s.count == 0 ? "가린 곳이 없습니다" : "\(s.count)곳을 가렸습니다")
                .font(.system(size: 19, weight: .bold)).monospacedDigit().contentTransition(still ? .identity : .numericText()).animation(still ? nil : .snappy(duration: 0.2), value: s.count)
            PanelHint(busy ? L("이 Mac 안에서만 읽습니다.") : L("영상에서 가린 곳을 누르면 그 글만 뺍니다."))
            if busy, let h = model.hunt {
                GeometryReader { g in
                    ZStack(alignment: .leading) { Capsule().fill(.primary.opacity(0.1)); Capsule().fill(Color.accentColor).frame(width: max(3, g.size.width * h.read / max(0.1, model.duration))) }
                        .animation(.linear(duration: 0.2), value: h.read)
                }.frame(height: 3).padding(.top, 8).accessibilityElement().accessibilityLabel("찾는 중").accessibilityValue("\(Int(h.read / max(0.1, model.duration) * 100))퍼센트")
            }
        }
    }
    private func kind(_ k: Privacy.Kind, _ s: Secrets, _ busy: Bool) -> some View {
        let on = s.count(k), all = s.count(k, all: true)
        return HStack(spacing: 6) {
            Text(k.name)
            Text(on > 0 && on < all ? "\(on) / \(all)" : "\(all)").foregroundStyle(.secondary).monospacedDigit().contentTransition(still ? .identity : .numericText())
            Spacer(minLength: 0)
            // 다 찾기 전에도 자리를 잡아 두어, 끝났을 때 줄이 움직이지 않는다.
            PanelSwitch(name: L("\(k.name) 가리기"), on: Binding(get: { on > 0 }, set: { model.setSecrets(k, $0) })).opacity(busy ? 0 : 1).disabled(busy)
        }.frame(minHeight: 28)
    }

    private func scenes(_ busy: Bool) -> some View {
        let all = model.secretShots, now = model.secretShot, few = all.count > 4 && !wide, room = busy || model.tour != nil ? 4 : 3
        // 접어 두면 늘 두 줄이다. 찾거나 훑는 동안에는 지금 보는 장면이 들어오게 한다.
        let lead = few ? max(0, min(all.count - room, busy ? all.count - 4 : model.tour.map { $0 - 1 } ?? 0)) : 0, part = few ? Array(all.indices.dropFirst(lead).prefix(room)) : Array(all.indices)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("나오는 장면").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if let t = model.tour { Text("\(t + 1) / \(all.count)").foregroundStyle(.secondary).monospacedDigit() }
                else if wide, all.count > 4, !busy { Button("접기") { wide = false }.buttonStyle(.plain).foregroundStyle(Color.linkText).font(.system(size: 12, weight: .medium)) }
                else { Text("\(all.count)").foregroundStyle(.secondary).monospacedDigit() }
            }
            if few || all.count <= 4 { grid(all, part, now, more: few && !busy && model.tour == nil ? all.count - part.count : 0) }
            else {
                ScrollViewReader { p in
                    ScrollView { grid(all, part, now, more: 0).padding(3) }.frame(height: 258).padding(-3)
                        .onChange(of: model.tour) { _, t in if let t, all.indices.contains(t) { withAnimation(still ? nil : .snappy(duration: 0.25)) { p.scrollTo(all[t].t, anchor: .center) } } }
                }
            }
            if !busy {
                Button { model.tourSecrets() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: model.tour != nil ? "stop.fill" : "eye").font(.system(size: 11.5, weight: .medium))
                        Text(model.tour != nil ? "멈추기" : "모두 훑어보기").fontWeight(.semibold)
                        if model.tour == nil { Text("\(max(1, Int((Double(all.count) * MovieModel.beat).rounded())))초").foregroundStyle(.secondary).monospacedDigit() }
                    }.frame(maxWidth: .infinity).frame(height: 32).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.top, 2)
            }
        }
    }
    private func grid(_ all: [Secrets.Shot], _ part: [Int], _ now: Int?, more: Int) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 10) {
            ForEach(part.map { all[$0] }, id: \.t) { s in
                let on = now.map { all[$0].t == s.t } == true
                Button { model.tour = nil; model.stopPlaying(); model.seek(s.t) } label: {
                    VStack(spacing: 5) {
                        SecretPicture(model: model, shot: s).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
                            .overlay { if on { RoundedRectangle(cornerRadius: 9.5, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-2.5) } }
                            .overlay(alignment: .topLeading) { if s.doubt { Text("확인").font(.system(size: 10, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 5).frame(height: 16).background(.orange, in: Capsule()).padding(4) } }
                        HStack { Text(Self.clock(model.reel.joined(s.t))); Spacer(minLength: 0); Text("\(model.shownSecrets?.count(s) ?? 0)곳") }.font(.system(size: 11)).monospacedDigit().foregroundStyle(on ? .primary : .secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).id(s.t).accessibilityLabel("\(Self.clock(model.reel.joined(s.t))) 장면\(s.doubt ? L(", 확인이 필요함") : "")").accessibilityAddTraits(on ? .isSelected : [])
            }
            if more > 0 {
                Button { wide = true } label: {
                    VStack(spacing: 5) {
                        Text("+\(more)").font(.system(size: 15, weight: .semibold)).monospacedDigit().frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(1.6, contentMode: .fit).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Text("모두 보기").font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("장면 \(more)개 더 보기")
            }
        }
    }
    @ViewBuilder private func rest(_ s: Secrets) -> some View {
        PanelChoice(name: L("방법"), all: Sign.Cover.allCases, value: s.cover, title: \.name) { c in model.changeSecrets { $0.cover = c } }
        let out = s.spared
        if !out.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                PanelRule()
                Text("가리지 않는 글 \(out.count)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().padding(.top, 6)
                ForEach(out.prefix(3)) { p in
                    HStack(spacing: 8) {
                        // 읽은 글은 적어 두지 않으므로, 창을 다시 열면 종류와 때로 보인다.
                        Text(model.secretNames[p.word] ?? "\(Privacy.Kind(rawValue: p.kind)?.name ?? "") \(Self.clock(model.reel.joined(p.at)))").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Button("다시 가리기") { model.toggleSecret(p.word) }.buttonStyle(.plain).foregroundStyle(Color.linkText).font(.system(size: 12, weight: .medium)).fixedSize()
                    }.frame(minHeight: 26)
                }
                if out.count > 3 { Button("모두 다시 가리기") { model.changeSecrets { $0.bare = [] } }.buttonStyle(.plain).foregroundStyle(Color.linkText).font(.system(size: 12, weight: .medium)).frame(minHeight: 26) }
            }
        }
        if s.misses(model.duration) {
            PanelHint(L("새로 이어 붙인 영상은 아직 찾아보지 않았습니다."))
            PanelButton(title: L("다시 찾기"), symbol: "sparkle.magnifyingglass", main: true) { model.findSecrets() }
        }
        PanelHint(s.cover == .solid ? L("이름과 주소는 찾지 않습니다. 빠진 곳은 영상 위를 끌어 덮으세요.") : L("비밀번호처럼 중요한 정보는 검게 가리는 것이 가장 안전합니다. 이름과 주소는 찾지 않습니다."))
        PanelRule()
        PanelButton(title: L("개인정보 가리기 지우기"), symbol: "trash", quiet: true) { model.removeSecrets() }
    }
    static func clock(_ u: Double) -> String { String(format: "%d:%02d", Int(u + 0.05) / 60, Int(u + 0.05) % 60) }
}

/// 그 장면의 작은 그림. 가린 곳은 여기서도 가려져 있다.
struct SecretPicture: View {
    let model: MovieModel, shot: Secrets.Shot
    private var t: Double { shot.t }
    @LocalState private var image: CGImage?
    var body: some View {
        Color.black.aspectRatio(1.6, contentMode: .fit)
            .overlay {
                // 그림이 오기 전에는 비워 둔다. 가림막 없이 먼저 보이는 일이 없다.
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .overlay {
                            Canvas { g, size in
                                for s in SignFilm.shown(model.secretItems(shot), model.reel.joined(t), t, view: .unit, card: size, source: model.size, live: false) { g.fill(Path(roundedRect: s.rect, cornerRadius: 1), with: .color(Color(white: s.look.cover == .solid ? 0.07 : 0.6))) }
                            }
                        }
                }
            }
            .task(id: t) { image = await model.secretPicture(t) }
    }
}

extension MovieModel {
    /// 원본의 t에 나오는 장면. 이어 붙인 영상이면 그 파일에서 읽는다.
    func secretPicture(_ t: Double) async -> CGImage? {
        guard let i = stock.all.indices.last(where: { stock.at[$0] <= t + 1e-6 }) else { return nil }
        let p = basis.pieces[i], g = AVAssetImageGenerator(asset: p.asset)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 360, height: 360)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60); g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: CMTime(seconds: t - stock.at[i] + stock.all[i].start + 0.002, preferredTimescale: 600_000)).image
    }
}

/// 필름에서 아직 읽지 않은 곳과 읽고 있는 자리.
struct HuntShade: View {
    let model: MovieModel, x: (Double) -> CGFloat, height: CGFloat
    @Still private var still
    var body: some View {
        if let h = model.hunt {
            ZStack(alignment: .topLeading) {
                ForEach(model.reel.clips.filter { $0.end > h.read }, id: \.id) { c in
                    let a = x(max(c.start, h.read)), b = x(c.end - 1e-4)
                    if b > a { Rectangle().fill(.black.opacity(0.62)).frame(width: b - a, height: height).offset(x: a) }
                }
                if !model.reel.isCut(h.read) { Capsule().fill(Color(red: 0.5, green: 0.69, blue: 1)).frame(width: 2, height: height + 8).shadow(color: .accentColor, radius: 6).offset(x: x(h.read) - 1, y: -4) }
            }
            .animation(still ? nil : .linear(duration: 0.18), value: h.read).allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
        }
    }
}
