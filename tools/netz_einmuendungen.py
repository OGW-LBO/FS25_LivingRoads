"""Prueft alle ueberbrueckten Einmuendungen einer Karte am PC.

Aufruf im Mod-Ordner:  py -I tools/netz_einmuendungen.py [bild.png]

Liest roadNetwork.txt (lrDumpNetwork) und rechnet die Einmuendungen mit dem Code der Mod nach:
alle Linien je Einmuendung (Boegen, ausholende Boegen, Umfahrungen), ihre Rangfolge und fuer
drei Testgespanne die Linie, die die Mod waehlen wuerde. Enthaelt der Export ein Gespann
(lrDumpNetwork im Fahrzeug oder nach lrDriveTo), kommt es als viertes dazu, ins Bild und als
Skizze nach gespann.png. Dabei faehrt RoadSweep die Linie ab
wie der Fahrer und zieht die Anhaenger hinterher:
- Hindernis: Abstand der Aufbauten zu allem, was die Navigationskarte sperrt (kleiner 0 = gesperrt)
- Fahrbahn: Abstand der Reifen zum Rand der Fahrbahn (kleiner 0 = Rad auf dem Bankett)
Ohne Bildnamen landet die Uebersicht neben dem Export. Im Bild: dunkel gesperrt, grau Asphalt,
beige Boden so guenstig wie Asphalt (Schotter, Hof, Feld), gruen Bankett und Wiese; duenn blau
alle Linien, rot die Linie fuer den Kipper, orange die Aufbauten, lila die Reifen.
"""
import math
import os
import sys

from PIL import Image, ImageDraw

sys.path.insert(0, 'tools')
import netz_lesen as n
import netz_lua

lua, net, S, P, N, E = netz_lua.make_network()
lua.execute("logs = {}; print = function(text) table.insert(logs, text) end")
net.connectJunctions(net)

