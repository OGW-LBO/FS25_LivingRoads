-- Road splines of the map turned into nodes every few metres, and the lane ends joined to
-- the lanes they lead into.

RoadNetwork.CURVE_STEP = 4
RoadNetwork.CURVE_WINDOW = 3
RoadNetwork.JOIN_SEGMENT_DISTANCE = 10
RoadNetwork.GAP_DISTANCE = 30
RoadNetwork.GAP_DOT = 0.95
RoadNetwork.JOIN_MIN_REST = 5
-- a road on a bridge is not joined to the one below, a gap in a steep road still is
RoadNetwork.JOIN_MAX_SLOPE = 0.25
RoadNetwork.OPPOSITE_DOT = -0.3
-- a join turning more than 45 degrees is a corner, its line is fitted like a bridged junction
RoadNetwork.JOIN_MAX_TURN_DOT = math.cos(math.rad(45))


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


function RoadNetwork:sampleSpline(spline, splineIndex, spacing)
    local nodes = self.nodes
    local maxWidth = RoadNetwork.getSplineMaxWidth(spline)

    local x, y, z = getSplinePosition(spline, 0)
    local dirX, dirZ = getSplineHeading(spline, 0)
    local current = self:addNode(x, y, z, dirX, dirZ, spline, 0, splineIndex, maxWidth)

    local headingsX, headingsZ, steps = {dirX}, {dirZ}, {}
    local t, sinceNode, lastX, lastY, lastZ = 0, 0, x, y, z
    local guard = 0
    local obstacle, obstacleX, obstacleZ
    local wasOffMap = self:getIsOffMap(x, z)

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

        local isOffMap = self:getIsOffMap(nx, nz)
        if obstacle == nil and isOffMap ~= wasOffMap then
            obstacle = RoadNetwork.MAP_EDGE
            obstacleX, obstacleZ = nx, nz
        end
        wasOffMap = isOffMap
        if obstacle == nil then
            obstacle = self:getLaneObstacle(lastX, lastY, lastZ, nx, ny, nz)
            obstacleX, obstacleZ = nx, nz
        end

        sinceNode = sinceNode + step
        local isEnd = nt >= 1
        if sinceNode >= spacing or (isEnd and sinceNode >= 1) then
            local index = self:addNode(nx, ny, nz, hx, hz, spline, nt, splineIndex, maxWidth)
            -- a lane running into something solid ends before it
            if obstacle == nil then
                nodes[current].nextNode = index
                nodes[index].prevNode = current
                self:addEdge(current, index, sinceNode, RoadNetwork.EDGE_SPLINE)
            else
                self.stats.blockedLanes = (self.stats.blockedLanes or 0) + 1
                table.insert(self.laneCuts, {x = obstacleX, z = obstacleZ})
                if obstacle == RoadNetwork.MAP_EDGE then
                    print(string.format("[LivingRoads] Lane cut at %.0f %.0f, it runs off the map", obstacleX, obstacleZ))
                else
                    print(string.format("[LivingRoads] Lane cut at %.0f %.0f, %s stands in the way", obstacleX, obstacleZ, RoadNetwork.getObstacleName(obstacle)))
                end
                obstacle = nil
            end
            current = index
            sinceNode = 0
        end

        t, lastX, lastY, lastZ = nt, nx, ny, nz
    end
end


-- A sharp join at a lane end or onto a lane start is left to the junction fitting, which
-- bends the line round the corner with room for the vehicle; the plain join is kept in case
-- the fitting does not find the other lane there. laneStart: the start of the lane it leads
-- into when the line is fitted from there, nil when it is fitted from the end of from.
function RoadNetwork:addCornerJoin(from, to, cost, kind, laneStart, footX, footZ, footT)
    self.cornerJoins = self.cornerJoins or {}
    local isIn = laneStart ~= nil
    local spline = isIn and self.nodes[from].splineIndex or self.nodes[to].splineIndex
    table.insert(self.cornerJoins, {from = from, to = to, cost = cost, kind = kind, isIn = isIn, at = laneStart or from,
        spline = spline, footX = footX, footZ = footZ, footT = footT})
end


local function getIsSameLevel(y0, y1, distance)
    return math.abs(y1 - y0) <= math.max(RoadNetwork.JUNCTION_HEIGHT, distance * RoadNetwork.JOIN_MAX_SLOPE)
end


-- AI splines are one-way lanes. Two splines are joined where one runs into the other,
-- either at a node or anywhere along a segment. Junctions rarely sit exactly on a node,
-- so testing segments keeps the join distance small and parallel roads stay apart.
function RoadNetwork:joinSplineNode(i, joinDistance)
    local nodes = self.nodes
    local a = nodes[i]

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
            if (distance <= joinDistance or isGap) and b.nextNode ~= nil and getIsSameLevel(a.y, b.y, distance)
                and getIsJoinForward(a.dirX, a.dirZ, a.x, a.z, b.x, b.z, b.dirX, b.dirZ) then
                local cost = distance + RoadNetwork.JOIN_COST + getTurnCost(a.dirX, a.dirZ, a.x, a.z, b.x, b.z, b.dirX, b.dirZ)
                if a.dirX * b.dirX + a.dirZ * b.dirZ < RoadNetwork.JOIN_MAX_TURN_DOT and (a.nextNode == nil or b.prevNode == nil) then
                    self:addCornerJoin(i, j, cost, RoadNetwork.EDGE_JOIN, a.nextNode ~= nil and j or nil)
                else
                    self:addEdge(i, j, cost, RoadNetwork.EDGE_JOIN)
                end
            end

            local n = b.nextNode
            if n ~= nil and n ~= i then
                local c = nodes[n]
                local segmentDistance, f = RoadNetwork.getDistanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
                local segmentLength = MathUtil.vector2Length(c.x - b.x, c.z - b.z)
                local rest = (1 - f) * segmentLength
                local footX, footZ = b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f
                -- a foot right before the next node counts with the way the lane runs on from
                -- there, at a bend that is the opposite lane and the join a hairpin on the spot
                local isHairpin = rest < RoadNetwork.JOIN_SEGMENT_DISTANCE and a.dirX * c.dirX + a.dirZ * c.dirZ <= RoadNetwork.OPPOSITE_DOT
                if segmentDistance <= RoadNetwork.JOIN_SEGMENT_DISTANCE and (c.nextNode ~= nil or rest >= RoadNetwork.JOIN_MIN_REST)
                    and segmentLength > 0.01 and not isHairpin and getIsSameLevel(a.y, b.y + (c.y - b.y) * f, segmentDistance)
                    and getIsJoinForward(a.dirX, a.dirZ, a.x, a.z, footX, footZ, (c.x - b.x) / segmentLength, (c.z - b.z) / segmentLength) then
                    local cost = segmentDistance + rest + RoadNetwork.JOIN_COST
                        + getTurnCost(a.dirX, a.dirZ, a.x, a.z, footX, footZ, (c.x - b.x) / segmentLength, (c.z - b.z) / segmentLength)
                    if (a.nextNode == nil or b.prevNode == nil)
                        and (a.dirX * (c.x - b.x) + a.dirZ * (c.z - b.z)) / segmentLength < RoadNetwork.JOIN_MAX_TURN_DOT then
                        self:addCornerJoin(i, n, cost, RoadNetwork.EDGE_SEGMENT, a.nextNode ~= nil and j or nil, footX, footZ, b.t + (c.t - b.t) * f)
                    else
                        self:addEdge(i, n, cost, RoadNetwork.EDGE_SEGMENT, footX, footZ, b.t + (c.t - b.t) * f)
                    end
                end
            end
        end
    end)
end
