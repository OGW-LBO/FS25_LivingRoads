-- Junctions a map brings with lanes of its own. There the path just goes on from one spline to
-- the next, so nothing tells it apart from an ordinary bend. It is a junction where the path
-- turns off across a lane that goes straight on, or into a road whose own lane goes straight on,
-- and where a short connecting lane crosses one that runs through. The cars on the road that
-- goes straight on have the right of way. A line fitted into a junction may also begin in the
-- middle of it, then the junction starts further back.

-- the path turns off if its heading changes this much over the metres before and behind
RoadNetwork.CROSSING_TURN_DOT = math.cos(math.rad(30))
RoadNetwork.CROSSING_TURN_DISTANCE = 12
-- a lane goes straight on up to this bend between two of its nodes
RoadNetwork.CROSSING_STRAIGHT_DOT = math.cos(math.rad(20))
RoadNetwork.CROSSING_HEIGHT = 4
-- a connecting lane is no longer than this
RoadNetwork.CONNECTION_LENGTH = 45
-- lanes crossing at less than this angle run beside each other
RoadNetwork.CROSSING_MAX_DOT = math.cos(math.rad(25))
-- another lane ends where the path gets onto the road
RoadNetwork.MERGE_DISTANCE = 2.5
RoadNetwork.MERGE_MIN_DOT = 0.9
-- crossings closer together than this are one junction, nobody stops between them
RoadNetwork.CROSSING_GAP = 12
-- the junction starts this far beside the first lane, if the path gets that far off at all
RoadNetwork.CROSSING_ROOM = 5
RoadNetwork.CROSSING_START_MIN = 6
RoadNetwork.CROSSING_START_MAX = 20
-- the path is in the way of a lane this close to it. What runs along the path before the junction,
-- either way, is the own road
RoadNetwork.CROSSING_NEAR = 2
RoadNetwork.CROSSING_OWN_DOT = 0.7


local function getSplineIndex(network, path, i)
    local node = network.nodes[path.node[i]]
    return node ~= nil and node.splineIndex or nil
end


-- the point of the path this many metres before or behind point i
local function getPointAt(path, i, distance)
    local s = path.s[i] + distance
    local step = distance < 0 and -1 or 1
    while path.s[i + step] ~= nil and (path.s[i] - s) * step < 0 do
        i = i + step
    end

    return i
end


-- whether the path turns off on its way from point i to point j
local function getIsTurning(path, i, j)
    local dirX, dirZ = RoadNetwork.getPathHeading(path, getPointAt(path, i, -RoadNetwork.CROSSING_TURN_DISTANCE))
    local nextX, nextZ = RoadNetwork.getPathHeading(path, getPointAt(path, j, RoadNetwork.CROSSING_TURN_DISTANCE))

    return dirX * nextX + dirZ * nextZ < RoadNetwork.CROSSING_TURN_DOT
end


local function getIsStraight(a, b)
    return a ~= nil and b ~= nil and a.dirX * b.dirX + a.dirZ * b.dirZ > RoadNetwork.CROSSING_STRAIGHT_DOT
end


-- which splines are no more than a connection between two others
local function getConnections(network)
    if network.connections == nil then
        local lengths = {}
        for _, node in ipairs(network.nodes) do
            local nextNode = network.nodes[node.nextNode or 0]
            local length = nextNode ~= nil and MathUtil.vector2Length(nextNode.x - node.x, nextNode.z - node.z) or 0
            lengths[node.splineIndex] = (lengths[node.splineIndex] or 0) + length
        end
        network.connections = {}
        for splineIndex, length in pairs(lengths) do
            network.connections[splineIndex] = length < RoadNetwork.CONNECTION_LENGTH
        end
    end

    return network.connections
end


local function getSide(ax, az, bx, bz, x, z)
    return (bx - ax) * (z - az) - (bz - az) * (x - ax)
end


local function getAreCrossing(ax, az, bx, bz, cx, cz, dx, dz)
    return getSide(ax, az, bx, bz, cx, cz) * getSide(ax, az, bx, bz, dx, dz) <= 0
        and getSide(cx, cz, dx, dz, ax, az) * getSide(cx, cz, dx, dz, bx, bz) <= 0
end


-- a lane straight on that the path crosses between the points i and i + 1
local function findCrossedLane(network, path, i, ownSplines, isTurning, isConnection)
    local connections = getConnections(network)
    local ax, az, bx, bz = path.x[i], path.z[i], path.x[i + 1], path.z[i + 1]
    local length = MathUtil.vector2Length(bx - ax, bz - az)
    local found = nil
    network:forEachNodeNear(ax, az, network.spacing + length, function(_, node)
        local nextNode = network.nodes[node.nextNode or 0]
        if found ~= nil or nextNode == nil or ownSplines[node.splineIndex] or math.abs(node.y - path.y[i]) > RoadNetwork.CROSSING_HEIGHT then
            return
        end
        if not isTurning and (not isConnection or connections[node.splineIndex]) then
            return
        end
        if getIsStraight(node, nextNode) and getAreCrossing(ax, az, bx, bz, node.x, node.z, nextNode.x, nextNode.z) then
            local dot = ((bx - ax) * node.dirX + (bz - az) * node.dirZ) / length
            if math.abs(dot) < RoadNetwork.CROSSING_MAX_DOT then
                found = node
            end
        end
    end)

    return found
end


