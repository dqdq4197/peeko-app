/// 두벌식으로 친 자모를 음절로 합친다. 키 이벤트에는 조합하기 전의 자모가 하나씩 들어온다.
enum Hangul {
    private static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    private static let vowels = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    private static let finals = Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")
    private static let pairs: [String: Character] = [
        "ㅗㅏ": "ㅘ", "ㅗㅐ": "ㅙ", "ㅗㅣ": "ㅚ", "ㅜㅓ": "ㅝ", "ㅜㅔ": "ㅞ", "ㅜㅣ": "ㅟ", "ㅡㅣ": "ㅢ",
        "ㄱㅅ": "ㄳ", "ㄴㅈ": "ㄵ", "ㄴㅎ": "ㄶ", "ㄹㄱ": "ㄺ", "ㄹㅁ": "ㄻ", "ㄹㅂ": "ㄼ", "ㄹㅅ": "ㄽ", "ㄹㅌ": "ㄾ", "ㄹㅍ": "ㄿ", "ㄹㅎ": "ㅀ", "ㅂㅅ": "ㅄ"]
    private static let splits = Dictionary(uniqueKeysWithValues: pairs.map { ($1, Array($0)) })

    static func compose(_ typed: String) -> String {
        var out = "", first: Character?, middle: Character?, last: Character?
        func flush() {
            if let f = first, let m = middle, let i = initials.firstIndex(of: f), let v = vowels.firstIndex(of: m) {
                let t = last.flatMap { finals.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                out.unicodeScalars.append(UnicodeScalar(UInt32(0xAC00 + (i * 21 + v) * 28 + t))!)
            } else { [first, middle, last].forEach { if let c = $0 { out.append(c) } } }
            first = nil; middle = nil; last = nil
        }
        for c in typed {
            if vowels.contains(c) {
                if let l = last {   // 받침이 다음 음절의 첫소리로 넘어간다. 겹받침은 뒤의 것만 넘긴다.
                    let parts = splits[l]
                    last = parts?[0]
                    flush()
                    first = parts?[1] ?? l
                    middle = c
                } else if let m = middle {
                    if let both = pairs["\(m)\(c)"] { middle = both } else { flush(); middle = c }
                } else { middle = c }
            } else if initials.contains(c) {
                if first != nil, middle != nil {
                    if let l = last, let both = pairs["\(l)\(c)"] { last = both; continue }
                    if last == nil, finals.contains(c) { last = c; continue }
                }
                flush()
                first = c
            } else { flush(); out.append(c) }
        }
        flush()
        return out
    }
}
