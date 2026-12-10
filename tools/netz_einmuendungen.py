"""Prueft alle ueberbrueckten Einmuendungen einer Karte am PC.

Aufruf im Mod-Ordner:  py -I tools/netz_einmuendungen.py [bild.png]

Liest roadNetwork.txt (lrDumpNetwork), rechnet die Einmuendungen mit dem Code der Mod nach
und misst den Platz links/rechts jeder Linie: bis zur naechsten gesperrten Zelle der
Navigationskarte (frei) und bis zum Rand des Asphalts (Asphalt). Die Werte aus dem Spiel
(J/Q-Zeilen) werden daneben gestellt. Ohne Bildnamen landet die Uebersicht neben dem Export.
"""
import math
import os
import sys

from PIL import Image, ImageDraw

sys.path.insert(0, 'tools')
import netz_lesen as n
import netz_lua

lua, net, S, P, N, E = netz_lua.make_network()
lua.execute("blockedMessages = {}; print = function(text) table.insert(blockedMessages, text) end")
net.connectJunctions(net)

collect = lua.eval("""function(net)
    local result = {}
    for from, list in pairs(net.edges) do
        for _, edge in ipairs(list) do
            if edge.kind == RoadNetwork.EDGE_JUNCTION then
                local junction, c = edge.junction, edge.junction.clearance
                local points = {}
                for k, p in ipairs(junction.points) do
                    table.insert(points, string.format("%.2f,%.2f,%.2f,%.2f,%.2f,%.2f", p[1], p[2], c.freeLeft[k], c.freeRight[k], c.roadLeft[k], c.roadRight[k]))
                end
                table.insert(result, string.format("%d;%d;%d;%s", from, edge.to, junction.isDetour and 1 or 0, table.concat(points, " ")))
            end
        end
    end
    return table.concat(result, "|")
end""")

junctions = []
for entry in collect(net).split('|'):
    if not entry:
        continue
    a, b, detour, pts = entry.split(';')
    points = [tuple(float(v) for v in q.split(',')) for q in pts.split()]
    junctions.append({'from': int(a), 'to': int(b), 'detour': detour == '1', 'points': points})

blocked_positions = [(p[1], p[2]) for p in lua.eval('function(net) return net.blockedJunctionPositions end')(net).values()]
game = {(j['from'], j['to']): j for j in n.JUNCTIONS}


def min_radius(points):
    best = math.inf
    for (x0, z0, *_), (x1, z1, *_), (x2, z2, *_) in zip(points, points[1:], points[2:]):
        a, b, c = math.hypot(x1 - x0, z1 - z0), math.hypot(x2 - x1, z2 - z1), math.hypot(x2 - x0, z2 - z0)
        area = abs((x1 - x0) * (z2 - z0) - (x2 - x0) * (z1 - z0)) / 2
        if area > 1e-6:
            best = min(best, a * b * c / (4 * area))
    return best


def length(points):
    return sum(math.hypot(q[0] - p[0], q[1] - p[1]) for p, q in zip(points, points[1:]))


def has_data(points):
    reach = 8
    return all(netz_lua.covered(p[0] + dx, p[1] + dz) for p in points for dx in (-reach, reach) for dz in (-reach, reach))


rows = []
for number, j in enumerate(sorted(junctions, key=lambda j: (N[j['from']]['x'], N[j['from']]['z'])), 1):
    pts = j['points']
    j['number'] = number
    j['data'] = has_data(pts)
    j['gap'] = min(p[2] + p[3] for p in pts)
    j['freeL'], j['freeR'] = min(p[2] for p in pts), min(p[3] for p in pts)
    j['roadL'], j['roadR'] = min(p[4] for p in pts), min(p[5] for p in pts)
    j['offRoad'] = sum(1 for p in pts if p[4] == 0 and p[5] == 0)
    j['radius'] = min_radius(pts)
    j['length'] = length(pts)
    other = game.get((j['from'], j['to']))
    if other is None or len(other['points']) != len(pts):
        j['game'] = 'fehlt' if other is None else 'andere Linie'
    else:
        diff = max(abs(a - b) for p, q in zip(pts, other['points']) for a, b in zip(p[2:], q[2:]))
        j['game'] = 'gleich' if diff < 0.3 else 'Abw. %.1f m' % diff
    rows.append(j)

