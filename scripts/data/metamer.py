import pickle, json, numpy as np, colour, warnings; warnings.filterwarnings('ignore')
from colour.colorimetry.datasets.illuminants import SDS_BASIS_FUNCTIONS_CIE_ILLUMINANT_D_SERIES as S
WL = np.arange(380, 731, 10); LN = (WL - 380) / 350
cmf = np.array([colour.MSDS_CMFS['CIE 1931 2 Degree Standard Observer'][w] for w in WL])
def daylight(T):
    T = T * 1.4388 / 1.4380
    x = -4.6070e9/T**3 + 2.9678e6/T**2 + 0.09911e3/T + 0.244063 if T <= 7000 else -2.0064e9/T**3 + 1.9018e6/T**2 + 0.24748e3/T + 0.237040
    y = -3*x*x + 2.87*x - 0.275
    M = 0.0241 + 0.2562*x - 0.7341*y; m1 = (-1.3515 - 1.7703*x + 5.9114*y)/M; m2 = (0.03 - 31.4424*x + 30.0717*y)/M
    return np.array([S['S0'][w] + m1*S['S1'][w] + m2*S['S2'][w] for w in WL])
d65 = daylight(6504); obs = cmf * d65[:, None] / (cmf[:, 1] * d65).sum(); white = obs.sum(0)
def lab(xyz):
    f = lambda t: np.where(t > 216/24389, np.cbrt(t), (24389/27*t + 16)/116)
    fx, fy, fz = f(xyz[0]/white[0]), f(xyz[1]/white[1]), f(xyz[2]/white[2]); return np.array([116*fy-16, 500*(fx-fy), 200*(fy-fz)])
sig = lambda x: 0.5 + x / (2*np.sqrt(1 + x*x))
def jh(target_xyz):
    tl = lab(target_xyz); best = None
    for start in ([0,0,0], [0,0,2], [0,0,-2]):
        c = np.array(start, float)
        for _ in range(60):
            s = sig((c[0]*LN + c[1])*LN + c[2]); r = lab(obs.T @ s) - tl
            if np.abs(r).max() < 1e-4: break
            J = np.zeros((3, 3))
            for j in range(3):
                cp = c.copy(); cp[j] += 1e-4; J[:, j] = (lab(obs.T @ sig((cp[0]*LN + cp[1])*LN + cp[2])) - tl - r) / 1e-4
            try: step = np.linalg.solve(J, r)
            except np.linalg.LinAlgError: break
            sc = 1.0
            for _ in range(10):
                cn = c - sc*step; rn = lab(obs.T @ sig((cn[0]*LN + cn[1])*LN + cn[2])) - tl
                if np.linalg.norm(rn) < np.linalg.norm(r): c = cn; break
                sc *= 0.5
            else: break
        e = np.linalg.norm(lab(obs.T @ sig((c[0]*LN + c[1])*LN + c[2])) - tl)
        if best is None or e < best[0]: best = (e, c)
    c = best[1]; return sig((c[0]*LN + c[1])*LN + c[2]), best[0]

R = pickle.load(open('refl_datasets.pkl', 'rb'))
def to_wl(sd): return np.interp(WL, sd.wavelengths, sd.values)
mun = [to_wl(sd) for sd in R['3269912']['munsell'].values()]
forest = [to_wl(sd) for k in ('birch', 'pine', 'spruce') for sd in R['3269920'][k].values()]
cc = [to_wl(colour.SDS_COLOURCHECKERS['BabelColor Average'][n]) for n in colour.SDS_COLOURCHECKERS['BabelColor Average']]
print('training spectra:', len(mun), 'Munsell +', len(forest), 'forest;  test: 24 ColorChecker')
def upsample(set_):
    out = []
    for r in set_:
        r = np.clip(r, 0, 1.2); s, e = jh(obs.T @ r); out.append((r, s))
    return out
train = upsample(mun[::2] + forest[::2]); test = upsample(cc)
np.save('metamer_pairs.npy', np.array([[r, s] for r, s in train + test]))
json.dump({'n_train': len(train)}, open('metamer_meta.json', 'w'))
print('fitted', len(train) + len(test), 'spectra')
