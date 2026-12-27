#!/bin/bash
# 지금 커밋이 점검과 배포 준비를 모두 통과했는지 보고, 배포 준비에서 점검한 배포본을 build/release에 가져온다. 하나라도 아니면 멈춘다.
#   Release/passed.sh 0.22.0
# gh에 로그인되어 있거나 GH_TOKEN이 있어야 한다.
set -euo pipefail
cd "$(dirname "$0")/.."
V="${1:?버전을 적어 주세요. 예: 0.22.0}" REPO="${GITHUB_REPOSITORY:-dqdq4197/peeko-app}" OUT=build/release
SHA=$(git rev-parse HEAD) ZIP="$OUT/Peeko-$V.zip"
no() { echo "배포할 수 없습니다: $1" >&2; exit 1; }
# 이 커밋에서 끝까지 통과한 실행. 새것부터.
runs() { gh run list --repo "$REPO" --workflow "$1" --commit "$SHA" --branch main --status success --limit 20 --json databaseId --jq '.[].databaseId'; }

[ -n "$(runs check.yml)" ] || no "이 커밋(${SHA:0:7})의 점검이 통과하지 않았습니다. Actions의 '점검'을 먼저 돌려 주세요"
rm -rf "$OUT"; mkdir -p "$OUT"
for r in $(runs release.yml); do
    # 공개만 한 실행에는 만든 파일이 없다.
    if gh run download "$r" --repo "$REPO" --name release --dir "$OUT" 2>/dev/null; then echo "배포 준비 ${r}에서 점검한 파일을 씁니다."; break; fi
done
[ -s "$ZIP" ] || no "이 커밋(${SHA:0:7})에서 통과한 배포 준비의 $V 파일이 없습니다. 버전을 비우고 배포 준비부터 돌려 주세요"

# 받은 파일이 사용자의 Mac에서 바로 열리는 온전한 파일인지 본다.
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ditto -x -k "$ZIP" "$TMP"; APP="$TMP/Peeko.app"
[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = "$V" ] || no "파일의 버전이 ${V}가 아닙니다"
codesign --verify --strict "$APP"; xcrun stapler validate "$APP"; spctl --assess --type execute --verbose "$APP"
echo "확인했습니다: $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
