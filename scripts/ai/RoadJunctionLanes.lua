-- The lanes of the other cars around a junction. The cars of the game follow the same splines
-- the road network is made of, so the way of a car is followed along its lane instead of
-- straight on, and the line through a junction is free to stop on until it reaches a lane of
-- another road.
RoadJunctionLanes = {}

-- a car belongs to a lane this close to it that runs its way
RoadJunctionLanes.LANE_DISTANCE = 2.5
RoadJunctionLanes.LANE_MIN_DOT = 0.7
-- one lane goes on in the next one at its end, if that bends off no more than this
RoadJunctionLanes.NEXT_MIN_DOT = 0.9
RoadJunctionLanes.LINE_STEP = 1
-- lanes within this way before the junction are the own road
RoadJunctionLanes.OWN_DISTANCE = 4
-- half a car and some room, beside half of the own width
RoadJunctionLanes.CAR_MARGIN = 1.5
-- the front keeps this far off the other lane
RoadJunctionLanes.LANE_GAP = 0.5
-- the way behind the junction that counts as the road it leads into
RoadJunctionLanes.ROAD_AHEAD = 60
-- a way has no more points than this, a broken lane without any length could go round for ever
RoadJunctionLanes.MAX_POINTS = 60
-- anything further above or below is another road
RoadJunctionLanes.HEIGHT = 4


local function forEachSegmentNear(network, x, y, z, range, callback)
    local nodes = network.nodes
    network:forEachNodeNear(x, z, range + network.spacing, function(index, node)
        local nextNode = nodes[node.nextNode or 0]
        if nextNode ~= nil and math.abs(node.y - y) < RoadJunctionLanes.HEIGHT then
            callback(index, node, nextNode)
        end
    end)
end


-- the points of the line through the junction, every metre
local function getLine(path, junction)
    local line = {}
    local hint = junction.first
    local s = junction.startS
    while s <= junction.endS do
        local x, y, z, _, _, index = RoadNetwork.getPathPoint(path, s, hint)
        table.insert(line, {s = s, x = x, y = y, z = z})
        hint = index
        s = s + RoadJunctionLanes.LINE_STEP
    end

    return line
end


