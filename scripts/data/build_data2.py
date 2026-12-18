import sys, json, math; sys.path.insert(0, '.')
import numpy as np
from extract2 import *
exec(open('build_data.py').read().split("# ------------------------------------------------------------------ Fuji vector")[0].split("OUT = {}")[1])
OUT = {}
def kodak_char(pdf, page, near, xbar=False):
    g = graph(pdf, page, near=near, xbar=xbar)
    return {k: char_sample(g['curves'][i]) for k, i in g['labels'].items()}, (g['xrms'], g['yrms'])
def straight(c):
    x = np.array([p[0] for p in c]); y = np.array([p[1] for p in c])
    if len(c) < 4: return True
    b, a = np.polyfit(x, y, 1); return np.sqrt(np.mean((a + b * x - y) ** 2)) < 0.01
def kodak_sens(pdf, page, near):
    g = graph(pdf, page, near=near, join=True)
    cs = [c for c in g['curves'] if (c[-1][0] - c[0][0]) > 40 and not straight(c) and (c[-1][0] - c[0][0]) < 350]
    return {k: spec_sample(c) for k, c in by_peak(cs).items()}
def kodak_mtf(pdf, page, near):
    g = graph(pdf, page, near=near, xlog=True, ylog=True)
    return [(x, round(y / 100, 4)) for x, y in mean_mtf(g['curves'])], {k: [(round(x, 3), round(y / 100, 4)) for x, y in g['curves'][i]] for k, i in g['labels'].items()}
# E100VS
r = {}
r['char'], r['cal'] = kodak_char('ds/e163-Ektachrome_E100VS.pdf', 5, (87, 128), xbar=True)
g = graph('ds/e163-Ektachrome_E100VS.pdf', 5, near=(87, 386)); r['dyes'] = {k: spec_sample(c) for k, c in dyes_by_peak(g['curves']).items()}
r['sens'] = kodak_sens('ds/e163-Ektachrome_E100VS.pdf', 5, (363, 92))
r['mtf'], r['mtf_channels'] = kodak_mtf('ds/e163-Ektachrome_E100VS.pdf', 5, (363, 359))
OUT['e100vs'] = r
# E100G
r = {}
g = graph('ds/e4024-Ektachrome_E100G.pdf', 5, near=(97, 136), minpts=2, minspan=0.1)
cs = g['curves']   # R = 1, B = 4 (labelled); G is split at log H -1.03 into fragments 2 + 3; 0 is an axis stub
r['char'] = {'R': char_sample(cs[1]), 'G': char_sample(sorted(cs[2] + cs[3])), 'B': char_sample(cs[4])}
r['cal'] = (g['xrms'], g['yrms'])
r['sens'] = kodak_sens('ds/e4024-Ektachrome_E100G.pdf', 5, (368, 141))
g = graph('ds/e4024-Ektachrome_E100G.pdf', 5, near=(365, 401), minpts=2, minspan=3)
cs = g['curves']   # fragments split at 521/601/621/680 nm; stitched by matching end points
r['dyes'] = {'yellow': spec_sample(cs[0] + cs[1]), 'magenta': spec_sample(cs[2] + cs[3]),
             'cyan': spec_sample(cs[4] + cs[5]), 'neutral': spec_sample(cs[6] + cs[7])}
OUT['e100g'] = r
# Portra 800 (+ published push curves)
r = {}
r['char'], r['cal'] = kodak_char('ds/e4040_portra_800-2016.pdf', 4, (82, 74))
r['push1'], _ = kodak_char('ds/e4040_portra_800-2016.pdf', 4, (81, 314))
r['push2'], _ = kodak_char('ds/e4040_portra_800-2016.pdf', 4, (358, 71))
r['sens'] = kodak_sens('ds/e4040_portra_800-2016.pdf', 4, (350, 314))
r['mtf'], r['mtf_channels'] = kodak_mtf('ds/e4040_portra_800-2016.pdf', 5, (72, 346))
g = graph('ds/e4040_portra_800-2016.pdf', 5, near=(81, 102), minpts=8)
cs = sorted([c for c in g['curves'] if c[-1][0] - c[0][0] > 150], key=lambda c: -np.mean([q[1] for q in c]))
r['dyes'] = {'neutral': spec_sample(cs[0]), 'dmin': spec_sample(cs[-1])}
OUT['portra800'] = r
json.dump(OUT, open('stock_data2.json', 'w'))
for k, v in OUT.items():
    print(k, {g: (list(v[g].keys()) if isinstance(v[g], dict) else len(v[g])) for g in v if g not in ('mtf_channels',)}, 'cal', v.get('cal'))
