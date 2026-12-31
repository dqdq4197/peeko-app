#!/bin/bash
# Peeko.app을 만든다. 결과: build/Peeko.app
set -euo pipefail
cd "$(dirname "$0")"
unset PEEKO_TOOLS   # 촬영과 시험 도구는 사용자가 받는 앱에 넣지 않는다.
# 칩을 하나만 빌드할 때는 단축어 동작 정보를 적을 곳을 알려 준다. 둘이면 Xcode의 빌드 방식이 .build/apple에 적는다.
# 화면의 문구를 적을 곳도 이때만 알려 준다. 문구는 칩과 상관없으므로 하나만 빌드할 때 보면 된다.
case "$*" in *--arch*--arch*) unset PEEKO_INTENTS PEEKO_WORDS;; *) export PEEKO_INTENTS="$PWD/.build/intents.swiftconstvalues" PEEKO_WORDS="$PWD/.build/words"; mkdir -p "$PEEKO_WORDS";; esac
swift build -c release "$@"
[ -z "${PEEKO_WORDS:-}" ] || Release/words.py
BIN=$(swift build -c release "$@" --show-bin-path)
APP=build/Peeko.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BIN/Peeko" "$APP/Contents/MacOS/Peeko"
# 번역을 넣는 도구는 Xcode에만 있다. 없으면 한국어로만 보이는 앱이 된다.
if xcrun --find xcstringstool >/dev/null 2>&1; then xcrun xcstringstool compile Words/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
else echo "Xcode가 없어 번역은 넣지 않습니다." >&2; fi
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.dqdq4197.peeko</string>
<key>CFBundleName</key><string>Peeko</string>
<key>CFBundleDevelopmentRegion</key><string>ko</string>
<key>CFBundleLocalizations</key><array><string>ko</string></array>
<key>CFBundleExecutable</key><string>Peeko</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.30.0</string>
<key>CFBundleVersion</key><string>37</string>
<key>LSRequiresNativeExecution</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>녹화에 마이크 소리를 넣거나 영상에 목소리를 입힐 때만 사용합니다.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>영상 속 말소리로 자막을 만들 때만 사용합니다. 소리는 이 Mac 밖으로 나가지 않습니다.</string>
<key>NSCameraUsageDescription</key><string>녹화에 내 모습을 함께 담을 때만 사용합니다.</string>
<key>NSCameraUseContinuityCameraDeviceType</key><true/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>io.github.dqdq4197.peeko</string>
<key>CFBundleURLSchemes</key><array><string>peeko</string></array>
</dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>io.github.dqdq4197.peeko.project</string>
<key>UTTypeDescription</key><string>Peeko 프로젝트</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>peeko</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Peeko 프로젝트</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSItemContentTypes</key><array><string>io.github.dqdq4197.peeko.project</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>이미지</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.png</string><string>public.jpeg</string><string>public.heic</string><string>public.heif</string><string>public.tiff</string><string>public.avif</string><string>org.webmproject.webp</string><string>com.microsoft.bmp</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>동영상</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>com.apple.quicktime-movie</string><string>public.mpeg-4</string><string>com.apple.m4v-video</string></array>
</dict></array>
</dict></plist>
P
# LSRequiresNativeExecution: Apple Silicon에서 Rosetta로 열지 못하게 한다. Rosetta에서는 macOS의 소리 기능이 메모리를 돌려주다가 앱이 꺼질 수 있다(Release/rosetta.c). 인텔 Mac은 그대로다.
# 인증서로 서명해 다시 빌드해도 화면 기록 권한이 유지되게 한다. 배포한 Peeko와 같은 Developer ID가 있으면 그것을 먼저 써서
# 설치된 앱과 권한을 함께 쓴다. 서명이 다르면 macOS가 다른 앱으로 보아, 번갈아 켤 때마다 권한이 풀린다.
# 다른 인증서는 SIGN_ID로 지정한다. 인증서가 없으면 임시 서명하며, 이때는 빌드마다 권한을 다시 켜야 한다.
IDS=$(security find-identity -v -p codesigning)
SIGN_ID="${SIGN_ID:-$(awk '/"Developer ID Application/{print $2; exit}' <<< "$IDS")}"
SIGN_ID="${SIGN_ID:-$(awk '/"Apple Development/{print $2; exit}' <<< "$IDS")}"
Release/intents.sh "$APP" "${PEEKO_INTENTS:-$PWD/.build/apple/Intermediates.noindex/Peeko.build/Release/PeekoCore_Module.build/Objects-normal/arm64}"
Release/embed.sh "$APP" "$BIN" "${SIGN_ID:--}" --timestamp=none
codesign --force --timestamp=none --sign "${SIGN_ID:--}" "$APP"
echo "완료: $PWD/$APP"
