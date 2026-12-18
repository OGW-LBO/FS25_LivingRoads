"""Laedt die Netz-Module der Mod in Lua (lupa) und baut das Netz aus dem Export nach.

Die Spielfunktionen werden aus dem Export nachgebildet:
- Navigationskarte und Asphalt aus den B-Zeilen (Zelle = Quadratmeter ab der Ecke),
- Splines aus den P-Zeilen (ein Punkt je Meter).
Zellen ohne Daten gelten als frei und als Asphalt; covered() sagt, ob es Daten gibt.

Die Module kommen in derselben Reihenfolge wie in scripts/LivingRoads.lua.
"""
import io
import math
import re
import sys

import lupa

sys.path.insert(0, 'tools')
import netz_lesen as n


def module_files():
    text = io.open('scripts/LivingRoads.lua', encoding='utf-8-sig').read()
    files = re.findall(r'source\(modDirectory \.\. "(scripts/[^"]+)"\)', text)
    return [f for f in files if f in ('scripts/RoadNetwork.lua', 'scripts/RoadVehicleProfile.lua') or f.startswith('scripts/network/')]


def covered(x, z):
    return (math.floor(x), math.floor(z)) in n.COST


def make_network(path=None):
    """liefert (lua, net, S, P, N, E); Kanten nur Spline/Join/Segment, wie vor connectJunctions"""
    S, P, N, E = n.load(path) if path else n.load()
    lua = lupa.LuaRuntime()
    lua.execute("""
    function Class(base) return {__index = base} end
    MathUtil = {vector2Length = function(x, z) return math.sqrt(x * x + z * z) end}
    math.clamp = function(v, a, b) return math.max(a, math.min(b, v)) end
    math.atan2 = math.atan
    math.rad = math.rad or function(d) return d * math.pi / 180 end
    getTerrainHeightAtWorldPos = function() return 0 end
    g_terrainNode = 1
    LivingRoads = {debug = false, logDebug = function() end}
    """)

    g = lua.globals()
    g.blockedPy = lambda x, z: (math.floor(x), math.floor(z)) in n.BLOCKED
    g.costPy = lambda x, z: n.COST.get((math.floor(x), math.floor(z)), 4)
    g.depthPy = lambda x, z: 0 if n.ROAD.get((math.floor(x), math.floor(z)), True) else 1
    lua.execute("""
    getVehicleNavigationMapCostAtWorldPos = function(m, x, y, z) return costPy(x, z), blockedPy(x, z) end
    getTerrainAttributesAtWorldPos = function(t, x, y, z) return 0, 0, 0, depthPy(x, z), 0 end
    """)

    # splines from the points of the dump; the time of the game does not run evenly over the
    # length, the nodes tell where it stands at their place
    splines = {}
    ends = {node['spline']: (node['x'], node['z']) for node in N.values() if node['t'] > 1 - 1e-4}
    for s, pts in P.items():
        # the dump steps in whole metres and leaves out the rest up to the end
        if s in ends and 0.01 < math.hypot(pts[-1][0] - ends[s][0], pts[-1][1] - ends[s][1]) < 1.5:
            pts = list(pts) + [ends[s]]
        acc = [0.0]
        for (x0, z0), (x1, z1) in zip(pts, pts[1:]):
            acc.append(acc[-1] + math.hypot(x1 - x0, z1 - z0))
        splines[s] = (pts, acc)

    times = {}
    for node in N.values():
        times.setdefault(node['spline'], []).append((node['t'], node['x'], node['z']))
    for s, (pts, acc) in splines.items():
        pairs, start = [(0.0, 0.0)], 0
        for t, x, z in sorted(times.get(s, [])):
            best = None
            for k in range(start, len(pts) - 1):
                (x0, z0), (x1, z1) = pts[k], pts[k + 1]
                dx, dz = x1 - x0, z1 - z0
                ll = dx * dx + dz * dz
                f = max(0.0, min(1.0, ((x - x0) * dx + (z - z0) * dz) / ll)) if ll > 0 else 0
                q = math.hypot(x0 + dx * f - x, z0 + dz * f - z)
                if best is None or q < best[0] - 0.01:
                    best = (q, acc[k] + (acc[k + 1] - acc[k]) * f, k)
            if best is not None and t > pairs[-1][0] + 1e-6 and best[1] > pairs[-1][1] + 0.01 and t < 1 - 1e-6:
                pairs.append((t, best[1]))
                start = best[2]
        pairs = [p for p in pairs if p[1] < acc[-1] - 0.01 or p[0] == 0]
        pairs.append((1.0, max(acc[-1], 0.01)))
        times[s] = pairs

    def convert(s, value, a, b):
        pairs = times[s]
        for k in range(1, len(pairs)):
            if value <= pairs[k][a] or k == len(pairs) - 1:
                p, q = pairs[k - 1], pairs[k]
                f = (value - p[a]) / (q[a] - p[a]) if q[a] > p[a] else 0
                return p[b] + (q[b] - p[b]) * f

    def to_length(s, t):
        return convert(s, t, 0, 1)

    def to_time(s, d):
        return convert(s, d, 1, 0)

    def pos_at(s, d):
        pts, acc = splines[s]
        d = max(0.0, min(acc[-1], d))
        lo, hi = 0, len(acc) - 1
        while hi - lo > 1:
            m = (lo + hi) // 2
            if acc[m] <= d:
                lo = m
            else:
                hi = m
        seg = acc[hi] - acc[lo]
        f = (d - acc[lo]) / seg if seg > 0 else 0
        return pts[lo][0] + (pts[hi][0] - pts[lo][0]) * f, pts[lo][1] + (pts[hi][1] - pts[lo][1]) * f

    def spline_with_distance(s, t, dist):
        length = splines[s][1][-1]
        d = to_length(s, t) + dist
        if d > length:
            return None
        x, z = pos_at(s, d)
        return lua.table(x, 0.0, z, to_time(s, d))

    g.splineWithDistancePy = spline_with_distance
    g.splineLengthPy = lambda s: splines[s][1][-1]
    g.splinePositionPy = lambda s, t: lua.table(*(lambda p: (p[0], 0.0, p[1]))(pos_at(s, to_length(s, t))))
    lua.execute("""
    function getSplinePositionWithDistance(s, t, d) local r = splineWithDistancePy(s, t, d) if r == nil then return nil end return r[1], r[2], r[3], r[4] end
    function getSplineLength(s) return splineLengthPy(s) end
    function getSplinePosition(s, t) local r = splinePositionPy(s, t) return r[1], r[2], r[3] end
    """)

    for f in module_files():
        lua.execute(io.open(f, encoding='utf-8-sig').read())

    net = lua.eval('setmetatable({}, {__index = RoadNetwork})')
    lua.execute("""function setupNetwork(net) net.nodes = {}; net.edges = {}; net.edgeKeys = {}; net.grid = {}; net.stats = {};
        net.mainNetwork = {}; net.isBuilt = true; net.navigationMap = 1; net.spacing = 20; net.cellSize = RoadNetwork.CELL_SIZE end""")
    g.setupNetwork(net)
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
            # segment joins carry their foot point only in the game, here they count as plain joins
            if k in (1, 2, 3):
                add_edge(net, i, t, c, 2 if k == 3 else k)
    lua.execute("""function fillGrid(net)
        for index, node in ipairs(net.nodes) do
            local key = math.floor(node.x / net.cellSize) .. ":" .. math.floor(node.z / net.cellSize)
            net.grid[key] = net.grid[key] or {}
            table.insert(net.grid[key], index)
        end
    end""")
    g.fillGrid(net)
    return lua, net, S, P, N, E
