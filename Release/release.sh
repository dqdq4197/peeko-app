#!/bin/bash
# 다른 Mac에 배포할 앱을 만든다: 빌드 → Developer ID 서명 → Apple 공증 → 압축 → Homebrew 설정.
# 결과: build/release/Softshot-<버전>.zip, build/release/softshot.rb. 아무것도 올리지 않는다.
#
#   Release/release.sh             배포본 만들기
#   Release/release.sh --dry-run   임시 서명으로 만들고 공증은 건너뛰기
#
# 처음 한 번: xcrun notarytool store-credentials softshot
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=; [ "${1:-}" = --dry-run ] && DRY=1
PROFILE="${NOTARY_PROFILE:-softshot}"
APP=build/Softshot.app OUT=build/release

ID=-
if [ -z "$DRY" ]; then
    ID=$(security find-identity -v -p codesigning | awk '/"Developer ID Application/{print $2; exit}')
    [ -n "$ID" ] || { echo "Developer ID Application 인증서가 없습니다." >&2; exit 1; }
    # 오래 걸리는 빌드 전에 공증 로그인부터 확인한다.
    xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null || { echo "공증 로그인 정보가 없습니다. xcrun notarytool store-credentials $PROFILE" >&2; exit 1; }
fi

SIGN_ID=- ./build.sh --arch arm64 --arch x86_64
SIGN=(--force --options runtime --entitlements Release/Softshot.entitlements --sign "$ID")
[ -n "$DRY" ] || SIGN+=(--timestamp)
codesign "${SIGN[@]}" "$APP"
codesign --verify --strict "$APP"

VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
ZIP="$OUT/Softshot-$VERSION.zip"
mkdir -p "$OUT"; rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
if [ -z "$DRY" ]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
    # 인터넷 없이도 열리게 공증 결과를 앱에 붙이고 다시 압축한다. 공증이 거절됐으면 여기서 멈춘다.
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
    rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
fi
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
sed -e "s/@VERSION@/$VERSION/" -e "s/@SHA256@/$SHA/" Release/softshot.rb.in > "$OUT/softshot.rb"
echo "완료${DRY:+ (시험용, 배포하지 마세요)}: $PWD/$ZIP"
