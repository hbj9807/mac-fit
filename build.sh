#!/bin/bash
# 사용법: ./build.sh        앱 빌드와 배포용 zip 생성
#         ./build.sh test   판정 로직 시험
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
FLAGS=(-O -swift-version 5 -target arm64-apple-macos14.0 -lsqlite3)
if [ "${1:-}" = test ]; then
  swiftc "${FLAGS[@]}" Sources/{Lang,Store,Collector,Advisor,Periods,ReportPage,Update}.swift Tests/main.swift -o build/tests
  exec build/tests "${@:2}"
fi
# 바탕화면이 iCloud와 동기화되면 폴더에 속성이 붙어 서명이 실패하므로 임시 폴더에서 만든다.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/MacFit.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc "${FLAGS[@]}" Sources/*.swift -o "$APP/Contents/MacOS/MacFit"
"$APP/Contents/MacOS/MacFit" --iconset "$STAGE/AppIcon.iconset"
iconutil -c icns "$STAGE/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/report.html Resources/links.json "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
# 고칠 때마다 Info.plist의 버전을 올린다. 만든 날짜는 자동으로 들어간다.
plutil -insert MFBuildDate -string "$(date '+%Y-%m-%d %H:%M')" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
# 덮어쓰면 예전 파일에 붙은 격리 표시가 새 앱까지 따라가므로 새로 만든다.
rm -f build/MacFit.zip
ditto -c -k --norsrc --noextattr --keepParent "$APP" build/MacFit.zip
echo "완료: build/MacFit.zip"
