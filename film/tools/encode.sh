#!/bin/sh
# 把渲染好的画面和混音压成两份：对外的 1080p，和放进应用的 720p。
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); LIB=${LIB:-$HOME/lemo-opuscar}; OUT="$HERE/out"; cd "$LIB"
sh core/render/mux.sh "$OUT/raw.mp4" "$OUT/mix.wav" "$OUT/loud.mp4" 60 0          # 只取它母带处理过的声音（-14 LUFS）
# 传递曲线标成 sRGB：标成 BT.709 时 macOS 播放会再换算一次，玫红会偏。应用里那份用 10 位，浅粉才不偏灰；颜色通道多给码率，大片底色才平。
COLOR="in_range=pc:out_range=tv:in_color_matrix=bt601:out_color_matrix=bt709:flags=lanczos+accurate_rnd+full_chroma_int,setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=iec61966-2-1"
ffmpeg -hide_banner -loglevel error -y -i "$OUT/raw.mp4" -i "$OUT/loud.mp4" -map 0:v -map 1:a -vf "scale=1920:1080:$COLOR,format=yuv420p" \
  -c:v libx264 -preset medium -crf 18 -c:a copy -movflags +faststart "$OUT/InspireAnything.mp4" &
ffmpeg -hide_banner -loglevel error -y -i "$OUT/raw.mp4" -i "$OUT/loud.mp4" -map 0:v -map 1:a -vf "scale=1280:720:$COLOR,format=yuv420p10le" \
  -c:v libx265 -preset medium -crf ${CRF:-35} -x265-params "log-level=error:keyint=600:bframes=8:cbqpoffs=-12:crqpoffs=-12:rskip=0:no-early-skip=1:rdoq-level=0:range=limited:colorprim=bt709:transfer=iec61966-2-1:colormatrix=bt709" \
  -tag:v hvc1 -c:a aac -b:a 64k -movflags +faststart "$HERE/../App/Guide.mp4" &
# README 用的一份：画面同上，压小一点
ffmpeg -hide_banner -loglevel error -y -i "$OUT/raw.mp4" -i "$OUT/loud.mp4" -map 0:v -map 1:a -vf "scale=1920:1080:$COLOR,format=yuv420p" \
  -c:v libx264 -preset slow -crf 22 -g 300 -c:a aac -b:a 128k -movflags +faststart "$HERE/../docs/film.mp4" &
wait
node core/render/still.mjs "$HERE" 48.25 --out "$OUT/still" >/dev/null && cp "$OUT/still/t_48.25.jpg" "$HERE/poster.jpg"
ls -l "$HERE/../docs/film.mp4" "$OUT/InspireAnything.mp4" "$HERE/../App/Guide.mp4"
