"""Generic extractor for vector graphs in PDF data sheets.
Finds plot frames (rectangles), calibrates axes from the numeric tick labels printed next to them
(pdftotext -bbox gives their positions), and returns every curve-like stroked path inside each frame."""
import re, subprocess, json, math, sys, html
from collections import defaultdict

def svg_paths(pdf, page):
    svg = subprocess.run(['pdftocairo', '-svg', '-f', str(page), '-l', str(page), pdf, '-'], capture_output=True, text=True).stdout
    body = re.sub(r'<defs>.*?</defs>', '', svg, flags=re.S)
    out = []
    for m in re.finditer(r'<path([^>]*)/>', body):
        a = m.group(1)
        if 'stroke=' not in a or 'stroke="none"' in a: continue
        d = re.search(r' d="([^"]*)"', a).group(1)
        tr = re.search(r'transform="matrix\(([^)]*)\)"', a)
        M = [float(x) for x in re.split(r'[ ,]+', tr.group(1).strip())] if tr else [1,0,0,1,0,0]
        T = lambda x, y: (M[0]*x + M[2]*y + M[4], M[1]*x + M[3]*y + M[5])
        toks = re.findall(r'[MLCZ]|-?[\d.]+(?:e-?\d+)?', d)
        subpaths, pts, i, cmd, cur = [], [], 0, None, (0, 0)
        while i < len(toks):
            t = toks[i]
            if t in 'MLCZ':
                cmd = t; i += 1
                if cmd == 'M' and pts: subpaths.append(pts); pts = []
                if cmd == 'Z': continue
            n = 6 if cmd == 'C' else 2
            v = [float(x) for x in toks[i:i+n]]; i += n
            if cmd == 'C':
                p0, p1, p2, p3 = cur, T(v[0], v[1]), T(v[2], v[3]), T(v[4], v[5])
                for k in range(1, 9):
                    s = k/8; u = 1-s
                    pts.append(tuple(u**3*p0[j] + 3*u*u*s*p1[j] + 3*u*s*s*p2[j] + s**3*p3[j] for j in range(2)))
                cur = p3
            else:
                cur = T(v[0], v[1]); pts.append(cur)
        if pts: subpaths.append(pts)
        col = re.search(r'stroke="([^"]*)"', a); sw = re.search(r'stroke-width="([^"]*)"', a)
        dm = re.search(r'stroke-dasharray="([^"]*)"', a); dash = dm.group(1) if dm else ''
        for sp in subpaths:
            out.append(dict(pts=sp, color=col.group(1) if col else None, sw=float(sw.group(1)) if sw else 1.0, dash=dash))
    return out

