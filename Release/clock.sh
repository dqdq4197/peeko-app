#!/bin/bash
# 앱이 컴퓨터의 시계나 '동작 줄이기' 설정을 직접 읽는 곳을 찾는다. 있으면 느리거나 설정이 다른 Mac에서 점검이 달라진다.
# 화면의 시간은 Moment, 설정은 Motion.still과 @Still로 본다. 실제 장치와 파일을 기다리는 파일만 예외다.
cd "$(dirname "$0")/.." || exit 1
real='Moment|Recorder|MovieWriter|PointerTrack|FaceCam|PanelRoom|MenuIcon|RawSlim|MovieExport|Take|Deck|Exporter|LaneShelf|MovieEditor|Countdown'
found=$(grep -rnE 'DispatchQueue\.main\.asyncAfter|CACurrentMediaTime\(\)|Task\.sleep|accessibilityDisplayShouldReduceMotion|accessibilityReduceMotion' Sources/Peeko --include='*.swift' \
  | grep -vE "/(Tests|Tools)/|/($real)\.swift:" | grep -vE 'Pointer\.swift:[0-9]+:.*beginTime|ScrollCapture\.swift:[0-9]+:.*shown')
[ -z "$found" ] && { echo "시계와 설정을 직접 읽는 곳 없음"; exit 0; }
echo "Moment나 Motion으로 바꿔야 하는 곳:"; echo "$found"; exit 1
