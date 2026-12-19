# 관리 메모

앱을 고치고 배포하는 사람을 위한 메모입니다. 사용 안내는 [README.ko.md](../README.ko.md)를 보세요.

## 후원과 구매 링크

`Resources/links.json`에 주소를 넣으면 리포트에 나온다. 비워 둔 항목은 보이지 않는다. https 주소만 쓴다.

- `donate.url`: 리포트 맨 아래와 바닥글의 후원 버튼. 글자는 `label`(한국어), `labelEn`(영어)
- `shop.air`, `shop.pro`, `shop.proChip`: 추천 결과가 팬 없는 Air, 팬 있는 Pro, 상위 칩 Pro일 때 보여 줄 화면 크기별 구매 링크. `proChip`을 비우면 `pro`를 쓴다. 쿠팡은 국내용이라 영어 화면에서는 나오지 않는다.
- `shop.disclosure`는 쿠팡 파트너스 고지 문구라 지우면 안 된다.

## 언어

기본은 영어. 처음 동의 창과 메뉴의 Language / 언어에서 고르고, 앱 설정 `lang`에 저장한다. 시험할 때는 `MACFIT_LANG=en` 또는 `ko`로 바꿀 수 있다. 기록 속 묶음 이름(macOS 시스템 등)은 한국어로 저장하고 화면에서만 번역한다.

## 시험

- 앱 화면은 반드시 `open`으로 실행한다. 터미널에서 실행 파일을 직접 켜면 macOS가 메뉴 막대 아이콘을 그 터미널 앱의 것으로 묶고, 터미널 앱이 메뉴 막대에서 차단돼 있으면 MacFit 아이콘도 숨는다.
- `./build.sh test build`는 `build/sample.html`(한국어)과 `build/sample_en.html`(영어)을 만든다.
- README 그림은 예시 리포트를 Chrome 헤드리스로 찍은 것이다(`--window-size=900,915 --force-device-scale-factor=2`, 밝은 화면).
- 부분 그림(`docs/report-{verdicts,compare,when,slow}-{en,ko}.png`)은 `./build.sh test build` 뒤 `python3 docs/shoot.py build docs <임시폴더>`로 다시 찍는다. 예시 데이터가 단조로워 시간대 표와 RAM 분포는 넣지 않았다.

`./build.sh test`는 macOS 환경의 `swiftc`가 필요하므로 Linux에서는 실행할 수 없다. CI는 `macos-latest`에서만 자동 검사를 실행하며, `./build.sh test`로 판정 로직을 시험한 뒤 `./build.sh`로 앱을 빌드한다.

## 업데이트 알림

- `Sources/Update.swift`가 `api.github.com/repos/hbj9807/mac-fit/releases/latest`의 `tag_name`을 Info.plist 번호와 자리별 숫자로 비교한다.
- 하루 한 번(켠 지 2분 뒤부터, 1시간마다 하루 지났는지 확인) 묻고, 새 번호마다 알림은 한 번만 보낸다. 메뉴에 "새 버전 받기"가 생긴다.
- 그래서 **릴리스 태그는 반드시 `vX.Y.Z`**로 만들고, 시험용은 `--prerelease`로 올린다(미리보기는 알리지 않는다).
- 실제 응답 확인: `/Applications/MacFit.app/Contents/MacOS/MacFit --check-update`

## 배포

1. `Info.plist`의 `CFBundleShortVersionString`을 올린다. 고칠 때마다 올린다.
2. `./build.sh test`가 모두 통과하는지 보고 `./build.sh`로 `build/MacFit.zip`을 만든다.
3. 커밋하고 push한다.
4. `gh release create vX.Y --title "MacFit X.Y" --notes-file 노트.md` 뒤에 `gh release upload vX.Y build/MacFit.zip`. 만들 때 파일을 같이 넣으면 실패한 적이 있다.

## 상태와 버전 확인

켜져 있을 때 응용 프로그램 폴더에서 MacFit을 다시 열면 기록 상태와 버전이 나오는 창이 뜬다. 메뉴 막대에 아이콘이 없으면 시스템 설정 > 메뉴 막대에서 MacFit을 켠다.
