import sys, json, math
sys.path.insert(0, '.')
import numpy as np
from extract2 import *
from raster import load, gridlines, Cal, single_curve, track, track2, resample

OUT = {}
def lin(pairs):
    p = np.array(pairs, float); b, a = np.polyfit(p[:, 0], p[:, 1], 1); return lambda v: a + b * v
def logc(pairs):
    p = np.array(pairs, float); b, a = np.polyfit(p[:, 0], np.log10(p[:, 1]), 1); return lambda v: 10 ** (a + b * v)

def vec_curve(P, idx, X, Y):
    return sorted((X(x), Y(y)) for x, y in P[idx]['pts'])

def char_sample(c): return sample(c, steps(math.ceil(c[0][0] * 20) / 20, c[-1][0], 0.05))
def spec_sample(c): return sample(c, steps(math.ceil(c[0][0] / 5) * 5, c[-1][0], 5))
def mtf_sample(c):
    xs = [10 ** v for v in steps(math.log10(c[0][0]) + 1e-6, math.log10(c[-1][0]), 0.04)]
    return sample(c, xs)

def by_peak(curves):
    out = {}
    for c in curves:
        pk = max(c, key=lambda p: p[1])[0]
        out['blue' if pk < 500 else ('green' if pk < 600 else 'red')] = c
    return out
def dyes_by_peak(curves):
    out = {}
    for c in curves:
        if min(p[1] for p in c) > 0.55: out['neutral'] = c; continue
        pk = max(c, key=lambda p: p[1])[0]
        out['yellow' if pk < 500 else ('magenta' if pk < 600 else 'cyan')] = c
    return out
def mean_mtf(curves):
    lo = max(c[0][0] for c in curves); hi = min(c[-1][0] for c in curves)
    xs = [10 ** v for v in steps(math.log10(lo) + 1e-6, math.log10(hi), 0.04)]
    return [(round(x, 3), round(10 ** np.mean([math.log10(interp(c, x)) for c in curves]), 4)) for x in xs]

# ------------------------------------------------------------------ Fuji vector: Velvia 100, Astia 100F
def fuji_vector(pdf, page, char, sens, mtf, dyes):
    P = svg_paths(pdf, page)
    r = {'char': {}, 'sens': {}, 'dyes': {}}
    X, Y = lin(char['x']), lin(char['y'])
    for k, i in char['ids'].items(): r['char'][k] = char_sample(vec_curve(P, i, X, Y))
    X, Y = lin(sens['x']), lin(sens['y'])
    for k, i in sens['ids'].items(): r['sens'][k] = spec_sample(vec_curve(P, i, X, Y))
    X, Y = logc(mtf['x']), logc(mtf['y'])
    r['mtf'] = [(x, round(y / 100, 4)) for x, y in mtf_sample(vec_curve(P, mtf['id'], X, Y))]
    X, Y = lin(dyes['x']), lin(dyes['y'])
    for k, i in dyes['ids'].items(): r['dyes'][k] = spec_sample(vec_curve(P, i, X, Y))
    return r

OUT['velvia100'] = fuji_vector('ds/velvia_100_datasheet.pdf', 8,
    char=dict(ids=dict(R=48, G=47, B=49), x=[(107.57, -3), (151.63, -2), (194.83, -1), (238.32, 0), (281.8, 1)],
              y=[(326.29, .5), (304.59, 1), (282.75, 1.5), (261.13, 2), (239.57, 2.5), (217.74, 3), (195.66, 3.5)]),
    sens=dict(ids=dict(blue=59, green=60, red=61), x=[(347.05, 400), (405.68, 500), (463.76, 600), (521.8, 700)], y=[(205.13, 1), (262.76, 0), (320.39, -1)]),
    mtf=dict(id=78, x=[(145.76, 5), (170.91, 10), (197.11, 20), (229.78, 50), (255.2, 100)],
             y=[(462.39, 100), (474.2, 70), (485.98, 50), (502.77, 30), (517.02, 20), (541.11, 10), (552.89, 7), (564.93, 5), (581.21, 3)]),
    dyes=dict(ids=dict(a=19, b=20, c=21), x=[(344.97, 400), (404.43, 500), (463.32, 600), (522.19, 700)], y=[(477.73, 1), (537.27, .5), (596.8, 0)]))
