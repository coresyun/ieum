#!/bin/zsh
# 맥 쪽 검사: zsh mac/test.sh [--write-vectors] [--only 이름]
set -e
cd "${0:A:h}/.."
mkdir -p mac/build
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 mac/src/core/*.swift mac/src/app/Monitors.swift mac/tests/*.swift -o mac/build/ieum-tests
exec mac/build/ieum-tests "$@"
