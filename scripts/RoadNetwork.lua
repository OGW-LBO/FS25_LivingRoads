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
RoadNetwork.JOIN_MIN_REST = 5
RoadNetwork.TURN_COST = 20
RoadNetwork.TURN_SEARCH_DISTANCE = 40
RoadNetwork.TURN_MAX_COS = 0.71
RoadNetwork.TURN_END_TOLERANCE = 8
RoadNetwork.TURN_MANOEUVRE_COST = 80
RoadNetwork.TURN_RADIUS_FACTOR = 1.15
RoadNetwork.TURN_MARGIN = 2
RoadNetwork.TURN_ARC_STEP = 1
RoadNetwork.REVERSE_SPEED = 5
RoadNetwork.JUNCTION_DISTANCE = 30
RoadNetwork.JUNCTION_MAX_COS = 0.87
RoadNetwork.JUNCTION_HEIGHT = 3
RoadNetwork.JUNCTION_TANGENTS = {35, 30, 25, 18, 12, 8, 5}
RoadNetwork.JUNCTION_OVERLAP = 12
RoadNetwork.JUNCTION_MIN_TANGENT = 4
RoadNetwork.CLEAR_SIDE = 2.0
RoadNetwork.CLEAR_STEP = 1
RoadNetwork.DETOUR_LANE_DISTANCE = 15
RoadNetwork.DETOUR_ENTRY_DISTANCES = {10, 15, 20, 30, 40}
RoadNetwork.DETOUR_GOOD_RADIUS = 10
RoadNetwork.DETOUR_LEAD = 6
RoadNetwork.DETOUR_MARGIN = 12
RoadNetwork.DETOUR_CLEARANCE = 2
RoadNetwork.DETOUR_MAX_CELLS = 15000
RoadNetwork.DETOUR_BAND_ITERATIONS = 400
RoadNetwork.DETOUR_STEP = 2
RoadNetwork.DETOUR_MIN_RADIUS = 6
RoadNetwork.DETOUR_CENTER_RANGE = 6
RoadNetwork.DETOUR_CENTER_COST = 0.15
RoadNetwork.DETOUR_ROUGH_COST = 1.5
RoadNetwork.DETOUR_OFF_ROAD_COST = 1.5
RoadNetwork.ROAD_DEPTH = 0.1
RoadNetwork.JUNCTION_STEP = 2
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
RoadNetwork.CURVE_OFFSET_MAX = 2.0
RoadNetwork.TRAILER_SWING_ROOM = 1.2
RoadNetwork.TRAILER_CURVE_FACTOR = 0.7
RoadNetwork.OFFSET_SMOOTHING = 3

RoadNetwork.EDGE_SPLINE = 1
RoadNetwork.EDGE_JOIN = 2
RoadNetwork.EDGE_SEGMENT = 3
RoadNetwork.EDGE_TURN = 4
RoadNetwork.EDGE_JUNCTION = 5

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


-- the connecting line of a join must not point back against either lane
local function getIsJoinForward(dirX, dirZ, fromX, fromZ, toX, toZ, otherX, otherZ)
    local dx, dz = toX - fromX, toZ - fromZ
    local length = MathUtil.vector2Length(dx, dz)
    if length < 1 then
        return true
    end

    dx, dz = dx / length, dz / length
    return dirX * dx + dirZ * dz > RoadNetwork.OPPOSITE_DOT and dx * otherX + dz * otherZ > RoadNetwork.OPPOSITE_DOT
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


