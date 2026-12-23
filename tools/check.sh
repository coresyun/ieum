#!/bin/zsh
# 맥·C# 검사를 동시에 돌린다: zsh tools/check.sh
cd "${0:A:h}/.."
export DOTNET_ROOT=$HOME/.dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
T=$(mktemp -d); mkdir -p mac/build
( swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 mac/src/core/*.swift mac/src/app/Monitors.swift mac/tests/*.swift -o mac/build/ieum-tests > $T/swift 2>&1; echo $? > $T/swift.rc ) &
( ~/.dotnet/dotnet build windows/Ieum.Probe -v q --disable-build-servers -nodeReuse:false > $T/dotnet 2>&1; echo $? > $T/dotnet.rc ) &
wait
if [ "$(cat $T/swift.rc)$(cat $T/dotnet.rc)" != 00 ]; then grep -hE "error" $T/swift $T/dotnet | sort -u | head -20; echo "빌드 실패"; exit 1; fi
run() { local n=$1 t=$SECONDS; shift; perl -e 'alarm 60; exec @ARGV' "$@" > $T/$n.out 2>&1; echo $? > $T/$n.rc; echo $((SECONDS-t)) > $T/$n.sec; }
run C# ~/.dotnet/dotnet windows/Ieum.Probe/bin/Debug/net10.0/Ieum.Probe.dll selftest &
for s in core monitors pair replace lost takeover bad stranger silent find clip files fileslost switch switchlink; do run 맥-$s mac/build/ieum-tests --only $s & done
wait
rc=0
for f in $T/*.out; do n=${f:t:r}; r=$(cat $T/$n.rc); [ $r = 0 ] || rc=1; echo "[$n $(cat $T/$n.sec)초] $(grep -E 'FAIL|ALL PASS|Fatal|Unhandled' $f | tail -12)"; [ $r = 0 ] || [ $r = 1 ] || { echo "종료 코드 $r"; tail -5 $f; }; done
exit $rc
