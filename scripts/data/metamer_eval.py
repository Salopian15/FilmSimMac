import json, numpy as np, warnings; warnings.filterwarnings('ignore')
exec(open('metamer.py').read().split("R = pickle.load")[0])
P = np.load('metamer_pairs.npy'); nt = json.load(open('metamer_meta.json'))['n_train']
tr, te = P[:nt], P[nt:]
D = json.load(open('stock_data.json')); E = json.load(open('e55_data.json'))
def logsens(pts):
    xs = np.array([p[0] for p in pts]); ys = np.array([p[1] for p in pts])
    v = np.interp(WL, xs, ys); v = np.where(WL < xs[0], ys[0]-0.1*(xs[0]-WL), v); v = np.where(WL > xs[-1], ys[-1]-0.1*(WL-xs[-1]), v); return 10**v
d55 = daylight(5500)
stocks = {k: v['sens'] for k, v in D.items() if 'sens' in v and k != 'endura_premier'}; stocks.update({k: v['sens'] for k, v in E.items()})
print(f"{'stock':15s} {'test |Δlog H| mean / max (stops)':>34s}   {'after 3x3 (log-H) correction':>30s}")
res = {}
for name, sens in stocks.items():
    W = np.stack([d55 * logsens(sens[c]) for c in ('red', 'green', 'blue')], 1); W /= W.sum(0)
    def H(pairs): return np.log10(np.clip(pairs[:, 0] @ W, 1e-4, None)), np.log10(np.clip(pairs[:, 1] @ W, 1e-4, None))
    ht, hj = H(tr); et, ej = H(te)
    # correction in log space, constrained to keep neutrals: dlogH = A (logH_jh - mean(logH_jh))
    X = hj - hj.mean(1, keepdims=True); Y = ht - hj
    A, *_ = np.linalg.lstsq(X, Y, rcond=None)
    pred = ej + (ej - ej.mean(1, keepdims=True)) @ A
    b = np.abs(et - ej) / 0.30103; a = np.abs(et - pred) / 0.30103
    print(f'{name:15s} {b.mean():10.3f} / {b.max():.3f}                 {a.mean():10.3f} / {a.max():.3f}   ({(1 - a.mean()/b.mean())*100:+.0f}%)')
    res[name] = A.tolist()
json.dump(res, open('metamer_A.json', 'w'))

print('\nquadratic chromatic features (centred log-H, its squares and cross terms):')
def feats(h):
    c = h - h.mean(1, keepdims=True)
    return np.column_stack([c, c[:, 0]**2, c[:, 1]**2, c[:, 2]**2, c[:, 0]*c[:, 1], c[:, 1]*c[:, 2], c[:, 0]*c[:, 2]])
for name, sens in stocks.items():
    W = np.stack([d55 * logsens(sens[c]) for c in ('red', 'green', 'blue')], 1); W /= W.sum(0)
    def H(pairs): return np.log10(np.clip(pairs[:, 0] @ W, 1e-4, None)), np.log10(np.clip(pairs[:, 1] @ W, 1e-4, None))
    ht, hj = H(tr); et, ej = H(te)
    A, *_ = np.linalg.lstsq(feats(hj), ht - hj, rcond=None)
    pred = ej + feats(ej) @ A
    b = np.abs(et - ej) / 0.30103; a = np.abs(et - pred) / 0.30103
    print(f'{name:15s} {b.mean():.3f} -> {a.mean():.3f}  ({(1 - a.mean()/b.mean())*100:+.0f}%)  max {b.max():.2f} -> {a.max():.2f}')
