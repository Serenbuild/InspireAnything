// 画面：t 秒的样子只由 t 决定。应用界面都是 ui/ 里的真实渲染图，光标由这里画：它和那个亮点是同一个东西。
import { clamp, lerp, seg } from '/core/lib.js';
import { DUR, CAPS, KEYS, QUICK, BODY, WALK, TASKS, CODE, PICK, IME, LIGHTS, SKINS, EV } from './timeline.js';

const W = innerWidth, H = innerHeight, BAND = 234, SH = H - BAND, MY = SH / 2;
const canvas = document.getElementById('c'); canvas.width = W; canvas.height = H;
const g = canvas.getContext('2d', { alpha: false });
g.textBaseline = 'alphabetic'; g.fontKerning = 'normal'; g.textRendering = 'geometricPrecision'; g.imageSmoothingQuality = 'high';

// 四款皮肤，颜色照抄 App/Theme.swift。平时用玫瑰轻语；换肤那一段整张画面都跟着换。
const LOOKS = [
  { key: 'rose', en: ['Rose', 'Whisper'], zh: '玫瑰轻语', hour: '06:00', page: '#fff7fa', tint: '#fff0f5', soft: '#f9dce7', rule: '#e8d4dd', ink: '#39252e', quiet: '#916d7d', grey: '#d9c3cd', accent: '#d1244f', paper: '#ffffff' },
  { key: 'parasol', en: ['Fields', 'of Light'], zh: '晴光漫野', hour: '12:00', page: '#f2f8f9', tint: '#e5f3fa', soft: '#cde7f5', rule: '#d6dee4', ink: '#263039', quiet: '#4c5b66', grey: '#b9cdd8', accent: '#35728e', paper: '#ffffff' },
  { key: 'pine', en: ['Pine', 'Spring'], zh: '松林清泉', hour: '16:00', page: '#ffffff', tint: '#e5f5ee', soft: '#c5e8dc', rule: '#e1ebe6', ink: '#20332d', quiet: '#63756e', grey: '#b2cfc4', accent: '#16745c', paper: '#ffffff' },
  { key: 'monochrome', en: ['Moonlit', 'Ink'], zh: '月下墨影', hour: '22:00', page: '#09090b', tint: '#27272a', soft: '#27272a', rule: '#3f3f46', ink: '#e9e9ec', quiet: '#9d9da8', grey: '#52525b', accent: '#fafafa', paper: '#18181b' },
];
const C = { ...LOOKS[0] }, wear = k => Object.assign(C, LOOKS[k % 4]);
const DOTS = [0, 1, 3, 2];                                // 侧栏四个圆点的顺序是玫瑰、晴光、墨影、松林

// —— 运动：只有两种，精确缓动和匀速；只有亮点走曲线 ——
const bez = x => {                                        // cubic-bezier(.7,0,.2,1)
  x = clamp(x); if (x === 0 || x === 1) return x;
  const f = (a, b, u) => 3 * a * u * (1 - u) ** 2 + 3 * b * u * u * (1 - u) + u ** 3;
  let a = 0, b = 1; for (let i = 0; i < 24; i++) { const m = (a + b) / 2; f(.7, .2, m) < x ? a = m : b = m; }
  return f(0, 1, (a + b) / 2);
};
const snap = (t, land, d = .25) => bez(seg(t, land - d, land));   // 提前出发，正好落在拍子上
const go = (t, start, d = .25) => bez(seg(t, start, start + d));  // 按键之后才发生的事
const last = (list, t) => list.filter(a => t >= a).length;

// —— 画图 ——
const font = (size, weight, zh) => `${weight} ${size}px ${zh ? 'Noto, Inter' : 'Inter, Noto'}`;
const setFont = (size, weight, zh) => { g.font = font(size, weight, zh); g.letterSpacing = !zh && size >= 40 ? `${-.02 * size}px` : '0px'; };
function text(s, x, y, size, color = C.ink, weight = 500, align = 'left', zh = false) { setFont(size, weight, zh); g.fillStyle = color; g.textAlign = align; g.fillText(s, x, y); }
const width = (s, size, weight = 500, zh = false) => { setFont(size, weight, zh); return g.measureText(s).width; };
const fill = (x, y, w, h, color, r = 0) => { g.fillStyle = color; if (!r) return g.fillRect(x, y, w, h); g.beginPath(); g.roundRect(x, y, w, h, r); g.fill(); };
const stroke = (x, y, w, h, color, line, r = 0) => { g.strokeStyle = color; g.lineWidth = line; g.beginPath(); g.roundRect(x, y, w, h, r); g.stroke(); };
const disc = (x, y, r, color = C.accent) => { if (r <= 0) return; g.fillStyle = color; g.beginPath(); g.arc(x, y, r, 0, 7); g.fill(); };
const clip = (x, y, w, h, body, r = 0) => { if (w <= 0 || h <= 0) return; g.save(); g.beginPath(); g.roundRect(x, y, w, h, r); g.clip(); body(); g.restore(); };
const mix = (a, b, u) => ({ x: lerp(a.x, b.x, u), y: lerp(a.y, b.y, u), w: lerp(a.w, b.w, u), h: lerp(a.h, b.h, u) });
const rise = (s, x, y, size, u, out, color, weight, zh) => clip(x - 8, y - size * 1.06, W, size * 1.4, () => text(s, x, y + size * 1.4 * (1 - u) - size * 1.4 * out, size, color, weight, 'left', zh));
/// 亮点与光标之间的样子：u 为 0 是圆点，1 是光标。
function spark(x, y, r, u, w, h) {
  const a = lerp(r * 2, w, u), b = lerp(r * 2, h, u); fill(x - a / 2, y - b / 2, a, b, C.accent, Math.min(a, b) / 2 * lerp(1, .6, u));
}
const arc = (a, b, u, lift) => ({ x: lerp(a.x, b.x, u), y: lerp(a.y, b.y, u) - lift * 4 * u * (1 - u) });

