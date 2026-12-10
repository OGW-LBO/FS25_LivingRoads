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
RoadNetwork.OPPOSITE_DOT = -0.3
RoadNetwork.DEFAULT_WIDTH = 4

RoadNetwork.EDGE_SPLINE = 1
RoadNetwork.EDGE_JOIN = 2
RoadNetwork.EDGE_SEGMENT = 3
RoadNetwork.EDGE_TURN = 4
RoadNetwork.EDGE_JUNCTION = 5

RoadNetwork.LANES_UNKNOWN = 0
RoadNetwork.LANES_SINGLE = 1
RoadNetwork.LANES_DOUBLE = 2



function RoadNetwork.getDistanceToSegment(px, pz, ax, az, bx, bz)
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
                    local segmentDistance, f = RoadNetwork.getDistanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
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


function RoadNetwork:getInfoText()
    if not self:getIsReady() then
        return "Road network not available"
    end

    local stats = self.stats
    return string.format("%d nodes, %.1f km, %d%% reachable both ways, %d two-lane / %d single-lane / %d one-way nodes",
        #self.nodes, stats.totalLength / 1000, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5),
        stats.doubleLane, stats.singleLane, stats.unknownLane)
end
