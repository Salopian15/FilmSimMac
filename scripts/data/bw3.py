import sys, json, math, numpy as np; sys.path.insert(0, '.')
exec(open('build_bw.py').read().split("OUT['trix400']")[0])
OUT = {}
OUT['tmax100'] = kodak_bw('ds3/tmax100.pdf', 8, (356, 57), [6, 7.5, 10], 8, (75, 498), 8, (71, 260), True)
OUT['doublex'] = kodak_bw('ds3/dx_ti.pdf', 2, (351, 415), [4, 5, 6.5, 9, 12], 3, (353, 140), 3, (73, 190), True)
from bwsens import bw_sens
OUT['tmax100']['sens'] = bw_sens('ds3/tmax100.pdf', 8, (75, 498))[0]
OUT['doublex']['sens'] = bw_sens('ds3/dx_ti.pdf', 3, (353, 140))[0]
json.dump(OUT, open('stock_bw3.json', 'w'))
for k, v in OUT.items():
    print(k, {t: (c[0], c[-1]) for t, c in v['dev'].items()}, 'sens', v['sens'][0], v['sens'][-1], len(v['sens']), 'mtf', v['mtf'][0], v['mtf'][-1], v.get('cal'))
