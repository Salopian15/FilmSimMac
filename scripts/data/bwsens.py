import sys, math, numpy as np; sys.path.insert(0, '.')
from extract2 import *
from vecgraph import words, svg_paths, boxes, axis_labels, num, curves_in
def spec_s(c): return sample(c, steps(math.ceil(c[0][0] / 5) * 5, c[-1][0], 5))
def bw_sens(pdf, page, near, which='lower'):
    """Kodak B&W spectral sensitivity: y labels use bar notation below 0.0 (top-down). Returns (curve D=1.0, curve D=0.3)."""
    P = svg_paths(pdf, page); W = words(pdf, page); f = min(boxes(P), key=lambda b: math.dist((b[0], b[1]), near))
    left, below = axis_labels(W, f)
    ys = sorted(((w['y0'] + w['y1']) / 2, num(w['t'])) for w in left)       # top first
    out, seen0 = [], False
    for p, v in ys:
        out.append((p, -v if seen0 and v != 0 else v))
        if v == 0: seen0 = True
    a, b = np.polyfit([p for p, _ in out], [v for _, v in out], 1)
    xs = [((w['x0'] + w['x1']) / 2, num(w['t'])) for w in below]; xa = robust_fit(xs)
    res = [abs(a * p + b - v) for p, v in out]
    cs = [sorted((xa[0] + xa[1] * x, a * y + b) for x, y in c['pts']) for c in curves_in(P, f, minpts=20)]
    cs = [c for c in cs if c[-1][0] - c[0][0] > 150]
    cs = sorted(cs, key=lambda c: np.mean([q[1] for q in c if 450 < q[0] < 600]))
    print('  ycal labels', out, 'max res %.3f' % max(res), 'curves', len(cs))
    return [spec_s(c) for c in cs]
if __name__ == '__main__':
    for f, pg, near in (('ds3/tmax100.pdf', 8, (75, 498)), ('ds3/dx_ti.pdf', 3, (353, 140)), ('ds/f4017-2016.pdf', 7, (87, 292)), ('ds/f4043_TMax_400-2016.pdf', 7, (362, 470))):
        r = bw_sens(f, pg, near)
        for c in r: print('   ', [(int(x), round(y, 2)) for x, y in c][::4])
