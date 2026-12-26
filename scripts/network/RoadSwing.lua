-- Whether a vehicle gets from one lane to the next: every join is driven once per build of
-- vehicle, with the lane before and after it. Where a bend is tighter than the vehicle can turn
-- it swings out, into a fence or off the road, and a trailer cuts the corner behind it.

-- lane driven before and after a join, the lane itself bends as well
RoadNetwork.SWING_LANE = 15
-- how far beside its line a vehicle gets without anybody minding; above that a join is only
-- taken where the way round is long, counted in metres of way per metre, and never above the limit
RoadNetwork.SWING_GOOD = 1
RoadNetwork.SWING_COST = 500
RoadNetwork.SWING_MAX = 2
-- how far beside the roadway the tyres of a trailer may run; above that a join counts as a way
-- round as well, but it is never refused, some places have no better one
RoadNetwork.OFF_ROAD_GOOD = 0.5
RoadNetwork.OFF_ROAD_COST = 300
-- in a bend up to this a trailer hardly leaves the track of the tractor
RoadNetwork.OFF_ROAD_MIN_TURN = math.rad(25)


local function addPoint(points, x, z)
    local last = points[#points]
    if last == nil or MathUtil.vector2Length(x - last[1], z - last[2]) >= 0.5 then
        table.insert(points, {x, z})
    end
end


local function addSpline(points, spline, t0, t1, maxDistance)
    local t, distance = t0, 0
    while distance < maxDistance do
        local x, _, z, nt = getSplinePositionWithDistance(spline, t, RoadNetwork.PATH_STEP, true, 0.01)
        if nt == nil or nt <= t or nt >= t1 then
            return false
        end
        addPoint(points, x, z)
        t, distance = nt, distance + RoadNetwork.PATH_STEP
    end

    return true
end


-- the lane up to a node, from the first node far enough back
local function addLaneBefore(points, nodes, index)
    local node = nodes[index]
    local first, distance = node, 0
    while first.prevNode ~= nil and distance < RoadNetwork.SWING_LANE do
        local prev = nodes[first.prevNode]
        distance = distance + MathUtil.vector2Length(first.x - prev.x, first.z - prev.z)
        first = prev
    end
    addPoint(points, first.x, first.z)
    addSpline(points, node.spline, first.t, node.t, math.huge)
    addPoint(points, node.x, node.z)
end


local function addLaneAfter(points, nodes, index)
    local node = nodes[index]
    local last, distance = node, 0
    while last.nextNode ~= nil and distance < RoadNetwork.SWING_LANE do
        local following = nodes[last.nextNode]
        distance = distance + MathUtil.vector2Length(following.x - last.x, following.z - last.z)
        last = following
    end
    if last ~= node and not addSpline(points, node.spline, node.t, last.t, RoadNetwork.SWING_LANE) then
        addPoint(points, last.x, last.z)
    end
end


-- the same points RoadNetwork:createPath puts together for an edge, up to the node it leads to
local function addEdgePoints(points, nodes, from, to, edge, junction)
    local a, b = nodes[from], nodes[to]
    if junction ~= nil then
        if junction.exitT ~= nil then
            addSpline(points, a.spline, a.t, junction.exitT, math.huge)
        end
        for _, point in ipairs(junction.points) do
            addPoint(points, point[1], point[2])
        end
        if junction.entryT ~= nil then
            addSpline(points, b.spline, junction.entryT, b.t, math.huge)
        end
    elseif edge.kind == RoadNetwork.EDGE_SEGMENT then
        addPoint(points, edge.footX, edge.footZ)
        addSpline(points, b.spline, edge.footT, b.t, math.huge)
    elseif edge.kind == RoadNetwork.EDGE_SPLINE then
        addSpline(points, a.spline, a.t, b.t, math.huge)
    end
    addPoint(points, b.x, b.z)
end


-- how far it gets beside one line of a junction
function RoadNetwork.getJunctionSwing(junction, profile)
    local points = {}
    addLaneBefore(points, junction.nodes, junction.from)
    addEdgePoints(points, junction.nodes, junction.from, junction.to, nil, junction)
    addLaneAfter(points, junction.nodes, junction.to)

    return RoadSweep.getSwing(points, profile)
end


local function getIsJoin(edge)
    return edge.kind == RoadNetwork.EDGE_JOIN or edge.kind == RoadNetwork.EDGE_SEGMENT or edge.kind == RoadNetwork.EDGE_JUNCTION
end


-- the join before this one when there is hardly any lane in between: the node it starts from
-- and the edges up to here, nil where the vehicle comes along its lane
local function getChain(job, fromNode)
    local chain, index, distance = {}, fromNode, 0
    while distance < RoadNetwork.SWING_LANE do
        local edge, before = job.cameBy[index], job.cameFrom[index]
        if edge == nil or edge.kind == RoadNetwork.EDGE_TURN then
            return nil
        end
        table.insert(chain, 1, {from = before, edge = edge})
        if getIsJoin(edge) then
            return chain
        end
        local a, b = job.nodes[before], job.nodes[index]
        distance = distance + MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        index = before
    end

    return nil
end


-- the line driven at a join: the lane before, the join, with a chain all of it, the lane after;
-- and with which of its points the join begins
local function getJoinPoints(nodes, chain, fromNode, edge)
    local points = {}
    addLaneBefore(points, nodes, chain ~= nil and chain[1].from or fromNode)
    for _, hop in ipairs(chain or {}) do
        addEdgePoints(points, nodes, hop.from, hop.edge.to, hop.edge, hop.edge.junction)
    end
    local first = #points + 1
    addEdgePoints(points, nodes, fromNode, edge.to, edge, edge.junction)
    addLaneAfter(points, nodes, edge.to)

    return points, first
end


-- what is worked out at a join holds for one build of vehicle and one way of getting there
local function getJoinKey(profile, chain)
    if chain == nil then
        return profile.key
    end
    local edge = chain[1].edge

    return profile.key .. ":" .. chain[1].from .. ":" .. edge.to .. (edge.junction ~= nil and edge.junction.wideKey or "")
end


function RoadNetwork.getApproachKey(job, fromNode)
    return getJoinKey(job.profile, getChain(job, fromNode))
end


-- the line driven at a join on the way of this search
function RoadNetwork.getJoinLine(job, fromNode, edge)
    return getJoinPoints(job.nodes, getChain(job, fromNode), fromNode, edge)
end


-- how far the vehicle of this search gets beside its line at a join, kept with the edge. Two
-- joins right behind each other are driven as one, together they may be a turn on the spot.
function RoadNetwork.getEdgeSwing(job, fromNode, edge)
    if not getIsJoin(edge) then
        return 0
    end

    local profile = job.profile
    local chain = getChain(job, fromNode)
    if chain == nil and edge.junction ~= nil then
        return edge.junction.fit[profile.key].swing
    end

    local key = getJoinKey(profile, chain)
    edge.swing = edge.swing or {}
    local swing = edge.swing[key]
    if swing == nil then
        swing = RoadSweep.getSwing(getJoinPoints(job.nodes, chain, fromNode, edge), profile)
        edge.swing[key] = swing
    end

    return swing
end


-- the largest change of direction along a line
local function getTurn(points)
    local heading, lowest, highest = 0, 0, 0
    for k = 2, #points - 1 do
        local ax, az = points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2]
        local bx, bz = points[k + 1][1] - points[k][1], points[k + 1][2] - points[k][2]
        heading = heading + math.atan2(ax * bz - az * bx, ax * bx + az * bz)
        lowest, highest = math.min(lowest, heading), math.max(highest, heading)
    end

    return highest - lowest
