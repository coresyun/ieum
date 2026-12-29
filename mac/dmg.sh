#!/bin/zsh
# 맥 설치 파일 만들기: zsh mac/dmg.sh [이음.app 경로] → 설치파일/이음 2.0.1 (Mac).dmg
# 창 모양은 Finder로 정하므로 만드는 동안 설치 창이 잠깐 열렸다 닫힌다.
set -e
cd "${0:A:h}"
APP=${1:-build/이음.app}
V=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
OUT="${PWD:h}/설치파일/이음 $V (Mac).dmg"
mkdir -p "${OUT:h}"
T=$(mktemp -d); VOL="이음"
[ -e "/Volumes/$VOL" ] && { echo "이미 열린 '$VOL' 디스크가 있어요. 꺼낸 뒤 다시 하세요."; exit 1; }

# 배경: 보통 화면용과 레티나용을 한 파일에
cp dmg/배경.html $T/bg.html
for s in 1 2; do
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --disable-gpu --hide-scrollbars --user-data-dir=$T/chrome \
    --force-device-scale-factor=$s --window-size=640,400 --screenshot=$T/bg$s.png file://$T/bg.html 2>/dev/null
done
for s in 1 2; do sips -e '/System/Library/ColorSync/Profiles/sRGB Profile.icc' $T/bg$s.png >/dev/null; done
sips -s dpiWidth 144 -s dpiHeight 144 $T/bg2.png >/dev/null
tiffutil -cathidpicheck $T/bg1.png $T/bg2.png -out $T/bg.tiff >/dev/null

mkdir -p $T/d/.background
ditto "$APP" "$T/d/이음.app"
ln -s /Applications "$T/d/응용 프로그램"
cp $T/bg.tiff $T/d/.background/bg.tiff
hdiutil create -quiet -volname "$VOL" -srcfolder $T/d -fs HFS+ -format UDRW $T/rw.dmg
hdiutil attach -quiet -readwrite -noverify -noautoopen $T/rw.dmg
# 설치 창의 막대를 끄면 Finder 전체 설정까지 꺼지므로, 지금 값을 기억했다가 끝날 때(실패해도) 되돌린다
PB=$(defaults read com.apple.finder ShowPathbar 2>/dev/null || echo 0)
SB=$(defaults read com.apple.finder ShowStatusBar 2>/dev/null || echo 0)
restore_bars() {
  osascript - "$PB" "$SB" >/dev/null <<'R' || true
on run {p, s}
  tell application "Finder"
    set x to make new Finder window
    set ws to every Finder window
    repeat with w in ws
      try
        set pathbar visible of w to (p is "1")
        set statusbar visible of w to (s is "1")
      end try
    end repeat
    close x
  end tell
end run
R
}
trap 'hdiutil detach -quiet "/Volumes/$VOL" 2>/dev/null || true; restore_bars' EXIT
osascript <<A
tell application "Finder"
  tell disk "$VOL"
    open
    set w to container window
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set pathbar visible of w to false
    set bounds of w to {300, 200, 940, 628}
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 112
    set text size of o to 13
    set background picture of o to file ".background:bg.tiff"
    set extension hidden of item "이음.app" to true
    set position of item "이음.app" to {162, 188}
    set position of item "응용 프로그램" to {478, 188}
    update without registering applications
    delay 1
  end tell
  set selection to {}
  delay 1
  close (first Finder window whose name is "$VOL")
end tell
A
# 디스크 아이콘은 Finder가 창을 정리하면서 지우므로 마지막에 넣는다
cp assets/AppIcon.icns "/Volumes/$VOL/.VolumeIcon.icns"
SetFile -a C "/Volumes/$VOL"
sync; sleep 1
hdiutil detach -quiet "/Volumes/$VOL"
rm -f "$OUT"
hdiutil convert -quiet $T/rw.dmg -format UDZO -imagekey zlib-level=9 -o "$OUT"
hdiutil verify -quiet "$OUT"
echo "완료: $OUT"
