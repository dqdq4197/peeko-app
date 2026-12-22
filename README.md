# Softshot

macOS 14 이상에서 동작하는 메뉴 막대 화면 캡처 앱입니다. 네트워크를 쓰지 않습니다.

## Homebrew로 설치

macOS 14 이상과 Xcode 또는 Command Line Tools가 필요합니다. 설치하는 Mac에서 소스를 직접 빌드합니다.

```bash
brew tap dqdq4197/softshot https://github.com/dqdq4197/softshot
brew install dqdq4197/softshot/softshot
softshot
```

`softshot`은 앱을 여는 명령입니다. 임시 서명으로 빌드되므로 업데이트한 뒤에는 화면 기록 권한을 다시 켜야 할 수 있습니다.

## 직접 빌드

```bash
./build.sh
```

`build/Softshot.app`이 만들어집니다. 처음 캡처할 때 화면 기록 권한을 켜고 앱을 다시 실행하세요.
유효한 Apple Development 인증서가 있으면 자동으로 그것으로 서명하므로 다시 빌드해도 권한이 유지됩니다. 인증서가 없으면 임시 서명하며, 빌드할 때마다 권한을 다시 켜야 합니다. 다른 인증서는 `SIGN_ID="..." ./build.sh`로 지정하세요.

| 단축키 | 기능 | URL |
|---|---|---|
| ⌃⇧4 | 영역 캡처 | `softshot://capture-area` |
| ⌃⇧1 | 영역 조절해서 캡처(비율, 타이머, 녹화·스크롤·텍스트 선택) | `softshot://capture-adjust` |
| ⌃⇧8 | 이전 영역 다시 캡처 | `softshot://capture-previous-area` |
| ⌃⇧7 | 창 캡처 | `softshot://capture-window` |
| ⌃⇧3 | 전체 화면 캡처 | `softshot://capture-fullscreen` |
| ⌃⇧6 | 스크롤 캡처 | `softshot://scrolling-capture` |
| ⌃⇧2 | 텍스트/QR 복사 | `softshot://capture-text` |
| ⌃⇧5 | 영역 녹화 시작/중지 | `softshot://record-area` |
| 없음 | 전체 화면 녹화 | `softshot://record-screen` |
| ⌃⇧9 | 데스크탑 아이콘 숨기기 | `softshot://toggle-desktop-icons` |
| ⌃⇧0 | 마지막 카드 다시 보기 | `softshot://restore-last-capture` |
| 없음 | 캡처 기록 보기 | `softshot://open-history` |

단축키는 메뉴의 **설정… > 단축키**에서 바꾸거나 없앨 수 있습니다. 위 표는 기본값입니다.

## 영역 선택

- 드래그하는 동안 Space를 누르면 위치를 옮기고, Shift를 누르면 정사각형이 됩니다.
- 조절 모드(⌃⇧1)에서는 손잡이로 크기를, 안쪽을 끌어 위치를 바꿉니다. 화살표 키는 1pt, Shift를 더하면 10pt씩 옮기고, ⌥를 더하면 크기를 바꿉니다. Return이나 더블클릭으로 캡처합니다.
- 타이머는 숫자를 클릭하거나 ⌃⇧1을 다시 누르면 취소됩니다.

## 캡처 카드

캡처하면 화면 왼쪽 아래에 카드가 쌓입니다.

| 동작 | 결과 |
|---|---|
| 더블클릭 | 편집(GIF는 열기) |
| 마우스 올리기 | 닫기, 고정, 편집, 복사, 저장, 텍스트 복사 버튼 |
| 다른 앱으로 끌기 | 파일 전달 후 카드 닫기(⌥를 누르고 놓으면 유지) |
| 두 손가락이나 마우스로 왼쪽 밀기 | 카드 닫기(짧게 튕겨도 됨) |
| 두 손가락으로 아래로 밀기 | 카드 잠시 숨기기 |
| 오른쪽 클릭 | 전체 메뉴 |
| 카드를 클릭한 뒤 Space / Return / Esc | 크게 보기 / 편집 / 닫기 |
| 카드를 클릭한 뒤 ⌘C / ⌘S / ⌘E / ⌘W | 복사 / 저장 / 편집 / 닫기 |

카드 크기와 자동 닫기 시간은 **설정… > 카드**에서 바꿉니다.

### 녹화

- 영역 녹화는 영역을 고르면 아래에 막대가 나옵니다. 크기, 비율, 마이크, 컴퓨터 소리, 클릭 강조, 키 표시를 정하고 Return으로 동영상을, ⌥Return으로 GIF를 녹화합니다. 다음에는 마지막에 녹화한 영역이 미리 놓입니다.
- 카운트다운 중에 Esc를 누르면 어느 앱에 있든 녹화를 시작하지 않고 영역을 고르는 화면으로 돌아갑니다. 한 번 더 누르면 끝납니다.
- 예전처럼 영역을 놓자마자 시작하려면 **설정… > 녹화**에서 '영역을 고른 뒤 설정 막대 보이기'를 끄세요.
- **설정… > 녹화**에서 카운트다운, 영역 밖 어둡게, 클릭 강조, 누른 키 표시를 정합니다. 카운트다운 중에 숫자를 누르거나 녹화 단축키를 다시 누르면 취소됩니다.
- 누른 키 표시는 기본으로 꺼져 있고 손쉬운 사용 권한이 필요합니다. '모든 키'는 입력한 글자가 영상에 그대로 남습니다.
- 녹화 중에 다시 녹화하거나 버리면 그때까지의 영상은 휴지통으로 갑니다.
- 실제 녹화 점검: `open build/Softshot.app --args --record-test <폴더>`

### 동영상 편집

- 녹화 카드나 캡처 기록의 동영상을 더블클릭하면 열립니다. 파란 손잡이를 끌거나 `[`, `]`를 눌러 남길 구간을 정합니다.
- '작게'는 긴 변 1920, '아주 작게'는 1280까지 줄이고 초당 30프레임으로 맞춥니다. 소리를 빼거나 구간을 GIF로 만들 수도 있습니다.
- 원본은 그대로 두고 새 파일을 만듭니다.

### 편집기

- 선택 도구로 표시를 고르면 옮기고, 손잡이로 크기를 바꾸고, 색과 굵기를 다시 정할 수 있습니다. 텍스트는 더블클릭해서 고칩니다.
- 옮기거나 그릴 때 다른 표시와 이미지의 가장자리, 가운데에 붙습니다. ⌘를 누르고 있으면 붙지 않습니다.
- Shift는 선을 45도 단위로, 상자를 정사각형으로 맞춥니다. 화살표 키는 1포인트, Shift와 함께 누르면 10포인트씩 옮깁니다.
- 편집해서 저장한 이미지를 캡처 기록이나 카드에서 다시 열면 표시를 이어서 고칠 수 있습니다. ⌘⇧S로 `.softshot` 프로젝트 파일을 따로 저장할 수도 있습니다.
- 프로젝트 파일과 `~/Library/Application Support/Softshot/projects`에는 모자이크로 가리기 전의 원본이 들어 있습니다. 다른 사람에게는 PNG를 보내세요.

캡처 결과는 `~/Library/Application Support/Softshot/media`에 저장됩니다.

화면 권한 없이 핵심 로직 점검:

```bash
./build/Softshot.app/Contents/MacOS/Softshot --self-test
```

아이콘을 고치려면 `Icon/make-icon.swift`를 수정한 뒤:

```bash
swift Icon/make-icon.swift /tmp/Softshot.iconset && iconutil -c icns /tmp/Softshot.iconset -o Icon/AppIcon.icns
```
