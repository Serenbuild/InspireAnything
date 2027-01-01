"""卡点核对：每个动作都落在十六分音符上，而且那一刻混音里确实有起音。"""
import json, os, sys
import numpy as np, soundfile as sf
from scipy.signal import butter, sosfilt
H = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ev = json.load(open(f'{H}/events.json'))['ev']; x, sr = sf.read(f'{H}/out/mix.wav'); m = np.abs(sosfilt(butter(2, 150, 'high', fs=sr, output='sos'), x.mean(1)))
bad = [e for e in ev if abs(e['t'] / .125 - round(e['t'] / .125)) > 1e-6]
quiet, off = [], []
for e in ev:
    if e['type'] in ('push', 'folder', 'pull', 'pen', 'cell', 'shut', 'part', 'sun', 'close', 'raw'): continue        # 渐起的声音，没有起音点
    a = int(e['t'] * sr); before, after = m[max(0, a - 1440):max(1, a - 48)].max(initial=0), m[a:a + 1440].max()
    if after < before * 1.05 and after < .12: quiet.append((e['type'], e['t'], round(before, 3), round(after, 3)))
    w = m[max(0, a - 960):a + 1920]; on = np.argmax(w > .5 * w.max()) / sr - min(.02, e['t']); off.append(on * 1000)
print(f'{len(ev)} 个动作；不在格子上 {len(bad)}；听不见起音 {len(quiet)} {quiet[:6]}；起音偏差中位数 {np.median(off):+.1f} ms')
sys.exit(bool(bad or quiet))
