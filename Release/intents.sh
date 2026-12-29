#!/bin/bash
# 단축어 앱이 읽을 동작 목록을 앱에 넣는다. Xcode 프로젝트라면 Xcode가 하는 일이다.
#   Release/intents.sh build/Peeko.app <컴파일러가 적은 값 파일이나 그것이 있는 폴더>
# 값은 빌드할 때 적힌다. 어디에 적히는지는 build.sh에 있다.
# Release/intents.json은 컴파일러가 찾아볼 AppIntents의 형 이름이다(Xcode의 SwiftConstantValues/AppIntents.json에서 가져왔다).
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$1"
if ! xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then echo "Xcode가 없어 단축어 앱의 동작은 넣지 않습니다." >&2; exit 0; fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
find "$2" -name '*.swiftconstvalues' -size +0 > "$TMP/values" 2>/dev/null || true
[ -s "$TMP/values" ] || { echo "단축어 동작 정보가 없습니다. .build를 지우고 다시 빌드하세요." >&2; exit 1; }
find "$PWD/Sources/Peeko" -name '*.swift' -not -path '*/Tests/*' -not -path '*/Tools/*' > "$TMP/sources"
TOOL=$(xcrun --find appintentsmetadataprocessor)
"$TOOL" --output "$TMP" --toolchain-dir "${TOOL%/usr/bin/*}" --module-name PeekoCore --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build/{print $3}')" --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
    --source-file-list "$TMP/sources" --swift-const-vals-list "$TMP/values" --force > "$TMP/log" 2>&1 || { cat "$TMP/log" >&2; exit 1; }
[ -s "$TMP/Metadata.appintents/extract.actionsdata" ] || { cat "$TMP/log" >&2; exit 1; }
rm -rf "$APP/Contents/Resources/Metadata.appintents"
cp -R "$TMP/Metadata.appintents" "$APP/Contents/Resources/"