const UI = {}; let META;
const img = name => UI[name];
/// 画一张界面图里的一块：s 是这块在图里的位置（点），d 是画到哪。
function part(name, s, d) { const im = img(name), m = META[name].rect, k = im.width / m[2]; g.drawImage(im, (s.x - m[0]) * k, (s.y - m[1]) * k, s.w * k, s.h * k, d.x, d.y, d.w, d.h); }

// —— 工作表：手头的事，一格一格往下填 ——
const COLW = 158, ROWH = 47;
function sheet(t, ox = 0, z = 1) {
  fill(0, 0, W, SH, C.paper);
  g.save(); g.translate(W / 2 + ox, MY); g.scale(z, z); g.translate(-W / 2, -MY);
  const n = Math.floor(t / .125 + 1e-6), cols = 12, skip = 2;
  fill(-200, 0, 2400, ROWH, C.tint); fill(-200, 0, 264, 1400, C.tint);
  for (let c = 0; c <= cols + 1; c++) { fill(64 + c * COLW, -200, 1.2, 1500, C.rule); if (c < cols) text('ABCDEFGHIJKL'[c], 64 + (c + .5) * COLW, 32, 20, C.quiet, 600, 'center'); }
  for (let r = 1; r < 24; r++) { fill(-200, r * ROWH, 2400, 1.2, C.rule); text(String(r), 32, r * ROWH + 32, 19, C.quiet, 500, 'center'); }
  const done = n + skip * cols;
  for (let i = 0; i <= done; i++) {
    const r = Math.floor(i / cols), c = i % cols, x = 64 + c * COLW, y = (r + 1) * ROWH; if (y > 1000) break;
    const v = ((i * 7919 + 131) % 9000) / 10 + 12;
    if (i < done) text(v.toFixed(1), x + COLW - 16, y + 32, 21, r < 1 ? C.ink : C.quiet, r < 1 ? 700 : 500, 'right');
    else { stroke(x, y, COLW, ROWH, C.ink, 3.5); fill(x + COLW - 7, y + ROWH - 7, 10, 10, C.ink); }
  }
  g.restore();
}

// —— 速记窗 ——
const QS = 2.5, QX = (W - 540 * QS) / 2, QY = 118;
const quickState = t => last(QUICK, t), quickCaret = k => { const c = META['quick-' + k].carets[0]; return { x: QX + (c[0] + 1) * QS, y: QY + (c[1] + c[3] / 2) * QS, h: c[3] * QS }; };
function caretAt(t) { const k = quickState(t), b = quickCaret(k); if (!k) return b; const a = quickCaret(k - 1); return { ...b, x: lerp(a.x, b.x, go(t, QUICK[k - 1], .1)) }; }
function quick(t, open) {
  const k = quickState(t), w = 540 * QS, h = 236 * QS, c = quickCaret(0), y0 = lerp(c.y, QY, open), y1 = lerp(c.y, QY + h, open);
  clip(QX - 3, y0 - 3, w + 6, y1 - y0 + 6, () => {
    fill(QX, QY, w, h, C.page, 40); g.drawImage(img('quick-' + k), QX, QY, w, h); stroke(QX, QY, w, h, C.grey, 3, 40);
  });
}
function notice(t) {                                      // 工作表上弹出的一条提醒
  const u = snap(t, 9.125, .25) * (1 - go(t, 10.8, .25)); if (!u) return;
  const w = 560, x = W - (w + 36) * u, y = 36; fill(x, y, w, 158, C.paper, 16); stroke(x, y, w, 158, C.ink, 3, 16);
  fill(x + 26, y + 28, 52, 52, C.ink, 10); text('14', x + 52, y + 63, 26, '#fff', 700, 'center');
  text('两点的会，改到三点', x + 98, y + 54, 29, C.ink, 700, 'left', true); text('会议室没变', x + 98, y + 92, 23, C.quiet, 500, 'left', true);
  const hit = t >= 10.75; fill(x + w - 142, y + 96, 116, 44, hit ? C.ink : C.soft, 10); text('知道了', x + w - 84, y + 127, 23, hit ? '#fff' : C.ink, 600, 'center', true);
}

// —— 主窗口里的页：坐标就是应用里的点，窗口左上角在 (-236, -48) ——
const PAGE = 664, MULTI = () => META.multi;
const CAM = [[0, 1, 576, 210, 1.5], [19.75, .5, 214, 243, 1.45], [20.75, .375, 300, 268, 2.7], [25.25, .375, 217, 331, 5], [30.25, .375, 290, 462, 2.2], [33.75, .375, 290, 560, 2.2],
  [36.25, .5, 268, 824, 3.3], [46.25, .25, 222, 864, 4.3], [53, 1, 332, 726, .392]];
function camera(t) {
  let v = CAM[0].slice(2);
  for (const [at, d, x, y, z] of CAM.slice(1)) { const u = snap(t, at, d); v = [lerp(v[0], x, u), lerp(v[1], y, u), v[2] * (z / v[2]) ** u]; }
  return v;
}
const inside = ([cx, cy, z], body) => { g.save(); g.translate(W / 2, MY); g.scale(z, z); g.translate(-cx, -cy); body(); g.restore(); };
const toScreen = ([cx, cy, z], p) => ({ x: W / 2 + (p.x - cx) * z, y: MY + (p.y - cy) * z });
const WALL = { w: 664, h: 460, px: 700, py: 496 };
const SPOTS = (() => {                                    // 文稿墙：中间竖着的一格是那篇手帐，别的按离它远近排
  const v = []; for (let r = -1; r < 4; r++) for (let c = -3; c < 4; c++) if (!(c === 0 && (r === 0 || r === 1))) v.push({ x: c * WALL.px, y: r * WALL.py, d: Math.hypot(c * 1.3, r - .5) });
  return v.sort((a, b) => a.d - b.d || a.x - b.x);
})();

