-- Start, target and route search over the road network.

RoadNetwork.START_DISTANCE = 20
RoadNetwork.START_DOT = 0.8
RoadNetwork.TARGET_DISTANCE = 60
-- every node this close to the target counts as arriving there, so a junction line that joins
-- the road a little beyond the nearest node does not send the vehicle round a long loop
RoadNetwork.ARRIVAL_DISTANCE = 30
RoadNetwork.SEARCH_LIMIT = 6000
RoadNetwork.SEARCH_LIMIT_PER_NODE = 4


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

        local distance, f = RoadNetwork.getDistanceToSegment(x, z, a.x, a.z, b.x, b.z)
        if distance < bestDistance then
            bestIndex, bestDistance, bestF = index, distance, f
        end
    end)

    return bestIndex, bestF, bestDistance
end


-- why no lane was found to start on: the nearest one, how far and in which direction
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


-- the nodes a route may end at, each with what is left from there to the target
function RoadNetwork:getArrivals(targetX, targetZ)
    local arrivals, count = {}, 0
    local others = {}
    self:forEachNodeNear(targetX, targetZ, RoadNetwork.ARRIVAL_DISTANCE, function(index, node)
        local distance = MathUtil.vector2Length(node.x - targetX, node.z - targetZ)
        if distance <= RoadNetwork.ARRIVAL_DISTANCE then
            -- where both lanes are near, the one the vehicle can drive on from wins
            if self.mainNetwork[index] then
                arrivals[index] = distance
                count = count + 1
            else
                others[index] = distance
            end
        end
    end)
    if count == 0 then
        for index, distance in pairs(others) do
            arrivals[index] = distance
            count = count + 1
        end
    end

    if count == 0 then
        local index, distance = self:getNearestNode(targetX, targetZ, RoadNetwork.TARGET_DISTANCE)
        if index == nil then
            return nil
        end
        arrivals[index] = distance
    end

    return arrivals
end


-- cheapest route to one of the arrivals, counting the rest of the way to the target as well
function RoadNetwork:searchRoute(fromIndex, targetX, targetZ, arrivals, profile, vehicleProfile)
    local nodes = self.nodes

    -- never more than the rest: every edge costs at least the distance it covers
    local function estimate(i)
        local node = nodes[i]
        return MathUtil.vector2Length(targetX - node.x, targetZ - node.z)
    end

    local function canUse(fromNode, edge)
        if edge.kind == RoadNetwork.EDGE_TURN and (vehicleProfile == nil or RoadNetwork.getTurnGeometry(edge.turn, vehicleProfile) == nil) then
            return false
        end
        -- of the lines at a junction only the one this vehicle takes, without a vehicle the best
        if edge.kind == RoadNetwork.EDGE_JUNCTION then
            if profile == nil then
                return edge.junction.rank == 1
            end
            return RoadNetwork.getJunctionChoice(edge.junction.group, profile) == edge.junction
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

    -- index 0 stands for the target itself, reached from the best arrival
    local cost, cameFrom, cameBy, closed = {[fromIndex] = 0}, {}, {}, {}
    local arrival, arrivalCost = nil, math.huge
    push(fromIndex, estimate(fromIndex))

    local limit = math.max(RoadNetwork.SEARCH_LIMIT, #nodes * RoadNetwork.SEARCH_LIMIT_PER_NODE)
    local iterations, found = 0, false
    while heapSize > 0 and iterations < limit do
        iterations = iterations + 1
        local i = pop()
        if i == 0 then
            found = true
            break
        end

        if not closed[i] then
            closed[i] = true
            if arrivals[i] ~= nil and cost[i] + arrivals[i] < arrivalCost then
                arrival, arrivalCost = i, cost[i] + arrivals[i]
                push(0, arrivalCost)
            end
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
    local i = arrival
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
        return nil, self:getNoStartText(startX, startZ, dirX, dirZ)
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

    local arrivals = self:getArrivals(targetX, targetZ)
    if arrivals == nil then
        return nil, "no road near the target"
    end
    local filterProfile = profile
    if ignoreProfile then
        filterProfile = nil
    end
    local route, edges = self:searchRoute(fromIndex, targetX, targetZ, arrivals, filterProfile, profile)
    if route == nil then
        if not ignoreProfile and self:searchRoute(fromIndex, targetX, targetZ, arrivals, nil, profile) ~= nil then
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
