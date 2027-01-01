#!/bin/bash
# 构建发布版应用和 DMG。加 --app 只出应用，不打 DMG。目前只出 Apple 芯片版。
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
ARCH=arm64
APP=build/InspireAnything.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' App/Info.plist)

mkdir -p build/AppIcon.iconset dist
xcrun swift Scripts/Icon.swift
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
(cd Core && cargo build --offline --release -q --target aarch64-apple-darwin)

SOURCES=()
for f in App/*.swift; do [[ "$f" == App/SelfTest.swift ]] || SOURCES+=("$f"); done
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN="$APP/Contents/MacOS/InspireAnything"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -target "$ARCH-apple-macos14.0" -import-objc-header Core/include/inspire.h \
  -Xlinker -dead_strip "${SOURCES[@]}" Core/target/aarch64-apple-darwin/release/libinspire_core.a -o "$BIN"
strip -x "$BIN"
cp build/AppIcon.icns "$APP/Contents/Resources/"
cp App/Guide.mp4 "$APP/Contents/Resources/Guide.mp4"   # 上手短片，由 film/build.sh 生成
cp App/Info.plist "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

# 约束检查：只链接系统库，不含 WebKit，也不含自检代码
if otool -L "$BIN" | tail -n +2 | grep -vE '^\s+(/usr/lib/|/System/Library/)'; then echo "链接了系统以外的库"; exit 1; fi
if otool -L "$BIN" | grep -E 'WebKit|JavaScriptCore'; then echo "不应使用 WebView"; exit 1; fi
if grep -q 'SELF-TEST' "$BIN"; then echo "发布版混进了自检代码"; exit 1; fi

codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"
du -sh "$APP"
[[ "${1:-}" == --app ]] && exit 0

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/InspireAnything.app"
ln -s /Applications "$STAGE/Applications"
DMG="dist/InspireAnything-$VERSION-preview-apple-silicon.dmg"
hdiutil create -quiet -ov -volname InspireAnything -format ULMO -srcfolder "$STAGE" "$DMG"
hdiutil verify -quiet "$DMG"
ls -lh "$DMG" | awk '{print $5, $9}'