function pageImage(t) {                                   // 这一刻该用哪张图
  if (t < 21) return 'page-1'; if (t < 21.5) return 'head-1'; if (t < 22.25) return 'head-2';
  if (t < BODY[0]) return 'head-4'; if (t < 25.25) return 'body-' + (last(BODY, t) - 1);
  if (t < 31) return 'list-0'; if (t < 31.5) return 'list-1'; if (t < 32.5) return t < 32 ? 'list-2' : 'table-0'; if (t < 33) return 'table-1';
  if (t < CODE[0]) return 'table-2'; if (t < CODE[1]) return 'code-1'; return t < 36 ? 'code-2' : 'multi-0';
}
function multiImage(t) {
  if (t < 37.5) return null; if (t < 41) return 'sel-' + last(PICK, t); if (t < 43.5) return 'split'; if (t < 46.25) return 'ends';
  if (t < IME[0]) return 'ends-1'; return t < 48.5 ? 'ime-' + (last(IME, t) - 1) : 'done';
}
function lineOfBold(t) {                                  // 特写那一行：** 展开和合上时，后面的字跟着让位
  const k = META['bold-4'].marks, x = n => k[n][0] + 1, y = 312, h = 38;
  const u = go(t, 26.25, .125) * (1 - go(t, 27.5, .125)) + go(t, 28, .125) * (1 - go(t, 29.25, .125));
  const w1 = (x('b') - x('a')) * u, w2 = (x('d') - x('c')) * u, src = (a, b, at, w = b - a) => { if (w > .01) part('bold-4', { x: a, y, w, h }, { x: at, y, w, h }); };
  fill(40, y, 400, h, C.page);
  let at = 40; for (const [a, b, w] of [[40, x('a')], [x('a'), x('b'), w1], [x('b'), x('c')], [x('c'), x('d'), w2], [x('d'), x('e') + 12]]) { src(a, b, at, w ?? b - a); at += w ?? b - a; }
}
function page(t) {
  const whole = t < 19.25 ? 0 : snap(t, 19.75, .5);
  if (t >= 19.25 && t < 25.25) {                          // 按 ⌘T：手帐页原来就在主窗口里，侧栏和顶栏从边上展开
    const l = lerp(0, -236, whole), top = lerp(0, -48, whole);
    clip(l, top, PAGE - l, 552 - top, () => { g.drawImage(img('desk-rose'), -236, -48, 900, 600); fill(0, 0, PAGE, 522, C.page); });
  }
  const name = pageImage(t);
  if (t < 19.25) { fill(0, 0, PAGE, 420, C.page); part('page-0', { x: 0, y: 0, w: PAGE, h: 420 }, { x: 0, y: 0, w: PAGE, h: 420 });
    const u = snap(t, 16, .125); if (u) clip(0, 205, PAGE * u, 48, () => part('page-1', { x: 0, y: 205, w: PAGE, h: 48 }, { x: 0, y: 205, w: PAGE, h: 48 })); if (t >= 16.5) part('page-1', { x: 0, y: 252, w: PAGE, h: 60 }, { x: 0, y: 252, w: PAGE, h: 60 });
    stroke(0, 0, PAGE, 420, C.grey, 1.4);
    return;
  }
  if (t < 25.25) { const r = { x: 0, y: 0, w: PAGE, h: 420 }; part(name, r, r);
    stroke(lerp(0, -236, whole), lerp(0, -48, whole), PAGE + 236 * whole, 552 + 48 * whole, C.grey, 1.4, 10);
    return; }
  if (t < 52) {
    fill(-900, -900, 2600, 3000, C.page);
    if (t < 30.25) { part('list-0', { x: 0, y: 200, w: PAGE, h: 148 }, { x: 0, y: 200, w: PAGE, h: 148 }); lineOfBold(t); if (t < 29.875) return; }
    // 清单先在，表格和代码一块一块铺下来
    const table = META['table-0'].carets[0][1], yT = 470, yC = table + 42, end = t < 32 ? yT : lerp(yT, yC, snap(t, 32.125, .25));
    const r = { x: 0, y: 0, w: PAGE, h: t < 33.75 ? end : 988 }; part(name, r, r);
    if (t >= 33.75 && t < CODE[0]) { const u = snap(t, 34, .25); fill(0, yC, PAGE, 400, C.page); clip(0, yC, PAGE, 130 * u, () => { part('code-1', { x: 0, y: yC, w: PAGE, h: 130 }, { x: 0, y: yC, w: PAGE, h: 130 }); part('code-1', { x: 560, y: yC + 20, w: 1, h: 60 }, { x: 76, y: yC + 20, w: 480, h: 60 }); }); }
    const m = multiImage(t); if (m) { const [y0, y1] = MULTI(), q = { x: 0, y: y0, w: PAGE, h: y1 - y0 }; part(m, q, q); }
    if (t >= 43.5 && t < 43.75) { const u = 1 - go(t, 43.5, .25), [y0] = MULTI(); for (let i = 0; i < 4; i++) { const x0 = 90, x1 = 122, x = lerp(x1, x0, u), y = 788 + i * 30; part('split', { x, y, w: x1 - x, h: 30 }, { x, y, w: x1 - x, h: 30 }); } }
  }
}
function carets(t) {                                      // 光标此刻在哪几处（页坐标）
  const of = n => META[n].carets.map(c => ({ x: c[0] + 1, y: c[1] + c[3] / 2, h: c[3] })), one = n => of(n)[0];
  const slide = (a, b, at, d = .1) => { const u = go(t, at, d); return { x: lerp(a.x, b.x, u), y: lerp(a.y, b.y, u), h: lerp(a.h, b.h, u) }; };
  const idea = { ...one('page-1'), x: META.idea[0] + META.idea[2] + 3 };
  if (t < 17.5) return [slide(idea, one('page-1'), 17, .25)];
  if (t < 21) return [one('page-1')]; if (t < 21.5) return [slide(one('page-1'), one('head-1'), 21)];
  if (t < 22.25) return [slide(one('head-1'), one('head-2'), 21.5)];
  if (t < BODY[0]) return [slide(one('head-2'), one('head-4'), 22.25)];
  if (t < 25.25) { const k = last(BODY, t) - 1; return [slide(one(k ? 'body-' + (k - 1) : 'head-4'), one('body-' + k), BODY[k])]; }
  if (t < 30.25) { const k = last(WALK.map(w => w[0]), t) - 1; return [slide(one('bold-' + WALK[Math.max(0, k - 1)][1]), one('bold-' + WALK[k][1]), WALK[k][0], .125)]; }
  if (t < 32) return []; if (t < 32.5) return [one('table-0')]; if (t < 33) return [slide(one('table-0'), one('table-1'), 32.5, .15)];
  if (t < CODE[0]) return [slide(one('table-1'), one('table-2'), 33)]; if (t < CODE[1]) return [one('code-1')]; if (t < 36) return [one('code-2')];
  if (t < 37.5) return []; if (t < 41) { const k = last(PICK, t); return [k ? slide(one('sel-' + (k - 1)), one('sel-' + k), PICK[k - 1]) : one('sel-0')]; }
  if (t < 46.25) { const from = one('sel-4'); return of('split').map((b, i) => { const m = seg(t, 41, 41.375), u = 1 - (1 - m) ** 3, p = arc(from, b, u, 6); return { ...b, x: p.x + 150 * u * (1 - u), y: p.y, morph: m }; }); }
  const chain = ['ends', 'ends-1', ...IME.map((_, i) => 'ime-' + i), 'done'], k = t < IME[0] ? 1 : t < 48.5 ? 1 + last(IME, t) : 10;
  const when = k === 1 ? 46.25 : k === 10 ? 48.5 : IME[k - 2], list = of(chain[k]).map((b, i) => slide(of(chain[k - 1])[i], b, when, .08));
  return t < 50.5 ? list : list.map(c => { const u = go(t, 50.5, .5); return { ...c, y: lerp(c.y, list[3].y, u) }; });
}

