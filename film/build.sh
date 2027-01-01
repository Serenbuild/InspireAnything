#!/bin/sh
# 一条命令重做短片：sh film/build.sh
# 产出 film/out/InspireAnything.mp4（1080p H.264，对外用）、film/poster.jpg、字幕，另压一份 App/Guide.mp4 放进应用。
# 需要 Node 20+、ffmpeg 7+ 和 Lemo-Opuscar 库（渲染、混流工具），用 LIB 指定位置。界面改了先跑 film/tools/ui.sh。
set -e
HERE=$(cd "$(dirname "$0")" && pwd); LIB=${LIB:-$HOME/lemo-opuscar}; export LIB
[ -f "$LIB/core/render/video.mjs" ] || { echo "把 LIB 设成 Lemo-Opuscar 库的位置"; exit 1; }
[ -f "$HERE/ui/meta.json" ] || sh "$HERE/tools/ui.sh"    # 界面素材不入库，缺了就现场渲染
PY="$LIB/.venv/bin/python"; OUT="$HERE/out"; mkdir -p "$OUT"; cd "$LIB"
node core/render/events.mjs "$HERE"
node "$HERE/tools/srt.mjs"
"$PY" "$HERE/mix.py"
"$PY" "$HERE/tools/cuecheck.py"
node core/render/readcheck.mjs "$HERE" > "$OUT/readcheck.log" || { grep BAD "$OUT/readcheck.log"; exit 1; }
node core/render/video.mjs "$HERE" --fps 60 --workers 5 --out "$OUT/raw.mp4"
sh "$HERE/tools/encode.sh"
