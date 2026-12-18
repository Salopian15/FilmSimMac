import sys, json, math
sys.path.insert(0, '.')
from vecgraph import *

def robust_fit(points, log=False, barneg=False, tol=None):
    """Least-squares axis fit, dropping labels that don't fit (stray corner labels, typos)."""
    pts = list(points)
    while True:
        a, b, rms, fixed = fit(pts, log, barneg)
        res = [abs(a + b * p - (math.log10(v) if log else v)) for p, v in fixed]
        worst = max(range(len(res)), key=lambda i: res[i])
        lim = tol if tol is not None else (0.02 if log else 0.02 * (max(v for _, v in fixed) - min(v for _, v in fixed)))
        if res[worst] <= lim or len(pts) <= 3: return a, b, rms, fixed
        bad = fixed[worst]
        pts = [p for p in pts if not (abs(p[0] - bad[0]) < 1e-6)]

def chains(curves, gap=3.0):
    """Join stroked segments whose endpoints touch into continuous curves (dashed lines, split paths)."""
    segs = [list(c['pts']) for c in curves]
    out = []
    while segs:
        cur = segs.pop(0)
        changed = True
        while changed:
            changed = False
            for i, s in enumerate(segs):
                d = [math.dist(cur[-1], s[0]), math.dist(cur[-1], s[-1]), math.dist(cur[0], s[-1]), math.dist(cur[0], s[0])]
                k = min(range(4), key=lambda j: d[j])
                if d[k] < gap:
                    if k == 0: cur = cur + s
                    elif k == 1: cur = cur + s[::-1]
                    elif k == 2: cur = s + cur
                    else: cur = s[::-1] + cur
                    segs.pop(i); changed = True; break
        out.append(cur)
    return out

def graph(pdf, page, box_index=None, near=None, xlog=False, ylog=False, xbar=False, minpts=8, join=False, minspan=20):
    P = svg_paths(pdf, page); W = words(pdf, page)
    bx = boxes(P)
    f = bx[box_index] if box_index is not None else min(bx, key=lambda b: math.dist((b[0], b[1]), near))
    left, below = axis_labels(W, f)
    ypts = [((w['y0'] + w['y1']) / 2, num(w['t'])) for w in left]
    xpts = [((w['x0'] + w['x1']) / 2, num(w['t'])) for w in below]
    if xlog: xpts = [p for p in xpts if p[1] > 0]
    if ylog: ypts = [p for p in ypts if p[1] > 0]
    xc = robust_fit(xpts, xlog, xbar); yc = robust_fit(ypts, ylog)
    cs = curves_in(P, f, minpts=2 if join else minpts)
    polys = chains(cs) if join else [c['pts'] for c in cs]
    polys = [p for p in polys if (max(q[0] for q in p) - min(q[0] for q in p)) > minspan]
    X = lambda x: 10 ** (xc[0] + xc[1] * x) if xlog else xc[0] + xc[1] * x
    Y = lambda y: 10 ** (yc[0] + yc[1] * y) if ylog else yc[0] + yc[1] * y
    data = [sorted([(X(x), Y(y)) for x, y in p]) for p in polys]
    # labels inside the frame (R, G, B, Cyan, ...) mapped to nearest curve
    inside = [w for w in W if f[0] < w['x0'] < f[2] and f[1] < w['y0'] < f[3]]
    labels = {}
    for w in inside:
        t = w['t'].strip()
        if t in ('R', 'G', 'B'):
            cx, cy = (w['x0'] + w['x1']) / 2, (w['y0'] + w['y1']) / 2
            best = min(range(len(polys)), key=lambda i: min(math.dist((cx, cy), q) for q in polys[i]))
            labels.setdefault(t, best)
    return dict(frame=f, curves=data, labels=labels, xrms=xc[2], yrms=yc[2], xlabels=xc[3], ylabels=yc[3])

def interp(c, x):
    if x < c[0][0] - 1e-6 or x > c[-1][0] + 1e-6: return None
    for (x0, y0), (x1, y1) in zip(c, c[1:]):
        if x0 <= x <= x1: return y0 if x1 == x0 else y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    return c[-1][1]

def sample(c, xs, nd=4):
    return [(round(x, 4), round(interp(c, x), nd)) for x in xs if interp(c, x) is not None]

def steps(lo, hi, d): 
    n = int(math.floor((hi - lo) / d + 1e-9)); return [lo + i * d for i in range(n + 1)]
