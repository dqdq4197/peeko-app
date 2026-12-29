#!/bin/bash
# 앱이 컴퓨터의 시계나 '동작 줄이기' 설정을 직접 읽는 곳을 찾는다. 있으면 느리거나 설정이 다른 Mac에서 점검이 달라진다.
# 화면의 시간은 Moment, 설정은 Motion.still과 @Still로 본다. 실제 장치와 파일을 기다리는 파일만 예외다.
cd "$(dirname "$0")/.." || exit 1
# 스크립트에서 변수 뒤에 한글을 바로 붙이면, 언어 설정에 따라 한글까지 이름으로 읽어 멈춘다. 드물게 도는 공개 단계에서 처음 드러나지 않게 여기서 본다.
glued=$(LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^[:print:][:space:]]' build.sh Release/*.sh .github/workflows/*.yml)
[ -z "$glued" ] || { echo "변수 이름을 중괄호로 감싸야 하는 곳:"; echo "$glued"; exit 1; }
real='Moment|Recorder|WindowRig|MovieWriter|PointerTrack|FaceCam|PanelRoom|MenuIcon|RawSlim|MovieExport|Take|Deck|Exporter|LaneShelf|MovieEditor|Countdown'
found=$(grep -rnE 'DispatchQueue\.main\.asyncAfter|CACurrentMediaTime\(\)|Task\.sleep|accessibilityDisplayShouldReduceMotion|accessibilityReduceMotion' Sources/Peeko --include='*.swift' \
  | grep -vE "/(Tests|Tools)/|/($real)\.swift:" | grep -vE 'Pointer\.swift:[0-9]+:.*beginTime|ScrollCapture\.swift:[0-9]+:.*shown')
# 영상과 소리를 읽는 규칙은 Tape 한 곳에 있다. 따로 읽으면 스레드를 붙잡거나 이은 곳에서 멈출 수 있다.
reads=$(grep -rnE 'AVAssetReader\(|copyNextSampleBuffer' Sources/Peeko --include='*.swift' | grep -vE '/(Tests|Tools)/|/Tape\.swift:')
[ -z "$reads" ] || { echo "Tape로 읽어야 하는 곳:"; echo "$reads"; exit 1; }
# 휴지통은 Trash 한 곳에서만 쓴다. 따로 쓰면 점검이 사용자의 휴지통에 시험 파일을 넣는다.
bins=$(grep -rnE 'trashItem\(|\.recycle\(' Sources/Peeko --include='*.swift' | grep -vE '/Trash\.swift:')
[ -z "$bins" ] || { echo "Trash로 옮겨야 하는 곳:"; echo "$bins"; exit 1; }
[ -z "$found" ] && { echo "시계와 설정을 직접 읽는 곳 없음"; exit 0; }
echo "Moment나 Motion으로 바꿔야 하는 곳:"; echo "$found"; exit 1