// —— 文稿墙、搜索 ——
function wall(t) {
  const back = t < 61 ? 0 : 1; if (back) return;
  const cut = go(t, 60.625, .375);
  const tile = (x, y, h, d, body) => { const u = t < 52 ? 0 : snap(t, 52.75 + Math.round(d * 2) * .125, .25) * (1 - cut); if (u) { const hh = h * u, top = y + (h - hh) * (cut ? .5 : 1); clip(x, top, WALL.w, hh, () => { fill(x, y, WALL.w, h, C.page); body(); }); stroke(x, top, WALL.w, hh, C.grey, 3); } };
  SPOTS.forEach((s, i) => { if (UI['note-' + i]) tile(s.x, s.y, WALL.h, s.d, () => g.drawImage(UI['note-' + i], s.x, s.y, WALL.w, WALL.h)); });
  const H2 = WALL.py + WALL.h; clip(0, 478 * cut, PAGE, H2 * (1 - cut), () => { fill(0, 0, PAGE, H2, C.page); part('whole', { x: 0, y: 0, w: PAGE, h: H2 }, { x: 0, y: 0, w: PAGE, h: H2 }); });
  if (cut < 1) stroke(0, 478 * cut, PAGE, H2 * (1 - cut), C.grey, lerp(1, 3, snap(t, 53, 1)));
}
const HITS = () => [{ x: 332, y: 300 }, ...SPOTS.map((s, i) => ({ ...s, i })).filter(s => META.wall[s.i]?.hit).map(s => ({ x: s.x + 332, y: s.y + 230 }))];
const SEA = 590;
function lights(t) {                                      // 一篇篇亮起，再落成海平线，最亮的那颗升起来
  if (t < LIGHTS[0] || t >= 62) return;
  const v = camera(t), hits = HITS(), order = hits.map((p, i) => i).sort((a, b) => hits[a].x - hits[b].x), fall = snap(t, 61, .375);
  hits.forEach((p, i) => {
    const u = go(t, LIGHTS[i], .125); if (!u) return;
    const a = toScreen(v, p), b = { x: 160 + order.indexOf(i) * (1600 / (hits.length - 1)), y: SEA }, q = arc(a, b, fall, 70);
    disc(q.x, q.y, lerp(24 * u + 16 * (1 - go(t, LIGHTS[i], .25)) * u, 9, fall));
  });
  if (t >= 61) {
    const u = go(t, 61, .25); fill(W / 2 - W / 2 * u, SEA - 1.5, W * u, 3, C.accent);
    const s = bez(seg(t, 61.125, 61.875)); clip(0, 0, W, SEA, () => disc(W / 2, SEA + 230 - 330 * s, 230));
  }
}
function palette(t, name, x0, y0, s, open, caret) {
  const m = META[name].rect, w = m[2] * s, h = m[3] * s;
  clip(x0 - 2, y0 - 2, w + 4, (h + 4) * open, () => { g.save(); g.beginPath(); g.roundRect(x0, y0, w, h, 14 * s); g.clip(); g.drawImage(img(name), x0, y0, w, h); g.restore(); stroke(x0, y0, w, h, C.grey, 3, 14 * s);
    fill(x0 + (46 + META[name].caret + 3) * s, y0 + 19 * s, 3, 20 * s, C.accent, 1.5); });
}

// —— 键帽 ——
function caps(keys, x, y, s, press, on = 1, align = 'right') {
  const gap = s * .16, wide = k => k.length > 1 ? s * 1.75 : s, total = keys.reduce((a, k) => a + wide(k), 0) + (keys.length - 1) * gap;
  let kx = align === 'right' ? x - total : align === 'left' ? x : x - total / 2;
  keys.forEach((k, i) => {
    const v = typeof on === 'number' ? on : on[i], w = wide(k), p = typeof press === 'number' ? press : press[i];
    if (v > 0) clip(kx - 2, y - s * .06, w + 4, s * 1.2, () => {
      const dy = (1 - v) * s * 1.2, sink = p * s * .085, r = s * .17, size = k.length > 1 ? s * .32 : s * .46;
      fill(kx, y + s * .085 + dy, w, s, p ? (C.accent === '#d1244f' ? '#a81a3e' : C.quiet) : C.grey, r);
      fill(kx, y + sink + dy, w, s, p ? C.accent : C.paper, r); if (!p) stroke(kx + 1, y + 1 + dy, w - 2, s - 2, C.rule, Math.max(1.5, s * .012), r);
      text(k, kx + w / 2, y + sink + dy + s * .5 + size * .36, size, p ? '#fff' : C.ink, 600, 'center');
    });
    kx += w + gap;
  });
}
const pressed = (t, at) => t >= at && t < at + .22 ? 1 : 0;

