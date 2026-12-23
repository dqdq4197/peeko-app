#!/bin/bash
# 배포해도 되는 태그인지 본다: 버전, 변경 내용, 릴리즈 노트, main에 들어간 커밋인지.
#   Release/check.sh v0.17.0
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${1:?버전 태그를 적어 주세요. 예: v0.17.0}"
no() { echo "배포할 수 없습니다: $1" >&2; exit 1; }
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || no "태그는 v0.17.0 같은 모양이어야 합니다 ($TAG)"
V="${TAG#v}"
grep -qF "<key>CFBundleShortVersionString</key><string>$V</string>" build.sh || no "build.sh에 적힌 버전이 다릅니다 (태그 $V)"
grep -qF "## $V (" CHANGELOG.md || no "CHANGELOG.md에 $V 항목이 없습니다"
[ -s "Release/notes/$V.md" ] || no "릴리즈 노트 Release/notes/$V.md가 없습니다"
git merge-base --is-ancestor HEAD "${MAIN:-origin/main}" || no "main에 없는 커밋입니다"
echo "배포할 수 있습니다: $V"
