import sys, json, math, numpy as np; sys.path.insert(0, '.')
from vecgraph_tree import svg_paths_tree
from extract2 import sample, steps
def lin(pairs): p = np.array(pairs, float); b, a = np.polyfit(p[:, 0], p[:, 1], 1); return lambda v: a + b * v
def logc(pairs): p = np.array(pairs, float); b, a = np.polyfit(p[:, 0], np.log10(p[:, 1]), 1); return lambda v: 10 ** (a + b * v)
def cur(P, i, X, Y): return sorted((X(x), Y(y)) for x, y in P[i]['pts'])
def char_s(c): return sample(c, steps(math.ceil(c[0][0] * 20) / 20, c[-1][0], 0.05))
def spec_s(c): return sample(c, steps(math.ceil(c[0][0] / 5) * 5, c[-1][0], 5))
def mtf_s(c): return [(x, round(y / 100, 4)) for x, y in sample(c, [10 ** v for v in steps(math.log10(c[0][0]) + 1e-6, math.log10(c[-1][0]), 0.04)])]
OUT = {}
# ---- Fujicolor Pro 400H (AF3-176E, page 8)
P = svg_paths_tree('ds/pro_400h_datasheet.pdf', 8)
r = {}
X = lin([(78.54, -4), (120.3, -3), (161.82, -2), (203.16, -1), (244.44, 0), (285.42, 1)])
Y = lin([(104.94, 3.5), (146.4, 2.5), (166.62, 2.0), (187.38, 1.5), (208.2, 1.0), (228.66, 0.5), (249.54, 0.0)])
cs = sorted([cur(P, i, X, Y) for i in (28, 29, 30)], key=lambda c: -c[0][1])
r['char'] = dict(zip('BGR', [char_s(c) for c in cs]))
X = lin([(346.8, 400), (399.24, 500), (451.92, 600), (504.42, 700)]); Y = lin([(155.76, 1.0), (206.88, 0.0), (258.06, -1.0)])
r['sens'] = {'blue': spec_s(cur(P, 40, X, Y)), 'green': spec_s(cur(P, 41, X, Y)), 'red': spec_s(cur(P, 42, X, Y)), 'fourth': spec_s(cur(P, 43, X, Y))}
X = logc([(85.74, 1), (149.28, 5), (173.88, 10), (199.08, 20), (230.28, 50), (255.96, 100)])
Y = logc([(374.22, 150), (389.64, 100), (403.5, 70), (415.74, 50), (435.24, 30), (451.5, 20), (477.18, 10), (490.44, 7), (503.64, 5), (523.26, 3), (538.86, 2)])
r['mtf'] = mtf_s(cur(P, 60, X, Y))
X = lin([(334.68, 400), (397.14, 500), (459.72, 600), (522.66, 700)]); Y = lin([(423.96, 1.5), (462.54, 1.0), (502.14, 0.5), (538.62, 0.0)])
d = sorted([cur(P, i, X, Y) for i in (71, 72)], key=lambda c: -np.mean([q[1] for q in c]))
r['dyes'] = {'neutral': spec_s(d[0]), 'dmin': spec_s(d[1])}
OUT['pro400h'] = r
# ---- Fujicolor Superia X-TRA 400 (AF3-151E, page 6)
P = svg_paths_tree('ds/superia_xtra400_datasheet.pdf', 6)
r = {}
X = lin([(85.02, -4), (128.34, -3), (171.78, -2), (215.28, -1), (258.78, 0)])
Y = lin([(118.2, 4), (161.46, 3), (204.84, 2), (248.64, 1), (291.24, 0)])
r['char'] = {'B': char_s(cur(P, 21, X, Y)), 'R': char_s(cur(P, 22, X, Y)), 'G': char_s(cur(P, 23, X, Y))}
X = lin([(350.34, 400), (407.88, 500), (464.82, 600), (521.76, 700)]); Y = lin([(174.72, 1.0), (231.9, 0.0)])
r['sens'] = {'blue': spec_s(cur(P, 33, X, Y)), 'green': spec_s(cur(P, 34, X, Y)), 'red': spec_s(cur(P, 35, X, Y)), 'fourth': spec_s(cur(P, 36, X, Y))}
X = logc([(87.96, 1), (143.52, 5), (166.44, 10), (188.64, 20), (217.74, 50), (241.08, 100), (265.2, 200)])
Y = logc([(396.84, 150), (410.7, 100), (422.64, 70), (433.5, 50), (451.32, 30), (465.18, 20), (487.92, 10), (501.36, 7), (512.58, 5), (530.52, 3), (544.62, 2)])
r['mtf'] = mtf_s(cur(P, 53, X, Y))
X = lin([(346.02, 400), (406.38, 500), (466.8, 600), (528.42, 700)]); Y = lin([(426.12, 2.0), (455.28, 1.5), (485.58, 1.0), (514.98, 0.5), (544.68, 0.0)])
d = sorted([cur(P, i, X, Y) for i in (64, 65)], key=lambda c: -np.mean([q[1] for q in c]))
r['dyes'] = {'neutral': spec_s(d[0]), 'dmin': spec_s(d[1])}
OUT['superia400'] = r
json.dump(OUT, open('stock_fuji_neg.json', 'w'))
for k, v in OUT.items():
    print(k, {g: {n: (c[0], c[-1]) for n, c in v[g].items()} if isinstance(v[g], dict) else (v[g][0], v[g][-1]) for g in v})
