#!/bin/bash
# 앱의 자동 점검을 여러 묶음으로 나눠 함께 돌린다. 하나라도 실패하면 끊는다.
# 점검은 계산보다 재생과 움직임을 기다리는 때가 길어서, 함께 돌려도 서로 거의 늦추지 않는다.
# PARTS는 모두 몇으로 나눌지, PART는 그중 이 Mac이 돌릴 묶음이다. PARTS=6 PART="1 2"면 여섯 가운데 첫째와 둘째를 돌린다.
#
#   Release/selftest.sh build/Peeko.app            보통 상태
#   PEEKO_STILL=1 Release/selftest.sh build/Peeko.app   '동작 줄이기'를 켠 상태
#
# PEEKO_SLOW=1은 느린 컴퓨터처럼 넉넉히 기다리고, PEEKO_JOLT=300은 앱을 최대 0.3초씩 자꾸 멈춘다.
set -uo pipefail
APP="$1/Contents/MacOS/Peeko" OUT="${2:-$(mktemp -d)}" LIMIT="${LIMIT:-1500}" PARTS="${PARTS:-4}"
PART="${PART:-$(seq -s ' ' "$PARTS")}"
for n in $PART; do [[ "$n" =~ ^[1-9][0-9]*$ ]] && [ "$n" -le "$PARTS" ] || { echo "PART는 1에서 ${PARTS}까지입니다: $PART" >&2; exit 1; }; done
[ -x "$APP" ] || { echo "앱이 없습니다: $1" >&2; exit 1; }
mkdir -p "$OUT"; touch "$OUT/began"
# 인텔용만 든 앱을 Apple Silicon에서 점검할 때는 Rosetta에만 있는 macOS의 결함을 피한다. 실제 인텔 Mac에는 없는 문제다.
EVEN=""
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && [ "$(lipo -archs "$APP")" = x86_64 ]; then
    EVEN="$(cd "$OUT" && pwd)/rosetta.dylib"
    clang -O2 -arch x86_64 -dynamiclib "$(dirname "$0")/rosetta.c" -o "$EVEN" || exit 1
fi
one() {
    local tests="$1/$PARTS" tongue="${TONGUE:-ko}"
    [ "$1" != en ] || { tests=bar; tongue=en; }
    PEEKO_TEST=$tests EVEN="$EVEN" perl -e 'alarm shift; $ENV{DYLD_INSERT_LIBRARIES} = $ENV{EVEN} if $ENV{EVEN}; exec @ARGV' "$LIMIT" "$APP" -AppleLanguages "($tongue)" --self-test "$OUT/$1" > "$OUT/$1.log" 2>&1 & local p=$!
    # 영영 멈추면 끊기 전에 무엇을 기다리는지 남긴다. 앱이 끊는 신호를 받지 않고 계속 돌 때가 있어, 그래도 남아 있으면 강제로 끝낸다.
    ( trap 'kill $! 2>/dev/null; exit' TERM; sleep $((LIMIT - 60)) & wait $!; sample "$p" 3 -file "$OUT/$1.stuck" >/dev/null 2>&1; sleep 65 & wait $!; kill -9 "$p" 2>/dev/null ) & local w=$!
    wait "$p"; echo $? > "$OUT/$1.code"; kill "$w" 2>/dev/null
}
# 영어는 한국어보다 길다. 가장 작은 창에도 들어가는지는 막대 점검을 영어로 한 번 더 돌려 본다.
[[ -n "${TONGUE:-}" || " $PART " != *" 1 "* ]] || PART="$PART en"
for n in $PART; do one "$n" & done; wait
bad=0
for n in $PART; do
    log="$OUT/$n.log" code=$(cat "$OUT/$n.code")
    echo "${n} 묶음: 통과 $(grep -ac '^PASS' "$log")개, 실패 $(grep -ac '^FAIL' "$log")개"
    grep -avE '^(PASS|TIME)' "$log"
    [ "$code" = 0 ] && continue
    bad=1; echo "--- 마지막 줄 (끝난 값 $code)"; tail -5 "$log"
    [ ! -s "$OUT/$n.stuck" ] || { echo "--- 멈춘 자리"; head -400 "$OUT/$n.stuck"; }
done
# 앱이 꺼졌으면 어디서 꺼졌는지 남긴다. macOS가 기록을 쓰는 데 조금 걸린다.
if [ "$bad" = 1 ] && grep -qvE '^(0|1)$' "$OUT"/*.code; then
    for _ in $(seq 20); do sleep 2; [ -z "$(find "$HOME/Library/Logs/DiagnosticReports" -name 'Peeko*.ips' -newer "$OUT/began" 2>/dev/null)" ] || break; done
    sleep 3
    find "$HOME/Library/Logs/DiagnosticReports" -name 'Peeko*.ips' -newer "$OUT/began" 2>/dev/null | while read -r f; do
        echo "--- ${f##*/}"
        /usr/bin/python3 -I - "$f" <<'P' || head -c 6000 "$f"
import json, sys
j = json.loads(open(sys.argv[1], encoding="utf-8").read().split("\n", 1)[1])
print(j.get("exception"), j.get("termination"), j.get("asi"))
t = j["threads"][j.get("faultingThread", 0)]
print("queue:", t.get("queue"), "name:", t.get("name"))
for x in t["frames"][:30]: print("  ", j["usedImages"][x["imageIndex"]].get("name"), x.get("symbol"), x.get("sourceFile", ""), x.get("sourceLine", ""))
P
    done
fi
exit "$bad"