# test combinations, measured from the rear axle of the tractor: front/back of the bodies,
# track and wheel positions; hitch behind the axle before, drawbar from hitch to axle
lua.execute("""
function makeTestVehicles()
    local function tractor()
        return {hitch = 0, length = 0, width = 2.5, front = 3.2, back = -1.0, track = 1.9, wheelFront = 2.6, wheelBack = 0}
    end
    return {
        {"Traktor", RoadVehicleProfile.newFromUnits({tractor()}, 6.5, 2.5, 4.2)},
        {"Kipper", RoadVehicleProfile.newFromUnits({tractor(),
            {hitch = 1.2, length = 5.5, width = 2.55, front = 6.0, back = -2.0, track = 2.0, wheelFront = 0.7, wheelBack = -0.7}}, 6.5, 2.55, 11.9)},
        {"Drehschemel", RoadVehicleProfile.newFromUnits({tractor(),
            {hitch = 1.2, length = 2.8, width = 2.55, front = 2.8, back = -0.5, track = 2.0, wheelFront = 0, wheelBack = 0},
            {hitch = 0, length = 4.5, width = 2.55, front = 5.0, back = -2.0, track = 2.0, wheelFront = 0, wheelBack = 0}}, 6.5, 2.55, 13.0)},
    }
end

function collectGroups(net)
    local groups, seen = {}, {}
    for from, list in pairs(net.edges) do
        for _, edge in ipairs(list) do
            local junction = edge.junction
            if edge.kind == RoadNetwork.EDGE_JUNCTION then
                junction.fromSpline = net.nodes[from].splineIndex
                junction.toSpline = net.nodes[edge.to].splineIndex
                if not seen[junction.group] then
                    seen[junction.group] = true
                    table.insert(groups, junction.group)
                end
            end
        end
    end
    table.sort(groups, function(a, b)
        if a.x ~= b.x then return a.x < b.x end
        if a.z ~= b.z then return a.z < b.z end
        return a.candidates[1].fromSpline * 1000 + a.candidates[1].toSpline < b.candidates[1].fromSpline * 1000 + b.candidates[1].toSpline
    end)
    return groups
end

function getTrace(junction, profile)
    local trace = {}
    RoadSweep.getEnvelope(junction.guide, junction.points, profile, trace)
    return trace
end
""")
vehicles = [(v[1], v[2]) for v in lua.globals().makeTestVehicles().values()]
show = 1
if n.VEHICLE is not None:
    V = n.VEHICLE
    units = lua.table_from([lua.table_from(u) for u in V['units']])
    real = lua.globals().RoadVehicleProfile.newFromUnits(units, V['turnRadius'], V['width'], V['length'])
    real.steerOffset = V['steerOffset']
    vehicles.append(('Eigenes', real))
    show = len(vehicles) - 1
    print('Gespann aus dem Export:', V['name'], '-', real.toString(real))
    print('  Lenkversatz %.2f m, Lenkmittelpunkt %s' % (V['steerOffset'], V['steer']))
    for j, u in enumerate(V['units'], 1):
        print('  Glied %d: Zugpunkt %.2f Deichsel %.2f Breite %.2f vorn %.2f hinten %.2f Spur %.2f Raeder %.2f..%.2f' % (
            j, u['hitch'], u['length'], u['width'], u['front'], u['back'], u['track'], u['wheelBack'], u['wheelFront']))
    for i, (corners, name) in sorted(V['boxes'].items()):
        zs = [c[1] for c in corners]
        print('  Fahrzeug %d %s: Kasten %.2f..%.2f' % (i, name, min(zs), max(zs)), 'Kupplung %.2f %.2f' % V['hitches'][i] if i in V['hitches'] else '')
    for w in V['wheels']:
        print('    Rad Fahrzeug %d %s x %.2f z %.2f lenkt %s' % (w[0], 'Hauptteil' if w[1] else 'Bauteil  ', w[2], w[3], 'ja' if w[4] else 'nein'))

    # sketch from above, front up
    scale = 25
    xs = [c[0] for corners, _ in V['boxes'].values() for c in corners] + [w[2] for w in V['wheels']]
    zs = [c[1] for corners, _ in V['boxes'].values() for c in corners] + [w[3] for w in V['wheels']]
    x0, x1, z0, z1 = min(xs) - 1, max(xs) + 1, min(zs) - 1, max(zs) + 1
    img = Image.new('RGB', (int((x1 - x0) * scale), int((z1 - z0) * scale)), 'white')
    d = ImageDraw.Draw(img)
    px = lambda x, z: ((x1 - x) * scale, (z1 - z) * scale)
    for corners, name in V['boxes'].values():
        c = corners
        d.polygon([px(*c[0]), px(*c[1]), px(*c[3]), px(*c[2])], outline=(0, 0, 0))
    for i, h in V['hitches'].items():
        d.ellipse([px(*h)[0] - 5, px(*h)[1] - 5, px(*h)[0] + 5, px(*h)[1] + 5], outline=(0, 0, 255), width=2)
    for w in V['wheels']:
        x, y = px(w[2], w[3])
        d.rectangle([x - 5, y - 10, x + 5, y + 10], fill=(220, 0, 0) if w[4] else (60, 60, 60))
    if V['steer']:
        x, y = px(*V['steer'])
        d.line([x - 8, y, x + 8, y], fill=(0, 160, 0), width=3)
        d.line([x, y - 8, x, y + 8], fill=(0, 160, 0), width=3)
    d.text((5, 5), V['name'], fill=(0, 0, 0))
    sketch = os.path.join(os.path.dirname(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(n.DEFAULT), 'gespann.png')
    img.save(sketch)
    print('  Skizze:', sketch)
    print()
groups = list(lua.globals().collectGroups(net).values())
RN = lua.globals().RoadNetwork
blocked = [(p[1], p[2]) for p in net.blockedJunctionPositions.values()]


def describe(junction):
    kind = 'Umfahrung' if junction.isDetour else ('Bogen %+dm' % junction.swing if junction.swing else 'Bogen')
    return '%-10s r%5.1f  %d Boegen  %2d neben' % (kind, min(junction.minRadius, 999), junction.numBends, junction.numOffRoad)


def choice_text(group, profile):
    choice = RN.getJunctionChoice(group, profile)
    if not choice:
        best = max(RN.getJunctionFit(c, profile)[0] for c in group.candidates.values())
        return 'GESPERRT %.1f' % best, None
    free, road, _ = RN.getJunctionFit(choice, profile)
    if road < 0:
        return '#%d Rad %.1f' % (choice.rank, road), choice
    return '#%d ok %.1f' % (choice.rank, min(free, road)), choice


print('Einmuendungen: %d mit %d Linien, %d Stellen ohne jede Linie' % (len(groups), sum(len(g.candidates) for g in groups), len(blocked)))
print()
print(' Nr  Ort          Splines   Linien  beste Linie                         ' + ''.join('%-16s' % name for name, _ in vehicles))
rows = []
for number, group in enumerate(groups, 1):
    best = group.candidates[1]
    texts = [choice_text(group, profile) for _, profile in vehicles]
    data = netz_lua.covered(group.x, group.z)
    print('%3d  %5.0f %5.0f  %3d->%-3d  %4d    %s   %s%s' % (number, group.x, group.z, best.fromSpline, best.toSpline, len(group.candidates),
        describe(best), ''.join('%-16s' % t for t, _ in texts), '' if data else '  (keine Bodendaten)'))
    rows.append((number, group, texts))
for x, z in blocked:
    print('  -  %5.0f %5.0f  ohne Linie' % (x, z))
for line in lua.globals().logs.values():
    if 'too tight' in line or 'leaves the roadway' in line:
        print(line)

# overview: one tile per junction with the line of the real combination, else the second test vehicle
tile, cols, scale = 320, 5, 5
sheet = Image.new('RGB', (cols * tile, math.ceil(len(rows) / cols) * tile), 'white')
draw = ImageDraw.Draw(sheet)
for k, (number, group, texts) in enumerate(rows):
    ox, oy = (k % cols) * tile, (k // cols) * tile
    size = tile / scale
    x0, z0 = group.x - size / 2, group.z - size / 2
    choice = texts[show][1]
    if choice:
        xs = [p[1] for p in choice.points.values()]
        zs = [p[2] for p in choice.points.values()]
        x0, z0 = (min(xs) + max(xs)) / 2 - size / 2, (min(zs) + max(zs)) / 2 - size / 2
    to_px = lambda x, z: (ox + (x - x0) * scale, oy + (z - z0) * scale)
    for gx in range(math.floor(x0), math.ceil(x0 + size)):
        for gz in range(math.floor(z0), math.ceil(z0 + size)):
            key = (gx, gz)
            if key not in n.COST:
                continue
            if key in n.BLOCKED:
                color = (60, 60, 60)
            elif n.ROAD.get(key):
                color = (205, 205, 205)
            elif n.COST[key] <= 4:
                color = (228, 218, 192)
            else:
                color = (190, 225, 190)
            draw.rectangle([to_px(gx, gz), to_px(gx + 1, gz + 1)], fill=color)
    for candidate in group.candidates.values():
        draw.line([to_px(p[1], p[2]) for p in candidate.points.values()], fill=(150, 150, 255), width=1)
    if choice:
        for t in lua.globals().getTrace(choice, vehicles[show][1]).values():
            draw.point(to_px(t[1], t[2]), fill=(255, 140, 0) if t[3] == 1 else (160, 0, 160))
        draw.line([to_px(p[1], p[2]) for p in choice.points.values()], fill=(220, 0, 0), width=2)
    draw.rectangle([ox, oy, ox + tile - 1, oy + tile - 1], outline=(0, 0, 0))
    draw.text((ox + 5, oy + 5), '%d  %s: %s' % (number, vehicles[show][0], texts[show][0]), fill=(0, 0, 0))

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(n.DEFAULT), 'einmuendungen.png')
sheet.save(out)
print()
print('Uebersicht:', out)
