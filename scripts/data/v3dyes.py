import sys; sys.path.insert(0, '.')
from raster import *
from PIL import Image, ImageDraw
ink = load('ds/img/v3p4-002.png', False)
X = Cal([(105, 400), (645, 800)]); Y = Cal([(130, 1.8), (670, -0.2)])
px = lambda nm: int(round(105 + (nm - 400) * 540 / 400)); py = lambda d: 130 + (1.8 - d) * 270
H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
# (curve, seed nm, seed D, range nm)
segs = [('yellow', 445, 1.0, 400, 470), ('yellow', 520, 0.20, 470, 545), ('yellow', 680, -0.012, 545, 800), ('magenta', 540, 1.0, 470, 800), ('magenta', 425, -0.015, 400, 470),
        ('cyan', 685, 1.0, 575, 800), ('cyan', 420, 0.15, 400, 520), ('neutral', 450, 1.57, 400, 612),
        ('neutral', 690, 0.83, 612, 800)]
out = {}
for name, nm, d, lo, hi in segs:
    tr = track2(ink, {name: (px(nm), py(d))}, px(lo), px(hi), 132, 668, mask_rows=H, mask_cols=V, tol=4, xranges={name: (px(lo), px(hi))})
    out.setdefault(name, []).extend(tr[name])
res = {k: resample(sorted(v), X, Y, list(range(400, 805, 5))) for k, v in out.items()}
im = Image.fromarray(np.where(ink, 0, 255).astype('uint8')).convert('RGB'); dr = ImageDraw.Draw(im)
cols = dict(yellow=(230, 180, 0), magenta=(220, 0, 200), cyan=(0, 170, 230), neutral=(255, 120, 0), dmin=(0, 170, 0))
for k, v in res.items():
    for x, y in v: dr.ellipse([px(x) - 2, py(y) - 2, px(x) + 2, py(y) + 2], fill=cols[k])
im.save('ov_v3b.png')
import json; json.dump(res, open('v3dyes.json', 'w'))
print({k: len(v) for k, v in res.items()})
