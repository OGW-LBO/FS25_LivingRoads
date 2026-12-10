RoadNetwork = {}
local RoadNetwork_mt = Class(RoadNetwork)

RoadNetwork.NODE_SPACING = 20
RoadNetwork.MAX_NODES = 12000
RoadNetwork.MIN_SPLINE_LENGTH = 2
RoadNetwork.CELL_SIZE = 32
RoadNetwork.CURVE_STEP = 4
RoadNetwork.CURVE_WINDOW = 3
RoadNetwork.JOIN_DISTANCE = 10
RoadNetwork.JOIN_SEGMENT_DISTANCE = 10
RoadNetwork.GAP_DISTANCE = 30
RoadNetwork.GAP_DOT = 0.95
RoadNetwork.JOIN_COST = 5
RoadNetwork.UTURN_COST = 500
RoadNetwork.TURN_COST = 20
RoadNetwork.OPPOSITE_DOT = -0.3
RoadNetwork.TWIN_DOT = -0.7
RoadNetwork.TWIN_MAX_DISTANCE = 9
RoadNetwork.TWIN_SAME_LINE = 1.5
RoadNetwork.DEFAULT_WIDTH = 4
RoadNetwork.START_DISTANCE = 20
RoadNetwork.START_DOT = 0.8
RoadNetwork.TARGET_DISTANCE = 60
RoadNetwork.SEARCH_LIMIT = 6000
RoadNetwork.SEARCH_LIMIT_PER_NODE = 4
RoadNetwork.PATH_STEP = 3
RoadNetwork.CURVATURE_DISTANCE = 4
RoadNetwork.CURVE_OFFSET_FACTOR = 0.5
RoadNetwork.CURVE_OFFSET_MAX = 1.2
RoadNetwork.OFFSET_SMOOTHING = 3

RoadNetwork.EDGE_SPLINE = 1
RoadNetwork.EDGE_JOIN = 2
RoadNetwork.EDGE_SEGMENT = 3
RoadNetwork.EDGE_UTURN = 4

RoadNetwork.LANES_UNKNOWN = 0
RoadNetwork.LANES_SINGLE = 1
RoadNetwork.LANES_DOUBLE = 2

RoadNetwork.LANE_MAX_SPEED = {
    [RoadNetwork.LANES_UNKNOWN] = 40,
    [RoadNetwork.LANES_SINGLE] = 30,
    [RoadNetwork.LANES_DOUBLE] = math.huge
}


local function distanceToSegment(px, pz, ax, az, bx, bz)
    local vx, vz = bx - ax, bz - az
    local lengthSq = vx * vx + vz * vz
    if lengthSq < 0.0001 then
        return MathUtil.vector2Length(px - ax, pz - az), 0
    end

    local t = math.clamp(((px - ax) * vx + (pz - az) * vz) / lengthSq, 0, 1)
    return MathUtil.vector2Length(px - ax - vx * t, pz - az - vz * t), t
end


-- extra cost in metres for the direction changes of a join: into the connecting line and
-- out of it again, so a route does not cut into a branching road and back
local function getTurnCost(dirX, dirZ, fromX, fromZ, toX, toZ, otherX, otherZ)
    local dx, dz = toX - fromX, toZ - fromZ
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.5 then
        return RoadNetwork.TURN_COST * math.acos(math.clamp(dirX * otherX + dirZ * otherZ, -1, 1))
    end

    dx, dz = dx / length, dz / length
    local angleIn = math.acos(math.clamp(dirX * dx + dirZ * dz, -1, 1))
    local angleOut = math.acos(math.clamp(dx * otherX + dz * otherZ, -1, 1))

    return RoadNetwork.TURN_COST * (angleIn + angleOut)
end


local function getSplineHeading(spline, t, fallbackX, fallbackZ)
    local dx, _, dz = getSplineDirection(spline, t)
    if dx ~= nil and dz ~= nil then
        local length = MathUtil.vector2Length(dx, dz)
        if length > 0.001 then
            return dx / length, dz / length
        end
    end

    return fallbackX or 0, fallbackZ or 1
