"""Ilford data sheets (2018, embedded raster graphs) -> stock_ilford.json.
Characteristic curves: square grid, frame bottom-left = (0 rel log H, 0 density), gridlines every 0.5.
Spectral sensitivity: 'wedge spectrogram to tungsten light (2850/2856 K)', read as log response (2.0 log units full scale); x from the
wavelength labels under the frame, y from the 0.5/1.0 ticks on the right (frame bottom = 0)."""
import sys, json, math, numpy as np; sys.path.insert(0, '.')
from raster import *
from extract2 import steps
from scipy import ndimage
from PIL import Image, ImageDraw
def char_cal(ink):
    H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
    hs = [p for p, _ in H]; vs = [p for p, _ in V]
    sx = np.median(np.diff(vs)); sy = np.median(np.diff(hs))
    return Cal([(vs[0], 0), (vs[0] + 2 * sx * 4, 4)]), Cal([(hs[-1], 0), (hs[-1] - 2 * sy * 2, 2)]), H, V, (vs[0], vs[-1], hs[0], hs[-1])
def sens_cal(ink, labels=(400, 450, 500, 550, 600, 650)):
    H = gridlines(ink, 0, 0.5); V = gridlines(ink, 1, 0.5)
    top, bot = H[0][0], H[-1][0]; left, right = V[0][0], V[-1][0]
    band = ink[int(bot) + 4:int(bot) + 30, :]
    lab, n = ndimage.label(ndimage.binary_dilation(band, iterations=3))
    cents = sorted(np.mean(np.where(lab == i)[1]) for i in range(1, n + 1) if (lab == i).sum() > 15)
    merged = []
    for c in cents:
        if merged and c - merged[-1][-1] < 10: merged[-1].append(c)
        else: merged.append([c])
    cents = [float(np.mean(m)) for m in merged]
    assert len(cents) == len(labels), cents
    cols = ink[int(top):int(bot), int(right) + 2:int(right) + 7].any(axis=1)
    rows = np.where(cols)[0] + int(top)
    ticks = [float(np.mean(g)) for g in np.split(rows, np.where(np.diff(rows) > 2)[0] + 1) if len(g)]
    ticks = sorted(ticks)[:2]       # 1.0 (upper), 0.5
    yc = Cal([(bot, 0)] + list(zip(ticks, (1.0, 0.5))))
    return Cal(list(zip(cents, labels))), yc, H, V, (left, right, top, bot), ticks
K_WEDGE = 2.0
OUT = {}; im_out = []
def overlay(path, curves, fx, fy, name):
    im = Image.open(path).convert('RGB'); dr = ImageDraw.Draw(im)
    for c, col in zip(curves, [(255, 0, 0), (0, 170, 0), (0, 0, 255), (230, 140, 0)]):
        for x, y in c: dr.ellipse([fx(x) - 2, fy(y) - 2, fx(x) + 2, fy(y) + 2], outline=col)
    im_out.append((name, im))
def inv(cal): return lambda v: (v - cal.a) / cal.b
def do_char(name, path, seeds=None, thresh=128):
    ink = load(path, False, thresh); X, Y, H, V, fr = char_cal(ink)
    if seeds is None:
        pts = single_curve(ink, int(fr[0]) + 3, int(fr[1]) - 2, int(fr[2]) + 2, int(fr[3]) - 2, mask_rows=H, mask_cols=V)
        c = {'1': resample(pts, X, Y, steps(0.05, 4.5, 0.05))}
    else:
        sd = {k: (int(inv(X)(x)), int(inv(Y)(d))) for k, (x, d) in seeds.items()}
        tr = track2(ink, sd, int(fr[0]) + 3, int(fr[1]) - 2, int(fr[2]) + 2, int(fr[3]) - 2, mask_rows=H, mask_cols=V, tol=5)
        c = {k: resample(sorted(v), X, Y, steps(0.05, 4.5, 0.05)) for k, v in tr.items()}
    overlay(path, c.values(), inv(X), inv(Y), name)
    print(name, 'char', {k: (v[0], v[-1], len(v)) for k, v in c.items()}, 'grid', round(1 / X.b, 1), round(-1 / Y.b, 1))
    return c
def do_sens(name, path, cct, thresh=128):
    ink = load(path, False, thresh); X, Y, H, V, fr, ticks = sens_cal(ink)
    pts = single_curve(ink, int(fr[0]) + 2, int(fr[1]) - 2, int(fr[2]) + 2, int(fr[3]) - 1)
    lin = [(x, y) for x, y in resample(pts, X, Y, steps(350, 700, 5)) if y > 0.02]
    overlay(path, [lin], inv(X), inv(Y), name)
    # divide out the tungsten spectrogram light; store log10 relative sensitivity
    pl = lambda w: (w * 1e-9) ** -5 / (math.exp(1.4388e-2 / (w * 1e-9 * cct)) - 1)
    # A wedge spectrogram's outline height is a log response (the wedge's density grows along the slit). Ilford
    # gives no wedge constant; K_WEDGE = 2.0 log units per full scale fits Kodak's directly measured sensitivities
    # of the equivalent films (Tri-X, T-Max) about twice as well as reading the scale as linear (rms 0.07-0.15 vs 0.16-0.30).
    sens = [(x, round(K_WEDGE * y - math.log10(pl(x) / pl(560)), 4)) for x, y in lin]
    print(name, 'sens', lin[0], lin[-1], 'ticks', [round(t) for t in ticks], 'xcal rms %.2f' % X.rms)
    return {'spectrogram': lin, 'sens': sens, 'illuminantK': cct}
I = 'ds3/img/'
OUT['delta100'] = {'dev': do_char('delta100', I + 'delta100-004.png'), **do_sens('delta100', I + 'delta100-002.png', 2850), 'developer': 'ID-11 stock, 8½ min'}
OUT['delta400'] = {'dev': do_char('delta400', I + 'delta400-009.png'), **do_sens('delta400', I + 'delta400-001.png', 2850), 'developer': 'ID-11 stock, 8 min'}
OUT['delta3200'] = {'dev': do_char('delta3200', I + 'delta3200-005.png', seeds={'16': (3.0, 2.06), '12': (3.0, 1.88), '9': (3.0, 1.66), '7': (3.0, 1.47)}),
                    **do_sens('delta3200', I + 'delta3200-001.png', 2856), 'developer': 'Ilfotec DD-X 1+4, 7/9/12/16 min'}
OUT['fp4'] = {'dev': do_char('fp4', I + 'fp4-006.png'), **do_sens('fp4', I + 'fp4-002.png', 2850), 'developer': 'Ilfotec HC 1+31, 8 min'}
OUT['panf'] = {'dev': do_char('panf', I + 'panf-004.png'), **do_sens('panf', I + 'panf-002.png', 2850), 'developer': 'ID-11'}
OUT['hp5'] = do_sens('hp5', 'ds/img/hp1-002.png', 2850, 140)
json.dump(OUT, open('stock_ilford.json', 'w'))
W = 2; cw = max(i.width for _, i in im_out); ch = max(i.height for _, i in im_out) + 20
sheet = Image.new('RGB', (cw * W, ch * ((len(im_out) + 1) // W)), 'white'); d = ImageDraw.Draw(sheet)
for k, (n, im) in enumerate(im_out): sheet.paste(im, ((k % W) * cw, (k // W) * ch + 20)); d.text(((k % W) * cw + 4, (k // W) * ch + 4), n, fill='red')
sheet.save('ov_ilford.png')
