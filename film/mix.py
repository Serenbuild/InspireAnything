"""配乐、音效、混音。全部由 numpy 合成，没有采样。时间点读 events.json（画面导出的同一份）。"""
import json, os, sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
import soundfile as sf

HERE = os.path.dirname(os.path.abspath(__file__))
SR, BEAT, S16 = 48000, .5, .125
ev = json.load(open(f'{HERE}/events.json')); DUR = ev['dur']; EV = ev['ev']
N = int((DUR + 1) * SR); rng = np.random.default_rng(12)
at = lambda k: [e['t'] for e in EV if e['type'] == k]
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
T = lambda d: np.arange(int(d * SR)) / SR
flt = lambda x, f, kind, o=2: sosfilt(butter(o, f, kind, fs=SR, output='sos'), x)
lp, hp, bp = (lambda x, f, o=2: flt(x, f, 'low', o)), (lambda x, f, o=2: flt(x, f, 'high', o)), (lambda x, a, b, o=2: flt(x, [a, b], 'band', o))
noise = lambda d: rng.standard_normal(int(d * SR))
norm = lambda x: x / (np.abs(x).max() + 1e-9)
bus = {k: np.zeros((N, 2)) for k in ('drum', 'bass', 'pad', 'pluck', 'mal', 'lead', 'fx', 'dry')}

def put(name, x, t, gain=1., pan=0.):
    s = int(round(t * SR)); e = min(N, s + len(x))
    if s < 0 or e <= s: return
    if x.ndim == 1: x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.414
    bus[name][s:e] += x[:e - s] * gain

def fade(x, a=.002, r=.01):
    n, m = int(a * SR), int(r * SR); x = x.copy(); x[:n] *= np.linspace(0, 1, n); x[-m:] *= np.linspace(1, 0, m); return x

# —— 乐器 ——
def saw(f, d, ph=0.):                                      # polyBLEP，不混叠
    p = (np.arange(int(d * SR)) * f / SR + ph) % 1; dt = f / SR; y = 2 * p - 1
    a = p < dt; q = p[a] / dt; y[a] -= q + q - q * q - 1
    b = p > 1 - dt; q = (p[b] - 1) / dt; y[b] -= q * q + q + q + 1
    return y
def marimba(m, v=.8, d=1.1):                               # 三个模态：1、3.99、10.7 倍
    f = hz(m); t = T(d); tau = .42 * (440 / f) ** .55
    x = np.sin(2 * np.pi * f * t) * np.exp(-t / tau) + (.10 + .22 * v) * np.sin(2 * np.pi * f * 3.99 * t) * np.exp(-t / (tau * .22)) \
        + .10 * v * np.sin(2 * np.pi * min(f * 10.7, 16000) * t) * np.exp(-t / .012)
    x[:int(.012 * SR)] += .22 * v * bp(noise(.012), 900, 5000) * np.linspace(1, 0, int(.012 * SR))
    return fade(x, .0008, .05) * v
def bell(m, v=.7, d=2.2):
    f = hz(m); t = T(d)
    return fade(sum(a * np.sin(2 * np.pi * f * r * t) * np.exp(-t / k) for r, a, k in [(1, 1, .8), (2.0, .35, .5), (3.01, .22, .3), (5.4, .10, .12)]), .001, .1) * v * .7
def chord(notes, d, v=1., bright=3600, dark=500, tau=.12, det=.006, attack=.004):   # 失谐锯齿波，滤波器随时间合上
    out = np.zeros((int(d * SR), 2)); t = T(d)
    for i, m in enumerate(notes):
        for k, c in enumerate((-1, -.35, .4, 1)):
            y = saw(hz(m) * (1 + c * det), d, rng.random()); out[:, k % 2] += y; out[:, 1 - k % 2] += y * .35
    e = np.exp(-t / tau)[:, None]
    y = np.stack([lp(out[:, c], dark) for c in (0, 1)], 1) * (1 - e * .4) + np.stack([lp(out[:, c], bright) for c in (0, 1)], 1) * e
    env = np.minimum(1, t / attack) * np.minimum(1, (d - t) / min(.08, d / 3)); return y * env[:, None] / (len(notes) * 2.2) * v
