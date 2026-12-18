"""SVG path extraction that composes nested group transforms (pdftocairo output)."""
import re, subprocess, xml.etree.ElementTree as ET
NS = '{http://www.w3.org/2000/svg}'
def parse_tf(s):
    M = [1, 0, 0, 1, 0, 0]
    for kind, args in re.findall(r'(matrix|translate|scale)\(([^)]*)\)', s or ''):
        v = [float(x) for x in re.split(r'[ ,]+', args.strip()) if x]
        if kind == 'matrix': T = v
        elif kind == 'translate': T = [1, 0, 0, 1, v[0], v[1] if len(v) > 1 else 0]
        else: T = [v[0], 0, 0, v[1] if len(v) > 1 else v[0], 0, 0]
        M = mul(M, T)
    return M
def mul(A, B):
    a, b, c, d, e, f = A; g, h, i, j, k, l = B
    return [a*g + c*h, b*g + d*h, a*i + c*j, b*i + d*j, a*k + c*l + e, b*k + d*l + f]
def path_points(d, M):
    T = lambda x, y: (M[0]*x + M[2]*y + M[4], M[1]*x + M[3]*y + M[5])
    toks = re.findall(r'[MLCZ]|-?[\d.]+(?:e-?\d+)?', d)
    subs, pts, i, cmd, cur = [], [], 0, None, (0, 0)
    while i < len(toks):
        t = toks[i]
        if t in 'MLCZ':
            cmd = t; i += 1
            if cmd == 'M' and pts: subs.append(pts); pts = []
            if cmd == 'Z': continue
        n = 6 if cmd == 'C' else 2
        v = [float(x) for x in toks[i:i+n]]; i += n
        if cmd == 'C':
            p0, p1, p2, p3 = cur, T(v[0], v[1]), T(v[2], v[3]), T(v[4], v[5])
            for k in range(1, 9):
                s = k/8; u = 1 - s
                pts.append(tuple(u**3*p0[j] + 3*u*u*s*p1[j] + 3*u*s*s*p2[j] + s**3*p3[j] for j in range(2)))
            cur = p3
        else:
            cur = T(v[0], v[1]); pts.append(cur)
    if pts: subs.append(pts)
    return subs
def svg_paths_tree(pdf, page):
    svg = subprocess.run(['pdftocairo', '-svg', '-f', str(page), '-l', str(page), pdf, '-'], capture_output=True, text=True).stdout
    root = ET.fromstring(svg)
    out = []
    def walk(el, M, stroke):
        if el.tag == NS + 'defs' or el.tag == NS + 'symbol' or el.tag == NS + 'clipPath' or el.tag == NS + 'mask': return
        M2 = mul(M, parse_tf(el.get('transform')))
        st = el.get('stroke', stroke)
        if el.tag == NS + 'path' and st and st != 'none':
            for sp in path_points(el.get('d', ''), M2):
                out.append(dict(pts=sp, color=st, sw=float(el.get('stroke-width', '1') or 1), dash=el.get('stroke-dasharray', '')))
        for ch in el: walk(ch, M2, st)
    walk(root, [1, 0, 0, 1, 0, 0], None)
    return out
