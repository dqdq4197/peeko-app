# Peeko 소스

macOS 14 이상에서 동작하는 메뉴 막대 화면 캡처 앱 Peeko의 소스입니다. 네트워크를 쓰지 않습니다.

내려받기, 사용 설명서, 릴리즈, 이슈는 [dqdq4197/peeko](https://github.com/dqdq4197/peeko)에 있습니다. 그 저장소의 글은 이 저장소의 `Release/page`와 `CHANGELOG.md`, `CHANGELOG.en.md`에서 고치면 배포할 때 함께 올라갑니다. 사용 설명서는 [Release/page/GUIDE.md](Release/page/GUIDE.md)입니다.

## 직접 빌드

```bash
./build.sh
```

`build/Peeko.app`이 만들어집니다. 처음 캡처할 때 화면 기록 권한을 켜고 앱을 다시 실행하세요.
Developer ID나 Apple Development 인증서가 있으면 자동으로 그것으로 서명하므로 다시 빌드해도 권한이 유지됩니다. 인증서가 없으면 임시 서명하며, 빌드할 때마다 권한을 다시 켜야 합니다. 다른 인증서는 `SIGN_ID="..." ./build.sh`로 지정하세요.

## 문구와 번역

화면의 문구는 코드에 한국어로 적고, 영어는 `Words/Localizable.xcstrings`에 적습니다. 문구를 더하거나 바꾸면 빌드가 빠진 것을 알려 줍니다. `Release/words.py --update`로 목록을 맞춘 뒤 영어를 채우세요. 설명서와 변경 내용도 한국어와 영어(`.en.md`)를 함께 고칩니다.

영어로 보려면 `open build/Peeko.app --args -AppleLanguages "(en)"`로 켭니다.

## 배포

1. `build.sh`의 버전, `CHANGELOG.md`와 `CHANGELOG.en.md`, `Release/notes/<버전>.md`를 고쳐 커밋하고 `main`에 푸시합니다. '점검'이 저절로 돕니다.
2. Actions의 '배포'에서 버전을 비우고 Run workflow를 누릅니다. 사용자가 받을 파일을 만들어 서명하고 공증한 뒤 점검합니다. 공개되는 것은 없습니다.
3. 둘 다 통과하면 그 커밋에 `v<버전>` 태그를 달아 푸시하고, '배포'에 버전을 넣어 다시 실행합니다. 배포 준비에서 점검한 파일을 그대로 `dqdq4197/peeko`에 올리고 `dqdq4197/homebrew-tap`의 설치 정보를 고칩니다.

## 라이선스

[MIT](LICENSE)