OUT['astia100f'] = fuji_vector('ds/astia_100f_datasheet.pdf', 8,
    char=dict(ids=dict(R=24, B=25, G=26), x=[(105.72, -3), (149.76, -2), (192.96, -1), (236.46, 0), (279.84, 1)],
              y=[(349.68, .5), (328.26, 1), (306.12, 1.5), (284.46, 2), (262.92, 2.5), (241.08, 3), (219.07, 3.5)]),
    sens=dict(ids=dict(blue=36, green=37, red=38), x=[(347.94, 400), (407.4, 500), (466.26, 600), (525.12, 700)], y=[(228.18, 1), (286.26, 0)]),
    mtf=dict(id=55, x=[(144.72, 5), (168.06, 10), (192.3, 20), (222.54, 50), (246.12, 100)],
             y=[(487.8, 100), (499.62, 70), (511.38, 50), (528.12, 30), (542.34, 20), (566.34, 10), (578.1, 7), (590.1, 5), (606.36, 3)]),
    dyes=dict(ids=dict(yellow=64, magenta=65, cyan=66), x=[(348.54, 400), (407.94, 500), (466.86, 600), (525.72, 700)], y=[(500.28, 1), (559.8, .5)]))
for k in ('velvia100',):
    OUT[k]['dyes'] = {n: c for n, c in dyes_by_peak(list(OUT[k]['dyes'].values())).items()}

# ------------------------------------------------------------------ Raster: Velvia 50
def rcurves(ink, seeds, box, xcal, ycal, xs_data, xranges=None, tol=7):
    H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
    tr = track2(ink, seeds, box[0], box[1], box[2], box[3], mask_rows=H, mask_cols=V, tol=tol, xranges=xranges)
    return {k: resample(v, xcal, ycal, xs_data(k)) for k, v in tr.items()}

v = {}
ink = load('ds/img/v50-002.png', True)
xc = Cal([(594, -2), (960, -1), (1329, 0), (1696, 1)]); yc = Cal([(1512, 0), (1327, .5), (1142, 1), (955, 1.5), (772, 2), (586, 2.5), (404, 3)])
v['char'] = rcurves(ink, dict(R=(300, 276), G=(300, 106), B=(300, 143)), (232, 1872, 45, 1506), xc, yc,
                    lambda k: steps(-2.8, 1.1, 0.05))
# B (dashed) is tracked until it joins the R/G band; beyond that the three lines coincide on the plot.
bown = {x: y for x, y in v['char']['B']}
r_, g_ = dict(v['char']['R']), dict(v['char']['G'])
v['char']['B'] = [(x, round(bown[x] if x in bown and x <= -1.75 else (r_[x] + g_[x]) / 2, 4)) for x in sorted(r_) if x in g_]
ink = load('ds/img/v50-003.png', True)
xc = Cal([(286, 400), (769, 500), (1255, 600), (1732, 700)]); yc = Cal([(48, 2), (524, 1), (1006, 0), (1488, -1)])
v['sens'] = rcurves(ink, dict(blue=(527, 726), green=(1002, 736), red=(1494, 741)), (198, 1812, 55, 1480), xc, yc,
                    lambda k: steps(380, 700, 5), xranges=dict(blue=(196, 790), green=(690, 1215), red=(1130, 1715)))
ink = load('ds/img/v50-001.png', True)
xc = Cal([(286, 400), (766, 500), (1248, 600), (1728, 700)]); yc = Cal([(1218, 0), (740, .5), (260, 1)])
H_, V_ = gridlines(ink, 0, 0.5), gridlines(ink, 1, 0.5)
tr = track2(ink, dict(yellow=(512, 260), magenta=(983, 260), cyan=(1536, 260)), 198, 1815, 25, 1212, mask_rows=H_, mask_cols=V_, tol=7)
tr2 = track2(ink, dict(yellow=(670, 624)), 198, 1815, 25, 1212, mask_rows=H_, mask_cols=V_, tol=5, xranges=dict(yellow=(514, 1815)))
tr['yellow'] = sorted([p for p in tr['yellow'] if p[0] <= 513] + tr2['yellow'])
tr3 = track2(ink, dict(magenta=(1488, 1141)), 198, 1815, 25, 1212, mask_rows=H_, mask_cols=V_, tol=5, xranges=dict(magenta=(1206, 1815)))
tr['magenta'] = sorted([p for p in tr['magenta'] if p[0] <= 1205] + tr3['magenta'])
v['dyes'] = {k: resample(p, xc, yc, steps(380, 720, 5)) for k, p in tr.items()}
ink = load('ds/img/v50-000.png', True)
xc = Cal([(204, 1), (667, 5), (872, 10), (1071, 20), (1338, 50), (1536, 100)], log=True)
yc = Cal([(169, 100), (265, 70), (368, 50), (541, 30), (634, 20), (832, 10), (939, 7), (1034, 5), (1194, 3)], log=True)
m = rcurves(ink, dict(mtf=(400, 140)), (210, 1730, 55, 700), xc, yc, lambda k: [10 ** u for u in steps(0.05, 1.85, 0.04)])
v['mtf'] = [(round(a, 3), round(b / 100, 4)) for a, b in m['mtf']]
OUT['velvia50'] = v

