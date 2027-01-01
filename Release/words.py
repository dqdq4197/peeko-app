#!/usr/bin/python3 -I
"""화면에 보이는 문구가 Words의 목록에 모두 있고 다른 말로도 옮겨졌는지 본다.
  Release/words.py            빠진 것이 있으면 적고 실패한다. build.sh가 빌드할 때마다 부른다.
  Release/words.py --update   코드에 맞춰 목록을 고친다. 새 문구를 넣고, 쓰지 않는 문구를 뺀다. 번역해 둔 것은 그대로 둔다.
  Release/words.py --pack 폴더  앱에 넣을 번역 파일을 폴더에 쓴다. Xcode가 없어도 된다.
Localizable은 화면의 문구, InfoPlist는 macOS가 보여 주는 권한 설명과 파일 종류, AppShortcuts는 Siri에게 하는 말이다. 뒤의 둘은 손으로 고친다.
문구는 컴파일러가 빌드하면서 .build/words에 적은 것을 읽는다. 코드에 있는 한국어인데 컴파일러가 문구로 보지 않은 것은 L("…")로 감싸지 않은 것이다.
사람에게 보이지 않는 한국어는 그 줄에 '옮기지 않음: 까닭'을 주석으로 적는다."""
import glob, json, os, plistlib, re, sys
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
BOOK, KOREAN = 'Words/Localizable.xcstrings', re.compile('[가-힣]')
# 기록에만 남는 글이다.
APART = re.compile(r'(NSLog\(|debugDescription: )$')
# Apple의 도구가 따로 읽는 단축어 동작의 문장. 끼워 넣는 것을 ${이름}으로 적는다.
INTENT = re.compile(r'(Summary\(|phrases: \[)$')


