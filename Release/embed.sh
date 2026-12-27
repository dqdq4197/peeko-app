#!/bin/bash
# 앱 안에서 업데이트하는 Sparkle을 앱에 넣고 서명한다. build.sh와 release.sh가 부른다. 앱 자체의 서명은 이 다음에 한다.
#   Release/embed.sh <앱> <빌드 폴더> <서명> [codesign 옵션…]
# 공개 키(Release/update.pub)가 있으면 앱에 적는다. 없으면 업데이트 기능이 꺼진 앱이 된다.
set -euo pipefail
APP="${1:?앱}" BIN="${2:?빌드 폴더}" ID="${3:?서명}"; shift 3
HERE="$(cd "$(dirname "$0")" && pwd)" F="$APP/Contents/Frameworks/Sparkle.framework"
if [ ! -d "$F" ]; then
    mkdir -p "$APP/Contents/Frameworks"
    ditto "$BIN/Sparkle.framework" "$F"
    cp "$HERE/Sparkle-LICENSE.txt" "$APP/Contents/Resources/"
    # sandbox를 쓰지 않는 앱에는 필요 없는 도우미와, 개발할 때만 쓰는 파일은 뺀다.
    rm -rf "$F/XPCServices" "$F/Versions/B/XPCServices"
    for d in Headers PrivateHeaders Modules; do rm -rf "${F:?}/$d" "$F/Versions/B/$d"; done
fi
KEY="${UPDATE_PUB:-$HERE/update.pub}"
if [ -s "$KEY" ]; then
    P="$APP/Contents/Info.plist"
    plutil -replace SUPublicEDKey -string "$(tr -d '[:space:]' < "$KEY")" "$P"
    plutil -replace SUFeedURL -string "${UPDATE_FEED:-https://github.com/dqdq4197/peeko/releases/latest/download/appcast.xml}" "$P"
fi
# 안쪽부터 서명한다.
for x in Versions/B/Autoupdate Versions/B/Updater.app ""; do codesign --force "$@" --sign "$ID" "$F${x:+/$x}"; done
