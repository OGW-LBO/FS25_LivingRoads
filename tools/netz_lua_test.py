"""runs RoadNetwork.lua outside the game on the dumped network: junction bridging and route search"""
import io
import sys

import lupa

sys.path.insert(0, 'tools')
import netz_lesen as n

S, P, N, E = n.load()
lua = lupa.LuaRuntime()
lua.execute("""
function Class(base) return {__index = base} end
MathUtil = {vector2Length = function(x, z) return math.sqrt(x * x + z * z) end}
math.clamp = function(v, a, b) return math.max(a, math.min(b, v)) end
""")
lua.execute("getTerrainHeightAtWorldPos = function() return 0 end; getVehicleNavigationMapCostAtWorldPos = function() return 0, false end")
lua.execute(io.open('scripts/RoadNetwork.lua', encoding='utf-8-sig').read())

net = lua.eval('setmetatable({}, {__index = RoadNetwork})')
lua.execute('function setup(net) net.nodes = {}; net.edges = {}; net.edgeKeys = {}; net.grid = {}; net.stats = {}; net.mainNetwork = {}; net.isBuilt = true end')
lua.globals().setup(net)
add_node = lua.eval('function(net, x, y, z, dx, dz, s, t) return net:addNode(x, y, z, dx, dz, s, t, s, nil) end')
link = lua.eval('function(net, i, p, nx) local node = net.nodes[i]; if p > 0 then node.prevNode = p end; if nx > 0 then node.nextNode = nx end end')
add_edge = lua.eval('function(net, a, b, c, k) net:addEdge(a, b, c, k) end')

for i in sorted(N):
    d = N[i]
    assert add_node(net, d['x'], d['y'], d['z'], d['dx'], d['dz'], d['spline'], d['t']) == i
for i, d in N.items():
    link(net, i, d['prev'], d['next'])
for i, lst in E.items():
    for t, k, c in lst:
        if k in (1, 2, 3):
            add_edge(net, i, t, c, k)

lua.execute("""
function fill(net)
    net.spacing = 20
    net.cellSize = 32
    for index, node in ipairs(net.nodes) do
        local key = math.floor(node.x / net.cellSize) .. ":" .. math.floor(node.z / net.cellSize)
        net.grid[key] = net.grid[key] or {}
        table.insert(net.grid[key], index)
    end
end
""")
lua.globals().fill(net)
net.connectJunctions(net)
print('Einmuendungen ueberbrueckt:', net.stats.junctions)

target = n.nearest(N, -88, -604)
trailer = lua.eval('{hasTrailer = true}')
route = net.searchRoute(net, 847, target, None, trailer)
route = route[0] if isinstance(route, tuple) else route
if route is None:
    print('keine Route')
else:
    nodes = list(route.values())
    print('Route mit Anhaenger:', len(nodes), 'Knoten, ueber Splines', sorted({N[i]['spline'] for i in nodes}))

count = lua.eval('function(net, i) local r = {} for _, e in ipairs(net.edges[i] or {}) do if e.kind == 5 then table.insert(r, e.to .. " " .. #e.junction.points) end end return table.concat(r, ", ") end')
for i in (975, 317, 641, 775):
    print(i, '->', count(net, i))

pts = lua.eval('function(net, i) local r = {} for _, e in ipairs(net.edges[i] or {}) do if e.kind == 5 then local l = {} for _, p in ipairs(e.junction.points) do table.insert(l, string.format("%.0f %.0f", p[1], p[2])) end table.insert(r, e.to .. ": " .. table.concat(l, " | ")) end end return table.concat(r, " ## ") end')
for i in (975, 965, 966, 967):
    print('Kurve von', i, ':', pts(net, i))
into = lua.eval('function(net, t) local r = {} for i, l in pairs(net.edges) do for _, e in ipairs(l) do if e.kind == 5 and e.to == t then table.insert(r, i) end end end return table.concat(r, " ") end')
print('Zufahrten nach 968 von', into(net, 968))
for i in into(net, 968).split():
    print('Kurve von', i, ':', pts(net, int(i)))