def pack(out):
    """말마다 <말>.lproj를 만든다. 한국어도 적어야 한다. 비워 두면 한국어 Mac에서도 개발 지역의 말(영어)을 찾아 쓴다."""
    for book in sorted(glob.glob('Words/*.xcstrings')):
        d = json.load(open(book)); name = os.path.basename(book)[:-len('.xcstrings')]
        for t in sorted({'ko'} | {t for v in d['strings'].values() for t in v.get('localizations', {})}):
            flat, counted = {}, {}
            for k, v in d['strings'].items():
                w = v.get('localizations', {}).get(t)
                if w is None: flat[k] = k.split('‖')[0]; continue   # 한국어. 뜻풀이는 여기서 떼어 둔다. 다른 말에 빠진 것이 없는 것은 아래에서 본다.
                if 'stringUnit' in w: flat[k] = w['stringUnit']['value']; continue
                kinds = {n: u['stringUnit']['value'] for n, u in w['variations']['plural'].items()}
                counted[k] = {'NSStringLocalizedFormatKey': '%#@value@', 'value': {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType', 'NSStringFormatValueTypeKey': 'lld', **kinds}}
            to = os.path.join(out, f'{t}.lproj'); os.makedirs(to, exist_ok=True)
            for data, kind in ((flat, 'strings'), (counted, 'stringsdict')):
                if data:
                    with open(os.path.join(to, f'{name}.{kind}'), 'wb') as f: plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)


def slots(s):
    """끼워 넣는 자리의 종류를 순서대로. 차례를 바꾼 번역(%2$@)도 제자리로 센다."""
    found = re.findall(r'%(?:(\d+)\$)?(lld|@|\.1f|d)', s.replace('%%', ''))
    return {int(n) if n else i + 1: kind for i, (n, kind) in enumerate(found)}, len({bool(n) for n, _ in found}) > 1


def literals(s):
    """Swift 코드의 문자열마다 (시작한 곳, 끼워 넣은 것을 뺀 글, 적힌 그대로인지). 끼워 넣은 코드 안의 문자열도 따로 센다."""
    out, n = [], len(s)

    def code(i, inside):
        depth = 0
        while i < n:
            if s.startswith('//', i):
                i = s.find('\n', i)
                if i < 0: return n
                continue
            if s.startswith('/*', i): i = s.index('*/', i) + 2; continue
            m = re.compile(r'(#*)"').match(s, i)
            if m: i = text(i, len(m[1])); continue
            if s[i] == '(': depth += 1
            elif s[i] == ')':
                if inside and depth == 0: return i + 1
                depth -= 1
            i += 1
        return i

    def text(i, hashes):
        start, i = i, i + hashes
        quote = '"""' if s.startswith('"""', i) else '"'
        i += len(quote)
        end, escape, own, at, plain = quote + '#' * hashes, '\\' + '#' * hashes, [], len(out), True
        out.append(None)
        while not s.startswith(end, i):
            if s.startswith(escape, i):
                j, plain = i + len(escape), False
                if s[j] == '(': i = code(j + 1, True); continue
                i = j + 1; continue
            own.append(s[i]); i += 1
        out[at] = (start, ''.join(own), plain)
        return i + len(end)

    code(0, False)
    return out


def main():
    keys, spots = {}, {}
    files = {os.path.basename(f): f for f in glob.glob('Sources/Peeko/**/*.swift', recursive=True) if '/Tests/' not in f and '/Tools/' not in f}
    for p in glob.glob('.build/words/*.stringsdata'):
        d = json.load(open(p)); name = os.path.basename(d['source'])
        if name not in files: continue   # 지운 파일
        for e in d['tables'].get('Localizable', []):
            at = e.get('location')
            keys.setdefault(e['key'], f"{files[name]}:{at['startingLine'] if at else 1}")
            if at: spots.setdefault(name, set()).add((at['startingLine'], at['startingColumn']))
    if not spots: sys.exit('컴파일러가 적은 문구가 없습니다. .build를 지우고 다시 빌드하세요.')
    bad, said = [], {}
    for name, f in files.items():
        s = open(f).read(); lines = s.split('\n')
        for a, own, plain in literals(s):
            if not KOREAN.search(own): continue
            line = s.count('\n', 0, a) + 1; start = s.rfind('\n', 0, a) + 1
            if (line, len(s[start:a].encode()) + 1) in spots.get(name, ()): continue
            if m := INTENT.search(s[start:a]):
                raw = re.sub(r'\\\((?:\\)?\.\$?(\w+)\)', r'${\1}', re.match(r'"((?:\\\([^)]*\)|[^"])*)"', s[a:])[1])
                if m[1] == 'Summary(': keys.setdefault(raw, f'{f}:{line}')
                else: said[raw] = f'{f}:{line}'
                continue
            if '옮기지 않음:' in lines[line - 1] or APART.search(s[start:a]): continue
            # 함수의 기본값과 @Parameter의 이름은 컴파일러가 자리를 적지 않는다. 끼워 넣은 것이 없으면 여기서 읽는다.
            if plain and s[start:a].endswith(('L(', '@Parameter(title: ')): keys.setdefault(own, f'{f}:{line}'); continue
            bad.append(f'{f}:{line}: L("…")로 감싸지 않음: {own[:40]!r}')
    # 소수를 그대로 끼워 넣으면 1.5가 1.500000으로 보인다.
    bad += [f'{at}: 소수는 String(format:)으로 적어 넣어야 함: {k!r}' for k, at in keys.items() if re.search(r'%(\d+\$)?l?f', k) and KOREAN.search(k)]
    want = {k for k in keys if KOREAN.search(k)}
    book = json.load(open(BOOK)) if os.path.exists(BOOK) else {'sourceLanguage': 'ko', 'strings': {}, 'version': '1.0'}
    have = book['strings']
    if '--update' in sys.argv:
        new, old = want - have.keys(), have.keys() - want
        book['strings'] = {k: have.get(k, {}) for k in sorted(want)}
        os.makedirs(os.path.dirname(BOOK), exist_ok=True)
        with open(BOOK, 'w') as o: o.write(json.dumps(book, ensure_ascii=False, indent=2, separators=(',', ' : '), sort_keys=True) + '\n')
        lost = [k for k in old if have[k].get('localizations')]
        print(f'문구 {len(want)}개. 새로 {len(new)}개, 뺀 것 {len(old)}개'); [print(f'  번역이 있던 것을 뺌: {k!r}') for k in lost]
    else:
        bad += [f'{keys[k]}: 목록에 없음: {k!r}' for k in sorted(want - have.keys())]
        bad += [f'{BOOK}: 이제 쓰지 않음: {k!r}' for k in sorted(have.keys() - want)]
    # 한 말로 옮기기 시작했으면 끝까지 옮겨야 한다.
    tongues = {t for v in have.values() for t in v.get('localizations', {})}
    bad += [f'{BOOK}: {t} 번역이 없음: {k!r}' for t in sorted(tongues) for k in sorted(want) if t not in have.get(k, {}).get('localizations', {})]
    # 끼워 넣는 자리가 어긋나면 엉뚱한 값이 보이거나 앱이 꺼진다. 단수·복수로 가른 번역은 마지막 갈래(other)에 자리가 모두 있어야 한다.
    for k, v in have.items():
        for t, w in v.get('localizations', {}).items():
            for n, u in w.get('variations', {}).get('plural', {'other': w}).items():
                a, _ = slots(k); b, mixed = slots(u['stringUnit']['value'])
                if mixed or any(a.get(i) != kind for i, kind in b.items()): bad.append(f'{BOOK}: {t} 번역의 끼워 넣는 자리가 다름: {k!r}')
    # --pack은 수 하나만 든 문구를 단수와 복수로 가른다.
    bad += [f'{BOOK}: 단수·복수는 수 하나만 끼운 문구에만 쓸 수 있음: {k!r}' for k, v in have.items() if slots(k)[0] != {1: 'lld'} and any('variations' in w for w in v.get('localizations', {}).values())]
    # Siri에게 하는 말도 코드와 같아야 한다.
    phrases = json.load(open('Words/AppShortcuts.xcstrings'))['strings']
    bad += [f'{said.get(k, "Words/AppShortcuts.xcstrings")}: 단축어의 말이 코드와 다름: {k!r}' for k in sorted(said.keys() ^ phrases.keys())]
    bad += [f'{f}: {t} 번역이 없음: {k!r}' for f in ('Words/AppShortcuts.xcstrings', 'Words/InfoPlist.xcstrings') for k, v in json.load(open(f))['strings'].items() for t in sorted(tongues) if t not in v.get('localizations', {})]
    if bad:
        print('고쳐야 할 문구 %d개 (목록이 다르면 Release/words.py --update):' % len(bad)); print(*bad[:60], sep='\n'); sys.exit(1)
    if '--update' not in sys.argv: print(f'문구 {len(want)}개가 모두 목록에 있음')


if sys.argv[1:2] == ['--pack']: pack(sys.argv[2])
else: main()
