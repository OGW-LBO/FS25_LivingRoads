"""junction bridging with the dumped navigation map, draws the island and checks the trailer route"""
import io
import math
import sys

import lupa
from PIL import Image, ImageDraw

sys.path.insert(0, 'tools')
import netz_lesen as n

S, P, N, E = n.load()
lua = lupa.LuaRuntime()
lua.execute("""
function Class(base) return {__index = base} end
MathUtil = {vector2Length = function(x, z) return math.sqrt(x * x + z * z) end}
math.clamp = function(v, a, b) return math.max(a, math.min(b, v)) end
getTerrainHeightAtWorldPos = function() return 0 end
""")
blocked = n.BLOCKED
lua.globals().isBlockedPy = lambda x, z: (math.floor(x), math.floor(z)) in blocked
lua.globals().costPy = lambda x, z: n.COST.get((math.floor(x), math.floor(z)), 4)
lua.execute("getVehicleNavigationMapCostAtWorldPos = function(m, x, y, z) return costPy(x, z), isBlockedPy(x, z) end")
# dumps without the surface count as tarmac everywhere
lua.globals().depthPy = lambda x, z: 0 if n.ROAD.get((math.floor(x), math.floor(z)), True) else 1
lua.execute("getTerrainAttributesAtWorldPos = function(t, x, y, z) return 0, 0, 0, depthPy(x, z), 0 end")
lua.execute(io.open('scripts/RoadNetwork.lua', encoding='utf-8-sig').read())

net = lua.eval('setmetatable({}, {__index = RoadNetwork})')
lua.execute("""function setup(net) net.nodes = {}; net.edges = {}; net.edgeKeys = {}; net.grid = {}; net.stats = {};
    net.mainNetwork = {}; net.isBuilt = true; net.navigationMap = 1; net.spacing = 20; net.cellSize = 32 end""")
lua.globals().setup(net)
add_node = lua.eval('function(net, x, y, z, dx, dz, s, t) return net:addNode(x, y, z, dx, dz, s, t, s, nil) end')
link = lua.eval('function(net, i, p, nx) local node = net.nodes[i]; if p > 0 then node.prevNode = p end; if nx > 0 then node.nextNode = nx end end')
add_edge = lua.eval('function(net, a, b, c, k) net:addEdge(a, b, c, k) end')
for i in sorted(N):
    d = N[i]
    add_node(net, d['x'], d['y'], d['z'], d['dx'], d['dz'], d['spline'], d['t'])
for i, d in N.items():
    link(net, i, d['prev'], d['next'])
for i, lst in E.items():
    for t, k, c in lst:
        if k in (1, 2, 3):
            add_edge(net, i, t, c, k)
lua.execute("""function fill(net)
    for index, node in ipairs(net.nodes) do
        local key = math.floor(node.x / net.cellSize) .. ":" .. math.floor(node.z / net.cellSize)
        net.grid[key] = net.grid[key] or {}
        table.insert(net.grid[key], index)
    end
end""")
lua.globals().fill(net)
net.connectJunctions(net)
print('ueberbrueckt', net.stats.junctions, 'davon Umfahrungen', net.stats.detours, 'gesperrt', net.stats.blockedJunctions)

trailer = lua.eval('{hasTrailer = true}')
for name, tx, tz in (('Hof', -88, -604), ('Ziel -205 -671', -205, -671), ('Ziel -264 -700', -264, -700)):
    t = n.nearest(N, tx, tz)
    r = net.searchRoute(net, 847, t, None, trailer)
    r = r[0] if isinstance(r, tuple) else r
    print(name, 'Route' if r is not None else 'keine Route')

lines = lua.eval("""function(net)
    local r = {}
    for i, l in pairs(net.edges) do
        for _, e in ipairs(l) do
            if e.kind == 5 then
                local s = {}
                for _, p in ipairs(e.junction.points) do table.insert(s, string.format("%.2f,%.2f", p[1], p[2])) end
                table.insert(r, table.concat(s, ";"))
            end
        end
    end
    return table.concat(r, "|")
end""")(net)

if len(sys.argv) > 1:
    x0, x1, z0, z1 = -265, -185, -370, -290
    scale = 12
    img = Image.new('RGB', ((x1 - x0) * scale, (z1 - z0) * scale), 'white')
    d = ImageDraw.Draw(img)
    px = lambda x, z: ((x - x0) * scale, (z - z0) * scale)
    for (bx, bz) in blocked:
        if x0 <= bx <= x1 and z0 <= bz <= z1:
            d.rectangle([px(bx - 0.5, bz - 0.5), px(bx + 0.5, bz + 0.5)], fill=(70, 70, 70))
    for si, pts in P.items():
        d.line([px(*p) for p in pts], fill=(120, 120, 255), width=2)
    for line in lines.split('|'):
        pts = [tuple(float(v) for v in q.split(',')) for q in line.split(';')]
        if any(x0 < p[0] < x1 and z0 < p[1] < z1 for p in pts):
            d.line([px(*p) for p in pts], fill=(220, 0, 0), width=3)
    img.save(sys.argv[1])

# smallest distance of each bridged junction near the island to a blocked cell
import math as _m
for line in lines.split('|'):
    pts = [tuple(float(v) for v in q.split(',')) for q in line.split(';')]
    if any(-265 < p[0] < -185 and -370 < p[1] < -290 for p in pts):
        best = 99
        for (ax_, az_), (bx_, bz_) in zip(pts, pts[1:]):
            for k in range(11):
                x = ax_ + (bx_ - ax_) * k / 10
                z = az_ + (bz_ - az_) * k / 10
                for (cx, cz) in blocked:
                    if abs(cx + 0.5 - x) < 8 and abs(cz + 0.5 - z) < 8:
                        best = min(best, _m.hypot(cx + 0.5 - x, cz + 0.5 - z))
        print('Insel-Verbindung, kleinster Abstand zu Gesperrtem %.1f m' % best)
