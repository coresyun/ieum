#!/bin/zsh
# 윈도우용 이음 만들기(맥에서): zsh windows/build.sh → 설치파일/이음 0.6.1 (Windows).zip
set -e
cd "${0:A:h}"
export DOTNET_ROOT="$HOME/.dotnet" PATH="$HOME/.dotnet:$PATH" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
dotnet publish Ieum.Win -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=none \
  --disable-build-servers -nodeReuse:false -v q -o publish
python3 -I - <<'PY'
import os, zipfile
os.makedirs("../설치파일", exist_ok=True)
out = "../설치파일/이음 0.6.1 (Windows).zip"
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:   # 한글 이름은 UTF-8 표시와 함께 저장됨
    z.write("publish/Ieum.exe", "이음/Ieum.exe")
    for t in ("사용법.txt", "라이선스.txt"):
        z.writestr("이음/" + t, "\ufeff" + open("Ieum.Win/" + t, encoding="utf-8").read().replace("\r\n", "\n").replace("\n", "\r\n"))
print("→", out)
PY
