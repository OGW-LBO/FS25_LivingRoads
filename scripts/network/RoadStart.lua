-- The place on the road a vehicle starts from.

RoadNetwork.START_DISTANCE = 20
-- the lane behind the start this far at least is part of the path, to back up into
RoadNetwork.RUN_UP = 40
RoadNetwork.START_DOT = 0.8
-- no straight lane this close: the vehicle may stand in a tight bend
RoadNetwork.START_NEAR_DISTANCE = 3
RoadNetwork.START_BEND_STEPS = 50


-- Between two nodes a hairpin runs far off the straight line. The closest place on the lane
-- itself that the vehicle is facing, as fraction between the nodes, and its distance.
function RoadNetwork:getPlaceOnBend(a, b, x, z, dirX, dirZ)
    local bestF, bestDistance = nil, math.huge
    local t, lastX, lastZ = a.t, a.x, a.z
    for _ = 1, RoadNetwork.START_BEND_STEPS do
        local nx, _, nz, nt = getSplinePositionWithDistance(a.spline, t, RoadNetwork.CURVE_STEP, true, 0.01)
        if nt == nil or nt <= t or nt >= b.t then
            nx, nz, nt = b.x, b.z, b.t
        end

        local sx, sz = nx - lastX, nz - lastZ
        local length = MathUtil.vector2Length(sx, sz)
        if length > 0.01 and (sx * dirX + sz * dirZ) / length >= RoadNetwork.START_DOT then
            local distance, f = RoadNetwork.getDistanceToSegment(x, z, lastX, lastZ, nx, nz)
            if distance < bestDistance then
                bestF, bestDistance = (t + (nt - t) * f - a.t) / (b.t - a.t), distance
            end
        end

        if nt >= b.t then
            break
        end
        t, lastX, lastZ = nt, nx, nz
    end

    return bestF, bestDistance
end


-- The path starts beside the vehicle on the segment it is facing, not at the nearest node:
-- at a fork that node may well belong to the branching road. With the height given, the road
-- on the own level goes before one above or below.
function RoadNetwork:getStartSegment(x, z, dirX, dirZ, y)
    local nodes = self.nodes
    local bestIndex, bestDistance, bestF, bestScore = nil, nil, 0, RoadNetwork.START_DISTANCE
    local bends = {}

    local function compare(index, a, b, distance, f)
        local score = distance
        if y ~= nil then
            score = score + math.max(0, math.abs(a.y + (b.y - a.y) * f - y) - RoadNetwork.JUNCTION_HEIGHT)
        end
        if score < bestScore then
            bestIndex, bestDistance, bestF, bestScore = index, distance, f, score
        end
    end

    self:forEachNodeNear(x, z, RoadNetwork.START_DISTANCE + self.spacing, function(index, a)
        if a.nextNode == nil then
            return
        end

        local b = nodes[a.nextNode]
        if a.dirX * b.dirX + a.dirZ * b.dirZ < RoadNetwork.START_DOT then
            table.insert(bends, index)
        end

        local sx, sz = b.x - a.x, b.z - a.z
        local length = MathUtil.vector2Length(sx, sz)
        if length < 0.01 or (sx * dirX + sz * dirZ) / length < RoadNetwork.START_DOT then
            return
        end

        local distance, f = RoadNetwork.getDistanceToSegment(x, z, a.x, a.z, b.x, b.z)
        compare(index, a, b, distance, f)
    end)

    if bestScore > RoadNetwork.START_NEAR_DISTANCE then
        for _, index in ipairs(bends) do
            local a, b = nodes[index], nodes[nodes[index].nextNode]
            local f, distance = self:getPlaceOnBend(a, b, x, z, dirX, dirZ)
            if f ~= nil then
                compare(index, a, b, distance, f)
            end
        end
    end

    return bestIndex, bestF, bestDistance
end


-- why no lane was found to start on: the nearest one, how far and in which direction
-- where on the spline the lane behind the start begins, nil where there is none
function RoadNetwork:getRunUpT(segmentIndex, start)
    local nodes = self.nodes
    local node = nodes[segmentIndex]
    local distance = MathUtil.vector2Length(start.x - node.x, start.z - node.z)
    while distance < RoadNetwork.RUN_UP and node.prevNode ~= nil do
        local previous = nodes[node.prevNode]
        if previous.spline ~= start.spline or previous.t >= node.t then
            break
        end
        distance = distance + MathUtil.vector2Length(node.x - previous.x, node.z - previous.z)
        node = previous
    end
    if node.spline ~= start.spline or node.t >= start.t then
        return nil
    end

    return node.t
end


function RoadNetwork:getNoStartText(x, z, dirX, dirZ)
    local text = string.format("no road ahead of the vehicle at %.0f %.0f", x, z)
    local index, distance = self:getNearestNode(x, z, RoadNetwork.START_DISTANCE * 5)
    if index == nil then
        return text .. ", no lane within 100 m"
    end

    local node = self.nodes[index]
    local angle = math.deg(math.acos(math.clamp(node.dirX * dirX + node.dirZ * dirZ, -1, 1)))
    return string.format("%s, nearest lane %.0f m away at %.0f %.0f, %.0f degrees off the heading%s", text, distance, node.x, node.z, angle,
        node.nextNode == nil and ", it ends there" or "")
end