function RoadNetwork:addEdge(from, to, cost, kind, footX, footZ, footT, turn, junction)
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

    table.insert(list, {to = to, cost = cost, kind = kind, footX = footX, footZ = footZ, footT = footT, turn = turn, junction = junction})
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

    self.navigationMap = g_currentMission.aiSystem:getNavigationMap()
    self:connectSplines(math.max(RoadNetwork.JOIN_DISTANCE, spacing * 0.6))
    self:connectJunctions()
    self.groundCache = nil
    self:connectTurns()
    self:detectLanes()
    self:findMainNetwork()

    local stats = self.stats
    stats.totalLength = totalLength
    print(string.format("[LivingRoads] Road network: %d splines, %.1f km, %d nodes every %d m, %d%% reachable both ways, %d turning places, %d bridged junctions (%d round obstacles), %d blocked",
        #splines, totalLength / 1000, #self.nodes, spacing, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5), stats.turns, stats.junctions, stats.detours, stats.blockedJunctions))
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

            -- the end of one lane on the start of the opposite one is a hairpin on the spot,
            -- turning there is left to the turning places
            if a.dirX * b.dirX + a.dirZ * b.dirZ > RoadNetwork.OPPOSITE_DOT then
                -- a road split into two splines often leaves a gap at a junction, the end of
                -- one lane is bridged to a lane that continues in line with it
                local isGap = false
                if a.nextNode == nil and distance > joinDistance and distance <= RoadNetwork.GAP_DISTANCE then
                    local dx, dz = (b.x - a.x) / distance, (b.z - a.z) / distance
                    isGap = a.dirX * dx + a.dirZ * dz > RoadNetwork.GAP_DOT and dx * b.dirX + dz * b.dirZ > RoadNetwork.GAP_DOT
                end

                -- joining a lane at its very end leaves nothing to drive on it, chained with
                -- the next join that is a hairpin on the spot instead of a turn
                if (distance <= joinDistance or isGap) and b.nextNode ~= nil
                    and getIsJoinForward(a.dirX, a.dirZ, a.x, a.z, b.x, b.z, b.dirX, b.dirZ) then
                    local cost = distance + RoadNetwork.JOIN_COST + getTurnCost(a.dirX, a.dirZ, a.x, a.z, b.x, b.z, b.dirX, b.dirZ)
                    self:addEdge(i, j, cost, RoadNetwork.EDGE_JOIN)
                end

                local n = b.nextNode
                if n ~= nil and n ~= i then
                    local c = nodes[n]
                    local segmentDistance, f = distanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
                    local segmentLength = MathUtil.vector2Length(c.x - b.x, c.z - b.z)
                    local rest = (1 - f) * segmentLength
                    local footX, footZ = b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f
                    if segmentDistance <= RoadNetwork.JOIN_SEGMENT_DISTANCE and (c.nextNode ~= nil or rest >= RoadNetwork.JOIN_MIN_REST)
                        and segmentLength > 0.01
                        and getIsJoinForward(a.dirX, a.dirZ, a.x, a.z, footX, footZ, (c.x - b.x) / segmentLength, (c.z - b.z) / segmentLength) then
                        local cost = segmentDistance + rest + RoadNetwork.JOIN_COST
                            + getTurnCost(a.dirX, a.dirZ, a.x, a.z, footX, footZ, (c.x - b.x) / segmentLength, (c.z - b.z) / segmentLength)
                        self:addEdge(i, n, cost, RoadNetwork.EDGE_SEGMENT, footX, footZ, b.t + (c.t - b.t) * f)
                    end
                end
            end
        end)
    end
end


-- The opposite lane of a road is a separate spline. Its distance tells the road layout:
-- a few metres apart is a two-lane road, on top of each other is a single-lane track.
-- Turning places where a lane S meets a lane T at an angle, at a junction or crossing.
-- The vehicle drives forward into S, reverses on an arc onto T and drives off along T.
-- X is the intersection of both lane lines, the geometry depends on the vehicle and is
-- worked out in getTurnGeometry.
-- moves along the lane from fraction f of the segment index -> nextNode, negative distances go back
function RoadNetwork:walkLane(index, f, distance)
    local nodes = self.nodes
    for _ = 1, 100 do
        local b = nodes[index]
        local c = nodes[b.nextNode]
        local length = math.max(MathUtil.vector2Length(c.x - b.x, c.z - b.z), 0.01)
        local pos = f * length + distance
        if pos > length then
            if c.nextNode == nil then
                return index, 1
            end
            distance = pos - length
            index, f = b.nextNode, 0
        elseif pos < 0 then
            if b.prevNode == nil then
                return index, 0
            end
            distance = pos
            index, f = b.prevNode, 1
        else
            return index, pos / length
        end
    end

    return index, f
end


function RoadNetwork:getLanePoint(index, f)
    local b = self.nodes[index]
    local c = self.nodes[b.nextNode]
    return b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f, b.t + (c.t - b.t) * f
end


-- first crossing per other spline of the ray from x, z along dirX, dirZ with a lane
function RoadNetwork:findLaneCrossings(x, y, z, dirX, dirZ, splineIndex)
    local nodes = self.nodes
    local crossings = {}

    self:forEachNodeNear(x, z, RoadNetwork.JUNCTION_DISTANCE + self.spacing, function(i, b)
        local c = nodes[b.nextNode or 0]
        if c == nil or b.splineIndex == splineIndex or math.abs(b.y - y) > RoadNetwork.JUNCTION_HEIGHT then
            return
        end

        local ex, ez = c.x - b.x, c.z - b.z
        local length = MathUtil.vector2Length(ex, ez)
        local denominator = dirX * ez - dirZ * ex
        if length < 0.01 or math.abs(denominator) < 0.000001 or math.abs((dirX * ex + dirZ * ez) / length) > RoadNetwork.JUNCTION_MAX_COS then
            return
        end

        local wx, wz = b.x - x, b.z - z
        local u = (wx * ez - wz * ex) / denominator
        local f = (wx * dirZ - wz * dirX) / denominator
        if u >= 0 and u <= RoadNetwork.JUNCTION_DISTANCE and f >= 0 and f <= 1 then
            local crossing = crossings[b.splineIndex]
            if crossing == nil or u < crossing.u then
                crossings[b.splineIndex] = {u = u, index = i, f = f, dirX = ex / length, dirZ = ez / length}
            end
        end
    end)

    return crossings
end


local function addCurve(points, x0, z0, cx, cz, x1, z1)
    local length = MathUtil.vector2Length(cx - x0, cz - z0) + MathUtil.vector2Length(x1 - cx, z1 - cz)
    local numSteps = math.max(1, math.ceil(length / RoadNetwork.JUNCTION_STEP))
    for k = 1, numSteps do
        local f = k / numSteps
        local a, b, c = (1 - f) * (1 - f), 2 * f * (1 - f), f * f
        table.insert(points, {a * x0 + b * cx + c * x1, a * z0 + b * cz + c * z1})
    end

    return length
end


-- side roads often end some metres before the road they lead into, mostly where the road
-- forks round an island, the lane bends off from its end into the other road
-- the vehicle navigation map of the game knows fences, trees and buildings
function RoadNetwork:getIsLineClear(x0, z0, x1, z1)
    local map = self.navigationMap
    if map == nil then
        return true
    end

    local dx, dz = x1 - x0, z1 - z0
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.01 then
        return true
    end
    local nx, nz = -dz / length, dx / length

    local numSteps = math.max(1, math.ceil(length / RoadNetwork.CLEAR_STEP))
    for k = 0, numSteps do
        local f = k / numSteps
        for side = -1, 1 do
            local x = x0 + dx * f + nx * side * RoadNetwork.CLEAR_SIDE
            local z = z0 + dz * f + nz * side * RoadNetwork.CLEAR_SIDE
            local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
            local _, isBlocking = getVehicleNavigationMapCostAtWorldPos(map, x, y, z)
            if isBlocking then
                return false
            end
        end
    end

    return true
end


-- tarmac is hard ground the way tyres see it, roads built as objects are not found this way
function RoadNetwork.getIsRoadSurface(x, y, z)
    local _, _, _, depth = getTerrainAttributesAtWorldPos(g_terrainNode, x, y, z, true, true, true, true, false)
    return depth ~= nil and depth < RoadNetwork.ROAD_DEPTH
end


-- where the simple bends hit an island or a fence, a way is searched cell by cell over the
-- navigation map, kept clear of anything blocking and bent as evenly as a flexible slat
function RoadNetwork:findDetour(startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ)
    local map = self.navigationMap
    if map == nil then
        return nil
    end

    local lead = RoadNetwork.DETOUR_LEAD
    local ax, az = startX + startDirX * lead, startZ + startDirZ * lead
    local bx, bz = endX - endDirX * lead, endZ - endDirZ * lead
    local margin = RoadNetwork.DETOUR_MARGIN
    local minX, minZ = math.floor(math.min(startX, endX) - margin), math.floor(math.min(startZ, endZ) - margin)
    local width = math.floor(math.max(startX, endX) + margin) - minX + 1
    local height = math.floor(math.max(startZ, endZ) + margin) - minZ + 1
    if width * height > RoadNetwork.DETOUR_MAX_CELLS then
        return nil
    end

    -- a cell covers one square metre from its corner on
    -- roadside strips and anything but tarmac cost more, the way keeps to the road itself
    local blocked, costs, offRoad, baseCost, hasRoad = {}, {}, {}, math.huge, false
    local cache = self.groundCache
    for gx = 0, width - 1 do
        for gz = 0, height - 1 do
            local cellKey = (minX + gx) * 100000 + minZ + gz
            local ground = cache[cellKey]
            if ground == nil then
                local x, z = minX + gx + 0.5, minZ + gz + 0.5
                local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
                local cost, isBlocking = getVehicleNavigationMapCostAtWorldPos(map, x, y, z)
                ground = {cost = cost, isBlocking = isBlocking, isRoad = not isBlocking and RoadNetwork.getIsRoadSurface(x, y, z)}
                cache[cellKey] = ground
            end
            local key = gx * height + gz
            if ground.isBlocking then
                blocked[key] = true
            else
                costs[key] = ground.cost
                if ground.cost ~= nil and ground.cost > 0 then
                    baseCost = math.min(baseCost, ground.cost)
                end
                if ground.isRoad then
                    hasRoad = true
                else
                    offRoad[key] = true
                end
            end
        end
    end
    local function getRoughness(key)
        local roughness = 1
        local cost = costs[key]
        if cost ~= nil and baseCost ~= math.huge and cost > baseCost then
            roughness = roughness + RoadNetwork.DETOUR_ROUGH_COST
        end
        if hasRoad and offRoad[key] then
            roughness = roughness + RoadNetwork.DETOUR_OFF_ROAD_COST
        end
        return roughness
    end

    local reach = math.ceil(RoadNetwork.DETOUR_CLEARANCE)
    local clearanceSq = RoadNetwork.DETOUR_CLEARANCE * RoadNetwork.DETOUR_CLEARANCE
    local free = {}
    local function getIsCellFree(gx, gz)
        if gx < reach or gz < reach or gx >= width - reach or gz >= height - reach then
            return false
        end
        local key = gx * height + gz
        if free[key] == nil then
            local isFree = true
            for ox = -reach, reach do
                for oz = -reach, reach do
                    if ox * ox + oz * oz <= clearanceSq and blocked[(gx + ox) * height + gz + oz] then
                        isFree = false
                    end
                end
            end
            free[key] = isFree
        end
        return free[key]
    end

    local function getIsPointFree(x, z)
        return getIsCellFree(math.floor(x) - minX, math.floor(z) - minZ)
    end

    -- distance of every cell to the nearest blocked one, the way keeps to the middle of the gap
    local range = RoadNetwork.DETOUR_CENTER_RANGE
    local distance = {}
    local queue, first = {}, 1
    for key in pairs(blocked) do
        distance[key] = 0
        table.insert(queue, key)
    end
    while first <= #queue do
        local key = queue[first]
        first = first + 1
        local gx, gz = math.floor(key / height), key % height
        local d = distance[key]
        if d < range then
            for ox = -1, 1 do
                for oz = -1, 1 do
                    local x, z = gx + ox, gz + oz
                    if (ox ~= 0 or oz ~= 0) and x >= 0 and z >= 0 and x < width and z < height then
                        local nextKey = x * height + z
                        local nd = d + ((ox ~= 0 and oz ~= 0) and 1.414 or 1)
                        if distance[nextKey] == nil or nd < distance[nextKey] then
                            distance[nextKey] = nd
                            table.insert(queue, nextKey)
                        end
                    end
                end
            end
        end
    end

    local function getIsSegmentFree(x0, z0, x1, z1)
        local length = MathUtil.vector2Length(x1 - x0, z1 - z0)
        local numSteps = math.max(1, math.ceil(length * 2))
        for k = 0, numSteps do
            local f = k / numSteps
            if not getIsPointFree(x0 + (x1 - x0) * f, z0 + (z1 - z0) * f) then
                return false
            end
        end
        return true
    end

    if not getIsSegmentFree(startX, startZ, ax, az) or not getIsSegmentFree(bx, bz, endX, endZ) then
        return nil
    end

    local startGX, startGZ = math.floor(ax) - minX, math.floor(az) - minZ
    local goalGX, goalGZ = math.floor(bx) - minX, math.floor(bz) - minZ
    local startCell, goalCell = startGX * height + startGZ, goalGX * height + goalGZ

    local open, openSize = {}, 0
    local function push(cell, value)
        openSize = openSize + 1
        open[openSize] = {cell, value}
        local pos = openSize
        while pos > 1 do
            local parent = math.floor(pos / 2)
            if open[parent][2] <= open[pos][2] then
                break
            end
            open[parent], open[pos] = open[pos], open[parent]
            pos = parent
        end
    end
    local function pop()
        local top = open[1]
        open[1] = open[openSize]
        open[openSize] = nil
        openSize = openSize - 1
        local pos = 1
        while true do
            local l, r, smallest = pos * 2, pos * 2 + 1, pos
            if l <= openSize and open[l][2] < open[smallest][2] then smallest = l end
            if r <= openSize and open[r][2] < open[smallest][2] then smallest = r end
            if smallest == pos then
                break
            end
            open[smallest], open[pos] = open[pos], open[smallest]
            pos = smallest
        end
        return top[1]
    end

    local cost, cameFrom, closed = {[startCell] = 0}, {}, {}
    push(startCell, 0)
    local found = false
    while openSize > 0 do
        local cell = pop()
        if cell == goalCell then
            found = true
            break
        end
        if not closed[cell] then
            closed[cell] = true
            local gx, gz = math.floor(cell / height), cell % height
            for ox = -1, 1 do
                for oz = -1, 1 do
                    -- diagonal steps only where they cut no blocked corner
                    if (ox ~= 0 or oz ~= 0) and getIsCellFree(gx + ox, gz + oz)
                        and (ox == 0 or oz == 0 or (getIsCellFree(gx + ox, gz) and getIsCellFree(gx, gz + oz))) then
                        local nextCell = (gx + ox) * height + gz + oz
                        local newCost = cost[cell] + ((ox ~= 0 and oz ~= 0) and 1.414 or 1) * getRoughness(nextCell)
                            * (1 + RoadNetwork.DETOUR_CENTER_COST * (range - math.min(distance[nextCell] or range, range)))
                        if cost[nextCell] == nil or newCost < cost[nextCell] then
                            cost[nextCell] = newCost
                            cameFrom[nextCell] = cell
                            push(nextCell, newCost + MathUtil.vector2Length(gx + ox - goalGX, gz + oz - goalGZ))
                        end
                    end
                end
            end
        end
    end
    if not found then
        return nil
    end

    -- the first and last two points hold the direction of the lanes, all others may move
    local band = {}
    for k = 0, lead do
        table.insert(band, {startX + startDirX * k, startZ + startDirZ * k})
    end
    local cells = {}
    local cell = cameFrom[goalCell]
    while cell ~= nil and cell ~= startCell do
        table.insert(cells, 1, {minX + math.floor(cell / height) + 0.5, minZ + cell % height + 0.5})
        cell = cameFrom[cell]
    end
    for _, point in ipairs(cells) do
        table.insert(band, point)
    end
    for k = lead, 0, -1 do
        table.insert(band, {endX - endDirX * k, endZ - endDirZ * k})
    end

    for _ = 1, RoadNetwork.DETOUR_BAND_ITERATIONS do
        for m = 3, #band - 2 do
            local p0, p1, point, p3, p4 = band[m - 2], band[m - 1], band[m], band[m + 1], band[m + 2]
            local tx = (4 * (p1[1] + p3[1]) - p0[1] - p4[1]) / 6
            local tz = (4 * (p1[2] + p3[2]) - p0[2] - p4[2]) / 6
            local nx, nz = point[1] + (tx - point[1]) * 0.5, point[2] + (tz - point[2]) * 0.5
            if getIsSegmentFree(p1[1], p1[2], nx, nz) and getIsSegmentFree(nx, nz, p3[1], p3[2]) then
                point[1], point[2] = nx, nz
            end
        end
    end

    -- evenly spaced again, every point must lie on drivable ground and bend no tighter than allowed
    local points = {}
    local step = RoadNetwork.DETOUR_STEP
    local lastX, lastZ = startX, startZ
    local rest = 0
    for m = 2, #band do
        local x0, z0 = band[m - 1][1], band[m - 1][2]
        local x1, z1 = band[m][1], band[m][2]
        local length = MathUtil.vector2Length(x1 - x0, z1 - z0)
        local pos = step - rest
        while pos <= length do
            local f = pos / length
            table.insert(points, {x0 + (x1 - x0) * f, z0 + (z1 - z0) * f})
            pos = pos + step
        end
        rest = length - (pos - step)
    end
    table.insert(points, {endX, endZ})

    local lastDirX, lastDirZ = startDirX, startDirZ
    local minRadius = math.huge
    for m = 1, #points do
        local nextX, nextZ = endX + endDirX * step, endZ + endDirZ * step
        if m < #points then
            nextX, nextZ = points[m + 1][1], points[m + 1][2]
        end
        if not getIsSegmentFree(lastX, lastZ, points[m][1], points[m][2]) then
            return nil
        end
        local dx, dz = nextX - points[m][1], nextZ - points[m][2]
        local length = MathUtil.vector2Length(dx, dz)
        if length > 0.05 then
            dx, dz = dx / length, dz / length
            local angle = math.acos(math.clamp(lastDirX * dx + lastDirZ * dz, -1, 1))
            if angle > 0.01 then
                minRadius = math.min(minRadius, step / angle)
                if minRadius < RoadNetwork.DETOUR_MIN_RADIUS then
                    return nil
                end
            end
            lastDirX, lastDirZ = dx, dz
        end
        lastX, lastZ = points[m][1], points[m][2]
    end

    return points, minRadius
end


function RoadNetwork:getIsPolylineClear(x, z, points, endX, endZ)
    for _, point in ipairs(points) do
        if not self:getIsLineClear(x, z, point[1], point[2]) then
            return false
        end
        x, z = point[1], point[2]
    end

    return endX == nil or self:getIsLineClear(x, z, endX, endZ)
end


-- side roads often end some metres before the road they lead into, mostly where the road
-- forks round an island: the lane bends off into the other road, as wide as the
-- navigation map allows
function RoadNetwork:connectJunctions()
    local nodes = self.nodes
    self.groundCache = {}
    self.stats.junctions = 0
    self.stats.blockedJunctions = 0
    self.blockedJunctionPositions = {}
    self.stats.detours = 0

    local hasIncoming = {}
    for _, list in pairs(self.edges) do
        for _, edge in ipairs(list) do
            hasIncoming[edge.to] = true
        end
    end

    -- the side lane often ends right at the tip of an island, a wide bend leaves it earlier
    local function bendOut(i, a, crossing, tangent)
        local crossX, crossZ = self:getLanePoint(crossing.index, crossing.f)
        local entryIndex, entryF = self:walkLane(crossing.index, crossing.f, math.max(tangent, RoadNetwork.JUNCTION_MIN_TANGENT))
        local entryX, entryZ, entryT = self:getLanePoint(entryIndex, entryF)

        local result = {to = nodes[entryIndex].nextNode, junction = {entryT = entryT}}
        local points, startX, startZ, bendX, bendZ
        local length = crossing.u - tangent
        if length < 0 then
            if a.prevNode == nil then
                return nil
            end
            local exitIndex, exitF = self:walkLane(a.prevNode, 1, length)
            local exitT
            bendX, bendZ, exitT = self:getLanePoint(exitIndex, exitF)
            startX, startZ = bendX, bendZ
            points = {{bendX, bendZ}}
            result.from = exitIndex
            result.junction.exitT = exitT
            length = 0
        else
            bendX, bendZ = crossX - a.dirX * tangent, crossZ - a.dirZ * tangent
            startX, startZ = a.x, a.z
            points = {}
            if length > 0.5 then
                table.insert(points, {bendX, bendZ})
            end
            result.from = i
        end

        length = length + addCurve(points, bendX, bendZ, crossX, crossZ, entryX, entryZ)
        if not self:getIsPolylineClear(startX, startZ, points) then
            return nil
        end
        result.junction.points = points
        result.length = length

        return result
    end

    local function bendIn(i, a, crossing, tangent)
        local crossX, crossZ = self:getLanePoint(crossing.index, crossing.f)
        local exitIndex, exitF = self:walkLane(crossing.index, crossing.f, -math.max(tangent, RoadNetwork.JUNCTION_MIN_TANGENT))
        local exitX, exitZ, exitT = self:getLanePoint(exitIndex, exitF)
        local points = {{exitX, exitZ}}
        local result = {from = exitIndex, junction = {exitT = exitT, points = points}}

        local endX, endZ
        local rest = crossing.u - tangent
        if rest < 0 then
            if a.nextNode == nil then
                return nil
            end
            local entryIndex, entryF = self:walkLane(i, 0, -rest)
            local entryT
            endX, endZ, entryT = self:getLanePoint(entryIndex, entryF)
            result.to = nodes[entryIndex].nextNode
            result.junction.entryT = entryT
            rest = 0
        else
            endX, endZ = crossX + a.dirX * tangent, crossZ + a.dirZ * tangent
            result.to = i
        end

        result.length = addCurve(points, exitX, exitZ, crossX, crossZ, endX, endZ) + rest
        local clearX, clearZ
        if result.to == i then
            clearX, clearZ = a.x, a.z
        end
        if not self:getIsPolylineClear(exitX, exitZ, points, clearX, clearZ) then
            return nil
        end

        return result
    end

    -- the way round leaves and joins both lanes some metres away from the junction
    local function findDetourWith(isOut, i, a, crossing, entryDistance)
        local laneIndex, laneF, laneT, startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ
        local result = {junction = {isDetour = true}}
        if isOut then
            if a.prevNode == nil then
                return nil
            end
            local exitIndex, exitF = self:walkLane(a.prevNode, 1, -RoadNetwork.DETOUR_LANE_DISTANCE)
            startX, startZ, result.junction.exitT = self:getLanePoint(exitIndex, exitF)
            startDirX, startDirZ = a.dirX, a.dirZ
            result.from = exitIndex

            laneIndex, laneF = self:walkLane(crossing.index, crossing.f, entryDistance)
            endX, endZ, laneT = self:getLanePoint(laneIndex, laneF)
            endDirX, endDirZ = crossing.dirX, crossing.dirZ
            result.to = nodes[laneIndex].nextNode
            result.junction.entryT = laneT
        else
            if a.nextNode == nil then
                return nil
            end
            laneIndex, laneF = self:walkLane(crossing.index, crossing.f, -entryDistance)
            startX, startZ, result.junction.exitT = self:getLanePoint(laneIndex, laneF)
            startDirX, startDirZ = crossing.dirX, crossing.dirZ
            result.from = laneIndex

            local entryIndex, entryF = self:walkLane(i, 0, RoadNetwork.DETOUR_LANE_DISTANCE)
            endX, endZ, result.junction.entryT = self:getLanePoint(entryIndex, entryF)
            endDirX, endDirZ = a.dirX, a.dirZ
            result.to = nodes[entryIndex].nextNode
        end

        local points, minRadius = self:findDetour(startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ)
        if points == nil then
            return nil
        end

        local length, lastX, lastZ = 0, startX, startZ
        for _, point in ipairs(points) do
            length = length + MathUtil.vector2Length(point[1] - lastX, point[2] - lastZ)
            lastX, lastZ = point[1], point[2]
        end
        table.insert(points, 1, {startX, startZ})
        result.junction.points = points
        result.length = length
        result.minRadius = minRadius

        return result
    end

    -- the main lane is joined as close to the junction as a comfortable bend allows, further
    -- off only where it gets too tight
    local function findDetour(isOut, i, a, crossing)
        local best
        for _, entryDistance in ipairs(RoadNetwork.DETOUR_ENTRY_DISTANCES) do
            local result = findDetourWith(isOut, i, a, crossing, entryDistance)
            if result ~= nil then
                if result.minRadius >= RoadNetwork.DETOUR_GOOD_RADIUS then
                    return result
                end
                if best == nil or result.minRadius > best.minRadius then
                    best = result
                end
            end
        end
        return best
    end

    local function findBend(bend, i, a, crossing)
        local lastTangent
        for _, maxTangent in ipairs(RoadNetwork.JUNCTION_TANGENTS) do
            local tangent = math.min(crossing.u + RoadNetwork.JUNCTION_OVERLAP, maxTangent)
            if tangent ~= lastTangent then
                local result = bend(i, a, crossing, tangent)
                if result ~= nil then
                    return result
                end
                lastTangent = tangent
            end
        end

        local result = findDetour(bend == bendOut, i, a, crossing)
        if result ~= nil then
            self.stats.detours = self.stats.detours + 1
            return result
        end

        self.stats.blockedJunctions = self.stats.blockedJunctions + 1
        table.insert(self.blockedJunctionPositions, {a.x, a.z})
        print(string.format("[LivingRoads] Junction at %.0f %.0f blocked, spline %d to %d", a.x, a.z, a.splineIndex, nodes[crossing.index].splineIndex))
        return nil
    end

    local junctions = {}
    for i, a in ipairs(nodes) do
        local hasOutgoing = a.nextNode ~= nil or #(self.edges[i] or {}) > 0

        if not hasOutgoing then
            for _, crossing in pairs(self:findLaneCrossings(a.x, a.y, a.z, a.dirX, a.dirZ, a.splineIndex)) do
                local result = findBend(bendOut, i, a, crossing)
                if result ~= nil then
                    result.dirX, result.dirZ, result.otherX, result.otherZ = a.dirX, a.dirZ, crossing.dirX, crossing.dirZ
                    table.insert(junctions, result)
                end
            end
        end

        if a.prevNode == nil and not hasIncoming[i] then
            for _, crossing in pairs(self:findLaneCrossings(a.x, a.y, a.z, -a.dirX, -a.dirZ, a.splineIndex)) do
                local result = findBend(bendIn, i, a, crossing)
                if result ~= nil then
                    result.dirX, result.dirZ, result.otherX, result.otherZ = crossing.dirX, crossing.dirZ, a.dirX, a.dirZ
                    table.insert(junctions, result)
                end
            end
        end
    end

    -- added afterwards, a bridged lane end must not count as connected for the next one
    for _, entry in ipairs(junctions) do
        local cost = entry.length + RoadNetwork.JOIN_COST + RoadNetwork.TURN_COST * math.acos(math.clamp(entry.dirX * entry.otherX + entry.dirZ * entry.otherZ, -1, 1))
        self:addEdge(entry.from, entry.to, cost, RoadNetwork.EDGE_JUNCTION, nil, nil, nil, nil, entry.junction)
        self.stats.junctions = self.stats.junctions + 1
    end
end


function RoadNetwork:connectTurns()
    local nodes = self.nodes
    local tolerance = RoadNetwork.TURN_END_TOLERANCE
    self.stats.turns = 0

    for i, s0 in ipairs(nodes) do
        local s1 = s0.nextNode ~= nil and nodes[s0.nextNode] or nil
        local lengthS = s1 ~= nil and MathUtil.vector2Length(s1.x - s0.x, s1.z - s0.z) or 0

        if lengthS > 1 then
            local sDirX, sDirZ = (s1.x - s0.x) / lengthS, (s1.z - s0.z) / lengthS

            self:forEachNodeNear(s0.x, s0.z, RoadNetwork.TURN_SEARCH_DISTANCE, function(j, u)
                if u.splineIndex == s0.splineIndex or u.prevNode == nil then
                    return
                end

                local p = nodes[u.prevNode]
                local lengthT = MathUtil.vector2Length(u.x - p.x, u.z - p.z)
                if lengthT < 1 or math.abs(s0.y - p.y) > 3 then
                    return
                end

                local tDirX, tDirZ = (u.x - p.x) / lengthT, (u.z - p.z) / lengthT
                local cross = sDirX * tDirZ - sDirZ * tDirX
                if math.abs(sDirX * tDirX + sDirZ * tDirZ) > RoadNetwork.TURN_MAX_COS or math.abs(cross) < 0.1 then
                    return
                end

                local wx, wz = p.x - s0.x, p.z - s0.z
                local a = (wx * tDirZ - wz * tDirX) / cross
                local b = (wx * sDirZ - wz * sDirX) / cross

                -- X has to lie on this segment of both lanes, beyond it only where a lane ends
                local minA = s0.prevNode == nil and -tolerance or 0
                local minB = p.prevNode == nil and -tolerance or 0
                local maxB = u.nextNode == nil and lengthT + tolerance or lengthT
                if a < minA or a > lengthS or b < minB or b > maxB then
                    return
                end

                local turn = {
                    x = s0.x + sDirX * a, z = s0.z + sDirZ * a,
                    sDirX = sDirX, sDirZ = sDirZ, tDirX = tDirX, tDirZ = tDirZ,
                    a = a, lengthS = lengthS,
                    -- room on T behind X, a lane that goes on before p offers more
                    backRoom = b + (p.prevNode ~= nil and self.spacing or 0)
                }

                local cost = RoadNetwork.TURN_MANOEUVRE_COST + MathUtil.vector2Length(u.x - s0.x, u.z - s0.z)
                self:addEdge(i, j, cost, RoadNetwork.EDGE_TURN, nil, nil, nil, turn)
                self.stats.turns = self.stats.turns + 1
            end)
        end
    end
end


-- Fillet of radius r between the ray from X into S and the ray from X back along T.
-- Returns nil if the vehicle cannot turn here.
function RoadNetwork.getTurnGeometry(turn, profile)
    if profile.hasTrailer then
        return nil
    end

    local radius = profile.turnRadius * RoadNetwork.TURN_RADIUS_FACTOR
    local r1x, r1z = turn.sDirX, turn.sDirZ
    local r2x, r2z = -turn.tDirX, -turn.tDirZ
    local alpha = math.acos(math.clamp(r1x * r2x + r1z * r2z, -1, 1))
    local tangent = radius / math.tan(alpha * 0.5)

    local forward = tangent + RoadNetwork.TURN_MARGIN
    local back = tangent + RoadNetwork.TURN_MARGIN
    if turn.a + forward > turn.lengthS or back > turn.backRoom then
        return nil
    end

    local geometry = {
        f = (turn.a + forward) / turn.lengthS,
        startX = turn.x + r1x * forward, startZ = turn.z + r1z * forward,
        endX = turn.x + r2x * back, endZ = turn.z + r2z * back,
        points = {}
    }

    local ax, az = turn.x + r1x * tangent, turn.z + r1z * tangent
    local bx, bz = turn.x + r2x * tangent, turn.z + r2z * tangent
    local bisectorLength = MathUtil.vector2Length(r1x + r2x, r1z + r2z)
    local bisectorX, bisectorZ = (r1x + r2x) / bisectorLength, (r1z + r2z) / bisectorLength
    local centerDistance = radius / math.sin(alpha * 0.5)
    local cx, cz = turn.x + bisectorX * centerDistance, turn.z + bisectorZ * centerDistance

    local angleA = math.atan2(ax - cx, az - cz)
    local angleB = math.atan2(bx - cx, bz - cz)
    local sweep = angleB - angleA
    if sweep > math.pi then
        sweep = sweep - 2 * math.pi
    elseif sweep < -math.pi then
        sweep = sweep + 2 * math.pi
    end

    local numSteps = math.max(2, math.ceil(math.abs(sweep) * radius / RoadNetwork.TURN_ARC_STEP))
    for k = 0, numSteps do
        local angle = angleA + sweep * k / numSteps
        table.insert(geometry.points, {cx + math.sin(angle) * radius, cz + math.cos(angle) * radius})
    end

    return geometry
end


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


-- plain text dump for checking the network outside the game: splines every metre, nodes, edges
function RoadNetwork:writeToFile(filename, areaX, areaZ)
    if not self:getIsReady() then
        return false
    end

    local file = io.open(filename, "w")
    if file == nil then
        return false
    end

    for splineIndex, spline in ipairs(g_currentMission.aiSystem.roadSplines) do
        local length = getSplineLength(spline) or 0
        file:write(string.format("S %d %.1f %s\n", splineIndex, length, tostring(getUserAttribute(spline, "maxWidth"))))
        if length > 0 then
            local t = 0
            local x, _, z = getSplinePosition(spline, 0)
            file:write(string.format("P %d %.2f %.2f\n", splineIndex, x, z))
            while t < 1 do
                local nx, _, nz, nt = getSplinePositionWithDistance(spline, t, 1, true, 0.01)
                if nt == nil or nt <= t then
                    break
                end
                file:write(string.format("P %d %.2f %.2f\n", splineIndex, nx, nz))
                t = nt
            end
        end
    end

    for i, node in ipairs(self.nodes) do
        file:write(string.format("N %d %d %.4f %.2f %.2f %.2f %.3f %.3f %d %d %.1f %d %s\n", i, node.splineIndex, node.t, node.x, node.y, node.z,
            node.dirX, node.dirZ, node.prevNode or 0, node.nextNode or 0, node.width, node.lanes, tostring(self.mainNetwork[i] == true)))
    end

    for i, list in pairs(self.edges) do
        for _, edge in ipairs(list) do
            file:write(string.format("E %d %d %d %.1f\n", i, edge.to, edge.kind, edge.cost))
        end
    end

    -- blocking cells of the navigation map round blocked junctions and the given area
    local map = self.navigationMap
    if map ~= nil then
        local areas = {}
        for _, position in ipairs(self.blockedJunctionPositions or {}) do
            table.insert(areas, position)
        end
        if areaX ~= nil then
            table.insert(areas, {areaX, areaZ})
        end

        local done = {}
        for _, area in ipairs(areas) do
            local cx, cz = math.floor(area[1]), math.floor(area[2])
            for x = cx - 40, cx + 40 do
                for z = cz - 40, cz + 40 do
                    local key = x * 100000 + z
                    if not done[key] then
                        done[key] = true
                        local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
                        local cost, isBlocking = getVehicleNavigationMapCostAtWorldPos(map, x, y, z)
                        local isRoad = RoadNetwork.getIsRoadSurface(x + 0.5, y, z + 0.5)
                        file:write(string.format("B %d %d %d %d %d\n", x, z, isBlocking and 1 or 0, math.floor((cost or 0) + 0.5), isRoad and 1 or 0))
                    end
                end
            end
        end
    end

    file:close()
    return true
end


function RoadNetwork:searchRoute(fromIndex, toIndex, profile, vehicleProfile)
    local nodes = self.nodes
    local target = nodes[toIndex]

    local function estimate(i)
        local node = nodes[i]
        return MathUtil.vector2Length(target.x - node.x, target.z - node.z)
    end

    local function canUse(fromNode, edge)
        if edge.kind == RoadNetwork.EDGE_TURN and (vehicleProfile == nil or RoadNetwork.getTurnGeometry(edge.turn, vehicleProfile) == nil) then
            return false
        end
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
    local filterProfile = profile
    if ignoreProfile then
        filterProfile = nil
    end
    local route, edges = self:searchRoute(fromIndex, toIndex, filterProfile, profile)
    if route == nil then
        if not ignoreProfile and self:searchRoute(fromIndex, toIndex, nil, profile) ~= nil then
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
    local path = {x = {}, y = {}, z = {}, node = {}, isFixed = {}, isReverse = {}, legs = {{first = 1, isForward = true}},
        numNodes = #route, numJoins = 0, numTurns = 0}
    local isFixed, isReverse = false, false

    local function add(x, y, z, nodeIndex)
        local n = #path.x
        if n > 0 and MathUtil.vector2Length(x - path.x[n], z - path.z[n]) < 0.5 then
            return
        end
        table.insert(path.x, x)
        table.insert(path.y, y)
        table.insert(path.z, z)
        table.insert(path.node, nodeIndex)
        table.insert(path.isFixed, isFixed)
        table.insert(path.isReverse, isReverse)
    end

    -- legs share their turning point, s keeps growing along the driven distance
    local function startLeg(isForward)
        local n = #path.x
        path.legs[#path.legs].last = n
        table.insert(path.legs, {first = n, isForward = isForward})
        isReverse = not isForward
    end

    local function addLine(x0, z0, x1, z1, y, nodeIndex)
        local length = MathUtil.vector2Length(x1 - x0, z1 - z0)
        local numSteps = math.max(1, math.ceil(length / RoadNetwork.PATH_STEP))
        for k = 1, numSteps do
            local f = k / numSteps
            local x, z = x0 + (x1 - x0) * f, z0 + (z1 - z0) * f
            add(x, math.max(y, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)), z, nodeIndex)
        end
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
        elseif edge and edge.kind == RoadNetwork.EDGE_JUNCTION then
            local junction = edge.junction
            if junction.exitT ~= nil then
                addSpline(nodeA.spline, nodeA.t, junction.exitT, a)
            end
            local n = #path.x
            local lastX, lastZ = path.x[n], path.z[n]
            -- a way round an obstacle already keeps its distance, it is driven as it is
            isFixed = junction.isDetour == true
            for _, point in ipairs(junction.points) do
                addLine(lastX, lastZ, point[1], point[2], nodeA.y, a)
                lastX, lastZ = point[1], point[2]
            end
            isFixed = false
            if junction.entryT ~= nil then
                addSpline(nodeB.spline, junction.entryT, nodeB.t, b)
            else
                addLine(lastX, lastZ, nodeB.x, nodeB.z, nodeB.y, b)
            end
            path.numJoins = path.numJoins + 1
        elseif edge and edge.kind == RoadNetwork.EDGE_TURN then
            local geometry = RoadNetwork.getTurnGeometry(edge.turn, profile)
            if geometry == nil then
                return nil, "turning place does not fit this vehicle"
            end

            local nodeS1 = nodes[nodeA.nextNode]
            addSpline(nodeA.spline, nodeA.t, nodeA.t + (nodeS1.t - nodeA.t) * geometry.f, a)
            isFixed = true
            add(geometry.startX, nodeA.y, geometry.startZ, a)

            startLeg(false)
            local lastX, lastZ = geometry.startX, geometry.startZ
            for _, point in ipairs(geometry.points) do
                addLine(lastX, lastZ, point[1], point[2], nodeA.y, a)
                lastX, lastZ = point[1], point[2]
            end
            addLine(lastX, lastZ, geometry.endX, geometry.endZ, nodeA.y, a)

            startLeg(true)
            addLine(geometry.endX, geometry.endZ, nodeB.x, nodeB.z, nodeB.y, b)
            isFixed = false
            path.numTurns = path.numTurns + 1
        else
            path.numJoins = path.numJoins + 1
        end

        add(nodeB.x, nodeB.y, nodeB.z, b)
    end

    path.numPoints = #path.x
    path.legs[#path.legs].last = path.numPoints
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
            -- with a trailer the tractor swings out, the road edge is the lesser evil than
            -- the trailer cutting into a fence on the inside
            room = math.max(room, RoadNetwork.TRAILER_SWING_ROOM)
            local offTracking = profile.trailerLength * profile.trailerLength * math.abs(curvature) * 0.5
            local outward = math.min(offTracking * RoadNetwork.CURVE_OFFSET_FACTOR, RoadNetwork.CURVE_OFFSET_MAX, room)
            offset = offset - outward * (curvature > 0 and 1 or -1)
        end

        offsets[i] = offset
    end

    local radius = RoadNetwork.OFFSET_SMOOTHING
    for i = 1, n do
        if not path.isFixed[i] then
            local sum, count = 0, 0
            for k = math.max(1, i - radius), math.min(n, i + radius) do
                if not path.isFixed[k] then
                    sum = sum + offsets[k]
                    count = count + 1
                end
            end
            local offset = sum / count
            path.x[i] = path.x[i] + normalsX[i] * offset
            path.z[i] = path.z[i] + normalsZ[i] * offset
        end
    end
end


function RoadNetwork:updatePathSpeeds(path, profile)
    path.speed = {}
    for i = 1, path.numPoints do
        local node = self.nodes[path.node[i]]
        local curvature = math.abs(RoadNetwork.getPathCurvature(path, i))
        local speed = math.min(profile.maxSpeed, RoadNetwork.LANE_MAX_SPEED[node.lanes]) / 3.6
        if curvature > 0.0001 then
            local lateralAcceleration = profile.lateralAcceleration
            if profile.hasTrailer then
                lateralAcceleration = lateralAcceleration * RoadNetwork.TRAILER_CURVE_FACTOR
            end
            speed = math.min(speed, math.sqrt(lateralAcceleration / curvature))
        end
        if path.isReverse[i] then
            speed = math.min(speed, RoadNetwork.REVERSE_SPEED / 3.6)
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


-- a route may come back over the same road the other way round, parts of the path running
-- against the given heading are left out
function RoadNetwork.projectOnPath(path, x, z, firstIndex, window, minIndex, maxIndex, headingX, headingZ)
    minIndex, maxIndex = minIndex or 1, maxIndex or path.numPoints
    firstIndex = math.clamp(firstIndex, minIndex, math.max(minIndex, maxIndex - 1))
    local bestIndex, bestS, bestDistance = firstIndex, path.s[firstIndex], math.huge
    for i = math.max(minIndex, firstIndex - 2), math.min(maxIndex - 1, firstIndex + window) do
        local distance, f = distanceToSegment(x, z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1])
        if headingX ~= nil and headingX * (path.x[i + 1] - path.x[i]) + headingZ * (path.z[i + 1] - path.z[i]) < 0 then
            distance = math.huge
        end
        if distance < bestDistance then
            bestIndex, bestDistance = i, distance
            bestS = path.s[i] + (path.s[i + 1] - path.s[i]) * f
        end
    end

    -- standing across the path, nothing points the right way
    if bestDistance == math.huge and headingX ~= nil then
        return RoadNetwork.projectOnPath(path, x, z, firstIndex, window, minIndex, maxIndex)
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