def words(pdf, page):
    xml = subprocess.run(['pdftotext', '-bbox', '-f', str(page), '-l', str(page), pdf, '-'], capture_output=True, text=True).stdout
    w = []
    for m in re.finditer(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">([^<]*)</word>', xml):
        w.append(dict(x0=float(m[1]), y0=float(m[2]), x1=float(m[3]), y1=float(m[4]), t=html.unescape(m[5])))
    return w

def bbox(p): xs=[a[0] for a in p]; ys=[a[1] for a in p]; return min(xs), min(ys), max(xs), max(ys)

def frames(paths, minsize=80):
    """Axis-aligned rectangles: closed 4/5-point paths, or the union of a stroked box."""
    fr = []
    for p in paths:
        pts = p['pts']
        if len(pts) in (4, 5) or (len(pts) == 6 and pts[0] == pts[-1]):
            x0, y0, x1, y1 = bbox(pts)
            if x1 - x0 > minsize and y1 - y0 > minsize and all(min(abs(a[0]-x0), abs(a[0]-x1)) < 0.6 and min(abs(a[1]-y0), abs(a[1]-y1)) < 0.6 for a in pts):
                if not any(abs(f[0]-x0) < 1 and abs(f[1]-y0) < 1 and abs(f[2]-x1) < 1 and abs(f[3]-y1) < 1 for f in fr):
                    fr.append((x0, y0, x1, y1))
    return fr

NUM = re.compile(r'^[−\-–]?\d+(?:\.\d+)?$')
def num(t): return float(t.replace('−', '-').replace('–', '-'))

def axis_labels(ws, f):
    x0, y0, x1, y1 = f
    left = [w for w in ws if NUM.match(w['t']) and w['x1'] <= x0 + 2 and w['x1'] > x0 - 40 and y0 - 8 < (w['y0']+w['y1'])/2 < y1 + 8]
    below = [w for w in ws if NUM.match(w['t']) and w['y0'] >= y1 - 2 and w['y0'] < y1 + 22 and x0 - 15 < (w['x0']+w['x1'])/2 < x1 + 15]
    return left, below

def fit(points, logscale=False, barneg=False):
    """points: (pixel, value). Least-squares linear (or log10) fit. Returns (a, b, rms) with value = a + b*pixel."""
    vals = [v for _, v in points]
    if barneg:   # Kodak bar notation: labels like 3.0 2.0 1.0 0.0 1.0 mean -3 -2 -1 0 +1
        seq = sorted(points); fixed = []; seen0 = False
        for p, v in seq:
            if v == 0: seen0 = True
            fixed.append((p, v if seen0 else -v))
        points = fixed
    xs = [p for p, _ in points]; ys = [math.log10(v) if logscale else v for _, v in points]
    n = len(xs); mx = sum(xs)/n; my = sum(ys)/n
    b = sum((x-mx)*(y-my) for x, y in zip(xs, ys)) / sum((x-mx)**2 for x in xs); a = my - b*mx
    rms = math.sqrt(sum((a + b*x - y)**2 for x, y in zip(xs, ys))/n)
    return a, b, rms, points

def calibrate(ws, f, xlog=False, ylog=False, xbar=False):
    left, below = axis_labels(ws, f)
    ypts = [((w['y0']+w['y1'])/2, num(w['t'])) for w in left]
    xpts = [((w['x0']+w['x1'])/2, num(w['t'])) for w in below]
    ycal = fit(ypts, ylog); xcal = fit(xpts, xlog, xbar)
    return xcal, ycal, xpts, ypts

def curves_in(paths, f, minpts=8):
    x0, y0, x1, y1 = f
    out = []
    for p in paths:
        bx = bbox(p['pts'])
        if bx[0] >= x0 - 1 and bx[2] <= x1 + 1 and bx[1] >= y0 - 1 and bx[3] <= y1 + 1 and len(p['pts']) >= minpts:
            # exclude straight axis-aligned lines
            if bx[2] - bx[0] < 0.5 or bx[3] - bx[1] < 0.5: continue
            out.append(p)
    return out

def apply(cal, logscale, v):
    a, b = cal[0], cal[1]; r = a + b*v
    return 10**r if logscale else r

if __name__ == '__main__':
    pdf, page = sys.argv[1], int(sys.argv[2])
    P = svg_paths(pdf, page); W = words(pdf, page)
    for i, f in enumerate(frames(P)):
        left, below = axis_labels(W, f)
        cs = curves_in(P, f)
        print(f'frame {i} {[round(v) for v in f]}  ylabels={[w["t"] for w in left]}  xlabels={[w["t"] for w in below]}  curves={len(cs)} pts={[len(c["pts"]) for c in cs][:12]}')

def boxes(paths, minsize=80):
    """Plot frames assembled from long horizontal/vertical strokes (plus explicit rectangles)."""
    H, V = [], []
    for p in paths:
        pts = p['pts']
        for a, b in zip(pts, pts[1:]):
            if abs(a[1] - b[1]) < 0.3 and abs(a[0] - b[0]) > minsize: H.append((a[1], min(a[0], b[0]), max(a[0], b[0])))
            if abs(a[0] - b[0]) < 0.3 and abs(a[1] - b[1]) > minsize: V.append((a[0], min(a[1], b[1]), max(a[1], b[1])))
    out = []
    for (yt, xa, xb) in H:
        for (yb, xc, xd) in H:
            if yb - yt < minsize or abs(xa - xc) > 2 or abs(xb - xd) > 2: continue
            l = [v for v in V if abs(v[0] - xa) < 2 and v[1] <= yt + 2 and v[2] >= yb - 2]
            r = [v for v in V if abs(v[0] - xb) < 2 and v[1] <= yt + 2 and v[2] >= yb - 2]
            if l and r:
                f = (xa, yt, xb, yb)
                if not any(abs(f[0]-g[0]) < 2 and abs(f[1]-g[1]) < 2 and abs(f[2]-g[2]) < 2 and abs(f[3]-g[3]) < 2 for g in out):
                    out.append(f)
    # keep the outermost boxes (gridlines also form inner boxes)
    keep = [f for f in out if not any(g != f and g[0] <= f[0] + 1 and g[1] <= f[1] + 1 and g[2] >= f[2] - 1 and g[3] >= f[3] - 1 for g in out)]
    return keep + [f for f in frames(paths, minsize) if not any(abs(f[0]-g[0]) < 2 and abs(f[1]-g[1]) < 2 for g in keep)]

def report(pdf, page):
    P = svg_paths(pdf, page); W = words(pdf, page)
    for i, f in enumerate(boxes(P)):
        left, below = axis_labels(W, f)
        cs = curves_in(P, f)
        print(f'  box {i} {[round(v) for v in f]} y={[w["t"] for w in sorted(left, key=lambda w: w["y0"])]} x={[w["t"] for w in sorted(below, key=lambda w: w["x0"])]} curves={[(len(c["pts"]), c["dash"][:8], c["color"][:22] if c["color"] else None) for c in cs][:8]}')