def bass(m, d, v=.9):
    f = hz(m); t = T(d); x = saw(f, d) * .5 + .8 * np.sin(2 * np.pi * f * t) + .28 * np.sin(4 * np.pi * f * t); e = np.exp(-t / .14)
    return fade(np.tanh((lp(x, 260) * .9 + lp(x, 1300) * e * .8) * 1.2), .003, .03) * v
def kick(v=1.):
    d = .34; t = T(d); f = 47 + 150 * np.exp(-t / .022)
    return fade(np.tanh((np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / .13) + .25 * hp(noise(d), 2500) * np.exp(-t / .002)) * 1.5), .0005, .03) * v
def clap(v=1.):
    d = .22; t = T(d); e = sum(np.exp(-np.maximum(0, t - k) / .006) * (t >= k) for k in (0, .011, .022)) * .5 + np.exp(-t / .055) * (t > .022)
    return (bp(noise(d), 900, 5200) + .5 * hp(noise(d), 5000)) * e * v * .85
def hat(v=1., op=False):
    d = .20 if op else .05; t = T(d); return fade(hp(noise(d), 6200, 3) * np.exp(-t / (.07 if op else .014)), .0005, .01) * v * .72
def snare(v=1.):
    d = .16; t = T(d); return (bp(noise(d), 1400, 9000) * np.exp(-t / .04) * .6 + np.sin(2 * np.pi * 196 * t) * np.exp(-t / .035) * .5) * v

# —— 动作声：短、干、贴近 ——
def thock(p=1., v=1.):                                     # 键帽到底
    d = .16; t = T(d)
    x = np.sin(2 * np.pi * 172 * p * t) * np.exp(-t / .026) + .5 * np.sin(2 * np.pi * 415 * p * t) * np.exp(-t / .013) + .5 * bp(noise(d), 1500, 6500) * np.exp(-t / .004)
    x[int(.052 * SR):] += .28 * (bp(noise(d), 2500, 8000) * np.exp(-t / .003))[:len(x) - int(.052 * SR)]; return norm(x) * v
def tick(p=1., v=1.):
    d = .04; t = T(d); return norm(np.sin(2 * np.pi * 1900 * p * t) * np.exp(-t / .005) + .6 * hp(noise(d), 3000) * np.exp(-t / .002)) * v
def swish(d=.3, up=True, v=1., lo=500, hi=5200):
    n = noise(d); k = np.linspace(0, 1, len(n)); k = k if up else 1 - k; bands = np.geomspace(lo, hi, 7); y = np.zeros(len(n))
    for i, f in enumerate(bands): y += bp(n, f * .75, f * 1.33) * np.exp(-((k * 6 - i) / .9) ** 2)
    return norm(y * np.sin(np.pi * np.linspace(0, 1, len(n))) ** 1.4) * v
def boom(v=1., f0=41, d=1.3):
    t = T(d); f = f0 + 80 * np.exp(-t / .05)
    return fade(np.tanh((np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / .38) + .35 * lp(noise(d), 900) * np.exp(-t / .06)) * 1.6), .0005, .1) * v
def riser(d, v=1., a=300, b=7000):
    t = T(d); n = noise(d); k = t / d; y = sum(bp(n, f * .8, f * 1.25) * np.exp(-((k * 8 - i) / 1.3) ** 2) for i, f in enumerate(np.geomspace(a, b, 9)))
    return norm(y) * k ** 2 * v

def glass(m, v=.7, d=1.4): return fade(bell(m, v, d) * np.exp(-T(d) / .6), .001, .1)          # 亮点专用的玻璃铃
def muted(m, v=.7): x = marimba(m, v, .5); return fade(lp(x, 900) * np.exp(-T(.5) / .12), .001, .05) * 1.6
def reed(m, v=.7):                                         # 空心的方波，像木管
    d = .34; t = T(d); f = hz(m); x = sum(np.sin(2 * np.pi * f * n * t + .012 * n * np.sin(2 * np.pi * 5.2 * t)) / n ** 1.5 for n in (1, 3, 5, 7)); return fade(x * np.minimum(1, t / .012) * np.exp(-t / .2), .004, .06) * v * .7
