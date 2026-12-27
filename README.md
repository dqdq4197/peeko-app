# Peeko 소스

macOS 14 이상에서 동작하는 메뉴 막대 화면 캡처 앱 Peeko의 소스입니다. 네트워크를 쓰지 않습니다.

내려받기, 사용 설명서, 릴리즈, 이슈는 [dqdq4197/peeko](https://github.com/dqdq4197/peeko)에 있습니다. 그 저장소의 글은 이 저장소의 `Release/page`와 `CHANGELOG.md`에서 고치면 배포할 때 함께 올라갑니다. 사용 설명서는 [Release/page/GUIDE.md](Release/page/GUIDE.md)입니다.

## 직접 빌드

```bash
./build.sh
```

`build/Peeko.app`이 만들어집니다. 처음 캡처할 때 화면 기록 권한을 켜고 앱을 다시 실행하세요.
Developer ID나 Apple Development 인증서가 있으면 자동으로 그것으로 서명하므로 다시 빌드해도 권한이 유지됩니다. 인증서가 없으면 임시 서명하며, 빌드할 때마다 권한을 다시 켜야 합니다. 다른 인증서는 `SIGN_ID="..." ./build.sh`로 지정하세요.

## 배포

1. `build.sh`의 버전, `CHANGELOG.md`, `Release/notes/<버전>.md`를 고쳐 커밋하고 `main`에 푸시합니다. '점검'이 저절로 돕니다.
2. Actions의 '배포'에서 버전을 비우고 Run workflow를 누릅니다. 사용자가 받을 파일을 만들어 서명하고 공증한 뒤 점검합니다. 공개되는 것은 없습니다.
3. 둘 다 통과하면 그 커밋에 `v<버전>` 태그를 달아 푸시하고, '배포'에 버전을 넣어 다시 실행합니다. 배포 준비에서 점검한 파일을 그대로 `dqdq4197/peeko`에 올리고 `dqdq4197/homebrew-tap`의 설치 정보를 고칩니다.

## 라이선스

[MIT](LICENSE)
