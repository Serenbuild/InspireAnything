// 从时间线导出中英字幕：node tools/srt.mjs  →  subtitles_en.srt、subtitles_zh.srt
import { writeFileSync } from 'node:fs';
import { CAPS, DUR } from '../timeline.js';
const stamp = s => new Date(Math.round(s * 1000)).toISOString().slice(11, 23).replace('.', ',');
for (const lang of ['en', 'zh'])
  writeFileSync(new URL(`../subtitles_${lang}.srt`, import.meta.url),
    CAPS.map((c, i) => `${i + 1}\n${stamp(c.t0)} --> ${stamp(Math.min(c.t1, DUR))}\n${c[lang]}\n`).join('\n'));