// —— 指针 ——
function hand(x, y, down, s = 2.2) {
  s *= down ? .84 : 1; g.save(); g.translate(x, y); g.scale(s, s); g.beginPath(); g.moveTo(0, 0); g.lineTo(0, 17); g.lineTo(4, 13.4); g.lineTo(6.8, 19.6); g.lineTo(9.4, 18.4); g.lineTo(6.7, 12.4); g.lineTo(12, 12); g.closePath();
  g.lineJoin = 'round'; g.strokeStyle = '#fff'; g.lineWidth = 2.8; g.stroke(); g.fillStyle = '#111'; g.fill(); g.restore();
}
function beam(x, y) { g.save(); g.translate(x, y); g.beginPath(); g.moveTo(-8, -26); g.lineTo(8, -26); g.moveTo(-8, 26); g.lineTo(8, 26); g.moveTo(0, -26); g.lineTo(0, 26); for (const [w, c] of [[8, '#fff'], [3.4, '#111']]) { g.strokeStyle = c; g.lineWidth = w; g.stroke(); } g.restore(); }

// —— 字幕 ——
function caption(c, t) {
  const x = c.n ? 196 : 96, y = SH + 98, out = go(t, c.t1 - .125, .125);
  if (c.big) {
    ['No network.', 'No account.'].forEach((s, i) => rise(s, 92, 390 + i * 190, 180, go(t, c.t0 + i * .5, .25), out, '#fff', 700));
    ['不联网，', '没有账号。'].forEach((s, i) => rise(s, 102 + i * 290, 760, 72, go(t, c.t0 + i * .5 + .125, .25), out, '#fff', 500, true));
    return;
  }
  const same = CAPS.filter(o => o.n === c.n);
  if (c.n) clip(96, y - 62, 90, 82, () => text(String(c.n), 94, y + 80 * (1 - (same[0] === c ? go(t, c.t0, .25) : 1)) - 80 * (same.at(-1) === c ? out : 0), 64, C.accent, 700));
  let px = x;
  clip(x - 6, y - 62, W - x, 82, () => c.en.split(' ').forEach((w, i) => { text(w, px, y + 84 * (1 - go(t, c.t0 + i * .03, .25)) - 84 * out, 60, C.ink, 700); px += width(w + ' ', 60, 700); }));
  clip(x - 6, y + 22, W - x, 62, () => text(c.zh, x + 1, y + 70 + 64 * (1 - go(t, c.t0 + .125, .25)) - 64 * out, 40, C.ink, 500, 'left', true));
}
window.TEXTS = t => CAPS.filter(c => t >= c.t0 && t < c.t1).flatMap(c => c.big ? [{ id: 'bigen', text: c.en, x0: 92, y0: 220, x1: 1200, y1: 620 }, { id: 'bigzh', text: c.zh, x0: 102, y0: 690, x1: 800, y1: 780 }]
  : [{ id: 'en' + c.t0, text: c.en, x0: 96, y0: SH + 36, x1: 196 + width(c.en, 60, 700), y1: SH + 112 }, { id: 'zh' + c.t0, text: c.zh, x0: 196, y0: SH + 122, x1: 196 + width(c.zh, 40, 500, true), y1: SH + 182 }]);
function band(t) {
  fill(0, SH, W, BAND, C.page); fill(0, SH, W, 1.5, C.rule); fill(0, SH - 1, W * t / DUR, 5, C.accent);
  if (t >= 52.125 && t < 53.75) {                         // 一个月过去
    const n = clamp(Math.floor((t - 52.25) / .0417), 0, 31), d = 8 + n, m = d > 31 ? 6 : 5, s = `${m}月${d > 31 ? d - 31 : d}日`;
    clip(W - 620, SH + 30, 560, 150, () => text(s, W - 96, SH + 134 + 150 * (1 - go(t, 52.125, .2)) - 150 * go(t, 53.5, .2), 84, C.ink, 700, 'right', true));
  }
  for (const [t0, t1, keys, ...press] of KEYS) if (t >= t0 && t < t1) {
    let p = press.some(a => pressed(t, a)) ? 1 : 0;
    if (keys[0] === '#') p = press.map(a => pressed(t, a));
    if (keys[0] === '←') p = [WALK.slice(1, 8).some(w => t >= w[0] && t < w[0] + .1) ? 1 : 0, WALK.slice(8).some(w => t >= w[0] && t < w[0] + .1) ? 1 : 0];
    caps(keys, W - 96, SH + 56, 108, p, go(t, t0, .16) * (1 - go(t, t1 - .1, .1)));
  }
  CAPS.filter(c => !c.big && t >= c.t0 && t < c.t1).forEach(c => caption(c, t));
}