-- where the line comes within the margin of a lane that is not the own road, or nil
local function getConflictS(network, path, junction, margin)
    local line = junction.line
    local middle = line[math.ceil(#line * 0.5)]
    local range = (junction.endS - junction.startS) * 0.5 + RoadJunctionLanes.OWN_DISTANCE + margin
    local segments = {}
    forEachSegmentNear(network, middle.x, middle.y, middle.z, range, function(_, a, b)
        table.insert(segments, {spline = a.splineIndex, ax = a.x, az = a.z, bx = b.x, bz = b.z})
    end)

    local isOwn = junction.isOwnLane
    for back = 0, RoadJunctionLanes.OWN_DISTANCE do
        local x, _, z = RoadNetwork.getPathPoint(path, math.max(0, junction.startS - back), junction.first)
        for _, segment in ipairs(segments) do
            if RoadNetwork.getDistanceToSegment(x, z, segment.ax, segment.az, segment.bx, segment.bz) < margin then
                isOwn[segment.spline] = true
            end
        end
    end

    for _, point in ipairs(line) do
        for _, segment in ipairs(segments) do
            if not isOwn[segment.spline]
                and RoadNetwork.getDistanceToSegment(point.x, point.z, segment.ax, segment.az, segment.bx, segment.bz) < margin then
                return point.s
            end
        end
    end

    return nil
end


-- Works out once per junction of a path how far the front may go in and still stop. minCommit
-- is the least distance behind the start of the junction.
function RoadJunctionLanes.prepare(network, path, junction, profile, minCommit)
    if junction.line ~= nil then
        return
    end

    junction.line = getLine(path, junction)
    junction.isOwnLane = {}
    junction.commitS = junction.startS + minCommit
    if network == nil or not network:getIsReady() then
        return
    end

    local conflictS = getConflictS(network, path, junction, profile.width * 0.5 + RoadJunctionLanes.CAR_MARGIN)
    if conflictS ~= nil then
        junction.commitS = math.max(junction.commitS, conflictS - RoadJunctionLanes.LANE_GAP)
    end
end


local function findLane(network, x, y, z, dirX, dirZ)
    local bestIndex, bestF, bestDistance = nil, 0, RoadJunctionLanes.LANE_DISTANCE
    forEachSegmentNear(network, x, y, z, RoadJunctionLanes.LANE_DISTANCE, function(index, a, b)
        local length = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        if length > 0.01 and ((b.x - a.x) * dirX + (b.z - a.z) * dirZ) / length > RoadJunctionLanes.LANE_MIN_DOT then
            local distance, f = RoadNetwork.getDistanceToSegment(x, z, a.x, a.z, b.x, b.z)
            if distance < bestDistance then
                bestIndex, bestF, bestDistance = index, f, distance
            end
        end
    end)

    return bestIndex, bestF
end


-- the start of the lane that goes on where this one ends
local function getNextLane(network, index)
    local node = network.nodes[index]
    local best, bestDot = nil, RoadJunctionLanes.NEXT_MIN_DOT
    for _, edge in ipairs(network.edges[index] or {}) do
        local to = network.nodes[edge.to]
        if edge.kind == RoadNetwork.EDGE_JOIN and to.nextNode ~= nil then
            local dot = node.dirX * to.dirX + node.dirZ * to.dirZ
            if dot > bestDot then
                best, bestDot = edge.to, dot
            end
        end
    end

    return best
end


-- The way of a car over the next distance metres, along its lane and straight on where there
-- is none. Returns the points and the index of the spline the car is on, or nil.
function RoadJunctionLanes.getTrack(network, x, y, z, dirX, dirZ, distance)
    local track = {{x = x, y = y, z = z}}
    local index, f
    if network ~= nil and network:getIsReady() then
        index, f = findLane(network, x, y, z, dirX, dirZ)
    end
    local splineIndex = index ~= nil and network.nodes[index].splineIndex or nil

    while index ~= nil and distance > 0 and #track < RoadJunctionLanes.MAX_POINTS do
        local a = network.nodes[index]
        local b = network.nodes[a.nextNode]
        local length = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        local rest = length * (1 - f)
        if rest > distance then
            local t = f + distance / length
            table.insert(track, {x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t})
            return track, splineIndex
        end

        table.insert(track, {x = b.x, y = b.y, z = b.z})
        distance = distance - rest
        dirX, dirZ = b.dirX, b.dirZ
        index, f = a.nextNode, 0
        if b.nextNode == nil then
            index = getNextLane(network, index)
        end
    end

    if distance > 0 then
        local last = track[#track]
        table.insert(track, {x = last.x + dirX * distance, y = last.y, z = last.z + dirZ * distance})
    end

    return track, splineIndex
end


-- how far along the track it first comes within the margin of the junction line, and the path
-- position it does so at, or nil
function RoadJunctionLanes.getContactDistance(junction, track, margin)
    local travelled = 0
    for k = 1, math.max(1, #track - 1) do
        local a = track[k]
        local b = track[k + 1] or a
        local firstF, firstS = nil, nil
        for _, point in ipairs(junction.line) do
            local distance, f = RoadNetwork.getDistanceToSegment(point.x, point.z, a.x, a.z, b.x, b.z)
            if distance < margin and math.abs(point.y - a.y) < RoadJunctionLanes.HEIGHT then
                if firstF == nil or f < firstF then
                    firstF, firstS = f, point.s
                end
            end
        end

        local length = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        if firstF ~= nil then
            return travelled + length * firstF, firstS
        end
        travelled = travelled + length
    end

    return nil
end


function RoadJunctionLanes.getTrackPoint(track, distance)
    for k = 1, #track - 1 do
        local a, b = track[k], track[k + 1]
        local length = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        if distance < length then
            local f = distance / length
            return {x = a.x + (b.x - a.x) * f, y = a.y + (b.y - a.y) * f, z = a.z + (b.z - a.z) * f}
        end
        distance = distance - length
    end

    return track[#track]
end


-- whether the point lies on the path from the junction on
function RoadJunctionLanes.getIsOnPath(path, junction, point, margin)
    local i = junction.first
    while i < path.numPoints and path.s[i] < junction.endS + RoadJunctionLanes.ROAD_AHEAD do
        if RoadNetwork.getDistanceToSegment(point.x, point.z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1]) < margin then
            return true
        end
        i = i + 1
    end

    return false
end
