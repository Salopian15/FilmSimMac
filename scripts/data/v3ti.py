"""KODAK VISION3 50D / 250D / 200T technical data (H-1-520xt, 2015, vector) -> stock_v3ti.json."""
import sys, math, json, numpy as np; sys.path.insert(0, '.')
from extract2 import *
from vecgraph import words, svg_paths, boxes, NUM, num, curves_in
def char_s(c): return sample(c, steps(math.ceil(c[0][0] * 20) / 20, c[-1][0], 0.05))
def spec_s(c): return sample(c, steps(math.ceil(c[0][0] / 5) * 5, c[-1][0], 5))
def at_right(c): return c[-1][1]
def by_peak(curves):
    out = {}
    for c in curves:
        pk = max(c, key=lambda p: p[1])[0]
        out['blue' if pk < 500 else ('green' if pk < 600 else 'red')] = c
    return out
def dyes_by_peak(curves):
    out = {}
    for c in curves:
        pk = max(c, key=lambda p: p[1])[0]
        out['yellow' if pk < 500 else ('magenta' if pk < 600 else 'cyan')] = c
    return out
OUT = {}
for name in ('v50d_ti', 'v250d_ti', 'v200t_ti'):
    pdf = f'ds3/{name}.pdf'; r = {}
    # ---- sensitometry: x labels are camera stops; 1 stop = log10(2). Stop 0 = normal exposure.
    P4 = svg_paths(pdf, 4); B = boxes(P4)
    sb = min(B, key=lambda b: math.dist((b[0], b[1]), (356, 122)))
    g = graph(pdf, 4, near=sb[:2])
    cs = sorted([c for c in g['curves'] if c[-1][0] - c[0][0] > 10], key=at_right)
    assert len(cs) == 3, len(cs)
    r['char'] = {k: char_s([(x * math.log10(2), y) for x, y in c]) for k, c in zip('RGB', cs)}
    r['char_cal'] = (g['xrms'], g['yrms'])
    # ---- spectral sensitivity
    gb = min(B, key=lambda b: math.dist((b[0], b[1]), (352, 514)))
    g = graph(pdf, 4, near=gb[:2], minpts=2, minspan=3)
    sc = [[q for q in c if q[1] > 0.05] for c in g['curves'] if len(c) > 20]
    r['sens'] = {k: spec_s(c) for k, c in by_peak(sc).items()}
    # ---- granularity (left axis density, right axis log sigma)
    gg = min(B, key=lambda b: b[0] + b[1]); W = words(pdf, 4)
    left = [((w['y0'] + w['y1']) / 2, num(w['t'])) for w in W if NUM.match(w['t']) and gg[0] - 30 < w['x1'] <= gg[0] + 2 and gg[1] - 8 < (w['y0'] + w['y1']) / 2 < gg[3] + 8]
    right = sorted(((w['y0'] + w['y1']) / 2, math.log10(num(w['t']))) for w in W if NUM.match(w['t']) and gg[2] - 2 < w['x0'] < gg[2] + 30 and gg[1] - 5 < w['y0'] < gg[3] + 5)
    below = [((w['x0'] + w['x1']) / 2, num(w['t'])) for w in W if NUM.match(w['t']) and gg[3] - 2 < w['y0'] < gg[3] + 22 and gg[0] - 15 < (w['x0'] + w['x1']) / 2 < gg[2] + 15]
    ya = robust_fit(left); xa = robust_fit(below)
    Yd = lambda y: ya[0] + ya[1] * y; X = lambda x: xa[0] + xa[1] * x
    ry = np.array([p[0] for p in right]); rv = np.array([p[1] for p in right])
    Ys = lambda y: 10 ** np.interp(y, ry, rv)
    cs = [c for c in curves_in(P4, gg, minpts=20)]
    thick = sorted({c['sw'] for c in cs}) ; dashed = [c for c in cs if c['dash']]
    if dashed: gran = dashed; dens = [c for c in cs if not c['dash']]
    else: gran = [c for c in cs if c['sw'] == max(thick)]; dens = [c for c in cs if c['sw'] == min(thick)]
    dens = sorted([sorted((X(x), Yd(y)) for x, y in c['pts']) for c in dens], key=at_right)
    gran = sorted([sorted((X(x), float(Ys(y))) for x, y in c['pts']) for c in gran], key=at_right)
    r['gran'] = {k: {'density': char_s(d), 'sigma': [(a, round(b, 5)) for a, b in sample(s, steps(math.ceil(s[0][0] * 20) / 20, s[-1][0], 0.05), 5)]} for k, d, s in zip('RGB', dens, gran)}
    # ---- MTF (page 3)
    P3 = svg_paths(pdf, 3); mb = boxes(P3)
    mb = [b for b in mb if b[0] > 300]
    g = graph(pdf, 3, near=mb[0][:2], xlog=True, ylog=True)
    r['mtf_channels'] = {k: [(round(x, 3), round(y / 100, 4)) for x, y in g['curves'][i]] for k, i in g['labels'].items()}
    if len(r['mtf_channels']) < 3:
        order = sorted(range(len(g['curves'])), key=lambda i: interp(g['curves'][i], 30) or 0)   # R lowest at 30 c/mm
        r['mtf_channels'] = {k: [(round(x, 3), round(y / 100, 4)) for x, y in g['curves'][i]] for k, i in zip('RGB', order)}
    # ---- dyes (page 5): C/M/Y peak-normalised, midscale neutral (net of D-min), D-min (dashed)
    g = graph(pdf, 5, near=(80, 170), minpts=2, minspan=3)
    cs = [c for c in g['curves'] if len(c) > 20]
    neutral = max(cs, key=lambda c: max(q[1] for q in c))
    dmin = [c for c in cs if max(q[1] for q in c) < 0.95]; assert len(dmin) == 1
    dyes = [c for c in cs if c is not neutral and c is not dmin[0]]; assert len(dyes) == 3
    v = lambda c, w: interp(c, w)
    r['dyes'] = {**{k: spec_s(c) for k, c in dyes_by_peak(dyes).items()}, 'neutral': spec_s(neutral), 'dmin': spec_s(dmin[0])}
    OUT[name.split('_')[0]] = r
    print(name, 'char cal', r['char_cal'], {k: (c[0], c[-1]) for k, c in r['char'].items()})
    print('  sens', {k: (c[0][0], c[-1][0], max(q[1] for q in c)) for k, c in r['sens'].items()})
    print('  dyes', {k: (c[0][0], c[-1][0], round(max(q[1] for q in c), 3), v(c, 450), v(c, 650)) for k, c in r['dyes'].items()})
    print('  mtf', {k: (c[0], c[-1], interp(c, 30)) for k, c in r['mtf_channels'].items()})
    print('  gran', {k: (round(v['sigma'][0][1], 4), round(min(q[1] for q in v['sigma']), 4), round(max(q[1] for q in v['sigma']), 4)) for k, v in r['gran'].items()})
