#!/bin/zsh
# 이음(맥) 빌드: zsh mac/build.sh → mac/build/이음.app
set -e
cd "${0:A:h}"
APP="build/이음.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Apple 칩용과 인텔용을 따로 만들어 한 파일에 담는다(macOS 14부터)
T=$(mktemp -d)
for a in arm64 x86_64; do swiftc -O -swift-version 5 -parse-as-library -target $a-apple-macos14.0 src/core/*.swift src/app/*.swift -o $T/$a & P+=($!); done
for p in $P; do wait $p; done
lipo -create $T/arm64 $T/x86_64 -output "$APP/Contents/MacOS/Ieum"
cp Info.plist "$APP/Contents/Info.plist"
cp assets/Assets.car assets/AppIcon.icns "$APP/Contents/Resources/"   # python3 tools/make_icon.py가 만든다
# 식별 조건을 고정해 두면 다시 빌드해도 맥이 같은 앱으로 알아본다
codesign --force --sign - --requirements '=designated => identifier "local.ieum"' "$APP"
echo "완료: mac/$APP"
