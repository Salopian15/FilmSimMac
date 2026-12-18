import sys, subprocess, json, numpy as np, xml.etree.ElementTree as ET; sys.path.insert(0, '.')
from vecgraph_tree import *
from vecgraph import bbox
def filled(pdf, page):
    svg = subprocess.run(['pdftocairo', '-svg', '-f', str(page), '-l', str(page), pdf, '-'], capture_output=True, text=True).stdout
    root = ET.fromstring(svg); out = []
    def walk(el, M, fill):
        if el.tag in (NS+'defs', NS+'symbol', NS+'clipPath', NS+'mask'): return
        M2 = mul(M, parse_tf(el.get('transform'))); fl = el.get('fill', fill)
        if el.tag == NS + 'path':
            for sp in path_points(el.get('d', ''), M2): out.append((fl, sp))
        for ch in el: walk(ch, M2, fl)
    walk(root, [1,0,0,1,0,0], None); return out
def centreline(polys, x0, x1, step=0.4):
    """Each outline polygon: for every x, the mean of its edge crossings is the stroke centre."""
    pts = []
    for poly in polys:
        n = len(poly)
        xs = np.arange(max(x0, min(p[0] for p in poly)), min(x1, max(p[0] for p in poly)), step)
        for x in xs:
            ys = []
            for k in range(n):
                (ax, ay), (bx, by) = poly[k], poly[(k + 1) % n]
                if (ax - x) * (bx - x) <= 0 and ax != bx: ys.append(ay + (by - ay) * (x - ax) / (bx - ax))
            if len(ys) >= 2: pts.append((x, (min(ys) + max(ys)) / 2))
    pts.sort(); return pts
F = filled('ds/vision3_500t.pdf', 3)
col = {'cyan': '87.843323%', 'magenta': '41.175842%', 'yellow': '23.136902%', 'neutral': 'rgb(0%, 0%, 0%)'}
def lin(pairs): p = np.array(pairs); b, a = np.polyfit(p[:, 0], p[:, 1], 1); return lambda v: a + b * v
X = lin([(243.8, 400), (273.6, 500), (303.5, 600), (333.3, 700), (363.1, 800)])
Y = lin([(488.9, 1.8), (511.2, 1.4), (536.1, 1.0), (559.8, 0.6), (583.2, 0.2), (607.0, -0.2)])
dyes = {}
for k, c in col.items():
    polys = [sp for fl, sp in F if fl and c in fl and len(sp) > 8 and 242 < bbox(sp)[0] and bbox(sp)[2] < 366 and 480 < bbox(sp)[1] and bbox(sp)[3] < 612]
    cl = centreline(polys, 243.8, 363.1)
    d = sorted((X(x), Y(y)) for x, y in cl)
    wl = np.arange(400, 801, 5); xs = np.array([p[0] for p in d]); ys = np.array([p[1] for p in d])
    # median-filter duplicates per wavelength bin, then interpolate
    vals = [(float(w), float(np.median(ys[np.abs(xs - w) < 1.5]))) for w in wl if np.any(np.abs(xs - w) < 1.5)]
    dyes[k] = vals
    print(k, len(polys), 'polys ->', len(vals), 'samples; peak', max(vals, key=lambda p: p[1]))
X2 = lin([(62.2, 250), (86.7, 350), (110.5, 450), (134.3, 550), (158.5, 650), (181.2, 750)])
Y2 = lin([(487.6, 4), (517.5, 3), (549.0, 2), (578.1, 1), (607.2, 0)])
sens = {}
for k, c in {'red': '87.843323%', 'green': '41.175842%', 'blue': '23.136902%'}.items():
    polys = [sp for fl, sp in F if fl and c in fl and len(sp) > 30 and bbox(sp)[2] < 200 and bbox(sp)[1] > 480]
    cl = centreline(polys, 60, 200)
    d = sorted((X2(x), Y2(y)) for x, y in cl)
    xs = np.array([p[0] for p in d]); ys = np.array([p[1] for p in d])
    sens[k] = [(float(w), float(np.median(ys[np.abs(xs - w) < 2]))) for w in np.arange(380, 731, 5) if np.any(np.abs(xs - w) < 2)]
    print('sens', k, len(sens[k]), 'range', sens[k][0][0], sens[k][-1][0], 'peak', max(sens[k], key=lambda p: p[1]))
json.dump(dict(dyes=dyes, sens=sens), open('v5t_p3.json', 'w'))
