import json, numpy as np, warnings; warnings.filterwarnings('ignore')
exec(open('metamer_eval.py').read().split("print(f\"{'stock'")[0])
nm = len(range(0, 1269, 2))       # training set was Munsell[::2] + forest[::2]
mun_p, for_p = tr[:nm], tr[nm:]
def feats(h, lo=None, hi=None):
    c = h - h.mean(1, keepdims=True)
    if lo is not None: c = np.clip(c, lo, hi)
    return np.column_stack([c, c[:, 0]**2, c[:, 1]**2, c[:, 2]**2, c[:, 0]*c[:, 1], c[:, 1]*c[:, 2], c[:, 0]*c[:, 2]])
for name, sens in stocks.items():
    W = np.stack([d55 * logsens(sens[c]) for c in ('red', 'green', 'blue')], 1); W /= W.sum(0)
    def H(p): return np.log10(np.clip(p[:, 0] @ W, 1e-4, None)), np.log10(np.clip(p[:, 1] @ W, 1e-4, None))
    mt, mj = H(mun_p); c = mj - mj.mean(1, keepdims=True); lo, hi = c.min(0), c.max(0)
    A, *_ = np.linalg.lstsq(feats(mj), mt - mj, rcond=None)
    out = []
    for p in (for_p, te):
        t, j = H(p); pred = j + feats(j, lo, hi) @ A
        out.append((np.abs(t - j).mean() / .301, np.abs(t - pred).mean() / .301))
    print(f'{name:15s} forest {out[0][0]:.3f} -> {out[0][1]:.3f}   ColorChecker {out[1][0]:.3f} -> {out[1][1]:.3f}')
