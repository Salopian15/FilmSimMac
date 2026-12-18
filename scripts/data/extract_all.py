import json, math
def interp(pts, x):
    pts = sorted(pts)
    if x < pts[0][0] - 1e-2 or x > pts[-1][0] + 1e-2: return None
    x = min(max(x, pts[0][0]), pts[-1][0])
    for (x0,y0),(x1,y1) in zip(pts, pts[1:]):
        if x0 <= x <= x1: return y0 if x1 == x0 else y0 + (y1-y0)*(x-x0)/(x1-x0)
cfg = {
  # page: char curve ids, char frame, char x range, sens ids, sens frame, dye ids, dye frame, dye ticks(1.0,0.5), mtf id, mtf frame
  'kodachrome25':  dict(page=3, char=[0,1,2], cf=11, cx=(-2,2), sens=[35,36,37], sf=42, dyes=[43,44,45,46], df=51, dt=(47,48), mtf=66, mf=99),
  'kodachrome64':  dict(page=4, char=[0,1,2], cf=12, cx=(-3,1), sens=[14,15,16], sf=43, dyes=[44,45,46,47], df=52, dt=(48,49), mtf=53, mf=100),
  'kodachrome200': dict(page=5, char=[0,1,2], cf=12, cx=(-3,1), sens=[24,25,26], sf=47, dyes=[48,49,50,51], df=56, dt=(52,53), mtf=57, mf=104),
}
files = {3: 'dl/pg3paths.json', 4: 'dl/k64paths.json', 5: 'dl/pg5paths.json'}
out = {}
for name, c in cfg.items():
    P = json.load(open(files[c['page']]))
    bb = lambda i: P[i]['bbox']
    r = {}
    # characteristic curves (status A density vs absolute log lux-seconds)
    x0, y0, x1, y1 = bb(c['cf'])
    fx = lambda x: c['cx'][0] + (x - x0) / (x1 - x0) * (c['cx'][1] - c['cx'][0])
    fy = lambda y: (y1 - y) / (y1 - y0) * 4.0
    curves = sorted(([(fx(x), fy(y)) for x, y in P[i]['pts']] for i in c['char']), key=lambda cv: -max(p[1] for p in cv))
    r['char'] = {}
    for lab, cv in zip('RGB', curves):
        lo, hi = min(p[0] for p in cv), max(p[0] for p in cv)
        xs = [round(lo + k * 0.1, 3) for k in range(int((hi - lo) / 0.1) + 1)] + [round(hi, 3)]
        r['char'][lab] = [(x, round(interp(cv, x), 4)) for x in xs]
    # spectral sensitivity (log), 250..750 nm across frame, +2..-2
    x0, y0, x1, y1 = bb(c['sf'])
    fx = lambda x: 250 + (x - x0) / (x1 - x0) * 500
    fy = lambda y: 2 - (y - y0) / (y1 - y0) * 4
    sens = sorted(([(fx(x), fy(y)) for x, y in P[i]['pts']] for i in c['sens']), key=lambda cv: min(p[0] for p in cv))
    r['sens'] = {}
    for lab, cv in zip(['blue', 'green', 'red'], sens):
        lo, hi = min(p[0] for p in cv), max(p[0] for p in cv)
        r['sens'][lab] = [(w, round(interp(cv, w), 3)) for w in range(math.ceil(lo / 5) * 5, int(hi) + 1, 5)]
    # dyes: frame left = 400nm, 61.43 pt / 100 nm; density from ticks
    fx0 = bb(c['df'])[0]; scale = (bb(c['dt'][1])[1] - bb(c['dt'][0])[1]) / 0.5; zero = bb(c['df'])[3]
    fx = lambda x: 400 + (x - fx0) / (bb(c['df'])[2] - fx0) * 300
    fy = lambda y: (zero - y) / scale
    dyes = [[(fx(x), fy(y)) for x, y in P[i]['pts']] for i in c['dyes']]
    named = {}
    for cv in dyes:
        peak = max(cv, key=lambda p: p[1])
        lowv = min(p[1] for p in cv)
        if lowv > 0.6: named['neutral'] = cv
        elif peak[0] < 500: named['yellow'] = cv
        elif peak[0] < 600: named['magenta'] = cv
        else: named['cyan'] = cv
    r['dyes'] = {k: [(w, round(max(0.0, interp(cv, w)), 4)) for w in range(420, 701, 5)] for k, cv in named.items()}
    # MTF: log-log; 1 c/mm at frame left, decade = width/2.793; 1% at bottom, decade = 0.4369 * height
    x0, y0, x1, y1 = bb(c['mf'])
    fx = lambda x: 10 ** ((x - x0) / ((x1 - x0) / 2.793))
    fy = lambda y: 10 ** ((y1 - y) / (0.4369 * (y1 - y0))) / 100
    r['mtf'] = [(round(fx(x), 2), round(fy(y), 4)) for x, y in P[c['mtf']]['pts']][::3]
    out[name] = r
    # consistency check: neutral vs sum of dyes
    errs = [abs(r['dyes']['neutral'][k][1] - sum(r['dyes'][d][k][1] for d in ('cyan','magenta','yellow'))) for k in range(len(r['dyes']['neutral']))]
    print(name, 'Dmax', {k: v[0][1] for k, v in r['char'].items()}, 'neutral-sum max err %.3f mean %.3f' % (max(errs), sum(errs)/len(errs)),
          'peaks', {k: max(v, key=lambda p: p[1]) for k, v in r['dyes'].items()}, 'mtf range', r['mtf'][0], r['mtf'][-1])
json.dump(out, open('e55_data.json', 'w'), indent=1)