// —— 换肤：太阳走完一天 ——
const WIN = { x: 696, y: 34, s: 1.296 }, SUNS = [{ x: 196, y: 262 }, { x: 330, y: 130 }, { x: 500, y: 236 }, { x: 360, y: 140 }];
const swatch = k => ({ x: WIN.x + (28 + DOTS[k % 4] * 24) * WIN.s, y: WIN.y + 576 * WIN.s });
function sky(t, k) {
  wear(k); fill(0, 0, W, SH, C.soft);
  const at = SKINS[k], o = LOOKS[k % 4];
  if (k < 4) {
    const from = k ? SUNS[k - 1] : { x: W / 2, y: SEA - 100 }, u = go(t, at, .5), p = arc(from, SUNS[k], u, k ? 60 : 0);
    clip(0, 0, W, k ? 330 : lerp(SEA, 330, u), () => { disc(p.x, p.y, k ? 78 : lerp(230, 78, u)); if (k === 3) disc(p.x + 34 * u, p.y - 18 * u, 64, C.soft); });
    { const u = k ? 1 : go(t, at, .5); fill(lerp(0, 96, u), lerp(SEA, 330, u) - 1, lerp(W, 520, u), 3, C.accent); }
    o.en.forEach((s, i) => rise(s, 90, 468 + i * 122, 116, go(t, at + i * .0625, .25), 0, C.ink, 700));
    rise(o.zh, 97, 716, 56, go(t, at + .125, .25), 0, C.ink, 500, true); rise(o.hour, 400, 716, 56, go(t, at + .125, .25), 0, C.quiet, 500);
  }
  desk(WIN.x + (k ? 0 : 1300 * (1 - go(t, at, .5))), WIN.y, WIN.s, o.key);
}
function desk(x, y, s, key) { clip(x, y, 900 * s, 600 * s, () => g.drawImage(img('desk-' + key), x, y, 900 * s, 600 * s), 14); stroke(x, y, 900 * s, 600 * s, C.grey, 2.5, 14); for (let i = 0; i < 3; i++) disc(x + (20 + i * 20) * s, y + 20 * s, 6 * s, C.grey); }
function skins(t) {
  const k = SKINS.findLastIndex(a => t >= a), at = SKINS[k], u = k > 0 ? 1 - (1 - seg(t, at, at + .45)) ** 3 : 1;
  const all = n => { sky(t, n); band(t); };
  if (k === 0) { sky(t, 0); band(t); } else if (u < 1) { all(k - 1); const c = swatch(k); g.save(); g.beginPath(); g.arc(c.x, c.y, 1900 * u, 0, 7); g.clip(); all(k); g.restore(); } else all(k);
  wear(0);
  let p = { x: 1180, y: 900 }; for (let i = 1; i <= 4; i++) { const q = swatch(i), v = snap(t, SKINS[i] - .0625, i === 1 ? .5 : .4); p = { x: lerp(p.x, q.x, v), y: lerp(p.y, q.y, v) }; }
  hand(p.x, p.y, SKINS.slice(1).some(a => t >= a - .04 && t < a + .1));
}

// —— 文件夹 ——
const FILES = ['2026-05-02', '2026-05-04', '2026-05-05', '2026-05-07', null, '2026-05-10'];
const FOLD = { x: 990, y: 96, w: 834, h: 654 }, slot = i => ({ x: FOLD.x + 66 + (i % 3) * 262, y: FOLD.y + 118 + Math.floor(i / 3) * 262, w: 128, h: 160 });
function file(r, lit) {
  const c = r.w * .28, p = new Path2D(); p.moveTo(r.x, r.y); p.lineTo(r.x + r.w - c, r.y); p.lineTo(r.x + r.w, r.y + c); p.lineTo(r.x + r.w, r.y + r.h); p.lineTo(r.x, r.y + r.h); p.closePath();
  g.fillStyle = C.paper; g.fill(p); g.strokeStyle = lit ? C.accent : C.grey; g.lineWidth = lit ? 5 : 3; g.lineJoin = 'round'; g.stroke(p);
  g.beginPath(); g.moveTo(r.x + r.w - c, r.y); g.lineTo(r.x + r.w - c, r.y + c); g.lineTo(r.x + r.w, r.y + c); g.stroke();
  for (let i = 0; i < 3; i++) fill(r.x + r.w * .16, r.y + r.h * (.34 + i * .11), r.w * [.56, .68, .42][i], r.h * .035, lit ? C.soft : C.rule);
  text('.md', r.x + r.w * .15, r.y + r.h * .87, r.w * .25, lit ? C.accent : C.quiet, 700);
}
function folder(t) {
  fill(0, 0, W, SH, C.soft);
  const off = snap(t, 71, .5), gone = go(t, 73, .375), x = lerp(WIN.x, -330, off) - 1500 * gone;
  desk(x, WIN.y, WIN.s, 'rose');
  const fx = lerp(W + 20, FOLD.x, off);
  g.save(); g.translate(fx - FOLD.x, 0);
  fill(FOLD.x, FOLD.y, FOLD.w, FOLD.h, C.paper, 16); clip(FOLD.x, FOLD.y, FOLD.w, FOLD.h, () => fill(FOLD.x, FOLD.y, FOLD.w, 66, C.tint), 16); stroke(FOLD.x, FOLD.y, FOLD.w, FOLD.h, C.grey, 3, 16);
  for (let i = 0; i < 3; i++) disc(FOLD.x + 32 + i * 26, FOLD.y + 33, 8, C.grey);
  text('InspireAnything', FOLD.x + 128, FOLD.y + 43, 28, C.ink, 700); text('›  手帐', FOLD.x + 138 + width('InspireAnything', 28, 700), FOLD.y + 43, 28, C.quiet, 500, 'left', true);
  FILES.forEach((n, i) => { const r = slot(i); if (n) file(r, false); const name = n ?? '2026-05-08', on = n || t >= 72.5; if (on) text(name + '.md', r.x + r.w / 2, r.y + r.h + 40, 24, n ? C.quiet : C.accent, n ? 500 : 700, 'center'); });
  g.restore();
  // 正在写的那一页抽出来，变成一个普通文件
  const a = { x: lerp(WIN.x, -330, off) + 236 * WIN.s, y: WIN.y + 48 * WIN.s, w: 664 * WIN.s, h: 522 * WIN.s }, b = slot(4), u = bez(seg(t, 71.5, 72.5));
  if (t >= 71.5) { const q = mix(a, b, u), lift = 120 * 4 * u * (1 - u); q.y -= lift;
    if (u < .8) { fill(q.x, q.y, q.w, q.h, C.page); clip(q.x, q.y, q.w, q.h, () => part('whole', { x: 0, y: 0, w: PAGE, h: 522 }, { x: q.x, y: q.y, w: q.w, h: q.w * 522 / PAGE })); stroke(q.x, q.y, q.w, q.h, C.accent, 4); } else file(q, true); }
  // 里面就是普通的字
  const s = snap(t, 73.5, .375); if (s) clip(92, 92, 800, 662 * s, () => {
    fill(96, 96, 792, 654, C.paper, 16); stroke(96, 96, 792, 654, C.accent, 4, 16); text('2026-05-08.md', 140, 166, 30, C.accent, 700); fill(140, 192, 704, 2, C.rule);
    META.raw.split('\n').filter(l => l).slice(4, 15).forEach((l, i) => { const k = go(t, 73.5 + Math.floor(i / 2) * .125, .125); clip(140, 210 + i * 47, 720 * k, 46, () => text(l, 140, 244 + i * 47, 27, C.ink, 500, 'left', true)); });
  }, 16);
}

