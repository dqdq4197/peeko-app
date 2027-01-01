#!/bin/bash
# 앱 안 업데이트가 읽는 목록(appcast.xml)을 만든다. zip을 우리 키로 서명해 적으므로, 다른 사람이 바꾼 파일은 설치되지 않는다.
#   Release/appcast.sh <버전> <zip> <결과 파일>
# 비밀 키는 UPDATE_KEY(파일 경로)로 준다. 앱에 든 공개 키와 짝이 맞는지도 여기서 본다.
set -euo pipefail
V="${1:?버전}" ZIP="${2:?zip}" OUT="${3:?결과 파일}"
cd "$(dirname "$0")/.."
TOOL="${SIGN_UPDATE:-.build/artifacts/sparkle/Sparkle/bin/sign_update}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ditto -x -k "$ZIP" "$TMP"
P="$TMP/Peeko.app/Contents/Info.plist"
get() { plutil -extract "$1" raw "$P"; }
[ "$(get CFBundleShortVersionString)" = "$V" ] || { echo "zip의 버전이 다릅니다: $(get CFBundleShortVersionString)" >&2; exit 1; }
SIG=$("$TOOL" -p --ed-key-file "${UPDATE_KEY:?비밀 키 파일}" "$ZIP")
xcrun swift - "$(get SUPublicEDKey)" "$SIG" "$ZIP" <<'S' || { echo "앱에 든 공개 키와 서명에 쓴 비밀 키가 짝이 아닙니다." >&2; exit 1; }
import CryptoKit
import Foundation
let a = CommandLine.arguments, d = { (s: String) in Data(base64Encoded: s) ?? Data() }
let ok = (try? Curve25519.Signing.PublicKey(rawRepresentation: d(a[1])))?.isValidSignature(d(a[2]), for: try! Data(contentsOf: URL(fileURLWithPath: a[3]))) ?? false
exit(ok ? 0 : 1)
S
# 업데이트 창에는 변경 내용의 그 버전 부분을 보여 준다. 말마다 하나씩 적으면 Sparkle이 앱이 보여 주는 말로 고른다.
note() {
    local n; n=$(awk -v h="## $V (" 'index($0, h) == 1 { on = 1; next } on && /^## / { exit } on' "$2")
    [ -n "$n" ] || { echo "$2에 $V 항목이 없습니다." >&2; return 1; }
    echo "<description xml:lang=\"$1\" sparkle:format=\"markdown\"><![CDATA[${n//]]>/]] >}]]></description>"
}
KO=$(note ko CHANGELOG.md); EN=$(note en CHANGELOG.en.md)
URL="${UPDATE_URL:-https://github.com/dqdq4197/peeko/releases/download/v$V/$(basename "$ZIP")}"
cat > "$OUT" <<X
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Peeko</title>
<item>
<title>$V</title>
<pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
<sparkle:version>$(get CFBundleVersion)</sparkle:version>
<sparkle:shortVersionString>$V</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>$(get LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
$EN
$KO
<enclosure url="$URL" sparkle:edSignature="$SIG" length="$(stat -f %z "$ZIP")" type="application/octet-stream"/>
</item>
</channel>
</rss>
X
xmllint --noout "$OUT"
