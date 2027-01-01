import AVFoundation

/// 앱에 든 효과음 하나. 소리 파일은 앱 안의 Sounds 폴더에 있다.
/// 가장 세게 울리는 순간(hit)을 알고 있어서, 그 순간이 클릭이나 줌에 맞게 놓인다.
struct Sfx: Identifiable, Equatable, Hashable {
    let id: String, name: String, group: String
    /// 처음부터 가장 세게 울리는 순간까지.
    let hit: Double
    let seconds: Double
    /// 목록에 그리는 물결(0~1).
    let wave: [Float]
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static let mark = "tone-"
    /// 영상에 적어 두는 이름.
    var file: String { Self.mark + id }
    var url: URL { Self.folder.appendingPathComponent(id + ".m4a") }
    static let folder = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Sounds", isDirectory: true)

    static func of(_ file: String) -> Sfx? { file.hasPrefix(mark) ? table[String(file.dropFirst(mark.count))] : nil }
    static func of(_ url: URL) -> Sfx? { url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path ? table[url.deletingPathExtension().lastPathComponent] : nil }

    private struct Fact: Decodable { let s: Double, d: Double, w: String }
    /// 쓰임새별로 묶은 차례.
    static let all: [Sfx] = {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("index.json")), let facts = try? JSONDecoder().decode([String: Fact].self, from: d) else { return [] }
        return list.flatMap { g in g.1.compactMap { id, name in facts[id].map { Sfx(id: id, name: name, group: g.0, hit: $0.s, seconds: $0.d, wave: $0.w.compactMap { $0.wholeNumberValue.map { Float($0) / 9 } }) } } }
    }()
    private static let table = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static let groups: [String] = list.map(\.0)

    /// 이름이나 쓰임새로 찾는다. 띄어쓰기와 대소문자는 보지 않는다.
    static func find(_ words: String, in group: String? = nil, only: Set<String>? = nil) -> [Sfx] {
        func plain(_ s: String) -> String { s.filter { !$0.isWhitespace }.lowercased() }
        let w = plain(words)
        return all.filter { t in (group == nil || t.group == group) && (only?.contains(t.id) ?? true) && (w.isEmpty || plain(t.name).contains(w) || plain(t.group).contains(w)) }
    }

    private static let list: [(String, [(String, String)])] = [
        (L("전환"), [
            ("whoosh-fast-medium", L("짧은 휙")),
            ("whoosh-medium-medium", L("휙")),
            ("whoosh-medium-hard", L("센 휙")),
            ("whoosh-slow-medium", L("긴 바람")),
            ("swish-medium", L("슉")),
            ("zip-in-medium", L("쌩 들어옴")),
            ("zip-out-medium", L("쌩 나감")),
            ("swipe-medium-soft", L("쓱")),
            ("swipe-slow-firm", L("넘기기")),
            ("reverse-whoosh-medium-strong", L("빨려 들기")),
            ("reverse-whoosh-long-strong", L("길게 빨려 들기")),
            ("move-zoom-in", L("다가가기")),
            ("move-zoom-out", L("물러나기")),
            ("foley-paper-slide", L("종이 스윽")),
            ("props-page-turn", L("책장 넘김")),
        ]),
        (L("등장"), [
            ("pop-small-out", L("뽁")),
            ("pop-medium-out", L("뿅")),
            ("pop-large-out", L("퐁")),
            ("pop-medium-bubble", L("물방울")),
            ("pop-large-bubble", L("큰 물방울")),
            ("appear-burst", L("펑 등장")),
            ("appear-poof", L("연기 펑")),
            ("appear-materialise", L("스르르 나타남")),
            ("appear-flip-quick", L("뒤집기")),
            ("transform-grow", L("커지기")),
            ("transform-shrink", L("작아지기")),
            ("move-bounce", L("통통")),
            ("move-spring", L("띠용")),
            ("move-spin", L("빙글")),
            ("shimmer-short-sparkle", L("반짝")),
            ("shimmer-medium-bright", L("반짝임")),
        ]),
        (L("누름"), [
            ("click-mouse-medium", L("마우스")),
            ("click-button-medium", L("버튼")),
            ("click-tap-medium", L("톡")),
            ("click-toggle-on-medium", L("스위치 켬")),
            ("click-toggle-off-medium", L("스위치 끔")),
            ("click-snap-medium", L("손가락 딱")),
            ("click-clap-medium", L("짝")),
            ("keyboard-letter-medium", L("키 하나")),
            ("keyboard-return-firm", L("엔터")),
            ("keyboard-typing-quick-medium", L("빠른 타자")),
            ("keyboard-typing-steady-long", L("긴 타자")),
            ("mechanical-shutter-heavy", L("찰칵")),
            ("mechanical-lock-light", L("잠금")),
        ]),
        (L("강조"), [
            ("impact-light-firm", L("가벼운 탁")),
            ("impact-medium-firm", L("탁")),
            ("impact-heavy-hard", L("쾅")),
            ("impact-deep-firm", L("쿵")),
            ("boom-hit-medium", L("둥")),
            ("boom-drop-medium", L("둥 내려앉음")),
            ("bass-808-short", L("짧은 저음")),
            ("bass-sub-drop-short", L("저음 낙하")),
            ("cinematic-drum-big", L("두둥")),
            ("cinematic-slam-big", L("영화 예고편")),
            ("cinematic-metal-big", L("금속 충격")),
            ("cinematic-thunder-big", L("천둥")),
            ("riser-1s-strong", L("짧은 고조")),
            ("riser-2s-strong", L("고조")),
            ("riser-4s-strong", L("긴 고조")),
            ("faller-1s-strong", L("추락")),
        ]),
        (L("알림"), [
            ("tone-ding-mid", L("딩")),
            ("tone-ding-high", L("높은 딩")),
            ("notification-success-chime", L("완료")),
            ("notification-success-ding-ding", L("딩딩")),
            ("notification-success-warm", L("따뜻한 완료")),
            ("notification-message-in-clear", L("메시지 받음")),
            ("notification-message-out-clear", L("메시지 보냄")),
            ("notification-attention-clear", L("주목")),
            ("notification-error-clear", L("오류")),
            ("notification-failure-fall", L("아쉬움")),
            ("notification-failure-wobble", L("실패 뚜웅")),
            ("props-doorbell", L("초인종")),
            ("phone-vibrate-table", L("진동")),
            ("time-alarm", L("알람")),
        ]),
        (L("재미"), [
            ("notification-success-fanfare", L("짜잔")),
            ("celebration-applause-small", L("박수")),
            ("celebration-applause-big", L("큰 박수")),
            ("celebration-popper", L("폭죽")),
            ("celebration-confetti", L("꽃가루")),
            ("celebration-fireworks", L("불꽃놀이")),
            ("sting-playful-short", L("장난스러운 마무리")),
            ("sting-bright-short", L("밝은 마무리")),
            ("props-shop-bell", L("가게 종")),
            ("money-register", L("계산대")),
            ("money-coin-drop", L("동전")),
            ("props-splash", L("첨벙")),
            ("props-drip", L("물 똑똑")),
            ("time-countdown", L("카운트다운")),
        ]),
        (L("게임"), [
            ("notification-success-flourish", L("달성")),
            ("notification-success-sparkle", L("보너스")),
            ("tone-step-1", L("콤보 1")),
            ("tone-step-2", L("콤보 2")),
            ("tone-step-3", L("콤보 3")),
            ("tone-step-4", L("콤보 4")),
            ("tone-step-5", L("콤보 5")),
            ("money-coin-spin", L("동전 돌기")),
            ("money-coins-pour", L("동전 쏟아짐")),
            ("digital-blip-clear", L("삑")),
            ("digital-process-clear", L("삐비빅")),
            ("digital-decrypt", L("잠금 풀림")),
            ("digital-denied", L("막힘")),
            ("notification-failure-deflate", L("바람 빠짐")),
            ("digital-signal-drop", L("힘 빠짐")),
        ]),
        (L("글·화면"), [
            ("writing-pen-write", L("펜 쓰기")),
            ("writing-pencil-draw", L("연필 긋기")),
            ("writing-marker-draw", L("마커 긋기")),
            ("writing-highlighter", L("형광펜")),
            ("writing-chalk-write", L("분필")),
            ("props-scissors", L("가위")),
            ("props-tape", L("테이프")),
            ("data-countup-medium", L("숫자 오름")),
            ("data-number-land", L("숫자 딱")),
            ("data-chart-reveal", L("그래프")),
            ("data-progress-short", L("진행")),
            ("digital-glitch-clear", L("지지직")),
            ("digital-static", L("잡음")),
            ("digital-scan-clear", L("스캔")),
            ("digital-power-up", L("전원 켜짐")),
            ("digital-power-down", L("전원 꺼짐")),
        ]),
    ]
}

/// 즐겨 쓰는 효과음.
@MainActor
enum StarTones {
    static let key = "starTones"
    static var all: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: key) }
    }
}
