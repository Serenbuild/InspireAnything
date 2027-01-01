#!/bin/bash
# 真机探针：把应用以独立的 bundle id 和临时文稿目录启动，走一遍快捷键并量内存。会短暂占用前台约 20 秒。
# 先跑 build.sh --app。PROBE_TAIL=1 只查窗口开合与速记，PROBE_LIGHT=1 只量内存，PROBE_NOSHOT=1 不截图（截图本身会占约 20 MB）。
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P="$T/Probe.app"; mkdir -p build/shots; rm -f build/probe.log build/probe.hold build/heap*.txt build/footprint*.txt build/malloc*.txt
ditto build/InspireAnything.app "$P"
SOURCES=(Scripts/Probe.swift)
for f in App/*.swift; do [[ "$f" == App/SelfTest.swift ]] || SOURCES+=("$f"); done
xcrun swiftc -swift-version 5 -O -whole-module-optimization -D PROBE -target arm64-apple-macos14.0 -import-objc-header Core/include/inspire.h \
  "${SOURCES[@]}" Core/target/aarch64-apple-darwin/release/libinspire_core.a -o "$P/Contents/MacOS/InspireAnything"
/usr/libexec/PlistBuddy -c 'Set CFBundleIdentifier com.serenbuild.InspireAnything.probe' "$P/Contents/Info.plist"
codesign --force --sign - "$P" 2>/dev/null
defaults delete com.serenbuild.InspireAnything.probe >/dev/null 2>&1 || true
# -g 在后台启动，才能验证速记窗不抢前台
open -g -n "$P" --env PROBE_DIR="$PWD" ${PROBE_TRACE:+--env PROBE_TRACE=1} ${PROBE_LIGHT:+--env PROBE_LIGHT=1} ${PROBE_NOSHOT:+--env PROBE_NOSHOT=1} ${PROBE_TAIL:+--env PROBE_TAIL=1} ${PROBE_MALLOC:+--env MallocStackLogging=1} --args -library "$T/lib"
k=0
for _ in $(seq 1 180); do
    sleep 0.25
    [[ -f build/probe.log ]] && break
    if [[ -f build/probe.hold ]]; then
        k=$((k + 1)); pid=$(cat build/probe.hold)
        footprint "$pid" > "build/footprint-$k.txt" 2>/dev/null || true
        heap -s "$pid" > "build/heap-$k.txt" 2>/dev/null || true
        [[ -z "${PROBE_MALLOC:-}" ]] || malloc_history "$pid" -allBySize > "build/malloc-$k.txt" 2>/dev/null || true
        rm -f build/probe.hold
    fi
done
sleep 0.5
pkill -f "^$(realpath "$T")/Probe.app/" && echo "探针没有自己退出，已停止" || true
defaults delete com.serenbuild.InspireAnything.probe >/dev/null 2>&1 || true
[[ -f build/probe.log ]] || { echo "探针没有结果"; exit 1; }
cat build/probe.log
grep -qx 'PROBE COMPLETE' build/probe.log
