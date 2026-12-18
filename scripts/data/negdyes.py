import json, numpy as np, itertools
D = json.load(open('stock_data.json'))
V = D['vision3_250d']['dyes']
wl = np.arange(400, 701, 5)
def arr(c): xs, ys = zip(*c); return np.interp(wl, xs, ys)
def shifted(c, s): xs, ys = zip(*c); return np.interp(wl - s, xs, ys)
out = {}
for film in ['portra400', 'portra160', 'ektar100', 'gold200']:
    d = D[film]['dyes']; lo = max(d['neutral'][0][0], d['dmin'][0][0]); hi = min(d['neutral'][-1][0], d['dmin'][-1][0])
    m = (wl >= lo) & (wl <= hi)
    target = arr(d['neutral']) - arr(d['dmin'])
    # VISION3 alone, shift 0
    A0 = np.stack([arr(V['cyan']), arr(V['magenta']), arr(V['yellow'])], 1)
    x0, *_ = np.linalg.lstsq(A0[m], target[m], rcond=None); r0 = np.sqrt(np.mean((A0[m] @ x0 - target[m]) ** 2))
    best = None
    for sc, sm, sy in itertools.product(range(-6, 37, 2), range(-12, 13, 2), range(-12, 19, 2)):
        A = np.stack([shifted(V['cyan'], sc), shifted(V['magenta'], sm), shifted(V['yellow'], sy)], 1)
        x, *_ = np.linalg.lstsq(A[m], target[m], rcond=None)
        r = np.sqrt(np.mean((A[m] @ x - target[m]) ** 2))
        if best is None or r < best[0]: best = (r, (sc, sm, sy), x)
    r, sh, x = best
    print(f'{film:10s} target peak {target[m].max():.2f}  VISION3 as-is: rms {r0:.3f}  amounts {np.round(x0,2)} | shifted {sh}: rms {r:.3f} amounts {np.round(x,2)}')
    out[film] = dict(shift=dict(cyan=sh[0], magenta=sh[1], yellow=sh[2]), amounts=list(x), rms=r, rms_unshifted=r0)
json.dump(out, open('negdye_fit.json', 'w'), indent=1)

json.dump(out, open('negdye_fit.json', 'w'), indent=1)
