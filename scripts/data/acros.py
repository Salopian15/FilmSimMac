import sys, json, math, numpy as np; sys.path.insert(0, '.')
from raster import *
from extract2 import steps
from PIL import Image, ImageDraw
ink = load('pv3/acrD76-5.png')
X = Cal([(82, -4), (284, -3), (485, -2), (688, -1), (889, 0), (1090, 1)]); Y = Cal([(658, 0), (457, 1), (255, 2), (53, 3)])
H = gridlines(ink, 0, 0.4, 80, 1090); V = gridlines(ink, 1, 0.4, 52, 659)
px = lambda v: 284 + (v + 3) * 201.6; py = lambda d: 658 - d * 201.5
seeds = {k: (int(px(0.3)), int(py(d))) for k, d in (('10', 2.10), ('7', 1.74), ('4', 1.31))}
tr = track2(ink, seeds, 232, 1000, 60, 655, mask_rows=H, mask_cols=V, tol=5)
out = {k: resample(sorted(v), X, Y, steps(-3.2, 0.5, 0.05)) for k, v in tr.items()}
im = Image.open('pv3/acrD76-5.png').convert('RGB'); dr = ImageDraw.Draw(im)
for k, c in zip(out, [(255, 0, 0), (0, 160, 0), (0, 0, 255)]):
    for x, y in out[k]: dr.ellipse([px(x) - 3, py(y) - 3, px(x) + 3, py(y) + 3], outline=c)
im.save('ov_acros.png')
for k, v in out.items(): print(k, len(v), v[0], v[-1], [round(y, 2) for x, y in v][::8])
json.dump({'dev': out}, open('acros_dev.json', 'w'))
# the 4-min trace jumps onto its own label between log H -0.65 and -0.15: bridge from its clean neighbours
c = out['4']; good = [(x, y) for x, y in c if not (-0.65 < x < -0.15)]
out['4'] = [(x, float(np.interp(x, [p[0] for p in good], [p[1] for p in good]))) for x, _ in c]
print('4 fixed', [round(y, 2) for x, y in out['4']][::8])
json.dump({'dev': out}, open('acros_dev.json', 'w'))
# ---- spectral sensitivity: "spectrogram to daylight (5400 K)", log axis with a 1.0 scale bar (348 -> 665 px)
ink = load('pv3/acrS-4.png')
H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
pts = single_curve(ink, 33, 1080, 35, 975, mask_rows=H, mask_cols=V)
Xs = Cal([(89, 400), (400, 500), (711, 600), (1022, 700)]); Ys = Cal([(665, 0.0), (348, 1.0)])
spec = resample(pts, Xs, Ys, steps(385, 645, 5))
im = Image.open('pv3/acrS-4.png').convert('RGB'); dr = ImageDraw.Draw(im)
for x, y in spec:
    X0 = 89 + (x - 400) * 3.11; Y0 = 665 - y * 317; dr.ellipse([X0 - 4, Y0 - 4, X0 + 4, Y0 + 4], outline=(255, 0, 0))
im.save('ov_acrosS.png')
# divide out CIE daylight at 5400 K (relative log)
import colour
sd = colour.sd_CIE_illuminant_D_series(colour.temperature.CCT_to_xy_CIE_D(5400 * 1.4388 / 1.4380))
sens = [(x, round(y - math.log10(sd[x] / sd[560]), 4)) for x, y in spec]
print('spectrogram', [(int(x), round(y, 2)) for x, y in spec][::5]); print('sensitivity', [(int(x), round(y, 2)) for x, y in sens][::5])
json.dump({'dev': out, 'spectrogram': spec, 'sens': sens}, open('acros_dev.json', 'w'))