print('Einmuendungen: %d ueberbrueckt (%d Umfahrungen), %d gesperrt' % (len(junctions), sum(j['detour'] for j in junctions), len(blocked_positions)))
print()
print(' Nr  Ort            Splines    Art        Laenge  Radius  Luecke  frei L/R    Asphalt L/R  neben  Spiel')
for j in sorted(rows, key=lambda j: j['gap']):
    a, b = N[j['from']], N[j['to']]
    if not j['data']:
        print('%3d  %5.0f %5.0f    %3d->%-3d    %-9s  keine Daten im Export' % (j['number'], a['x'], a['z'], a['spline'], b['spline'], 'Umfahrung' if j['detour'] else 'Bogen'))
        continue
    print('%3d  %5.0f %5.0f    %3d->%-3d    %-9s  %5.0f m %5.1f m %5.1f m  %4.1f/%-4.1f   %4.1f/%-4.1f    %3d    %s' % (
        j['number'], a['x'], a['z'], a['spline'], b['spline'], 'Umfahrung' if j['detour'] else 'Bogen',
        j['length'], min(j['radius'], 999), j['gap'], j['freeL'], j['freeR'], j['roadL'], j['roadR'], j['offRoad'], j['game']))
for x, z in blocked_positions:
    print('  -  %5.0f %5.0f    gesperrt' % (x, z))

# overview: one tile per junction, dark = blocked, grey = tarmac, green = roadside strip
tile, margin, cols = 300, 15, 5
items = [('j', j) for j in rows] + [('b', p) for p in blocked_positions]
sheet = Image.new('RGB', (cols * tile, math.ceil(len(items) / cols) * tile), 'white')
draw = ImageDraw.Draw(sheet)
for k, (kind, item) in enumerate(items):
    ox, oy = (k % cols) * tile, (k // cols) * tile
    if kind == 'j':
        xs, zs = [p[0] for p in item['points']], [p[1] for p in item['points']]
        cx, cz = (min(xs) + max(xs)) / 2, (min(zs) + max(zs)) / 2
        size = max(max(xs) - min(xs), max(zs) - min(zs)) + 2 * margin
    else:
        cx, cz, size = item[0], item[1], 60
    scale = tile / size
    x0, z0 = cx - size / 2, cz - size / 2
    to_px = lambda x, z: (ox + (x - x0) * scale, oy + (z - z0) * scale)
    for gx in range(math.floor(x0), math.ceil(x0 + size)):
        for gz in range(math.floor(z0), math.ceil(z0 + size)):
            key = (gx, gz)
            if key not in n.COST:
                continue
            color = (70, 70, 70) if key in n.BLOCKED else (215, 215, 215) if n.ROAD.get(key) else (200, 230, 200) if n.COST[key] > 4 else None
            if color:
                draw.rectangle([to_px(gx, gz), to_px(gx + 1, gz + 1)], fill=color)
    for pts in P.values():
        line = [to_px(x, z) for x, z in pts if x0 - 5 < x < x0 + size + 5 and z0 - 5 < z < z0 + size + 5]
        if len(line) > 1:
            draw.line(line, fill=(110, 110, 255), width=1)
    if kind == 'j':
        draw.line([to_px(p[0], p[1]) for p in item['points']], fill=(220, 0, 0) if item['detour'] else (0, 150, 0), width=3)
        label = '%d  Luecke %.1f m' % (item['number'], item['gap']) if item['data'] else '%d  keine Daten' % item['number']
    else:
        px, pz = to_px(cx, cz)
        draw.ellipse([px - 6, pz - 6, px + 6, pz + 6], outline=(255, 120, 0), width=3)
        label = 'gesperrt %.0f %.0f' % (cx, cz)
    draw.rectangle([ox, oy, ox + tile - 1, oy + tile - 1], outline=(0, 0, 0))
    draw.text((ox + 5, oy + 5), label, fill=(0, 0, 0))

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(n.DEFAULT), 'einmuendungen.png')
sheet.save(out)
print()
print('Uebersicht:', out)