end


-- how far the tyres run beside the roadway when a trailer reaches a join the way of this
-- search: still at an angle from the bend before, not pulled out straight
function RoadNetwork:getEdgeOffRoad(job, fromNode, edge)
    local profile = job.profile
    if not profile.hasTrailer or not getIsJoin(edge) then
        return 0
    end

    local chain = getChain(job, fromNode)
    local key = getJoinKey(profile, chain)
    edge.offRoad = edge.offRoad or {}
    local offRoad = edge.offRoad[key]
    if offRoad == nil then
        local points = getJoinPoints(job.nodes, chain, fromNode, edge)
        offRoad = 0
        if getTurn(points) > RoadNetwork.OFF_ROAD_MIN_TURN then
            offRoad = RoadSweep.getOffRoad(points, self:measureClearance(points), profile)
        end
        edge.offRoad[key] = offRoad
    end

    return offRoad
end


-- metres of way added for a join this vehicle does not get round cleanly
function RoadNetwork.getSwingCost(swing)
    return math.max(0, swing - RoadNetwork.SWING_GOOD) * RoadNetwork.SWING_COST
end


function RoadNetwork.getOffRoadCost(offRoad)
    return math.max(0, offRoad - RoadNetwork.OFF_ROAD_GOOD) * RoadNetwork.OFF_ROAD_COST
end


-- all that is added for a join. The track of a trailer takes the longest to work out, it is
-- left out once the way costs more than the limit.
function RoadNetwork:getJoinCost(job, fromNode, edge, limit)
    local cost = RoadNetwork.getSwingCost(RoadNetwork.getEdgeSwing(job, fromNode, edge))
    if cost < limit and not job.isExitSearch then
        cost = cost + RoadNetwork.getOffRoadCost(self:getEdgeOffRoad(job, fromNode, edge))
    end

    return cost
end
