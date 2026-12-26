#!/bin/bash
# 다른 Mac에 배포할 앱을 만든다: 빌드 → Developer ID 서명 → Apple 공증 → 압축.
# 결과: build/release/Peeko-<버전>.zip. 아무것도 올리지 않는다. 올리는 것은 publish.sh가 한다.
#
#   Release/release.sh             배포본 만들기
#   Release/release.sh --dry-run   임시 서명으로 만들고 공증은 건너뛰기
#
# 공증 로그인은 둘 중 하나:
#   이 Mac에서   xcrun notarytool store-credentials peeko 를 처음 한 번
#   GitHub에서   NOTARY_KEY(.p8 파일 경로), NOTARY_KEY_ID, NOTARY_ISSUER
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=; [ "${1:-}" = --dry-run ] && DRY=1
NOTARY=(--keychain-profile "${NOTARY_PROFILE:-peeko}")
[ -z "${NOTARY_KEY:-}" ] || NOTARY=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
APP=build/Peeko.app OUT=build/release

ID=-
if [ -z "$DRY" ]; then
    ID=$(security find-identity -v -p codesigning | awk '/"Developer ID Application/{print $2; exit}')
    [ -n "$ID" ] || { echo "Developer ID Application 인증서가 없습니다." >&2; exit 1; }
    # 오래 걸리는 빌드 전에 공증 로그인부터 확인한다.
    xcrun notarytool history "${NOTARY[@]}" >/dev/null || { echo "공증 로그인이 안 됩니다. 이 파일 위쪽의 설명을 보세요." >&2; exit 1; }
fi

SIGN_ID=- ./build.sh --arch arm64 --arch x86_64
# 촬영과 시험 도구는 PEEKO_TOOLS=1로 빌드할 때만 들어가야 한다.
if LC_ALL=C grep -qaE 'ShowFilm|runLiveTests' "$APP/Contents/MacOS/Peeko"; then echo "개발용 도구가 앱에 들어 있습니다." >&2; exit 1; fi
# 함수 이름표는 떼어 따로 두고 작은 파일을 보낸다. 앱이 꺼진 기록을 읽을 때 atos에 이 파일을 준다.
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
mkdir -p "$OUT"; rm -f "$OUT"/symbols-*.zip
ditto -c -k "$APP/Contents/MacOS/Peeko" "$OUT/symbols-$VERSION.zip"
strip -x "$APP/Contents/MacOS/Peeko" 2>/dev/null
SIGN=(--force --options runtime --entitlements Release/Peeko.entitlements --sign "$ID")
[ -n "$DRY" ] || SIGN+=(--timestamp)
codesign "${SIGN[@]}" "$APP"
codesign --verify --strict "$APP"

ZIP="$OUT/Peeko-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
if [ -z "$DRY" ]; then
    xcrun notarytool submit "$ZIP" "${NOTARY[@]}" --wait
    # 인터넷 없이도 열리게 공증 결과를 앱에 붙이고 다시 압축한다. 공증이 거절됐으면 여기서 멈춘다.
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
    rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
fi
echo "완료${DRY:+ (시험용, 배포하지 마세요)}: $PWD/$ZIP"