json.dump(OUT, open('stock_v3ti.json', 'w'))
# ---- KODAK VISION Color Print Film 2383 (H-1-2383t, 2015, vector)
pdf = 'ds3/k2383.pdf'; r = {}
g = graph(pdf, 5, near=(96, 83))
r['char'] = {k: char_s(g['curves'][i]) for k, i in g['labels'].items()}; r['char_cal'] = (g['xrms'], g['yrms'])
g = graph(pdf, 6, near=(74, 56), minpts=2, minspan=3)
# main lobes only (the short 360-400 nm UV fragments are cut by the printer's 2B filter)
main = [c for c in g['curves'] if len(c) > 50]
r['sens'] = {k: spec_s([q for q in c if q[1] > -2.9]) for k, c in by_peak(main).items()}
g = graph(pdf, 6, near=(358, 56), minpts=2, minspan=3)
cs = [c for c in g['curves'] if len(c) > 50]
neutral = max(cs, key=lambda c: max(q[1] for q in c))
r['dyes'] = {**{k: spec_s(c) for k, c in dyes_by_peak([c for c in cs if c is not neutral]).items()}, 'neutral': spec_s(neutral)}
g = graph(pdf, 5, near=(84, 390), xlog=True, ylog=True)
r['mtf_channels'] = {k: [(round(x, 3), round(y / 100, 4)) for x, y in g['curves'][i]] for k, i in g['labels'].items()}
OUT['k2383'] = r
print('2383', r['char_cal'], {k: (c[0], c[-1]) for k, c in r['char'].items()})
print('  sens', {k: (c[0], c[-1], max(q[1] for q in c)) for k, c in r['sens'].items()})
print('  dyes', {k: (c[0][0], c[-1][0], round(max(q[1] for q in c), 3)) for k, c in r['dyes'].items()})
json.dump(OUT, open('stock_v3ti.json', 'w'))
