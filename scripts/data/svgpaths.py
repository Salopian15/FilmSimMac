import re, sys, json
svg = open(sys.argv[1]).read()
body = re.sub(r'<defs>.*?</defs>', '', svg, flags=re.S)
out = []
for m in re.finditer(r'<path([^>]*)/>', body):
    attrs = m.group(1)
    if 'stroke=' not in attrs or 'stroke="none"' in attrs: continue
    d = re.search(r' d="([^"]*)"', attrs).group(1)
    tr = re.search(r'transform="matrix\(([^)]*)\)"', attrs)
    M = [float(x) for x in re.split(r'[ ,]+', tr.group(1).strip())] if tr else [1,0,0,1,0,0]
    toks = re.findall(r'[MLCZ]|-?[\d.]+(?:e-?\d+)?', d)
    pts = []; i = 0; cmd = None; cur = (0, 0)
    while i < len(toks):
        t = toks[i]
        if t in 'MLCZ': cmd = t; i += 1; 
        if cmd == 'Z': continue
        n = 6 if cmd == 'C' else 2
        vals = [float(v) for v in toks[i:i+n]]; i += n
        T = lambda x, y: (M[0]*x + M[2]*y + M[4], M[1]*x + M[3]*y + M[5])
        if cmd == 'C':
            p0 = cur; p1 = T(vals[0], vals[1]); p2 = T(vals[2], vals[3]); p3 = T(vals[4], vals[5])
            for k in range(1, 17):
                t = k / 16; u = 1 - t
                pts.append(tuple(u**3*p0[j] + 3*u*u*t*p1[j] + 3*u*t*t*p2[j] + t**3*p3[j] for j in range(2)))
            cur = p3
        else:
            cur = T(vals[0], vals[1]); pts.append(cur)
    xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
    sw = re.search(r'stroke-width="([^"]*)"', attrs)
    out.append(dict(n=len(pts), bbox=[min(xs), min(ys), max(xs), max(ys)], sw=sw.group(1) if sw else None, pts=pts))
json.dump(out, open(sys.argv[2], 'w'))
for i, o in enumerate(out):
    if o['n'] >= 2:
        b = o['bbox']; print(i, o['n'], o['sw'], [round(v,1) for v in b])
