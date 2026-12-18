"""Raster graph digitiser for scanned data-sheet graphs."""
import numpy as np, math
from PIL import Image

def load(path, invert=False, thresh=128):
    a = np.asarray(Image.open(path).convert('L'), dtype=float)
    ink = (a > thresh) if invert else (a < thresh)
    return ink

def gridlines(ink, axis, frac=0.55, lo=None, hi=None):
    """Positions of long straight lines. axis=0 -> horizontal lines (rows), 1 -> vertical (cols)."""
    sub = ink if lo is None else (ink[:, lo:hi] if axis == 0 else ink[lo:hi, :])
    prof = sub.mean(axis=1 if axis == 0 else 0)
    idx = np.where(prof > frac)[0]
    groups = []
    for i in idx:
        if groups and i - groups[-1][-1] <= 1: groups[-1].append(i)
        else: groups.append([i])
    return [(float(np.mean(g)), len(g)) for g in groups]

class Cal:
    """Pixel -> value from >= 2 (pixel, value) pairs, linear or log10, least squares."""
    def __init__(self, pairs, log=False):
        x = np.array([p for p, _ in pairs], float); y = np.array([v for _, v in pairs], float)
        if log: y = np.log10(y)
        self.b, self.a = np.polyfit(x, y, 1); self.log = log
        self.rms = float(np.sqrt(np.mean((self.a + self.b * x - y) ** 2)))
    def __call__(self, p):
        v = self.a + self.b * p
        return 10 ** v if self.log else v

def column_runs(ink, x, y0, y1, mask_rows=()):
    col = ink[y0:y1, x].copy()
    for r in mask_rows:
        lo, hi = int(r[0] - r[1] / 2 - 1), int(r[0] + r[1] / 2 + 2)
        col[max(lo - y0, 0):max(hi - y0, 0)] = False
    runs, start = [], None
    for i, v in enumerate(col):
        if v and start is None: start = i
        if (not v) and start is not None: runs.append((start + y0, i - 1 + y0)); start = None
    if start is not None: runs.append((start + y0, len(col) - 1 + y0))
    return [((a + b) / 2, b - a + 1) for a, b in runs]

def single_curve(ink, x0, x1, y0, y1, mask_rows=(), mask_cols=(), maxw=12):
    """For an image containing one curve: per column, the centre of the ink (skipping grid columns)."""
    bad = set()
    for c in mask_cols:
        for k in range(int(c[0] - c[1] / 2 - 1), int(c[0] + c[1] / 2 + 2)): bad.add(k)
    pts = []
    for x in range(x0, x1):
        if x in bad: continue
        runs = [r for r in column_runs(ink, x, y0, y1, mask_rows) if r[1] <= maxw]
        if runs:
            # take the run closest to the previous point (curves are continuous)
            if pts: r = min(runs, key=lambda r: abs(r[0] - pts[-1][1]))
            else: r = runs[0]
            pts.append((x, r[0]))
    return pts

def track(ink, seeds, x0, x1, y0, y1, mask_rows=(), mask_cols=(), tol=6, maxw=60, xranges=None):
    """Follow several curves from seed (x, y) points to both sides using slope prediction.
    Columns on vertical gridlines and runs on horizontal gridlines are skipped (curves are interpolated across)."""
    bad = set()
    for c in mask_cols:
        for k in range(int(c[0] - c[1] / 2 - 1), int(c[0] + c[1] / 2 + 2)): bad.add(k)
    result = {}
    for name, (sx, sy) in seeds.items():
        lo, hi = (xranges or {}).get(name, (x0, x1))
        pts = {}
        for direction in (+1, -1):
            hist = [(sx, sy)]
            x = sx
            misses = 0
            while lo <= x < hi:
                if x not in bad:
                    runs = [r for r in column_runs(ink, x, y0, y1, mask_rows) if r[1] <= maxw]
                    if len(hist) >= 3:
                        (xa, ya), (xb, yb) = hist[-3], hist[-1]
                        slope = (yb - ya) / (xb - xa) if xb != xa else 0
                    else: slope = 0
                    pred = hist[-1][1] + slope * (x - hist[-1][0])
                    cand = [r for r in runs if abs(r[0] - pred) <= tol + 0.5 * misses]
                    if cand:
                        r = min(cand, key=lambda r: abs(r[0] - pred))
                        pts[x] = r[0]; hist.append((x, r[0])); misses = 0
                    else:
                        misses += 1
                        if misses > 60: break
                x += direction
        xs = sorted(pts)
        result[name] = [(x, pts[x]) for x in xs]
    return result

def resample(pts, xcal, ycal, xs):
    """Convert pixel points to data units and interpolate at xs (data units)."""
    dx = np.array([xcal(p[0]) for p in pts]); dy = np.array([ycal(p[1]) for p in pts])
    o = np.argsort(dx); dx, dy = dx[o], dy[o]
    out = []
    for x in xs:
        if x < dx[0] - 1e-9 or x > dx[-1] + 1e-9: continue
        out.append((float(x), float(np.interp(x, dx, dy))))
    return out

def runs_span(ink, x, y0, y1, mask_rows=()):
    col = ink[y0:y1, x].copy()
    for r in mask_rows:
        lo, hi = int(r[0] - r[1] / 2 - 1), int(r[0] + r[1] / 2 + 2)
        col[max(lo - y0, 0):max(hi - y0, 0)] = False
    out, start = [], None
    for i, v in enumerate(col):
        if v and start is None: start = i
        if (not v) and start is not None: out.append((start + y0, i - 1 + y0)); start = None
    if start is not None: out.append((start + y0, len(col) - 1 + y0))
    return out

def track2(ink, seeds, x0, x1, y0, y1, mask_rows=(), mask_cols=(), tol=6, xranges=None, slope_window=8, maxgap=80):
    """Like track(), but a run that *contains* the prediction is accepted and the curve stays on its
    predicted path inside it (curves drawn on top of each other form one thick band)."""
    bad = set()
    for c in mask_cols:
        for k in range(int(c[0] - c[1] / 2 - 1), int(c[0] + c[1] / 2 + 2)): bad.add(k)
    result = {}
    for name, (sx, sy) in seeds.items():
        lo, hi = (xranges or {}).get(name, (x0, x1))
        pts = {}
        for direction in (+1, -1):
            hist = [(sx, float(sy))]; x = sx; misses = 0
            while lo <= x < hi:
                if x not in bad:
                    runs = runs_span(ink, x, y0, y1, mask_rows)
                    k = max(0, len(hist) - slope_window)
                    (xa, ya), (xb, yb) = hist[k], hist[-1]
                    slope = (yb - ya) / (xb - xa) if xb != xa else 0
                    pred = yb + slope * (x - xb)
                    t = tol + 0.3 * misses
                    best = None
                    for a, b in runs:
                        if a - t <= pred <= b + t:
                            y = min(max(pred, a + 1), b - 1) if b - a > 8 else (a + b) / 2
                            if best is None or abs(y - pred) < abs(best - pred): best = y
                    if best is not None:
                        pts[x] = best; hist.append((x, best)); misses = 0
                    else:
                        misses += 1
                        if misses > maxgap: break
                x += direction
        result[name] = sorted(pts.items())
    return result