end


function RoadNetwork.new()
    local self = setmetatable({}, RoadNetwork_mt)

    self.isBuilt = false
    self.nodes = {}
    self.edges = {}
    self.grid = {}
    self.mainNetwork = {}
    self.stats = {}

    return self
end


function RoadNetwork.getSplineMaxWidth(spline)
    local width = tonumber(getUserAttribute(spline, "maxWidth"))
    if width == nil then
        local parent = getParent(spline)
        if parent ~= nil and parent ~= 0 then
            width = tonumber(getUserAttribute(parent, "maxWidth"))
        end
    end

    if width ~= nil and width > 0 then
        return width
    end

    return nil
end


function RoadNetwork:getIsReady()
    return self.isBuilt and #self.nodes > 1
end


function RoadNetwork:addNode(x, y, z, dirX, dirZ, spline, t, splineIndex, maxWidth)
    local node = {
        x = x, y = y, z = z,
        dirX = dirX, dirZ = dirZ,
        spline = spline, t = t, splineIndex = splineIndex,
        maxWidth = maxWidth,
        radius = math.huge,
        width = RoadNetwork.DEFAULT_WIDTH,
        laneWidth = RoadNetwork.DEFAULT_WIDTH,
        lanes = RoadNetwork.LANES_UNKNOWN
    }
    table.insert(self.nodes, node)

    return #self.nodes
end


function RoadNetwork:addEdge(from, to, cost, kind, footX, footZ, footT)
    local key = from * 1000000 + to
    if self.edgeKeys[key] then
        return
    end
    self.edgeKeys[key] = true

    local list = self.edges[from]
    if list == nil then
        list = {}
        self.edges[from] = list
    end

    table.insert(list, {to = to, cost = cost, kind = kind, footX = footX, footZ = footZ, footT = footT})
end