// —— 片尾：一笔写出 i，亮点落到头上 ——
const ICON = { s: .55, x: 150, y: 196 };                  // 图标画布 1024 缩到多大、放在哪
const PEN = (() => {
  const v = []; for (const [a, b, c, d] of [[[262, 668], [366, 652], [452, 566], [520, 420]], [[520, 420], [494, 500], [456, 590], [450, 662]], [[450, 662], [444, 748], [512, 786], [588, 752]], [[588, 752], [668, 716], [730, 650], [778, 560]]])
    for (let i = v.length ? 1 : 0; i <= 40; i++) { const u = i / 40, w = [(1 - u) ** 3, 3 * u * (1 - u) ** 2, 3 * u * u * (1 - u), u ** 3]; v.push([0, 1].map(k => w[0] * a[k] + w[1] * b[k] + w[2] * c[k] + w[3] * d[k])); }
  let sum = 0; return v.map((p, i) => { if (i) sum += Math.hypot(p[0] - v[i - 1][0], p[1] - v[i - 1][1]); return { x: p[0], y: p[1], at: sum }; });
})();
function ending(t) {
  fill(0, 0, W, SH, '#ffffff');
  const P = (x, y) => ({ x: ICON.x - 55 + x * ICON.s, y: ICON.y - 55 + y * ICON.s }), total = PEN.at(-1).at, u = seg(t, 80.5, 81.75), len = total * (u < .5 ? 2 * u * u : 1 - 2 * (1 - u) ** 2);
  const ride = PEN.filter(p => p.at <= len), tip = P(ride.at(-1).x, ride.at(-1).y), lw = 92 * ICON.s, home = P(588, 262);
  if (t >= 80.5) { g.strokeStyle = C.accent; g.lineWidth = lw; g.lineCap = g.lineJoin = 'round'; g.beginPath(); ride.forEach((p, i) => { const q = P(p.x, p.y); i ? g.lineTo(q.x, q.y) : g.moveTo(q.x, q.y); }); if (ride.length > 1) g.stroke(); }
  if (t < 82.5) {
    const start = P(262, 668), up = bez(seg(t, 81.75, 82.125)), down = seg(t, 82.25, 82.5) ** 2, r = lerp(lw / 2, 62 * ICON.s, up);
    if (t < 80.5) spark(start.x, start.y, lw / 2, 1 - go(t, 80.125, .25), 10, 100); else if (t < 82.1875) disc(lerp(tip.x, home.x, up), tip.y - (tip.y + 80) * up, r); else disc(home.x, lerp(-80, home.y, down), r);
  } else {
    disc(home.x, home.y, 62 * ICON.s);
    const w = go(t, 82.5, .5); g.save(); g.beginPath(); g.arc(home.x, home.y, 720 * w, 0, 7); g.clip(); g.drawImage(img('icon'), ICON.x - 55, ICON.y - 55, 1024 * ICON.s, 1024 * ICON.s); g.restore();
  }
  rise('InspireAnything', 690, 424, 140, snap(t, 83, .25), 0, C.ink, 700);
  caps(['⌥', '⌘', 'N'], 698, 496, 150, pressed(t, 84.5) || t >= 84.5 ? 1 : 0, [83.25, 83.5, 83.75].map(a => snap(t, a, .18)), 'left');
}

