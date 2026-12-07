# MacFit

**English:** MacFit is a free menu bar app for Apple silicon Macs (macOS 14+). It records how hard you actually push your Mac for 1–2 weeks, then tells you how much RAM, which chip, whether you need a fan, and how much storage your next MacBook needs. Everything stays on your Mac; nothing is sent anywhere. The app is in English by default; switch to Korean from the menu bar (Language / 언어).

- **Download:** the latest `MacFit.zip` from [Releases](https://github.com/hbj9807/mac-fit/releases/latest). Unzip, move `MacFit.app` to Applications, and open it. The app is not notarized, so macOS will warn you the first time: close the warning, then go to System Settings > Privacy & Security and click "Open Anyway".
- **Support:** if MacFit helped, you can [buy me a coffee](https://buymeacoffee.com/hbj9807).

---

맥북 사용량을 1~2주 기록해 **새 맥북에 필요한 사양**을 알려 주는 메뉴 막대 앱. 애플 실리콘, macOS 14 이상.

## 언어

기본은 영어다. 처음 동의 창이나 메뉴 막대 > Language / 언어에서 한국어로 바꿀 수 있고, 고른 값을 기억한다. 시험할 때는 `MACFIT_LANG=en` 또는 `ko`로 바꿀 수 있다.

## 설치

1. [Releases](https://github.com/hbj9807/mac-fit/releases/latest)에서 `MacFit.zip`을 받아 압축을 푼다.
2. `MacFit.app`을 응용 프로그램 폴더로 옮긴 뒤 연다.
3. 확인되지 않은 앱이라는 경고가 뜨면 닫고, 시스템 설정 > 개인정보 보호 및 보안 맨 아래에서 "그래도 열기"를 누른다.
4. 안내 창에서 "기록 시작"을 누른다.

그 뒤로는 누를 것이 없다. 1~2주 뒤 메뉴 막대에서 "리포트 보기"를 연다.

## 기록 범위

- 기록: 앱 이름, 앱별 CPU·GPU·RAM, 전체 사용량, 메모리 압박, 스왑, 발열 단계, 저전력 모드, 저장 공간, 사용 중 여부
- 기록 안 함: 창 제목, 방문 사이트, 입력 내용, 파일 이름
- 위치: `~/Library/Application Support/MacFit/`. 외부 전송 없음. 상세 기록은 90일 보관하고, 그 뒤에는 하루 합계만 남긴다. 하루 8시간 사용 기준 최대 약 80MB.

## 상태와 버전 확인

켜져 있을 때 응용 프로그램 폴더에서 MacFit을 다시 열면 기록 상태와 버전이 나오는 창이 뜬다. 버전은 메뉴와 리포트 맨 아래에도 있다.
메뉴 막대에 아이콘이 없으면 시스템 설정 > 메뉴 막대에서 MacFit을 켠다.

## 리포트 보기

첫 화면에는 쉬운 말로 된 결론만 나온다. 질문을 누르면 판단 근거가, "자세히 보기" 아래 카드를 누르면 표와 그림이 펼쳐진다. 인쇄하거나 PDF로 저장하면 모두 펼쳐진다.

시간대, 일(최근 31일), 주(26주, 월요일 시작), 월(12개월)로 바꿔 볼 수 있다. 사양 판정과 시간대 보기는 최근 90일 상세 기록을 쓴다.

- **리포트 보내기:** 메뉴에서 맥용 파일이나 휴대폰용 PDF를 골라 AirDrop, 메시지, 메일로 보낸다.
- **구매 후보 비교:** 후보 사양을 넣으면 부족, 빠듯함, 딱 맞음, 과함으로 판정한다. 입력은 그 브라우저에만 저장된다.
- **앱 정리 전후 비교:** 고른 날 앞뒤 최대 7일을 비교한다. 양쪽에 2일, 3시간 이상 기록이 필요하다.
- **저장 공간 추세:** 날마다 사용량을 비교해 1년에 얼마나 느는지 알려 준다. 2주 넘게 기록되면 3년 뒤 사용량까지 담을 크기를 권한다.
- **결과 준비 알림:** 5일, 20시간이 차면 한 번 알린다. 알림을 꺼 두어도 메뉴 막대 아이콘 옆에 "결과"라고 표시된다.

## 후원과 구매 링크

`Resources/links.json`에 주소를 넣으면 리포트에 나온다. 비워 둔 항목은 보이지 않는다. https 주소만 쓴다.

- `donate.url`: 리포트 맨 아래와 바닥글의 후원 버튼. 글자는 `label`(한국어), `labelEn`(영어)
- `shop.air`, `shop.pro`, `shop.proChip`: 추천 결과가 팬 없는 Air, 팬 있는 Pro, 상위 칩 Pro일 때 보여 줄 화면 크기별 구매 링크. `proChip`을 비우면 `pro`를 쓴다. 쿠팡은 국내용이라 영어 화면에서는 나오지 않는다. `shop.disclosure`는 쿠팡 파트너스 고지 문구이므로 지우지 않는다.

## 판정 기준

실제로 사용 중이던 시간만 센다. 기준값은 `Sources/Advisor.swift`에 있으며 경험적으로 정한 값이다.

| 항목 | 부족하다고 보는 순간 | 가끔 부족 | 자주 부족 |
|---|---|---|---|
| RAM | 메모리 압박 경고 또는 스왑 2MB/s 이상 | 1% | 5% |
| CPU | 전체 코어 80% 이상 | 2% | 8% |
| 코어 하나 | 앞에 띄운 앱의 작업 하나가 코어 하나를 85% 이상 (전체 CPU는 80% 미만) | 3% | 10% |
| GPU | 85% 이상 | 3% | 10% |
| 발열 | 심각 단계 | 0.5% (또는 약한 발열 10%) | 3% |
| 저장 공간 | 사용 비율 | 80% | 90% |

- 뒤에서 도는 앱 하나가 원인이면 상위 칩 대신 그 앱 점검을 권한다.
- CPU 포화가 발열과 겹치면 칩보다 냉각을 먼저 권한다.
- 부족 상태가 1분 가까이 이어진 구간은 "느려졌을 만한 순간"으로 자동 기록한다.
- 코어 하나만 꽉 차는 일이 잦으면 상위 칩이 아니라 최신 세대 칩을 권한다. 1.4부터 재며, 1시간 이상 모이면 나타난다.
- 5일, 20시간 미만이면 임시 결과로 표시한다.

## 개발

앱 화면을 시험할 때는 반드시 `open`으로 실행한다. 터미널에서 실행 파일을 직접 켜면 macOS가 메뉴 막대 아이콘을 그 터미널 앱의 것으로 묶고, 터미널 앱이 메뉴 막대에서 차단돼 있으면 MacFit 아이콘도 숨는다.

```
./build.sh             # build/MacFit.zip
./build.sh test        # 판정 로직 시험
./build.sh test build  # 시험하고 예시 리포트 build/sample.html 생성
```