# ------------------------------------------------------------------ Raster stencils + vector: Provia 100F
p = {'char': {}, 'dyes': {}}
xc = Cal([(220, -3), (313, -2.5), (406, -2), (500, -1.5), (592, -1), (687, -.5), (781, 0), (874, .5), (967, 1)])
yc = Cal([(782, 0), (688, .5), (594, 1), (502, 1.5), (410, 2), (316, 2.5), (223, 3), (131, 3.5), (37, 4)])
layers = {'G': 1, 'R': 2, 'B': 3}
raw = {}
for k, n in layers.items():
    ink = load(f'ds/img/prov-00{n}.png', True)
    pts = single_curve(ink[:, ::-1], 1004 - 990, 1004 - 128, 30, 800)      # trace from the toe (right) end
    raw[k] = resample([(1003 - x, y) for x, y in pts], xc, yc, steps(-3.4, 1.0, 0.05))
for k in raw:      # the legend samples (D 0.5-0.9, far left) live in the same colour layers
    raw[k] = [(x, y) for x, y in raw[k] if not (x < -2.5 and y < 2.6)]
    first = raw[k][0][1] if raw[k] else None
    raw[k] = [(x, first) for x in steps(-3.4, raw[k][0][0] - 0.05, 0.05)] + raw[k]
for k in 'RGB':   # green/blue are only drawn where they separate from red
    own = dict(raw[k]); rr = dict(raw['R'])
    ox = sorted(own)
    def val(x):
        if x in own: return own[x]
        if x < -2.0:   # shoulder: the curve is drawn separately here, so bridge gaps from its own points
            return float(np.interp(x, ox, [own[o] for o in ox]))
        return rr.get(x)
    p['char'][k] = [(x, round(val(x), 4)) for x, _ in raw['R']]
xc = Cal([(163, 400), (414, 500), (656, 600), (904, 700)]); yc = Cal([(628, 0), (380, .5), (127, 1)])
for k, n in {'yellow': 6, 'magenta': 7, 'cyan': 8}.items():
    ink = load(f'ds/img/prov-00{n}.png', True)
    p['dyes'][k] = resample(single_curve(ink, 113, 950, 100, 640), xc, yc, steps(385, 715, 5))
ink = load('ds/img/prov-004.png', True)
xc = Cal([(134, 1), (366, 5), (462, 10), (566, 20), (692, 50), (790, 100), (892, 200)], log=True)
yc = Cal([(90, 100), (140, 70), (190, 50), (258, 30), (320, 20), (418, 10), (466, 7), (516, 5), (585, 3), (644, 2)], log=True)
m = rcurves(ink, dict(mtf=(250, 92)), (136, 900, 30, 660), xc, yc, lambda k: [10 ** u for u in steps(0.05, 1.8, 0.04)])
p['mtf'] = [(round(a, 3), round(b / 100, 4)) for a, b in m['mtf']]
P = svg_paths('ds/provia_100f_datasheet.pdf', 6)
X = lin([(349.62, 400), (409.02, 500), (468.42, 600), (527.82, 700)]); Y = lin([(203.7, 1), (263.1, 0), (322.5, -1)])
p['sens'] = {k: spec_sample(vec_curve(P, i, X, Y)) for k, i in {'red': 13, 'green': 14, 'blue': 15}.items()}
OUT['provia100f'] = p

