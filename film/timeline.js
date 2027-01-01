// 唯一的时间线：画面、配乐、音效、字幕都读这里。120 BPM，一拍 0.5 秒，一小节 2 秒。
export const BPM = 120, S16 = .125, DUR = 86;
const run = (from, n, step = S16) => Array.from({ length: n }, (_, k) => from + k * step);

// 字幕：英文在上，中文在下。n 是左侧的步骤数字。
export const CAPS = [
  { t0: .125, t1: 4.125, en: 'Ideas come fast. They leave faster.', zh: '念头来得快，走得也快。' },
  { t0: 4.25, t1: 9, n: 1, en: 'In any app, press ⌥⌘N.', zh: '在任何应用里，按 ⌥⌘N。' },
  { t0: 9.125, t1: 14, n: 2, en: 'Not done? Esc keeps your draft.', zh: '没写完？按 esc，内容留着。' },
  { t0: 14.125, t1: 19, n: 3, en: '⌘Return files it in today’s journal.', zh: '写完按 ⌘↩，收进今天的手帐。' },
  { t0: 19.125, t1: 25, n: 4, en: 'Type Markdown. It takes shape.', zh: '输入 Markdown，立刻成形。' },
  { t0: 25.125, t1: 30, n: 4, en: 'Symbols show only where your caret is.', zh: '光标走到哪，符号才露到哪。' },
  { t0: 30.125, t1: 36, n: 4, en: 'Lists, tables and code, on one page.', zh: '清单、表格、代码，写在同一页。' },
  { t0: 36.125, t1: 41, n: 5, en: 'Select the lines. Press ⇧⌘L.', zh: '选中几行，按 ⇧⌘L。' },
  { t0: 41.125, t1: 46, n: 5, en: 'A caret on every line. Press →, keep typing.', zh: '一行一个光标，按 → 接着写。' },
  { t0: 46.125, t1: 52, n: 5, en: 'Type once. It lands on every line.', zh: '一起写，中文也一起上屏。' },
  { t0: 52.125, t1: 57, n: 6, en: '⌘P finds a note by name.', zh: '写过的，⌘P 按名字找。' },
  { t0: 57.125, t1: 61.875, n: 6, en: 'Only remember a word? Press ⇧⌘F.', zh: '只记得一个词？按 ⇧⌘F。' },
  { t0: 62.125, t1: 70, n: 7, en: 'Four themes, one click.', zh: '四款皮肤，一点就换。' },
  { t0: 70.125, t1: 75.875, n: 8, en: 'Every note is a plain .md file in your folder.', zh: '每篇都是你文件夹里的 .md 文件。' },
  { t0: 76, t1: 80, big: true, en: 'No network. No account.', zh: '不联网，没有账号。' },
  { t0: 80.25, t1: DUR + 1, en: 'The next one is yours.', zh: '下一个念头，轮到你了。' },
];

// 右下角的键帽：[出现, 消失, 键, 按下的时刻…]
export const KEYS = [
  [5.5, 9, ['⌥', '⌘', 'N']], [9.5, 10.75, ['esc'], 9.875], [11, 13, ['⌥', '⌘', 'N'], 11.5], [13.75, 16, ['⌘', '↩'], 14.5],
  [19, 20.5, ['⌘', 'T'], 19.25], [20.75, 22.25, ['#', 'space'], 21, 21.5], [25.25, 29.875, ['←', '→']],
  [32.125, 33.25, ['tab'], 32.5], [39.75, 41.875, ['⇧', '⌘', 'L'], 41], [42.75, 45.5, ['→'], 43.5],
  [47.75, 49.5, ['space'], 48.5], [50, 51.5, ['esc'], 50.5],
  [53.75, 55.5, ['⌘', 'P'], 54], [55.625, 56.875, ['↩'], 56], [57.125, 59.5, ['⇧', '⌘', 'F'], 57.5],
];

export const QUICK = [6, 6.5, 7, 12.25, 12.75];                     // 速记：周末｜去｜海边｜等｜日出
export const BODY = [22.5, 22.75, 23, 23.25, 23.375, 23.5, 23.75, 24, 24.25, 24.375, 24.5, 24.625, 24.75];
export const WALK = [[25.25, 0], [25.875, 1], [26.25, 2], [26.5, 3], [26.75, 4], [27, 5], [27.25, 6], [27.5, 7],
                     [28, 6], [28.25, 5], [28.5, 4], [28.75, 3], [29, 2], [29.25, 1], [29.5, 0]];
export const TASKS = [31, 31.5], CODE = [34, 34.75];
export const PICK = [38, 38.5, 39, 39.5];                           // 往上拖，一行一行选中
export const IME = run(46.75, 8);
export const LIGHTS = run(59, 12);                                  // 提到「日出」的文稿一篇篇亮起
export const SKINS = [62, 64, 66, 68, 70];                          // 玫瑰、晴光、松林、墨影，再回到玫瑰

const at = (type, times) => [].concat(times).map((t, k) => ({ t, type, k }));
export const EV = [
  ...at('cell', run(0, 32)), ...at('spark', 1), ...at('cap', [4.25, 4.5, 4.75]), ...at('open', [5, 11.5]), ...at('catch', 5.5),
  ...at('type', [...QUICK, 21, 21.5, ...BODY, 33, 46.25, ...IME, 54.75, 55.25, 58, 58.25]),
  ...at('alert', 9), ...at('close', 9.875), ...at('click', [10.75, ...TASKS, 64, 66, 68, 70]),
  ...at('file', 14.5), ...at('push', [15.5, 19.75, 20.75, 25.25, 30.25, 36.25, 46.25]), ...at('stamp', 16), ...at('land', 16.5),
  ...at('key', KEYS.flatMap(k => k.slice(3)).filter(t => ![9.875, 11.5, 14.5, 21, 21.5, 41, 48.5].includes(t))),
  ...at('grow', 21.5), ...at('step', WALK.slice(1).map(w => w[0])), ...at('part', [26.25, 28]), ...at('shut', [27.5, 29.25]),
  ...at('tick', TASKS), ...at('block', [32, 33.75]), ...at('code', CODE),
  ...at('pick', PICK), ...at('split', 41), ...at('commit', 48.5), ...at('merge', 51),
  ...at('pull', 53), ...at('palette', [54, 57.5]), ...at('found', 56), ...at('light', LIGHTS), ...at('horizon', 61), ...at('sun', 61.5),
  ...at('skin', SKINS), ...at('folder', 71), ...at('drop', 72.5), ...at('raw', 73.5),
  ...at('stop', 76), ...at('pen', 80.5), ...at('dot', 82.5), ...at('cap', [83.25, 83.5, 83.75]), ...at('last', 84.5),
].sort((a, b) => a.t - b.t);
