#!/bin/sh
# 界面改了就重跑：用应用自己的编辑器、速记窗、搜索和主窗口，一步步操作并截图到 film/ui/，光标位置写进 meta.json。
set -e
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
(cd Core && cargo build --offline --release -q)
cp film/tools/ui.swift "$T/main.swift"
set --; for f in App/*.swift; do case "$f" in App/main.swift|App/SelfTest.swift) ;; *) set -- "$@" "$f" ;; esac; done
xcrun swiftc -suppress-warnings -swift-version 5 -Onone -D SELF_TEST -import-objc-header Core/include/inspire.h -target "$(uname -m)-apple-macos14.0" "$@" "$T/main.swift" Core/target/release/libinspire_core.a -o "$T/render"
rm -rf film/ui; mkdir -p film/ui
"$T/render" "$PWD/film/ui" "$T/lib"
mkdir -p build/AppIcon.iconset; xcrun swift Scripts/Icon.swift; cp "build/AppIcon.iconset/icon_512x512@2x.png" film/ui/icon.png
