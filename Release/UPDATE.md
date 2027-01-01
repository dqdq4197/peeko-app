# 앱 안 업데이트

켜져 있다. `Release/update.pub`(공개 키)이 있는 동안 만드는 앱에는 메뉴와 설정이 나오고, 배포할 때 업데이트 목록(`appcast.xml`)도 함께 올라간다.

키는 2026-12-27에 만들었다. **다시 만들지 않는다.** 비밀 키는 만든 사람의 키체인과 peeko-app의 Actions 비밀 값 `UPDATE_KEY`에 있고, 채팅이나 저장소에 넣지 않는다. 다시 꺼내야 하면 이렇게 하고, 쓴 뒤에는 파일을 지운다.

`.build/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/peeko-update.key`

업데이트 창의 바뀐 내용은 `CHANGELOG.md`와 `CHANGELOG.en.md`의 그 버전 부분이다. 앱이 보여 주는 말에 맞는 것이 나온다. `### 새로워진 것`, `### 고친 것`(영어는 `### New`, `### Fixed`)으로 나누고 `- **제목.** 설명`으로 적으면 `UpdateNote.swift`가 모양을 입힌다.

**비밀 키를 잃어버리지 않는다.** 배포한 앱은 이 키로 서명한 새 버전만 받는다.

이 기능이 처음 들어간 버전부터 앱 안에서 다음 버전을 받을 수 있다. 그 전 버전은 brew나 zip으로 한 번 올려야 한다.
brew 설정에는 아직 `auto_updates`를 넣지 않는다. 넣으면 이름 없이 `brew upgrade`만 하는 사람의 옛 버전이 올라가지 않을 수 있다.
