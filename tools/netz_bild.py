import sys
import math
from PIL import Image, ImageDraw

sys.path.insert(0, 'tools')
import netz_lesen as n

x0, x1, z0, z1 = [float(v) for v in sys.argv[1:5]]
out = sys.argv[5]
marks = [tuple(float(v) for v in m.split(',')) for m in sys.argv[6:]]

S, P, N, E = n.load()
scale = 1400 / (x1 - x0)
img = Image.new('RGB', (1400, int((z1 - z0) * scale)), 'white')
draw = ImageDraw.Draw(img)

COLORS = [(31, 119, 180), (255, 127, 14), (44, 160, 44), (214, 39, 40), (148, 103, 189), (140, 86, 75),
          (227, 119, 194), (127, 127, 127), (188, 189, 34), (23, 190, 207)]


def px(x, z):
    return ((x - x0) * scale, (z - z0) * scale)


for gx in range(int(x0 // 100) * 100, int(x1) + 1, 100):
    draw.line([px(gx, z0), px(gx, z1)], fill=(230, 230, 230))
    draw.text(px(gx + 2, z0 + 2), str(gx), fill=(150, 150, 150))
for gz in range(int(z0 // 100) * 100, int(z1) + 1, 100):
    draw.line([px(x0, gz), px(x1, gz)], fill=(230, 230, 230))
    draw.text(px(x0 + 2, gz + 2), str(gz), fill=(150, 150, 150))

for (bx, bz), cost in n.COST.items():
    if x0 <= bx <= x1 and z0 <= bz <= z1:
        a, b = px(bx - 0.5, bz - 0.5), px(bx + 0.5, bz + 0.5)
        if (bx, bz) in n.BLOCKED:
            color = (60, 60, 60)
        else:
            color = {0: (200, 200, 255), 4: (200, 240, 200), 6: (240, 240, 160), 8: (255, 220, 160), 16: (255, 170, 170)}.get(cost, (255, 255, 255))
        draw.rectangle([a, b], fill=color)

for si, pts in P.items():
    xs = [p[0] for p in pts]
    zs = [p[1] for p in pts]
    if max(xs) < x0 or min(xs) > x1 or max(zs) < z0 or min(zs) > z1:
        continue
    c = COLORS[si % len(COLORS)]
    draw.line([px(*p) for p in pts], fill=c, width=2)
    for k in range(8, len(pts) - 1, 30):
        (ax_, az_), (bx_, bz_) = pts[k], pts[k + 1]
        d = math.hypot(bx_ - ax_, bz_ - az_) or 1
        ux, uz = (bx_ - ax_) / d, (bz_ - az_) / d
        tip = px(bx_, bz_)
        l = 9
        left = (tip[0] - l * (ux * 0.9 - uz * 0.5), tip[1] - l * (uz * 0.9 + ux * 0.5))
        right = (tip[0] - l * (ux * 0.9 + uz * 0.5), tip[1] - l * (uz * 0.9 - ux * 0.5))
        draw.polygon([tip, left, right], fill=c)
    mid = pts[len(pts) // 2]
    draw.text(px(mid[0] + 3, mid[1] + 3), str(si), fill=c)

for i, d in N.items():
    if not (x0 < d['x'] < x1 and z0 < d['z'] < z1):
        continue
    for t, k, c in E.get(i, []):
        if k in (2, 3):
            b = N[t]
            draw.line([px(d['x'], d['z']), px(b['x'], b['z'])], fill=(0, 0, 0), width=1)
    out_edges = [k for t, k, c in E.get(i, []) if k != 4]
    if d['next'] == 0 and not out_edges:
        x, y = px(d['x'], d['z'])
        draw.line([(x - 7, y - 7), (x + 7, y + 7)], fill=(255, 0, 0), width=3)
        draw.line([(x - 7, y + 7), (x + 7, y - 7)], fill=(255, 0, 0), width=3)

for m in marks:
    x, y = px(*m)
    draw.ellipse([x - 8, y - 8, x + 8, y + 8], outline=(255, 0, 255), width=3)

img.save(out)
