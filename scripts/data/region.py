import sys
from vecgraph import *
pdf, page = sys.argv[1], int(sys.argv[2]); x0, y0, x1, y1 = map(float, sys.argv[3:7])
P = svg_paths(pdf, page); W = words(pdf, page)
H, V, C = [], [], []
for i, p in enumerate(P):
    b = bbox(p['pts'])
    if b[0] < x0 - 2 or b[2] > x1 + 2 or b[1] < y0 - 2 or b[3] > y1 + 2: continue
    if b[3] - b[1] < 0.3 and b[2] - b[0] > 2: H.append((round(b[1], 2), round(b[0], 1), round(b[2], 1)))
    elif b[2] - b[0] < 0.3 and b[3] - b[1] > 2: V.append((round(b[0], 2), round(b[1], 1), round(b[3], 1)))
    elif len(p['pts']) >= 6: C.append((i, len(p['pts']), [round(v, 1) for v in b], p['color'], p['sw'], p['dash']))
print('H lines (y, x0, x1):', sorted(set(H)))
print('V lines (x, y0, y1):', sorted(set(V)))
print('curves:', *C, sep='\n  ')
print('text:', [(w['t'], round((w['x0']+w['x1'])/2, 1), round((w['y0']+w['y1'])/2, 1)) for w in W if x0 - 40 < w['x0'] < x1 + 20 and y0 - 20 < w['y0'] < y1 + 30][:60])
