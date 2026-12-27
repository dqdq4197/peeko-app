#!/bin/bash
# release.sh가 만든 zip을 사용자가 보는 저장소(peeko)에 게시하고, homebrew-tap을 고쳐 brew가 새 버전을 찾게 한다. 공개되는 단계다.
#   Release/publish.sh 0.17.0
# gh에 로그인되어 있거나 GH_TOKEN이 있어야 한다. 중간에 멈췄으면 다시 실행해도 된다.
set -euo pipefail
cd "$(dirname "$0")/.."
V="${1:?버전을 적어 주세요. 예: 0.17.0}"
REPO=dqdq4197/peeko TAP=dqdq4197/homebrew-tap TAG="v$V" ZIP="build/release/Peeko-$V.zip" NOTES="Release/notes/$V.md"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# 무엇이든 올리기 전에 brew 쪽부터 본다. 옛 버전으로 되돌리는 일을 막는다.
get() { git clone -q -c credential.helper= -c 'credential.helper=!gh auth git-credential' "https://github.com/$1.git" "$2"; }
get "$TAP" "$TMP/tap"
CASK="$TMP/tap/Casks/peeko.rb"
NOW=$(sed -n 's/^  version "\(.*\)"/\1/p' "$CASK")
[ "$(printf '%s\n' "$NOW" "$V" | sort -V | tail -1)" = "$V" ] || { echo "brew에는 이미 더 새 버전이 있습니다: $NOW" >&2; exit 1; }

# 이미 게시된 파일은 바꾸지 않는다. 받은 사람의 확인값과 어긋나기 때문이다.
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "이미 게시되어 있어 그대로 씁니다."
    MADE=
else
    [ -s "$NOTES" ] || { echo "릴리즈 노트가 없습니다: $NOTES" >&2; exit 1; }
    MADE=$(sha "$ZIP")
    # 앱 안 업데이트는 최신 릴리즈의 appcast.xml을 읽는다. 빠뜨리면 이미 설치한 앱이 새 버전을 찾지 못한다.
    FILES=("$ZIP")
    if [ -s Release/update.pub ]; then
        [ -s build/release/appcast.xml ] || { echo "업데이트 목록이 없습니다: build/release/appcast.xml" >&2; exit 1; }
        FILES+=(build/release/appcast.xml)
    fi
    # 소개, 사용 설명서, 변경 내용을 먼저 올려 태그가 그 버전의 글을 가리키게 한다.
    get "$REPO" "$TMP/page"
    Release/page.sh "$TMP/page"
    git -C "$TMP/page" add -A
    if ! git -C "$TMP/page" diff --cached --quiet; then
        git -C "$TMP/page" commit -q -m "Peeko $V"
        git -C "$TMP/page" push -q origin HEAD:main
    fi
    gh release create "$TAG" "${FILES[@]}" --repo "$REPO" --target main --title "Peeko $V" --notes-file "$NOTES"
fi

# 사용자가 받을 주소에서 다시 받아 확인한 다음에만 brew에 알린다.
curl -fsSL --retry 5 --retry-all-errors -o "$TMP/peeko.zip" "https://github.com/$REPO/releases/download/$TAG/Peeko-$V.zip"
SHA=$(sha "$TMP/peeko.zip")
[ -z "$MADE" ] || [ "$MADE" = "$SHA" ] || { echo "올린 파일과 받은 파일이 다릅니다." >&2; exit 1; }
sed -e "s/@VERSION@/$V/" -e "s/@SHA256@/$SHA/" Release/peeko.rb.in > "$CASK"
ruby -c "$CASK" >/dev/null
git -C "$TMP/tap" add Casks/peeko.rb
if git -C "$TMP/tap" diff --cached --quiet; then echo "brew 설정은 이미 최신입니다."; else
    git -C "$TMP/tap" commit -q -m "Peeko $V"
    git -C "$TMP/tap" push -q origin HEAD:main
fi
echo "게시했습니다: https://github.com/$REPO/releases/tag/$TAG"
