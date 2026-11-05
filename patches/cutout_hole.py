#!/usr/bin/env python3
# cutout_hole.py <dumpsys files...> - print the punch-hole box "x1,y1:x2,y2" (pixels) for
# ro.oplus.display.screenhole.positon, from Android's cutoutSpec (SVG-like path). Only circles/arcs
# (a real punch hole) are accepted; a plain rectangle (status-bar band) prints nothing.
import math, re, sys
txt = ''
for f in sys.argv[1:]:
    try: txt += open(f, errors='replace').read() + '\n'
    except OSError: pass
w = re.search(r'physicalDisplayWidth=(\d+)', txt) or re.search(r'displayWidth=(\d+)', txt)
dens = re.search(r'density=\{?([0-9.]+)', txt)
W = int(w.group(1)) if w else None
D = float(dens.group(1)) if dens else 1.0
specs = re.findall(r'cutoutSpec=\{?([^}\n]*)', txt)
def bbox(spec):
    s = spec.strip()
    left = '@left' in s; dp = '@dp' in s
    s = s.split('@')[0]
    toks = re.findall(r'[MmLlHhVvAaZzCcQq]|-?\d*\.?\d+(?:e-?\d+)?', s)
    i = 0; x = y = 0.0; pts = []; arcs = 0; cmd = None
    def num():
        nonlocal i
        v = float(toks[i]); i += 1; return v
    while i < len(toks):
        if re.match(r'[A-Za-z]', toks[i]): cmd = toks[i]; i += 1
        if cmd in 'Zz': continue
        if cmd in 'Mm': a, b = num(), num(); x, y = (a, b) if cmd == 'M' else (x + a, y + b); pts.append((x, y)); cmd = 'L' if cmd == 'M' else 'l'
        elif cmd in 'Ll': a, b = num(), num(); x, y = (a, b) if cmd == 'L' else (x + a, y + b); pts.append((x, y))
        elif cmd in 'Hh': a = num(); x = a if cmd == 'H' else x + a; pts.append((x, y))
        elif cmd in 'Vv': a = num(); y = a if cmd == 'V' else y + a; pts.append((x, y))
        elif cmd in 'Aa':
            rx, ry, rot, large, sweep, a, b = [num() for _ in range(7)]
            nx, ny = (a, b) if cmd == 'A' else (x + a, y + b)
            # centre of the arc (circle case rx==ry): midpoint +/- offset
            mx, my = (x + nx) / 2, (y + ny) / 2; dx, dy = (nx - x) / 2, (ny - y) / 2
            d = math.hypot(dx, dy); r = max(rx, d)
            h = math.sqrt(max(r * r - d * d, 0.0))
            ux, uy = (-dy / d, dx / d) if d else (0, 0)
            sgn = 1 if large != sweep else -1
            cx, cy = mx + sgn * h * ux, my + sgn * h * uy
            pts += [(cx - r, cy - r), (cx + r, cy + r), (nx, ny)]; x, y = nx, ny; arcs += 1
        elif cmd in 'CcQq':
            n = 6 if cmd in 'Cc' else 4; v = [num() for _ in range(n)]
            ps = [(v[k], v[k + 1]) for k in range(0, n, 2)]
            if cmd in 'cq': ps = [(x + px, y + py) for px, py in ps]
            pts += ps; x, y = ps[-1]; arcs += 1
        else: i += 1
    if not pts or not arcs: return None
    sc = D if dp else 1.0
    xs = [p[0] * sc for p in pts]; ys = [p[1] * sc for p in pts]
    off = 0 if left or W is None else W / 2
    return (math.floor(min(xs) + off), math.floor(min(ys)), math.ceil(max(xs) + off), math.ceil(max(ys)))
for sp in specs:
    b = bbox(sp)
    if b and b[2] > b[0] and b[3] > b[1]:
        print('%d,%d:%d,%d' % b); break
