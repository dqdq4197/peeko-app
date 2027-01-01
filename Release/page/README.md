<p align="center"><img src="images/icon.png" width="128" alt="Peeko 아이콘"></p>

<h1 align="center">Peeko</h1>

<p align="center">Mac 메뉴 막대에서 화면을 찍고, 녹화하고, 바로 다듬는 앱입니다.<br>찍은 것은 이 Mac이나 직접 고른 폴더에만 남습니다. Peeko가 어디로 보내지 않습니다.</p>

<p align="center"><a href="https://github.com/dqdq4197/peeko/releases/latest">내려받기</a> · <a href="GUIDE.md">사용 설명서</a> · <a href="CHANGELOG.md">변경 내용</a> · <a href="https://github.com/dqdq4197/peeko/issues/new/choose">의견 보내기</a> · <a href="README.en.md">English</a></p>

![캡처를 편집기에서 다듬는 모습](images/editor.png)

## 할 수 있는 일

- **찍기.** 영역, 창, 전체 화면을 찍습니다. 긴 화면은 스크롤하며 한 장으로 담고, 화면 속 글자와 QR은 바로 복사합니다.
- **다듬기.** 화살표, 번호, 돋보기, 모자이크를 넣고 배경을 입힙니다. 사진의 색을 보정하고 기울기를 바로잡습니다. 이미지 속 글자를 클릭해 고치고, 개인정보를 찾아 가릴 수 있습니다.
- **녹화하기.** 녹화한 뒤에 줌을 넣고, 포인터를 키우거나 부드럽게 다듬고, 멈춘 곳을 빨리 감고, 여러 영상을 이어 붙입니다. 내 모습과 목소리, 설명 글, 음악을 더하고, 말소리로 자막을 만듭니다. 동영상과 GIF로 저장합니다.
- **꺼내 쓰기.** 찍은 것을 카드에서 바로 끌어다 놓고, 화면에 고정하고, 캡처 기록에서 글자로 찾습니다. 원하는 폴더에 바로 생기게 하고, 오래된 것은 알아서 정리하게 할 수 있습니다.
- **이어서 고치기.** 이름을 바꾸거나 옮긴 캡처와 녹화도 하던 데서 이어 고칩니다. '이어서 편집할 파일'로 보내면 다른 Mac의 Peeko에서도 이어집니다.
- **AI 에이전트에게 맡기기.** Claude Code 같은 에이전트에게 말로 캡처, 녹화, 편집을 시킵니다. 처음에는 꺼져 있고, 켜면 에이전트가 본 화면이 그 AI 서비스로 전해집니다.

![녹화한 영상에서 멈춘 곳을 빨리 감는 모습](images/movie.png)

## 설치

macOS 14 이상이 필요합니다. Apple 공증을 받은 앱입니다.

```bash
brew install --cask dqdq4197/tap/peeko
```

`untrusted` 오류가 나면 `brew trust --cask dqdq4197/tap/peeko`를 한 번 실행한 뒤 다시 설치하세요. 공식 저장소가 아닌 곳의 앱을 허용하는 명령입니다.

Homebrew를 쓰지 않는다면 [최신 릴리즈](https://github.com/dqdq4197/peeko/releases/latest)에서 zip을 받아 압축을 풀고, Peeko를 응용 프로그램 폴더로 옮기세요. 처음 열면 화면 기록 권한을 안내합니다.

### 업데이트

0.24.0부터는 앱 안에서 합니다. 새 버전이 나오면 메뉴 막대 아이콘에 점이 붙고, 메뉴에서 고르면 바뀐 내용을 보고 설치할 수 있습니다.

0.23.0 이하에서는 한 번만 이렇게 올려 주세요. zip으로 받았다면 최신 zip을 받아 바꿔 넣으면 됩니다.

```bash
brew update && brew upgrade --cask peeko
```

### 예전에 `brew install dqdq4197/peeko/peeko`로 설치했다면

설치하는 Mac에서 직접 빌드하던 방식으로, 0.16.0이 마지막입니다. Peeko를 종료하고 한 번만 갈아타면 됩니다. 캡처 기록과 설정은 그대로 남습니다.

```bash
brew uninstall --formula peeko
brew install --cask dqdq4197/tap/peeko
```

앱 서명이 바뀌어 화면 기록 권한은 한 번 더 켜야 합니다. Peeko가 알아차려 안내하면 **다시 허용…**을 누르세요.

## 의견 보내기

안 되는 것이나 있으면 좋겠다 싶은 것을 [이슈](https://github.com/dqdq4197/peeko/issues/new/choose)로 남겨 주세요. 이슈는 누구나 볼 수 있으니, 화면을 붙일 때는 개인정보가 없는지 먼저 확인해 주세요.