# ------------------------------------------------------------------ Kodak vector (auto-calibrated)
def kodak(pdf, page, char=None, sens=None, dyes=None, mtf=None, xbar=False, neg=False):
    r = {}
    if char:
        g = graph(pdf, page, near=char, xbar=xbar)
        r['char'] = {k: char_sample(g['curves'][i]) for k, i in g['labels'].items()}
        r['cal'] = (g['xrms'], g['yrms'])
    if sens:
        g = graph(pdf, page if not isinstance(sens, tuple) or len(sens) == 2 else sens[2], near=sens[:2])
        r['sens'] = {k: spec_sample(c) for k, c in by_peak(g['curves']).items()}
    if dyes:
        pg, near = dyes
        g = graph(pdf, pg, near=near)
        if neg:
            cs = sorted(g['curves'], key=lambda c: -np.mean([q[1] for q in c]))
            r['dyes'] = {'neutral': spec_sample(cs[0]), 'dmin': spec_sample(cs[1])}
        else:
            r['dyes'] = {k: spec_sample(c) for k, c in dyes_by_peak(g['curves']).items()}
    if mtf:
        pg, near = mtf
        g = graph(pdf, pg, near=near, xlog=True, ylog=True)
        r['mtf'] = [(x, round(y / 100, 4)) for x, y in mean_mtf(g['curves'])]
        r['mtf_channels'] = {k: [(round(x, 3), round(y / 100, 4)) for x, y in g['curves'][i]] for k, i in g['labels'].items()}
    return r

OUT['e100'] = kodak('ds/e4000_ektachrome_100.pdf', 3, char=(369, 359), sens=(74, 107, 4), dyes=(4, (71, 350)), mtf=(3, (358, 127)))
OUT['portra400'] = kodak('ds/e4050_portra_400-2016.pdf', 4, char=(81, 103), sens=(76, 343), dyes=(4, (357, 104)), mtf=(4, (348, 345)), neg=True)
OUT['portra160'] = kodak('ds/e4051_Portra_160-2016.pdf', 4, char=(81, 102), sens=(74, 348), dyes=(4, (355, 101)), mtf=(4, (349, 350)), neg=True)
OUT['ektar100'] = kodak('ds/e4046_ektar_100-2016.pdf', 4, char=(81, 108), sens=(74, 357), dyes=(4, (357, 106)), mtf=(4, (348, 358)), neg=True)
OUT['gold200'] = kodak('ds/E7022_Gold_200-2016.pdf', 4, char=(82, 101), dyes=(4, (357, 103)), xbar=True, neg=True)
# Gold 200 sensitivities: fragments broken by label boxes, assigned by hand
g = graph('ds/E7022_Gold_200-2016.pdf', 4, near=(75, 347), join=True)
fr = [c for c in g['curves'] if len(c) > 10]
def frag(lo, hi): return [c for c in fr if abs(c[0][0] - lo) < 6 and abs(c[-1][0] - hi) < 6][0]
gold = {'blue': frag(368, 418) + frag(428, 508), 'green': frag(378, 448) + frag(458, 598), 'red': frag(388, 458) + frag(483, 688)}
OUT['gold200']['sens'] = {k: spec_sample(sorted(v)) for k, v in gold.items()}
# ENDURA Premier paper
e = kodak('ds/e4070_endura_premier.pdf', 4, sens=(351, 316))
g = graph('ds/e4070_endura_premier.pdf', 4, near=(365, 73))
long3 = sorted(range(len(g['curves'])), key=lambda i: -len(g['curves'][i]))[:3]
lab = {k: i for k, i in g['labels'].items() if i in long3}
if len(lab) < 3:   # fall back to order at Dmax: R highest? report for inspection
    order = sorted(long3, key=lambda i: -g['curves'][i][-1][1])
    lab = dict(zip('RGB', order))
e['char'] = {k: char_sample(g['curves'][i]) for k, i in lab.items()}
g = graph('ds/e4070_endura_premier.pdf', 5, near=(89, 51))
e['dyes'] = {k: spec_sample(c) for k, c in dyes_by_peak(g['curves']).items()}
OUT['endura_premier'] = e

# ------------------------------------------------------------------ Raster: VISION3 250D dye shapes
OUT['vision3_250d'] = {'dyes': json.load(open('v3dyes.json'))}   # traced by v3dyes.py

json.dump(OUT, open('stock_data.json', 'w'))
for k, v in OUT.items():
    s = []
    for g in ('char', 'sens', 'dyes'):
        if g in v: s.append(f"{g}:" + ",".join(f"{n}[{len(c)}]" for n, c in v[g].items()))
    if 'mtf' in v: s.append(f"mtf[{len(v['mtf'])}]")
    print(k, ' '.join(s))