// —— 主循环 ——
function draw(t) {
  wear(0);
  if (t >= 76 && t < 80) { fill(0, 0, W, H, C.accent); return caption(CAPS.find(c => c.big), t); }
  if (t >= 62 && t < 70.5) return skins(t);
  if (t >= 80) ending(t); else if (t >= 70.5) folder(t); else if (t < 15) opening(t); else if (t < 53.0) writing(t); else finding(t);
  band(t);
}
const pagesIn = t => snap(t, 15.5, .5);
function opening(t) {
  sheet(t, 0, lerp(1, 1.18, snap(t, 4.5, .5)) + .012 * Math.min(t, 4));
  const k = quickCaret(0), open = t < 9.875 ? go(t, 5, .25) : t < 11.5 ? 1 - go(t, 9.875, .25) : t < 14.5 ? go(t, 11.5, .25) : 1 - go(t, 14.5, .25);
  if (open) quick(t, open);
  notice(t);
  if (t >= 14.5) slip(t);
  // 亮点：冒出来，晃一晃，往画面外飘；被接住以后就是光标
  const float = s => ({ x: 1210 + 43 * Math.max(0, s - 1.25) ** 2, y: 236 + 34 * Math.sin((s - 1) * 2.6) - 16 * (s - 1) });
  if (t >= 1 && t < 5.5) { const a = float(Math.min(t, 5)), u = bez(seg(t, 5, 5.5)), q = arc(a, k, u, 90), grow = go(t, 1, .2), ring = seg(t, 1, 1.5);
    if (ring < 1) { g.strokeStyle = C.accent; g.lineWidth = 5 * (1 - ring); g.beginPath(); g.arc(a.x, a.y, 22 + 70 * ring, 0, 7); g.stroke(); }
    spark(q.x, q.y, 24 * grow, seg(u, .8, 1), 5, k.h); }
  else if (t >= 5.5 && t < 14.5) { const c = caretAt(t), rest = t < 9.875 || t >= 11.5 ? t < 11.5 ? 0 : 1 - go(t, 11.5, .25) : go(t, 9.875, .25); spark(c.x, c.y, 17, 1 - rest, 5, c.h); }
  if (t >= 3.9 && t < 5.25) caps(['⌥', '⌘', 'N'], W / 2, MY - 130 + 1000 * go(t, 5.0625, .1875), 260, pressed(t, 5), [4.25, 4.5, 4.75].map(a => snap(t, a, .18)), 'center');
  if (t >= 10.125 && t < 11.25) { const u = snap(t, 10.625, .4) * (1 - go(t, 10.95, .25)); hand(lerp(W + 30, 1830, u), lerp(420, 162, u), t >= 10.72 && t < 10.88); }
}
/// 收进手帐的那一行字，从速记窗滑到页上。
function slip(t) {
  const v = camera(t), id = META.idea, pad = 7, px = lerp(-1150, 0, pagesIn(t)), s0 = QS * 15 / 16, u = bez(seg(t, 15.5, 16.5)), c = quickCaret(0);
  const a = { x: c.x + 2, y: c.y - id[3] / 2 * s0, s: s0 }, e = toScreen(v, { x: id[0], y: id[1] }), q = arc(a, e, u, -95), s = lerp(s0, v[2], u), w = id[2] * s, h = id[3] * s;
  fill(q.x - pad * s, q.y - pad * s, w + 2.4 * pad * s, h + 2 * pad * s, C.page, 6 * s); if (u < 1) stroke(q.x - pad * s, q.y - pad * s, w + 2.4 * pad * s, h + 2 * pad * s, C.grey, 2.5, 6 * s);
  part('page-1', { x: id[0], y: id[1], w: id[2], h: id[3] }, { x: q.x, y: q.y, w, h }); fill(q.x + w + 3 * s - 2.5, q.y, 5, h, C.accent, 2);
}
function writing(t) {
  const v = camera(t);
  fill(0, 0, W, SH, C.soft);
  if (t < 19.75) { const u = snap(t, 19.75, .5); clip(W * u, 0, W, SH, () => sheet(t, 260 * pagesIn(t), 1.228)); }
  if (t >= 52) fill(0, 0, W, SH, C.soft);
  g.save(); if (t < 15.5) g.translate(-1150 * (1 - pagesIn(t)), 0);
  inside(v, () => { if (t < 52) page(t); else wall(t); });
  g.restore();
  if (t < 16.5) return slip(t);
  if (t < 52.25) for (const c of carets(t)) { const p = toScreen(v, c), h = c.h * v[2], w = Math.max(4, 1.9 * v[2]); if (c.morph !== undefined && c.morph < 1) spark(p.x, p.y, 24, c.morph < .1 ? 1 - c.morph * 10 : clamp((c.morph - .7) / .3), w, h); else fill(p.x - w / 2, p.y - h / 2, w, h, C.accent, w / 2); }
  if (t >= 30.5 && t < 32) { const [a, b] = META.tasks.map(r => toScreen(v, { x: r[0] + 13, y: r[1] + 16 })), u = snap(t, 30.9, .35), w = snap(t, 31.4, .25), x = lerp(lerp(1000, a.x, u), b.x, w), y = lerp(lerp(900, a.y, u), b.y, w), o = go(t, 31.7, .3); hand(lerp(x, 1000, o), lerp(y, 920, o), TASKS.some(a => t >= a - .03 && t < a + .1)); }
  if (t >= 37.25 && t < 40) { const k = last(PICK, t), from = META['sel-' + Math.max(0, k - 1)].carets[0], to = META['sel-' + k].carets[0], u = k ? go(t, PICK[k - 1], .12) : 1, p = toScreen(v, { x: lerp(from[0], to[0], u) - 4, y: lerp(from[1], to[1], u) + 14 }); beam(p.x, p.y); }
}
function finding(t) {
  fill(0, 0, W, SH, t >= 60.625 ? C.page : C.soft); const v = camera(t);
  inside(v, () => wall(t));
  const PX = 495, PY = 70, PS = 1.5;
  if (t >= 54 && t < 56.25) { const n = 'find-' + last([54.75, 55.25], t); palette(t, n, PX, PY, PS, go(t, 54, .2) * (1 - go(t, 56, .2))); }
  if (t >= 56 && t < 57.25) {                             // 那份清单从墙里跳出来
    const s = SPOTS[0], p = toScreen(v, s), u = go(t, 56, .25) * (1 - go(t, 57, .2)), r = mix({ x: p.x, y: p.y, w: WALL.w * v[2], h: WALL.h * v[2] }, { x: 420, y: 50, w: 1080, h: 1080 * 460 / 664 }, u);
    fill(r.x, r.y, r.w, r.h, C.page); g.drawImage(img('note-0'), r.x, r.y, r.w, r.h); stroke(r.x, r.y, r.w, r.h, u > 0 ? C.accent : C.grey, lerp(1.5, 6, u));
  }
  if (t >= 57.5 && t < 59) { const n = 'search-' + last([58, 58.25], t); palette(t, n, PX, PY, PS, go(t, 57.5, .2) * (1 - go(t, 58.8125, .1875))); }
  lights(t);
}

window.DUR = DUR; window.EV = EV;
window.render = t => { g.setTransform(1, 0, 0, 1, 0, 0); g.globalAlpha = 1; draw(t); };
META = await (await fetch('ui/meta.json')).json();
const names = [...Object.keys(META).filter(k => META[k]?.rect), ...LOOKS.map(o => 'desk-' + o.key), ...META.wall.map((_, i) => 'note-' + i), 'icon'];
await Promise.all(names.map(async n => { const im = new Image(); im.src = `ui/${n}.png`; await im.decode(); UI[n] = im; }));
const zh = CAPS.map(c => c.zh).join('') + LOOKS.map(o => o.zh).join('') + META.raw + '两点的会，改到三点会议室没变知道了月日›';
await Promise.all([500, 600, 700].flatMap(w => [document.fonts.load(`${w} 40px Inter`, 'Aa⌥⌘⇧↩←→'), document.fonts.load(`${w} 40px Noto`, zh)]));
window.READY = true;
