#!/bin/bash
# 배포해도 되는 태그인지 본다: 버전, 빌드 번호, 변경 내용, 릴리즈 노트, main에 들어간 커밋인지.
#   Release/check.sh v0.17.0
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${1:?버전 태그를 적어 주세요. 예: v0.17.0}"
no() { echo "배포할 수 없습니다: $1" >&2; exit 1; }
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || no "태그는 v0.17.0 같은 모양이어야 합니다 ($TAG)"
V="${TAG#v}"
grep -qF "<key>CFBundleShortVersionString</key><string>$V</string>" build.sh || no "build.sh에 적힌 버전이 다릅니다 (태그 $V)"
# 앱 안 업데이트는 이 번호가 커져야 새 버전으로 안다.
num() { sed -n 's|.*<key>CFBundleVersion</key><string>\([0-9]*\)</string>.*|\1|p'; }
LAST=$(git tag -l 'v[0-9]*' | grep -vxF "$TAG" | sort -V | tail -1)
[ -n "$LAST" ] || no "앞 버전의 태그가 없어 빌드 번호를 견줄 수 없습니다"
OLD=$(git show "$LAST:build.sh" | num) NEW=$(num < build.sh)
[ "$NEW" -gt "$OLD" ] || no "build.sh의 CFBundleVersion($NEW)이 $LAST($OLD)보다 커야 합니다"
for f in CHANGELOG.md CHANGELOG.en.md; do grep -qF "## $V (" "$f" || no "${f}에 $V 항목이 없습니다"; done
[ -s "Release/notes/$V.md" ] || no "릴리즈 노트 Release/notes/$V.md가 없습니다"
git merge-base --is-ancestor HEAD "${MAIN:-origin/main}" || no "main에 없는 커밋입니다"
echo "배포할 수 있습니다: $V"
