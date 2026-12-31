#!/bin/bash
# 跑全部自动检查：Rust 单元测试，以及 Swift 自检（渲染图放在 build/shots）。
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p build
(cd Core && cargo test --offline -q) > build/rust.log 2>&1 & rust=$!
(cd Core && cargo build --offline --release -q)
xcrun swiftc -swift-version 5 -Onone -D SELF_TEST -target "$(uname -m)-apple-macos14.0" -import-objc-header Core/include/inspire.h \
  App/*.swift Core/target/release/libinspire_core.a -o build/selftest
wait $rust || { cat build/rust.log; exit 1; }
grep "test result" build/rust.log | sort -u | tail -1
# 自检中途退出时退出码可能仍是 0，所以要看到结束标记才算通过
build/selftest --shots build/shots | tee build/selftest.log
grep -qx 'SELF-TEST COMPLETE' build/selftest.log
