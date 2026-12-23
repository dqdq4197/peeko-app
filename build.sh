#!/bin/bash
# Peeko.app을 만든다. 결과: build/Peeko.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release "$@"
BIN=$(swift build -c release "$@" --show-bin-path)
APP=build/Peeko.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BIN/Peeko" "$APP/Contents/MacOS/Peeko"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.dqdq4197.peeko</string>
<key>CFBundleName</key><string>Peeko</string>
<key>CFBundleExecutable</key><string>Peeko</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.10.0</string>
<key>CFBundleVersion</key><string>13</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>녹화에 마이크 소리를 넣을 때만 사용합니다.</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>io.github.dqdq4197.peeko</string>
<key>CFBundleURLSchemes</key><array><string>peeko</string></array>
</dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>io.github.dqdq4197.peeko.project</string>
<key>UTTypeDescription</key><string>Peeko 프로젝트</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>peeko</string><string>softshot</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Peeko 프로젝트</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSItemContentTypes</key><array><string>io.github.dqdq4197.peeko.project</string></array>
</dict></array>
</dict></plist>
P
# 유효한 Apple Development 인증서가 있으면 그것으로 서명해 다시 빌드해도 화면 기록 권한이 유지되게 한다.
# 다른 인증서는 SIGN_ID로 지정한다. 인증서가 없으면 임시 서명하며, 이때는 빌드마다 권한을 다시 켜야 한다.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/"Apple Development/{print $2; exit}')}"
codesign --force --sign "${SIGN_ID:--}" "$APP"
echo "완료: $PWD/$APP"
