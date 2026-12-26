#!/bin/bash
# 앱의 자동 점검을 두 묶음으로 나눠 함께 돌린다. 하나라도 실패하면 끊는다.
#
#   Release/selftest.sh build/Peeko.app            보통 상태
#   PEEKO_STILL=1 Release/selftest.sh build/Peeko.app   '동작 줄이기'를 켠 상태
#
# PEEKO_SLOW=1은 느린 컴퓨터처럼 넉넉히 기다리고, PEEKO_JOLT=300은 앱을 최대 0.3초씩 자꾸 멈춘다.
set -uo pipefail
APP="$1/Contents/MacOS/Peeko" OUT="${2:-$(mktemp -d)}" LIMIT="${LIMIT:-1500}"
[ -x "$APP" ] || { echo "앱이 없습니다: $1" >&2; exit 1; }
mkdir -p "$OUT"
one() {
    PEEKO_TEST=$1 perl -e 'alarm shift; exec @ARGV' "$LIMIT" "$APP" --self-test "$OUT/$1" > "$OUT/$1.log" 2>&1 & local p=$!
    # 영영 멈추면 끊기 전에 무엇을 기다리는지 남긴다.
    ( trap 'kill $! 2>/dev/null; exit' TERM; sleep $((LIMIT - 60)) & wait $!; sample "$p" 3 -file "$OUT/$1.stuck" >/dev/null 2>&1 ) & local w=$!
    wait "$p"; echo $? > "$OUT/$1.code"; kill "$w" 2>/dev/null
}
one 1 & one 2 & wait
bad=0
for n in 1 2; do
    log="$OUT/$n.log" code=$(cat "$OUT/$n.code")
    echo "$n번 묶음: 통과 $(grep -ac '^PASS' "$log")개, 실패 $(grep -ac '^FAIL' "$log")개"
    grep -av '^PASS' "$log"
    [ "$code" = 0 ] && continue
    bad=1; echo "--- 마지막 줄 (끝난 값 $code)"; tail -5 "$log"
    [ ! -s "$OUT/$n.stuck" ] || { echo "--- 멈춘 자리"; head -400 "$OUT/$n.stuck"; }
done
exit "$bad"