-- a lane straight on that ends where the path gets onto the road at point i
local function findMergingLane(network, path, i, ownSplines)
    local dirX, dirZ = RoadNetwork.getPathHeading(path, math.min(path.numPoints, i + 1))
    local found = nil
    network:forEachNodeNear(path.x[i], path.z[i], RoadNetwork.MERGE_DISTANCE, function(_, node)
        if found == nil and node.nextNode == nil and not ownSplines[node.splineIndex]
            and MathUtil.vector2Length(node.x - path.x[i], node.z - path.z[i]) < RoadNetwork.MERGE_DISTANCE
            and math.abs(node.y - path.y[i]) < RoadNetwork.CROSSING_HEIGHT
            and node.dirX * dirX + node.dirZ * dirZ > RoadNetwork.MERGE_MIN_DOT
            and getIsStraight(network.nodes[node.prevNode or 0], node) then
            found = node
        end
    end)

    return found
end


-- back from the crossing until the path is well beside the lane, or runs along it
local function getStartPoint(path, i, lane)
    local lastDistance = 0
    local k = i
    while k > 1 and not path.isReverse[k - 1] and not path.isFixed[k - 1] do
        local way = path.s[i] - path.s[k]
        local distance = math.abs((path.x[k] - lane.x) * lane.dirZ - (path.z[k] - lane.z) * lane.dirX)
        if path.s[i] - path.s[k - 1] > RoadNetwork.CROSSING_START_MAX or way >= RoadNetwork.CROSSING_START_MIN
            and (distance > RoadNetwork.CROSSING_ROOM or distance < lastDistance + 0.1) then
            break
        end
        lastDistance = distance
        k = k - 1
    end

    return k
end


-- a junction already known at this point or right behind it
local function findKnownJunction(path, i)
    for _, junction in ipairs(path.junctions) do
        local last = math.min(junction.last, path.numPoints)
        if path.s[i] > path.s[junction.first] - RoadNetwork.CROSSING_GAP and path.s[i] < path.s[last] + RoadNetwork.JUNCTION_EXIT then
            return junction
        end
    end

    return nil
end


-- the pieces of lanes the path is in the way of at point i
local function forEachLaneAt(network, path, i, callback)
    local x, z = path.x[i], path.z[i]
    network:forEachNodeNear(x, z, network.spacing + RoadNetwork.CROSSING_NEAR, function(_, node)
        local nextNode = network.nodes[node.nextNode or 0]
        if nextNode ~= nil and math.abs(node.y - path.y[i]) < RoadNetwork.CROSSING_HEIGHT
            and RoadNetwork.getDistanceToSegment(x, z, node.x, node.z, nextNode.x, nextNode.z) < RoadNetwork.CROSSING_NEAR then
            callback(node, nextNode)
        end
    end)
end


-- the first lane straight on a known junction gets in the way of, and the point where it does
local function findFirstLane(network, path, junction)
    local from = getPointAt(path, junction.first, -RoadNetwork.CROSSING_TURN_DISTANCE)
    local ownSplines = {}
    for i = from, getPointAt(path, junction.first, -RoadNetwork.CROSSING_START_MIN) do
        local dirX, dirZ = RoadNetwork.getPathHeading(path, i)
        forEachLaneAt(network, path, i, function(node)
            if math.abs(node.dirX * dirX + node.dirZ * dirZ) > RoadNetwork.CROSSING_OWN_DOT then
                ownSplines[node.splineIndex] = true
            end
        end)
    end

    for i = from, math.min(junction.last, path.numPoints) do
        local lane = nil
        local dirX, dirZ = RoadNetwork.getPathHeading(path, i)
        ownSplines[getSplineIndex(network, path, i) or 0] = true
        forEachLaneAt(network, path, i, function(node, nextNode)
            if not ownSplines[node.splineIndex] and getIsStraight(node, nextNode)
                and math.abs(node.dirX * dirX + node.dirZ * dirZ) < RoadNetwork.CROSSING_MAX_DOT then
                lane = node
            end
        end)
        if lane ~= nil then
            return lane, i
        end
    end

    return nil
end


-- adds them to the junctions of the path, which needs its distances by then
function RoadNetwork:addMapJunctions(path)
    for _, junction in ipairs(path.junctions) do
        if getIsTurning(path, junction.first, math.min(junction.last, path.numPoints)) then
            local lane, i = findFirstLane(self, path, junction)
            if lane ~= nil then
                junction.first = math.min(junction.first, getStartPoint(path, i, lane))
            end
        end
    end

    local connections = getConnections(self)
    for i = 2, path.numPoints - 1 do
        if not path.isReverse[i] and not path.isFixed[i] and not path.isFixed[i + 1] then
            local splineIndex, nextIndex = getSplineIndex(self, path, i), getSplineIndex(self, path, i + 1)
            local lastIndex = getSplineIndex(self, path, i - 1)
            local isTurning = getIsTurning(path, i, i)
            if isTurning or connections[splineIndex] then
                local ownSplines = {[lastIndex or 0] = true, [splineIndex or 0] = true, [nextIndex or 0] = true}
                local lane = findCrossedLane(self, path, i, ownSplines, isTurning, connections[splineIndex])
                if lane == nil and isTurning and lastIndex ~= splineIndex then
                    lane = findMergingLane(self, path, i, ownSplines)
                end
                if lane ~= nil then
                    local first = getStartPoint(path, i, lane)
                    local known = findKnownJunction(path, i)
                    if known == nil then
                        table.insert(path.junctions, {first = first, last = i + 1})
                    else
                        known.first = math.min(known.first, first)
                        known.last = math.max(known.last, i + 1)
                    end
                end
            end
        end
    end
    table.sort(path.junctions, function(a, b) return a.first < b.first end)
end
