import sys, json, math, numpy as np; sys.path.insert(0, '.')
from extract2 import *
from vecgraph import svg_paths
from raster import load, gridlines, Cal, single_curve, resample
OUT = {}
def char_s(c): return sample(c, steps(math.ceil(c[0][0] * 20) / 20, c[-1][0], 0.05))
def spec_s(c): return sample(c, steps(math.ceil(c[0][0] / 5) * 5, c[-1][0], 5))
def end_density(c): return c[-1][1]
def lower_mean(cs): return min(cs, key=lambda c: np.mean([q[1] for q in c]))

def kodak_bw(pdf, char_page, char_near, times, sens_page, sens_near, mtf_page, mtf_near, xbar):
    g = graph(pdf, char_page, near=char_near, xbar=xbar)
    cs = [c for c in g['curves'] if c[-1][0] - c[0][0] > 2.0]
    cs = sorted(cs, key=end_density)                    # shortest development = lowest contrast
    assert len(cs) == len(times), (len(cs), times)
    r = {'dev': {str(t): char_s(c) for t, c in zip(times, cs)}, 'cal': (g['xrms'], g['yrms'])}
    g = graph(pdf, sens_page, near=sens_near)
    r['sens'] = spec_s(lower_mean([c for c in g['curves'] if c[-1][0] - c[0][0] > 150]))   # D = 1.0 above fog
    g = graph(pdf, mtf_page, near=mtf_near, xlog=True, ylog=True)
    m = max(g['curves'], key=len)
    r['mtf'] = [(round(x, 3), round(y / 100, 4)) for x, y in sample(m, [10 ** v for v in steps(math.log10(m[0][0]) + 1e-6, math.log10(m[-1][0]), 0.04)])]
    return r
OUT['trix400'] = kodak_bw('ds/f4017-2016.pdf', 8, (81, 66), [6, 8, 10, 12], 7, (87, 292), 7, (85, 81), True)
OUT['tmax400'] = kodak_bw('ds/f4043_TMax_400-2016.pdf', 8, (84, 56), [6, 8, 11], 7, (362, 470), 7, (361, 249), False)

# Ilford HP5 Plus (raster): one curve (Ilfotec HC 1+31, 6.5 min), linear spectral sensitivity
ink = load('ds/img/hp-003.png', False, 140)
H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
pts = single_curve(ink, 10, 412, 9, 275, mask_rows=H, mask_cols=V)
OUT['hp5'] = {'dev': {'6.5': resample(pts, Cal([(98, 1), (189, 2), (279, 3), (370, 4)]), Cal([(98, 2.0), (186, 1.0)]), steps(0.05, 4.1, 0.05))}}
ink = load('ds/img/hp1-002.png', False, 140)
pts = single_curve(ink, 15, 417, 13, 185, mask_rows=gridlines(ink, 0, 0.5), mask_cols=gridlines(ink, 1, 0.5))
sens = resample(pts, Cal([(72, 400), (129, 450), (187, 500), (244, 550), (301, 600), (359, 650)]), Cal([(72, 1.0), (129, 0.5)]), steps(350, 660, 5))
OUT['hp5']['sens'] = [(x, round(math.log10(max(y, 1e-3)), 4)) for x, y in sens]          # store as log sensitivity

# Ilford Multigrade IV RC: 7 filter grades
P = svg_paths('ds/mg_iv_rc.pdf', 2)
def cv(i, top, sl=None):
    pts = P[i]['pts'] if sl is None else P[i]['pts'][sl]
    X = lambda x: 1 + (x - (352.74 if top else 352.86)) / 40.92
    Y = (lambda y: (427.5 - y) / 40.8) if top else (lambda y: (572.1 - y) / 40.83)
    return sorted((X(x), Y(y)) for x, y in pts)
top = [cv(i, True) for i in (22, 23, 24, 25, 26)]
bottom = [cv(40, False, slice(0, 49)), cv(40, False, slice(48, None))]
def slope(c):
    xs = np.array([p[0] for p in c]); ys = np.array([p[1] for p in c]); return np.max(np.diff(ys) / np.maximum(np.diff(xs), 1e-6))
grades = sorted(top, key=slope) + sorted(bottom, key=slope)
OUT['multigrade'] = {g: char_s(c) for g, c in zip(['00', '0', '1', '2', '3', '4', '5'], grades)}
json.dump(OUT, open('stock_bw.json', 'w'))
for k, v in OUT.items():
    if k == 'multigrade':
        for g, c in v.items(): print('MG', g, 'Dmax %.2f  steepest %.2f  log range(0.04 .. 0.9Dmax) %.2f' % (max(p[1] for p in c), slope(c), next(p[0] for p in c if p[1] >= 0.9 * max(q[1] for q in c)) - next(p[0] for p in c if p[1] >= 0.04 + c[0][1])))
    else:
        print(k, {t: (c[0], c[-1]) for t, c in v['dev'].items()}, 'sens', v['sens'][0], v['sens'][-1], 'mtf' in v, v.get('cal'))
