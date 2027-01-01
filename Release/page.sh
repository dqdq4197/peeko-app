#!/bin/bash
# 사용자가 보는 저장소에 둘 글을 folder에 채운다. 소스는 넣지 않는다.
#   Release/page.sh <folder>
set -euo pipefail
cd "$(dirname "$0")/.."
TO="${1:?채울 폴더를 적어 주세요}"
find "$TO" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
cp -R Release/page/. "$TO/"
cp CHANGELOG.md CHANGELOG.en.md "$TO/"