function RoadNetwork:build()
    self.isBuilt = true
    self.nodes = {}
    self.edges = {}
    self.edgeKeys = {}
    self.grid = {}
    self.mainNetwork = {}
    self.stats = {}

    local aiSystem = g_currentMission.aiSystem
    local splines = aiSystem ~= nil and aiSystem.roadSplines or nil
    if splines == nil or #splines == 0 then
        print("[LivingRoads] No AI road splines found on this map")
        return false
    end

    local totalLength = 0
    for _, spline in ipairs(splines) do
        totalLength = totalLength + (getSplineLength(spline) or 0)
    end

    -- on very large maps the spacing grows instead of cutting the network off somewhere
    local spacing = math.max(RoadNetwork.NODE_SPACING, math.ceil(totalLength / RoadNetwork.MAX_NODES))
    self.spacing = spacing

    for splineIndex, spline in ipairs(splines) do
        local length = getSplineLength(spline)
        if length ~= nil and length >= RoadNetwork.MIN_SPLINE_LENGTH then
            self:sampleSpline(spline, splineIndex, spacing)
        end
    end

    if #self.nodes < 2 then
        print("[LivingRoads] AI road network too small")
        return false
    end

    self.cellSize = math.max(RoadNetwork.CELL_SIZE, spacing * 1.5)
    for index, node in ipairs(self.nodes) do
        local key = math.floor(node.x / self.cellSize) .. ":" .. math.floor(node.z / self.cellSize)
        local cell = self.grid[key]
        if cell == nil then
            cell = {}
            self.grid[key] = cell
        end
        table.insert(cell, index)
    end

    self:connectSplines(math.max(RoadNetwork.JOIN_DISTANCE, spacing * 0.6))
    self:detectLanes()
    self:findMainNetwork()

    local stats = self.stats
    stats.totalLength = totalLength
    print(string.format("[LivingRoads] Road network: %d splines, %.1f km, %d nodes every %d m, %d%% reachable both ways",
        #splines, totalLength / 1000, #self.nodes, spacing, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5)))
    print(string.format("[LivingRoads] Lanes: %d two-lane, %d single-lane, %d one-way, %d with maxWidth, %d segments tighter than 8 m",
        stats.doubleLane, stats.singleLane, stats.unknownLane, stats.withMaxWidth, stats.tightSegments))

    return true
end


function RoadNetwork:sampleSpline(spline, splineIndex, spacing)
    local nodes = self.nodes
    local maxWidth = RoadNetwork.getSplineMaxWidth(spline)

    local x, y, z = getSplinePosition(spline, 0)
    local dirX, dirZ = getSplineHeading(spline, 0)
    local current = self:addNode(x, y, z, dirX, dirZ, spline, 0, splineIndex, maxWidth)

    local headingsX, headingsZ, steps = {dirX}, {dirZ}, {}
    local t, sinceNode, lastX, lastZ = 0, 0, x, z
    local guard = 0

    while t < 1 and guard < 100000 do
        guard = guard + 1

        local nx, ny, nz, nt = getSplinePositionWithDistance(spline, t, RoadNetwork.CURVE_STEP, true, 0.01)
        if nt == nil or nt <= t then
            nt = 1
            nx, ny, nz = getSplinePosition(spline, 1)
        end
        nt = math.min(nt, 1)

        local step = MathUtil.vector2Length(nx - lastX, nz - lastZ)
        local hx, hz = getSplineHeading(spline, nt, headingsX[#headingsX], headingsZ[#headingsZ])

        table.insert(headingsX, hx)
        table.insert(headingsZ, hz)
        table.insert(steps, step)
        if #steps > RoadNetwork.CURVE_WINDOW then
            table.remove(headingsX, 1)
            table.remove(headingsZ, 1)
            table.remove(steps, 1)
        end

        -- radius over a few metres: a single kink in the spline must not count as a hairpin
        local arc = 0
        for i = 1, #steps do
            arc = arc + steps[i]
        end
        local dot = math.clamp(headingsX[1] * hx + headingsZ[1] * hz, -1, 1)
        local angle = math.acos(dot)
        if angle > 0.001 and arc > 0.1 then
            local node = nodes[current]
            node.radius = math.min(node.radius, arc / angle)
        end

        sinceNode = sinceNode + step
        local isEnd = nt >= 1
        if sinceNode >= spacing or (isEnd and sinceNode >= 1) then
            local index = self:addNode(nx, ny, nz, hx, hz, spline, nt, splineIndex, maxWidth)
            nodes[current].nextNode = index
            nodes[index].prevNode = current
            self:addEdge(current, index, sinceNode, RoadNetwork.EDGE_SPLINE)
            current = index
            sinceNode = 0
        end

        t, lastX, lastZ = nt, nx, nz
    end
end


function RoadNetwork:forEachNodeNear(x, z, range, callback)
    local cellSize = self.cellSize
    local cx, cz = math.floor(x / cellSize), math.floor(z / cellSize)
    local reach = math.max(1, math.ceil(range / cellSize))

    for ox = -reach, reach do
        for oz = -reach, reach do
            local cell = self.grid[(cx + ox) .. ":" .. (cz + oz)]
            if cell ~= nil then
                for _, index in ipairs(cell) do
                    callback(index, self.nodes[index])
                end
            end
        end
    end
end


-- AI splines are one-way lanes. Two splines are joined where one runs into the other,
-- either at a node or anywhere along a segment. Junctions rarely sit exactly on a node,
-- so testing segments keeps the join distance small and parallel roads stay apart.
function RoadNetwork:connectSplines(joinDistance)
    local nodes = self.nodes

    for i, a in ipairs(nodes) do
        self:forEachNodeNear(a.x, a.z, math.max(self.cellSize, RoadNetwork.GAP_DISTANCE), function(j, b)
            if j == i or b.splineIndex == a.splineIndex then
                return
            end

            local distance = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
            local sameDirection = a.dirX * b.dirX + a.dirZ * b.dirZ > RoadNetwork.OPPOSITE_DOT
            -- end of one spline on the start of an opposite one: the turning point of a dead end
            local isUTurn = not sameDirection and a.nextNode == nil and b.prevNode == nil and distance <= joinDistance

            if isUTurn then
                self:addEdge(i, j, distance + RoadNetwork.UTURN_COST, RoadNetwork.EDGE_UTURN)
            elseif sameDirection then
                -- a road split into two splines often leaves a gap at a junction, the end of
                -- one lane is bridged to a lane that continues in line with it
                local isGap = false
                if a.nextNode == nil and distance > joinDistance and distance <= RoadNetwork.GAP_DISTANCE then
                    local dx, dz = (b.x - a.x) / distance, (b.z - a.z) / distance
                    isGap = a.dirX * dx + a.dirZ * dz > RoadNetwork.GAP_DOT and dx * b.dirX + dz * b.dirZ > RoadNetwork.GAP_DOT
                end

                if distance <= joinDistance or isGap then
                    local cost = distance + RoadNetwork.JOIN_COST + getTurnCost(a.dirX, a.dirZ, a.x, a.z, b.x, b.z, b.dirX, b.dirZ)
                    self:addEdge(i, j, cost, RoadNetwork.EDGE_JOIN)
                end

                local n = b.nextNode
                if n ~= nil and n ~= i then
                    local c = nodes[n]
                    local segmentDistance, f = distanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
                    if segmentDistance <= RoadNetwork.JOIN_SEGMENT_DISTANCE then
                        local footX, footZ = b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f
                        local segmentLength = MathUtil.vector2Length(c.x - b.x, c.z - b.z)
                        local rest = (1 - f) * segmentLength
                        local cost = segmentDistance + rest + RoadNetwork.JOIN_COST
                        if segmentLength > 0.01 then
                            cost = cost + getTurnCost(a.dirX, a.dirZ, a.x, a.z, footX, footZ, (c.x - b.x) / segmentLength, (c.z - b.z) / segmentLength)
                        end
                        self:addEdge(i, n, cost, RoadNetwork.EDGE_SEGMENT, footX, footZ, b.t + (c.t - b.t) * f)
                    end
                end
            end
        end)
    end
end


-- The opposite lane of a road is a separate spline. Its distance tells the road layout:
-- a few metres apart is a two-lane road, on top of each other is a single-lane track.
function RoadNetwork:detectLanes()
    local nodes = self.nodes
    local stats = self.stats
    stats.doubleLane, stats.singleLane, stats.unknownLane, stats.withMaxWidth, stats.tightSegments = 0, 0, 0, 0, 0

    for i, a in ipairs(nodes) do
        local bestDistance, bestX, bestZ = nil, 0, 0

        self:forEachNodeNear(a.x, a.z, RoadNetwork.TWIN_MAX_DISTANCE + self.spacing, function(j, b)
            if j == i or b.splineIndex == a.splineIndex or a.dirX * b.dirX + a.dirZ * b.dirZ > RoadNetwork.TWIN_DOT then
                return
            end

            local footX, footZ, distance = b.x, b.z, MathUtil.vector2Length(b.x - a.x, b.z - a.z)
            if b.nextNode ~= nil then
                local c = nodes[b.nextNode]
                local f
                distance, f = distanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
                footX, footZ = b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f
            end

            if distance <= RoadNetwork.TWIN_MAX_DISTANCE and (bestDistance == nil or distance < bestDistance) then
                bestDistance, bestX, bestZ = distance, footX, footZ
            end
        end)

        if bestDistance == nil then
            a.lanes = RoadNetwork.LANES_UNKNOWN
            stats.unknownLane = stats.unknownLane + 1
        elseif bestDistance < RoadNetwork.TWIN_SAME_LINE then
            a.lanes = RoadNetwork.LANES_SINGLE
            stats.singleLane = stats.singleLane + 1
        else
            a.lanes = RoadNetwork.LANES_DOUBLE
            a.laneWidth = bestDistance
            a.width = 2 * bestDistance
            a.twinX = (bestX - a.x) / bestDistance
            a.twinZ = (bestZ - a.z) / bestDistance
            stats.doubleLane = stats.doubleLane + 1
        end

        if a.maxWidth ~= nil then
            a.width = a.maxWidth
            a.laneWidth = math.min(a.laneWidth, a.maxWidth)
            stats.withMaxWidth = stats.withMaxWidth + 1
        end

        if a.nextNode ~= nil and a.radius < 8 then
            stats.tightSegments = stats.tightSegments + 1
        end
    end
end


-- Nodes that can be reached and left again. Flooding from a few spread start nodes,
-- one of them might sit in a detached piece.
function RoadNetwork:findMainNetwork()
    local nodes = self.nodes
    local reverse = {}
    for i = 1, #nodes do
        for _, edge in ipairs(self.edges[i] or {}) do
            local list = reverse[edge.to]
            if list == nil then
                list = {}
                reverse[edge.to] = list
            end
            table.insert(list, i)
        end
    end

    local function flood(start, forward)
        local seen = {[start] = true}
        local stack, top = {start}, 1
        while top > 0 do
            local i = stack[top]
            stack[top] = nil
            top = top - 1

            local list
            if forward then
                list = self.edges[i]
            else
                list = reverse[i]
            end

            for _, entry in ipairs(list or {}) do
                local j = entry
                if forward then
                    j = entry.to
                end

                if not seen[j] then
                    seen[j] = true
                    top = top + 1
                    stack[top] = j
                end
            end
        end

        return seen
    end

    local best, bestCount = {}, 0
    for k = 0, 4 do
        local start = 1 + math.floor(#nodes * k / 5)
        local there = flood(start, true)
        local back = flood(start, false)
        local set, count = {}, 0
        for i in pairs(there) do
            if back[i] then
                set[i] = true
                count = count + 1
            end
        end
        if count > bestCount then
            best, bestCount = set, count
        end
    end

    self.mainNetwork = best
    self.stats.mainNodes = bestCount
end


function RoadNetwork:getNearestNode(x, z, maxDistance)
    local bestIndex, bestDistance = nil, maxDistance
    self:forEachNodeNear(x, z, maxDistance, function(index, node)
        local distance = MathUtil.vector2Length(node.x - x, node.z - z)
        if distance <= bestDistance then
            bestIndex, bestDistance = index, distance
        end
    end)

    return bestIndex, bestDistance
end


-- The path starts beside the vehicle on the segment it is facing, not at the nearest node:
-- at a fork that node may well belong to the branching road.
function RoadNetwork:getStartSegment(x, z, dirX, dirZ)
    local nodes = self.nodes
    local bestIndex, bestDistance, bestF = nil, RoadNetwork.START_DISTANCE, 0

    self:forEachNodeNear(x, z, RoadNetwork.START_DISTANCE + self.spacing, function(index, a)
        if a.nextNode == nil then
            return
        end

        local b = nodes[a.nextNode]
        local sx, sz = b.x - a.x, b.z - a.z
        local length = MathUtil.vector2Length(sx, sz)
        if length < 0.01 or (sx * dirX + sz * dirZ) / length < RoadNetwork.START_DOT then
            return
        end

        local distance, f = distanceToSegment(x, z, a.x, a.z, b.x, b.z)
        if distance < bestDistance then
            bestIndex, bestDistance, bestF = index, distance, f
        end
    end)

    return bestIndex, bestF, bestDistance
end


function RoadNetwork:searchRoute(fromIndex, toIndex, profile)
    local nodes = self.nodes
    local target = nodes[toIndex]

    local function estimate(i)
        local node = nodes[i]
        return MathUtil.vector2Length(target.x - node.x, target.z - node.z)
    end

    local function canUse(fromNode, edge)
        if profile == nil then
            return true
        end
        if nodes[edge.to].width < profile.width then
            return false
        end
        if edge.kind == RoadNetwork.EDGE_SPLINE and nodes[fromNode].radius < profile.minRadius then
            return false
        end

        return true
    end

    local heap, heapSize = {}, 0
    local function push(index, value)
        heapSize = heapSize + 1
        heap[heapSize] = {index, value}
        local pos = heapSize
        while pos > 1 do
            local parent = math.floor(pos / 2)
            if heap[parent][2] <= heap[pos][2] then
                break
            end
            heap[parent], heap[pos] = heap[pos], heap[parent]
            pos = parent
        end
    end
    local function pop()
        local top = heap[1]
        heap[1] = heap[heapSize]
        heap[heapSize] = nil
        heapSize = heapSize - 1
        local pos = 1
        while true do
            local l, r, smallest = pos * 2, pos * 2 + 1, pos
            if l <= heapSize and heap[l][2] < heap[smallest][2] then smallest = l end
            if r <= heapSize and heap[r][2] < heap[smallest][2] then smallest = r end
            if smallest == pos then
                break
            end
            heap[smallest], heap[pos] = heap[pos], heap[smallest]
            pos = smallest
        end
        return top[1]
    end

    local cost, cameFrom, cameBy, closed = {[fromIndex] = 0}, {}, {}, {}
    push(fromIndex, estimate(fromIndex))

    local limit = math.max(RoadNetwork.SEARCH_LIMIT, #nodes * RoadNetwork.SEARCH_LIMIT_PER_NODE)
    local iterations, found = 0, false
    while heapSize > 0 and iterations < limit do
        iterations = iterations + 1
        local i = pop()
        if i == toIndex then
            found = true
            break
        end

        if not closed[i] then
            closed[i] = true
            for _, edge in ipairs(self.edges[i] or {}) do
                if canUse(i, edge) then
                    local j = edge.to
                    local newCost = cost[i] + edge.cost
                    if cost[j] == nil or newCost < cost[j] then
                        cost[j] = newCost
                        cameFrom[j] = i
                        cameBy[j] = edge
                        push(j, newCost + estimate(j))
                    end
                end
            end
        end
    end

    if not found then
        return nil
    end

    local route, edges = {}, {}
    local i = toIndex
    while i ~= nil do
        table.insert(route, 1, i)
        table.insert(edges, 1, cameBy[i] or false)
        i = cameFrom[i]
    end

    return route, edges
end


function RoadNetwork:findPath(startX, startZ, dirX, dirZ, targetX, targetZ, profile, ignoreProfile)
    if not self:getIsReady() then
        return nil, "no road network"
    end

    local segmentIndex, f, startDistance = self:getStartSegment(startX, startZ, dirX, dirZ)
    if segmentIndex == nil then
        return nil, "no road ahead of the vehicle"
    end

    local a = self.nodes[segmentIndex]
    local fromIndex = a.nextNode
    local b = self.nodes[fromIndex]
    local start = {
        spline = a.spline,
        t = a.t + (b.t - a.t) * f,
        x = a.x + (b.x - a.x) * f,
        y = a.y + (b.y - a.y) * f,
        z = a.z + (b.z - a.z) * f
    }

    local toIndex = self:getNearestNode(targetX, targetZ, RoadNetwork.TARGET_DISTANCE)
    if toIndex == nil then
        return nil, "no road near the target"
    end
    local route, edges = self:searchRoute(fromIndex, toIndex, not ignoreProfile and profile or nil)
    if route == nil then
        if not ignoreProfile and self:searchRoute(fromIndex, toIndex, nil) ~= nil then
            return nil, "roads on the way are too narrow or too tight for this vehicle"
        end
        return nil, "target not connected"
    end

    local path, reason = self:createPath(route, edges, profile, start)
    if path ~= nil then
        path.startDistance = startDistance
    end

    return path, reason
end


function RoadNetwork:createPath(route, edges, profile, start)
    local nodes = self.nodes
    local path = {x = {}, y = {}, z = {}, node = {}, numNodes = #route, numJoins = 0, numUTurns = 0}

    local function add(x, y, z, nodeIndex)
        local n = #path.x
        if n > 0 and MathUtil.vector2Length(x - path.x[n], z - path.z[n]) < 0.5 then
            return
        end
        table.insert(path.x, x)
        table.insert(path.y, y)
        table.insert(path.z, z)
        table.insert(path.node, nodeIndex)
    end

    local function addSpline(spline, t0, t1, nodeIndex)
        local t, guard = t0, 0
        while guard < 10000 do
            guard = guard + 1
            local x, y, z, nt = getSplinePositionWithDistance(spline, t, RoadNetwork.PATH_STEP, true, 0.01)
            if nt == nil or nt <= t or nt >= t1 then
                break
            end
            add(x, y, z, nodeIndex)
            t = nt
        end
    end

    local first = nodes[route[1]]
    if start ~= nil then
        add(start.x, start.y, start.z, route[1])
        addSpline(start.spline, start.t, first.t, route[1])
    end
    add(first.x, first.y, first.z, route[1])

    for k = 2, #route do
        local a, b = route[k - 1], route[k]
        local nodeA, nodeB = nodes[a], nodes[b]
        local edge = edges[k]

        if edge and edge.kind == RoadNetwork.EDGE_SPLINE then
            addSpline(nodeA.spline, nodeA.t, nodeB.t, a)
        elseif edge and edge.kind == RoadNetwork.EDGE_SEGMENT then
            add(edge.footX, nodeB.y, edge.footZ, b)
            addSpline(nodeB.spline, edge.footT, nodeB.t, b)
            path.numJoins = path.numJoins + 1
        elseif edge and edge.kind == RoadNetwork.EDGE_UTURN then
            path.numUTurns = path.numUTurns + 1
        else
            path.numJoins = path.numJoins + 1
        end

        add(nodeB.x, nodeB.y, nodeB.z, b)
    end

    path.numPoints = #path.x
    if path.numPoints < 2 then
        return nil, "route too short"
    end

    self:applyOffsets(path, profile)
    RoadNetwork.updatePathDistances(path)
    self:updatePathSpeeds(path, profile)

    return path
end


function RoadNetwork.updatePathDistances(path)
    path.s = {0}
    for i = 2, path.numPoints do
        path.s[i] = path.s[i - 1] + MathUtil.vector2Length(path.x[i] - path.x[i - 1], path.z[i] - path.z[i - 1])
    end
    path.length = path.s[path.numPoints]
end


-- signed curvature, positive when turning towards the left normal (-dirZ, dirX)
function RoadNetwork.getPathCurvature(path, i)
    local n = path.numPoints
    local j, k = i, i
    while j > 1 and MathUtil.vector2Length(path.x[i] - path.x[j], path.z[i] - path.z[j]) < RoadNetwork.CURVATURE_DISTANCE do
        j = j - 1
    end
    while k < n and MathUtil.vector2Length(path.x[k] - path.x[i], path.z[k] - path.z[i]) < RoadNetwork.CURVATURE_DISTANCE do
        k = k + 1
    end
    if j == i or k == i then
        return 0
    end

    local ax, az = path.x[i] - path.x[j], path.z[i] - path.z[j]
    local bx, bz = path.x[k] - path.x[i], path.z[k] - path.z[i]
    local la, lb = MathUtil.vector2Length(ax, az), MathUtil.vector2Length(bx, bz)
    if la < 0.01 or lb < 0.01 then
        return 0
    end

    local angle = math.atan2(ax * bz - az * bx, ax * bx + az * bz)
    return angle / ((la + lb) * 0.5)
end


function RoadNetwork.getPathHeading(path, i)
    local a, b = math.max(1, i - 1), math.min(path.numPoints, i + 1)
    local dx, dz = path.x[b] - path.x[a], path.z[b] - path.z[a]
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.001 then
        return 0, 1
    end

    return dx / length, dz / length
end


-- The spline is the centre of its lane. Vehicles wider than the lane move towards the
-- road centre, and trailers that cut inside a curve are balanced by pushing the tractor
-- outwards, as far as the road leaves room for it.
function RoadNetwork:applyOffsets(path, profile)
    local n = path.numPoints
    local offsets, normalsX, normalsZ = {}, {}, {}

    for i = 1, n do
        local node = self.nodes[path.node[i]]
        local dirX, dirZ = RoadNetwork.getPathHeading(path, i)
        local nx, nz = -dirZ, dirX
        local curvature = RoadNetwork.getPathCurvature(path, i)
        normalsX[i], normalsZ[i] = nx, nz

        local offset = 0
        local room = math.max(0, (node.width - profile.width) * 0.5)

        if node.lanes == RoadNetwork.LANES_DOUBLE then
            room = math.max(0, (node.laneWidth - profile.width) * 0.5)
            if profile.width > node.laneWidth then
                local shift = math.min((profile.width - node.laneWidth) * 0.5, node.laneWidth * 0.5)
                local side = node.twinX * nx + node.twinZ * nz >= 0 and 1 or -1
                offset = shift * side
            end
        end

        if profile.trailerLength > 0 and curvature ~= 0 then
            local offTracking = profile.trailerLength * profile.trailerLength * math.abs(curvature) * 0.5
            local outward = math.min(offTracking * RoadNetwork.CURVE_OFFSET_FACTOR, RoadNetwork.CURVE_OFFSET_MAX, room)
            offset = offset - outward * (curvature > 0 and 1 or -1)
        end

        offsets[i] = offset
    end

    local radius = RoadNetwork.OFFSET_SMOOTHING
    for i = 1, n do
        local sum, count = 0, 0
        for k = math.max(1, i - radius), math.min(n, i + radius) do
            sum = sum + offsets[k]
            count = count + 1
        end
        local offset = sum / count
        path.x[i] = path.x[i] + normalsX[i] * offset
        path.z[i] = path.z[i] + normalsZ[i] * offset
    end
end


function RoadNetwork:updatePathSpeeds(path, profile)
    path.speed = {}
    for i = 1, path.numPoints do
        local node = self.nodes[path.node[i]]
        local curvature = math.abs(RoadNetwork.getPathCurvature(path, i))
        local speed = math.min(profile.maxSpeed, RoadNetwork.LANE_MAX_SPEED[node.lanes]) / 3.6
        if curvature > 0.0001 then
            speed = math.min(speed, math.sqrt(profile.lateralAcceleration / curvature))
        end
        path.speed[i] = speed
    end
end


function RoadNetwork.getPathPoint(path, s, hint)
    local n = path.numPoints
    local i = math.clamp(hint or 1, 1, n - 1)

    while i > 1 and path.s[i] > s do
        i = i - 1
    end
    while i < n - 1 and path.s[i + 1] < s do
        i = i + 1
    end

    local segment = path.s[i + 1] - path.s[i]
    local f = segment > 0.001 and math.clamp((s - path.s[i]) / segment, 0, 1) or 0
    local dx, dz = path.x[i + 1] - path.x[i], path.z[i + 1] - path.z[i]
    local length = MathUtil.vector2Length(dx, dz)
    if length > 0.001 then
        dx, dz = dx / length, dz / length
    else
        dx, dz = 0, 1
    end

    return path.x[i] + (path.x[i + 1] - path.x[i]) * f,
        path.y[i] + (path.y[i + 1] - path.y[i]) * f,
        path.z[i] + (path.z[i + 1] - path.z[i]) * f,
        dx, dz, i
end


function RoadNetwork.projectOnPath(path, x, z, firstIndex, window)
    local bestIndex, bestS, bestDistance = firstIndex, path.s[firstIndex], math.huge
    for i = math.max(1, firstIndex - 2), math.min(path.numPoints - 1, firstIndex + window) do
        local distance, f = distanceToSegment(x, z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1])
        if distance < bestDistance then
            bestIndex, bestDistance = i, distance
            bestS = path.s[i] + (path.s[i + 1] - path.s[i]) * f
        end
    end

    return bestIndex, bestS, bestDistance
end


function RoadNetwork:getInfoText()
    if not self:getIsReady() then
        return "Road network not available"
    end

    local stats = self.stats
    return string.format("%d nodes, %.1f km, %d%% reachable both ways, %d two-lane / %d single-lane / %d one-way nodes",
        #self.nodes, stats.totalLength / 1000, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5),
        stats.doubleLane, stats.singleLane, stats.unknownLane)
end
