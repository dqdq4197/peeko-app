# 앱 안 업데이트 켜기

지금은 꺼져 있다. `Release/update.pub`(공개 키)이 생기면 그때부터 만드는 앱에 메뉴와 설정이 나오고, 배포할 때 업데이트 목록(`appcast.xml`)도 함께 올라간다.

처음 한 번만 하면 된다. 비밀 키는 만든 사람만 가지고, 채팅이나 저장소에 넣지 않는다.

1. 키 만들기. 비밀 키는 이 Mac의 키체인에 저장된다.
   `.build/artifacts/sparkle/Sparkle/bin/generate_keys`
2. 공개 키를 저장소에 넣기. 공개해도 되는 값이다.
   `.build/artifacts/sparkle/Sparkle/bin/generate_keys -p > Release/update.pub`
3. 비밀 키를 파일로 꺼내기.
   `.build/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/peeko-update.key`
4. 파일의 내용을 peeko-app의 Settings › Secrets and variables › Actions에 `UPDATE_KEY`라는 이름으로 넣고, 파일은 암호 관리 앱에 보관한 뒤 데스크탑에서 지운다.

**비밀 키를 잃어버리지 않는다.** 배포한 앱은 이 키로 서명한 새 버전만 받는다.

이 기능이 처음 들어간 버전부터 앱 안에서 다음 버전을 받을 수 있다. 그 전 버전은 brew나 zip으로 한 번 올려야 한다.
brew 설정에는 아직 `auto_updates`를 넣지 않는다. 넣으면 이름 없이 `brew upgrade`만 하는 사람의 옛 버전이 올라가지 않을 수 있다.