def shaker(v=1.): d = .07; t = T(d); return bp(noise(d), 4500, 11000) * np.sin(np.pi * np.minimum(1, t / d)) ** 2 * v

# —— 和声：Fmaj9 · Am7 · Dm9 · C6/9，暖一点，一小节一个 ——
CH = [([57, 60, 64, 67, 72], 29), ([55, 60, 64, 67, 72], 33), ([57, 60, 65, 69, 76], 26), ([55, 60, 62, 67, 74], 36)]
def at_bar(t): return CH[int((t - 5) // 2) % 4 if t < 19 else int(t // 2) % 4]
# 念头的动机：五个音，只有最后一个没落到主音上；片尾亮点落下才补齐
MOTIF = [(0, 72, .9), (3, 76, .75), (6, 79, .85), (8, 76, .6), (11, 74, .8), (14, 79, .65)]
def motif(bar, v=1., octave=0, voice=None, skip=()):
    for s, m, a in MOTIF:
        if s in skip: continue
        name, make, gain = voice or ('mal', marimba, .5)
        put(name, make(m + octave, a * v), bar + s * S16, gain, (-.35 if s % 4 else .25))
kicks = []
def k(t, v=1.): kicks.append(t); put('drum', kick(v), t, .8)
bars = lambda a, b: np.arange(a, b, 2.)
def groove(a, b, hats=.6, claps=False, plucks=False, low=True, kv=.85):
    for bar in bars(a, b):
        c, root = at_bar(bar); root = root + 12 if root < 29 else root
        for q in range(4):
            if bar + q * BEAT < b: k(bar + q * BEAT, kv)
        if low:
            for s, d, o in [(0, .3, 0), (6, .2, 12), (8, .2, 0), (11, .16, 7), (14, .2, 12)]: put('bass', bass(root + o, d), bar + s * S16, .58)
        for i in range(16):
            if i % 4 == 2: put('drum', hat(.8 * hats), bar + i * S16, .5, .2)
            elif hats > .5: put('drum', shaker(.5 * hats * (1.3 if i % 4 == 0 else .8)), bar + i * S16 - .02, .5, -.35 if i % 2 else .35)
        if claps: put('drum', clap(.8), bar + .5, .6); put('drum', clap(.8), bar + 1.5, .6)
        if plucks:
            for s in (2, 6, 10, 13): put('pluck', chord(c, .22, .9, 3400, 500, .06), bar + s * S16, .55)
def pad(a, b, v=.5, bright=1600):
    for bar in bars(a, b): put('pad', chord(at_bar(bar)[0], min(2., b - bar), .8, bright, 700, 1.3, .008, .15), bar, v)

# 0–4：填表，一格一声，越整齐越单调
for i, t in enumerate(at('cell')): put('mal', marimba([60, 60, 67, 60, 60, 67, 60, 64][i % 8], .32, .25), t, .42, np.sin(i * 1.9) * .6)
for t in at('spark'): put('mal', glass(84, .9), t, .8); put('mal', glass(91, .6), t + S16, .5, .4)
t = T(4.); wob = 84 + .5 * np.sin(2 * np.pi * .42 * t) - .35 * t; put('lead', np.sin(2 * np.pi * np.cumsum(hz(wob)) / SR) * np.exp(-((t - 2.) / 1.5) ** 2) * .5, 1., .11, .3)    # 飘走时拖着的一丝声音
put('pad', chord([53, 60, 64], 4, .5, 800, 350, .8, attack=1.2), 0, .4)
# 5–19：接住念头，木琴进来
for t in at('catch'): put('mal', glass(84, .9), t, .7); put('mal', glass(79, .6), t + .02, .4)
for b in (5.5, 7.): motif(b, .7, skip=(8, 11, 14))
pad(5, 9, .4, 1200)
for i, t in enumerate(np.arange(9.125, 9.875, .25)): put('mal', marimba(68 + (i % 2), .6, .3), t - .125, .5, .5)         # 提醒：不合调的两个音
for i, t in enumerate(np.arange(10., 11.5, .5)): put('mal', glass(84, .35), t, .3)                                 # 亮点守在那里
pad(11.5, 15.5, .42, 1300); motif(11.5, .75)
for b in (13.5,): motif(b, .6, skip=(14,))
groove(15, 19, .35, low=False, kv=.6); motif(15, .7); motif(17, .8); pad(15, 19, .42, 1400)
for t in at('land'): put('mal', glass(79, .8), t, .6); put('mal', glass(84, .8), t + S16, .6)
# 19–36：加贝斯，越写越开
groove(20, 25, .55); pad(19, 25, .45, 1700)
for b in bars(20, 25): motif(b, .75)
for t in at('grow'): put('pluck', chord([60, 67, 72, 76, 79], .8, 1., 5000, 700, .2), t, 1.); put('fx', boom(.6, 46, .5), t, .5)
pad(25, 30, .5, 1000); groove(26, 30, .3, low=True, kv=.55)
for (t, i) in zip(at('step'), (79, 76, 72, 74, 76, 79, 84, 79, 76, 74, 72, 76, 79, 84)): put('mal', marimba(i, .75), t, .65, (i - 78) / 14)
for t in at('part'): put('mal', glass(88, .5), t, .4, -.4); put('mal', glass(91, .5), t + .03, .4, .4)
for t in at('shut'): put('mal', glass(91, .4), t, .3, .4); put('mal', glass(84, .5), t + .03, .4, -.4)
groove(30, 36, .8, claps=True, plucks=True); pad(30, 36, .5, 2000)
for b in bars(30, 36): motif(b, .75)
for i, t in enumerate(at('tick')): put('mal', bell(84 + 7 * i, .7, 1.2), t, .5)
for i, t in enumerate(at('block')): put('pluck', chord([64 + 3 * i, 71 + i, 76 + 3 * i], .35, 1., 4600, 700, .1), t, .7)
for i, t in enumerate(at('code')):
    for j in range(6): put('mal', marimba([72, 76, 79, 84, 88, 91][j] + 2 * i, .5, .3), t + j * S16 / 2, .42, j / 4 - .6)
# 36–41：一件件撤走，最后半拍全静
groove(36, 38, .5, plucks=True); motif(36, .7); pad(36, 40, .4, 1000); motif(38, .55, skip=(8, 11, 14))
for i, t in enumerate(at('pick')): put('mal', marimba(72 + [0, 2, 4, 7][i], .8), t, .75); put('mal', marimba(60 + [0, 2, 4, 7][i], .6), t, .5)
# 41：裂开。同一句，四个声部
for t in at('split'):
    put('fx', hp(noise(.5), 3500) * np.exp(-T(.5) / .07), t, .5); put('fx', boom(1., 42, 1.2), t, .9); put('dry', thock(1.5, 1.), t, .9)
    for j, m in enumerate((72, 76, 79, 84)): put('mal', glass(m, .9), t + j * .045, .6, -.6 + j * .4)
def four(bar, v=1.):
    for s, m, a in MOTIF:
        for j, o in enumerate((0, -5, -8, 12)): n = m + o; n = {71: 72, 68: 69, 66: 67, 78: 79}.get(n, n); put('mal', marimba(n, a * v), bar + s * S16 + j * .006, .42, -.6 + j * .4)
groove(42, 52, .9, claps=True, plucks=True); pad(41, 52, .55, 2400); four(42, .8); four(44, .85)
four(46, .7); four(50, .8)
for i, t in enumerate([e['t'] for e in EV if e['type'] == 'type' and 46.7 < e['t'] < 48]):
    for j in range(4): put('mal', marimba([60, 64, 67, 72][j] + [0, 2, 4, 5, 7, 9, 11, 12][i], .55, .4), t, .36, -.6 + j * .4)
for t in at('commit'):
    put('fx', boom(1., 44, 1.), t, .8)
    for j, m in enumerate((60, 67, 76, 84)): put('mal', glass(m, 1.), t, .6, -.6 + j * .4); put('pluck', chord([m - 12, m], .5, .9, 5200, 900, .18), t, .5)
for t in at('merge'): put('mal', glass(84, .7), t, .6)
# 52–62：一路拉远，全片最满
put('fx', riser(1.3, .9, 200, 6000), 51.7, .5); put('fx', boom(1., 38, 1.6), 53, .9)
groove(52, 60, 1., claps=True, plucks=True, kv=.95); pad(52, 62, .65, 3000)
LEAD = [(0, 84, 3), (3, 88, 3), (6, 91, 2), (8, 88, 4), (12, 86, 2), (14, 84, 2), (16, 83, 3), (19, 84, 3), (22, 86, 2), (24, 79, 4), (28, 81, 2), (30, 83, 2),
        (32, 84, 3), (35, 88, 3), (38, 91, 2), (40, 93, 4), (44, 91, 2), (46, 88, 2)]
for s, m, d in LEAD: put('lead', chord([m - 12, m], d * S16 + .05, 1., 5000, 1400, .3, .004, .006), 53 + s * S16, .42); put('mal', marimba(m - 12, .8), 53 + s * S16, .45)
for t in at('found'): put('mal', bell(84, .8), t, .5); put('mal', bell(91, .7), t + S16, .4)
for i, t in enumerate(at('light')): put('mal', glass([67, 69, 72, 74, 76, 79, 81, 84, 86, 88, 91, 93][i], .6 + .03 * i), t, .8, np.sin(i * 2.4) * .7)
put('fx', riser(1.4, .9), 59.6, .5)
for t in at('horizon'): put('fx', boom(1., 36, 1.8), t, .9); put('pad', chord([53, 57, 60, 64, 67, 72, 79], 1.4, 1., 2600, 900, 1.5, .009, .1, ), t, .9)
t = T(.9); put('lead', np.sin(2 * np.pi * np.cumsum(hz(72 + 12 * (t / .9) ** .7)) / SR) * np.sin(np.pi * t / .9) ** .8, 61.1, .16)
# 62–70：同一句旋律，四种音色
groove(62, 64, .6); motif(62, 1.); pad(62, 64, .5, 1900)                                                              # 清晨：木琴
groove(64, 66, 1., claps=True, plucks=True); motif(64, .9, 12, voice=('lead', lambda m, v: glass(m, v, .9), .5)); motif(64, .5); pad(64, 66, .6, 4200)    # 正午：玻璃铃，高频全开
groove(66, 68, .7); motif(66, 1., voice=('lead', reed, .65)); motif(66, .4); pad(66, 68, .5, 2300)                            # 午后：木管
for q in range(4): k(68 + q * BEAT, .7)                                                                              # 夜里：闷下来，只剩低处
c, root = at_bar(68)
for s, d, o in [(0, .3, 0), (6, .3, 0), (11, .2, 0), (14, .2, 7)]: put('bass', lp(bass(max(root, 29) + o, d), 320), 68 + s * S16, .85)
motif(68, 1., 0, voice=('mal', muted, .8)); motif(68, .7, -12, voice=('mal', muted, .8)); pad(68, 70, .8, 600)
for i, t in enumerate(at('skin')):
    if i: put('fx', swish(.55, i != 3, 1., 400, 6500), t - .02, .4)
    put('fx', boom(.7, 44, .6), t, .45); put('pluck', chord([m for m in at_bar(t)[0]], .5, 1., 1100 if i == 3 else 5000, 700, .16), t, .7)
# 70–76：收一收，文件落进文件夹
groove(70, 72, .4, kv=.7); pad(70, 76, .45, 1300); motif(70, .7); motif(73, .5, skip=(8, 11, 14)); k(72.5, .8)
for t in at('drop'): put('mal', glass(79, .8), t, .6); put('mal', glass(84, .7), t + S16, .5); put('fx', boom(.7, 46, .6), t, .6)
# 76–80：急停，两句话，各一个音
for t, m in ((78., 64), (79., 67)): put('mal', marimba(m, .6, 1.8), t, .5)
# 80–86：动机慢慢再来一遍，停在倒数第二个音，亮点落下才补上
for t, m, a in ((80.5, 72, .8), (80.875, 76, .7), (81.25, 79, .75), (81.5, 76, .6), (81.75, 74, .75)): put('mal', marimba(m, a, 1.6), t, .7)
for t in at('dot'):
    put('mal', glass(84, 1., 2.4), t, .95); put('mal', glass(72, .8, 2.4), t, .6); put('fx', boom(.9, 43.65, 1.6), t, .8)
    put('pad', chord([53, 60, 64, 67, 72, 76], 3.4, 1., 2400, 700, .9, .008, .5) * np.exp(-T(3.4) / 1.8)[:, None], t, .8)
for t in at('last'):
    put('fx', boom(1., 32.7, 1.5), t, .9); put('pad', chord([48, 55, 60, 64, 67, 74], 1.5, 1., 3000, 700, .7, .008, .2) * np.exp(-T(1.5) / .9)[:, None], t, 1.)
    for i, m in enumerate((72, 76, 79, 84)): put('mal', bell(m, .7, 1.5), t + i * .03, .4, -.4 + i * .27)

# —— 动作声 ——
for t in at('cell'): put('dry', tick(.7 + .3 * rng.random(), .4), t, .2, .35)
for i, t in enumerate(at('type')): put('dry', thock(1.35 + .25 * rng.random(), .8), t, .42, -.2)
for i, t in enumerate(at('cap')): put('dry', thock(1.1 + .12 * (i % 3), .9), t, .6, -.4 + .4 * (i % 3))
for t in at('open'): put('dry', thock(.8, 1.), t, 1.); put('fx', swish(.3, True, .8), t, .35)
for t in at('close') + at('file'): put('dry', thock(.85, 1.), t, .9, .4); put('fx', swish(.35, False, .8), t + .02, .35)
for t in at('alert'): put('dry', tick(.5, 1.), t, .6, .6)
for t in at('click'): put('dry', tick(.55, 1.), t, .75); put('dry', tick(.9, .6), t + .07, .4)
for t in at('push') + at('folder'): put('fx', swish(.45, True, .8), t - .38, .32)
for t in at('stamp') + at('land') + at('block') + at('raw') + at('found'): put('dry', thock(.75, .9), t, .7)
for t in at('key') + at('grow') + at('commit') + at('last'): put('dry', thock(1., 1.), t, .85, .35)
for t in at('pick'): put('fx', swish(.3, True, .7, 900, 3200), t - .2, .25)
for t in at('pull'): put('fx', swish(1.3, False, 1., 200, 4200), t - 1.05, .5)
for t in at('palette'): put('fx', swish(.2, True, .7), t, .3); put('dry', thock(1., .8), t, .5)
for t in at('drop'): put('dry', thock(.7, 1.), t, .9)
for t in at('stop'): put('dry', thock(.6, 1.), t, .9)
for t in at('pen'): n = noise(1.25); m = T(1.25); put('fx', bp(n, 1600, 5200) * np.sin(np.pi * m / 1.25) ** .6 * (.7 + .3 * np.sin(2 * np.pi * 3.1 * m)), t, .1, -.3)
for t in at('dot'): put('dry', thock(1.3, .8), t, .6)

# —— 混音：低音和和弦给底鼓让路 ——
duck = np.ones(N); shape = 1 - .62 * np.exp(-T(.3) / .085) * np.minimum(1, T(.3) / .003 + .2)
for q in kicks: s = int(q * SR); e = min(N, s + len(shape)); duck[s:e] = np.minimum(duck[s:e], shape[:e - s])
for b, amount in (('bass', 1.), ('pad', 1.), ('pluck', .6), ('lead', .45)): bus[b] *= (1 - amount * (1 - duck))[:, None]
def room(x, rt, wet, pre=.012):
    n = int(rt * 1.3 * SR); ir = np.stack([bp(rng.standard_normal(n), 250, 6500) * np.exp(-6.9 * np.arange(n) / SR / rt) for _ in (0, 1)], 1); ir /= np.sqrt((ir ** 2).sum(0))
    p = int(pre * SR); w = np.stack([fftconvolve(x[:, c], ir[:, c])[:N] for c in (0, 1)], 1); return np.pad(w, ((p, 0), (0, 0)))[:N] * wet
G = dict(drum=.80, bass=.60, pad=.80, pluck=1.15, mal=.50, lead=.85, fx=.72, dry=.80)
# 一段比一段满：同样的音型，后面更响
level = np.interp(np.arange(N) / SR, [0, 4, 5, 14.9, 15, 19, 20, 29.9, 30, 35.9, 36, 40.4, 41, 45, 52, 53, 61.9, 62, 69.9, 70, 76, 80, 86], [.85, .85, .8, .8, .8, .85, .9, .95, 1, 1, .9, .8, 1.05, 1.05, 1.08, 1.15, 1.2, 1.05, 1.1, .9, .95, 1.05, 1.1])[:, None]
for b in ('drum', 'bass', 'pad', 'pluck', 'mal', 'lead'): bus[b] *= level
shelf = lambda x, f, g: x + (g - 1) * np.stack([hp(x[:, c], f, 1) for c in (0, 1)], 1)      # 提一点空气感
bus['pluck'], bus['lead'], bus['mal'] = shelf(bus['pluck'], 1800, 1.9), shelf(bus['lead'], 1800, 1.6), shelf(bus['mal'], 1600, 1.8)
mix = sum(bus[b] * G[b] for b in bus)
mix += room(bus['mal'] * G['mal'], 1.5, .22) + room(bus['pluck'] * G['pluck'] + bus['lead'] * G['lead'], 1.9, .22) + room(bus['fx'] * G['fx'] + bus['dry'] * G['dry'] * .6, 1.2, .14) + room(bus['drum'] * .5, .5, .10)
mix += np.stack([bp(rng.standard_normal(N), 200, 1800) for _ in (0, 1)], 1) * .0011                                 # 房间声
mix = np.stack([hp(mix[:, c], 28) for c in (0, 1)], 1)
# 两处真正的安静：40.5–41 半拍，76 秒一刀切断
cut = np.ones(N)
def hush(a, b, ramp, floor):
    i, j, e = int(a * SR), int((a + ramp) * SR), int(b * SR); cut[i:j] = np.linspace(1, floor, j - i); cut[j:e] = floor; cut[e:e + 480] = np.linspace(floor, 1, 480)
hush(40.5, 40.985, .06, .02); hush(76.04, 77.985, .08, .04); mix *= cut[:, None]
env = np.sqrt(lp(np.maximum((mix ** 2).mean(1), 0), 12, 1).clip(1e-9)); thr = .2; mix *= np.where(env > thr, (thr + (env - thr) / 1.8) / env, 1.)[:, None]    # 总线压缩
mix = np.tanh(mix * 1.1) / 1.1; mix = mix[:int(DUR * SR)]; mix[-int(.35 * SR):] *= np.linspace(1, 0, int(.35 * SR))[:, None] ** 1.5
mix *= .9 / np.abs(mix).max()
os.makedirs(f'{HERE}/out', exist_ok=True); sf.write(f'{HERE}/out/mix.wav', mix.astype('float32'), SR)
if '--stems' in sys.argv:
    for b in bus: sf.write(f'{HERE}/out/{b}.wav', (bus[b] * G[b])[:int(DUR * SR)].astype('float32'), SR)
print('mix', mix.shape, 'rms', round(float(np.sqrt((mix ** 2).mean())), 3))
