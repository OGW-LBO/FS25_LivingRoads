-- The drivable path along a route: points, offsets in curves and speeds.

RoadNetwork.REVERSE_SPEED = 5
RoadNetwork.PATH_STEP = 3
RoadNetwork.CURVATURE_DISTANCE = 4
RoadNetwork.CURVE_OFFSET_FACTOR = 0.5
RoadNetwork.CURVE_OFFSET_MAX = 2.0
RoadNetwork.TRAILER_SWING_ROOM = 1.2
RoadNetwork.TRAILER_CURVE_FACTOR = 0.7
RoadNetwork.OFFSET_SMOOTHING = 3

RoadNetwork.LANE_MAX_SPEED = {
    [RoadNetwork.LANES_UNKNOWN] = 40,
    [RoadNetwork.LANES_SINGLE] = 30,
    [RoadNetwork.LANES_DOUBLE] = math.huge
}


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
        local distance, f = RoadNetwork.getDistanceToSegment(x, z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1])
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
