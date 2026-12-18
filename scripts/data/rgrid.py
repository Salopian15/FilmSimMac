import sys, subprocess, numpy as np
from PIL import Image
def raster_gridlines(pdf, page, frame, dpi=600, frac=0.5, dark=200):
    s = dpi / 72
    x0, y0, x1, y1 = frame
    import tempfile, os, glob
    tmp = tempfile.mkdtemp(dir=os.path.dirname(os.path.abspath(__file__)))
    subprocess.run(['pdftoppm', '-r', str(dpi), '-f', str(page), '-l', str(page), '-x', str(int(x0*s)), '-y', str(int(y0*s)),
                    '-W', str(int((x1-x0)*s)), '-H', str(int((y1-y0)*s)), '-gray', '-png', pdf, os.path.join(tmp, 'rg')], check=True)
    f = glob.glob(os.path.join(tmp, 'rg*.png'))[0]
    a = np.asarray(Image.open(f).convert('L')) < dark
    out = {}
    for axis, name in ((0, 'H'), (1, 'V')):
        prof = a.mean(axis=1 if axis == 0 else 0)
        idx = np.where(prof > frac)[0]
        g = []
        for i in idx:
            if g and i - g[-1][-1] <= 2: g[-1].append(i)
            else: g.append([i])
        off = int(y0*s) if axis == 0 else int(x0*s)
        out[name] = [round((np.mean(k) + off) / s, 2) for k in g]
    return out
if __name__ == '__main__':
    pdf, page = sys.argv[1], int(sys.argv[2]); fr = list(map(float, sys.argv[3:7]))
    print(raster_gridlines(pdf, page, fr))
