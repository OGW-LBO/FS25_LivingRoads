-- Target and route search over the road network.

RoadNetwork.TARGET_DISTANCE = 60
-- every node this close to the target counts as arriving there, so a junction line that joins
-- the road a little beyond the nearest node does not send the vehicle round a long loop
RoadNetwork.ARRIVAL_DISTANCE = 30
-- at a join without a fitted line the vehicle starts to turn this far before the corner and may
-- run this far past it, further out it is off the road (see RoadDriver.MAX_DEVIATION)
RoadNetwork.CORNER_TURN_IN = 3
RoadNetwork.CORNER_MAX_OVERSHOOT = 4
RoadNetwork.SEARCH_LIMIT = 6000
RoadNetwork.SEARCH_LIMIT_PER_NODE = 4
-- a target counts as a dead end for a vehicle that reaches fewer nodes than this from there, on
-- a small network it is this share of the main one
RoadNetwork.EXIT_NODES = 100
RoadNetwork.EXIT_SHARE = 0.25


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


-- The route search runs as a job that can stop at a deadline and carry on in the next frame,
-- a junction line that has to be checked for a new vehicle costs a few milliseconds each.

local function push(job, index, value)
    local heap = job.heap
    job.heapSize = job.heapSize + 1
    heap[job.heapSize] = {index, value}
    local pos = job.heapSize
    while pos > 1 do
        local parent = math.floor(pos / 2)
        if heap[parent][2] <= heap[pos][2] then
            break
        end
        heap[parent], heap[pos] = heap[pos], heap[parent]
        pos = parent
    end
end


local function pop(job)
    local heap = job.heap
    local top = heap[1]
    heap[1] = heap[job.heapSize]
    heap[job.heapSize] = nil
    job.heapSize = job.heapSize - 1
    local pos = 1
    while true do
        local l, r, smallest = pos * 2, pos * 2 + 1, pos
        if l <= job.heapSize and heap[l][2] < heap[smallest][2] then smallest = l end
        if r <= job.heapSize and heap[r][2] < heap[smallest][2] then smallest = r end
        if smallest == pos then
            break
        end
        heap[smallest], heap[pos] = heap[pos], heap[smallest]
        pos = smallest
    end
    return top[1]
end


-- never more than the rest: every edge costs at least the distance it covers
local function estimate(job, i)
    local node = job.nodes[i]
    return MathUtil.vector2Length(job.targetX - node.x, job.targetZ - node.z)
end


-- what kept the search back, counted with the first place, for the text when nothing is found
local function refuse(job, name, fromNode)
    local entry = job.refused[name]
    if entry == nil then
        local node = job.nodes[fromNode]
        entry = {count = 0, x = node.x, z = node.z}
        job.refused[name] = entry
        table.insert(job.refusedNames, name)
    end
    entry.count = entry.count + 1

    return false
end


-- how far a vehicle on its tightest circle runs past the corner between two lanes
function RoadNetwork.getCornerOvershoot(a, b, turnRadius)
    local angle = math.acos(math.clamp(a.dirX * b.dirX + a.dirZ * b.dirZ, -1, 1))
    return turnRadius * math.tan(angle * 0.5) - RoadNetwork.CORNER_TURN_IN
end


local function getIsCorner(edge)
    return edge ~= nil and (edge.kind == RoadNetwork.EDGE_JOIN or edge.kind == RoadNetwork.EDGE_SEGMENT)
end


-- two corners right behind each other count as one: out onto a road and straight back again
-- is a turn on the spot
local function getIsDoubleCorner(job, fromNode, edge)
    local before = job.cameBy[fromNode]
    if not getIsCorner(edge) or not getIsCorner(before) then
        return false
    end
    local nodes, turnRadius = job.nodes, job.profile.turnRadius
    local node = nodes[fromNode]
    if before.kind == RoadNetwork.EDGE_SEGMENT
        and MathUtil.vector2Length(node.x - before.footX, node.z - before.footZ) > turnRadius * 2 then
        return false
    end

    return RoadNetwork.getCornerOvershoot(nodes[job.cameFrom[fromNode]], nodes[edge.to], turnRadius) > RoadNetwork.CORNER_MAX_OVERSHOOT
end


-- true or false, nil when a junction still has to be checked and the time is up
local function canUse(job, fromNode, edge, deadline)
    local profile, vehicleProfile = job.profile, job.vehicleProfile
    if edge.kind == RoadNetwork.EDGE_TURN and (vehicleProfile == nil or RoadNetwork.getTurnGeometry(edge.turn, vehicleProfile) == nil) then
        return refuse(job, vehicleProfile ~= nil and vehicleProfile.hasTrailer and "turning places (trailer)" or "turning places", fromNode)
    end
    -- of the lines at a junction only the one this vehicle takes, without a vehicle the best
    if edge.kind == RoadNetwork.EDGE_JUNCTION then
        if profile == nil then
            return edge.junction.rank == 1
        end
        local choice = RoadNetwork.getJunctionChoice(edge.junction.group, profile, deadline)
        if choice == nil then
            return nil
        end
        if choice == false then
            return refuse(job, "junction lines", fromNode)
        end
        if choice ~= edge.junction then
            return false
        end
        return RoadNetwork.getEdgeSwing(job, fromNode, edge) <= RoadNetwork.SWING_MAX or refuse(job, "tight joins", fromNode)
    end
    if profile == nil then
        return true
    end
    local nodes = job.nodes
    if nodes[edge.to].width < profile.width then
        return refuse(job, "narrow lanes", fromNode)
    end
    if edge.kind == RoadNetwork.EDGE_SPLINE and nodes[fromNode].radius < profile.minRadius then
        return refuse(job, "tight curves", fromNode)
    end
    if (edge.kind == RoadNetwork.EDGE_JOIN or edge.kind == RoadNetwork.EDGE_SEGMENT)
        and RoadNetwork.getCornerOvershoot(nodes[fromNode], nodes[edge.to], profile.turnRadius) > RoadNetwork.CORNER_MAX_OVERSHOOT then
        return refuse(job, "sharp corners", fromNode)
    end
    if getIsDoubleCorner(job, fromNode, edge) then
        return refuse(job, "double corners", fromNode)
    end
    if RoadNetwork.getEdgeSwing(job, fromNode, edge) > RoadNetwork.SWING_MAX then
        return refuse(job, "tight joins", fromNode)
    end

    return true
end


-- cheapest route to one of the arrivals, counting the rest of the way to the target as well
function RoadNetwork:newRouteSearch(fromIndex, targetX, targetZ, arrivals, profile, vehicleProfile)
    -- index 0 stands for the target itself, reached from the best arrival
    local job = {
        nodes = self.nodes, targetX = targetX, targetZ = targetZ, arrivals = arrivals, profile = profile, vehicleProfile = vehicleProfile,
        heap = {}, heapSize = 0, cost = {[fromIndex] = 0}, cameFrom = {}, cameBy = {}, closed = {},
        arrivalCost = math.huge, iterations = 0, limit = math.max(RoadNetwork.SEARCH_LIMIT, #self.nodes * RoadNetwork.SEARCH_LIMIT_PER_NODE),
        numReached = 0, maxReached = math.huge, refused = {}, refusedNames = {}
    }
    push(job, fromIndex, estimate(job, fromIndex))

    return job
end


-- true once the search is over, then job.route and job.edges hold the route or stay nil;
-- without a deadline it runs to the end
function RoadNetwork:continueRouteSearch(job, deadline)
    local cost, closed, arrivals = job.cost, job.closed, job.arrivals
    while true do
        if job.current == nil then
            if job.heapSize == 0 or job.iterations >= job.limit or job.numReached >= job.maxReached then
                return true
            end
            if deadline ~= nil and getTimeSec() >= deadline then
                return false
            end
            job.iterations = job.iterations + 1
            local i = pop(job)
            if i == 0 then
                job.route, job.edges = {}, {}
                local k = job.arrival
                while k ~= nil do
                    table.insert(job.route, 1, k)
                    table.insert(job.edges, 1, job.cameBy[k] or false)
                    k = job.cameFrom[k]
                end
                return true
            end
            if not closed[i] then
                closed[i] = true
                job.numReached = job.numReached + 1
                if arrivals[i] ~= nil and cost[i] + arrivals[i] < job.arrivalCost then
                    job.arrival, job.arrivalCost = i, cost[i] + arrivals[i]
                    push(job, 0, job.arrivalCost)
                end
                job.current, job.edgeIndex = i, 1
            end
        end

        if job.current ~= nil then
            local i = job.current
            local edges = self.edges[i] or {}
            while job.edgeIndex <= #edges do
                local edge = edges[job.edgeIndex]
                local j = edge.to
                local known, newCost = cost[j] or math.huge, cost[i] + edge.cost
                -- where a shorter way is known the vehicle does not have to be checked
                if newCost < known then
                    local isUsable = canUse(job, i, edge, deadline)
                    if isUsable == nil then
                        return false
                    end
                    if isUsable and job.profile ~= nil then
                        newCost = newCost + self:getJoinCost(job, i, edge, known - newCost)
                    end
                    if isUsable and newCost < known then
                        cost[j] = newCost
                        job.cameFrom[j] = i
                        job.cameBy[j] = edge
                        push(job, j, newCost + estimate(job, j))
                    end
                end
                job.edgeIndex = job.edgeIndex + 1
                if deadline ~= nil and getTimeSec() >= deadline then
                    return false
                end
            end
            job.current = nil
        end
    end
end


-- a path search from a position to a target: start it, then carry it on frame by frame. It
-- returns nil and the reason when there is nothing to search.
function RoadNetwork:startPathSearch(startX, startZ, dirX, dirZ, targetX, targetZ, profile, ignoreProfile, startY)
    if not self:getIsReady() then
        return nil, "no road network"
    end
    -- the ground is read anew for every search and not kept for the whole game
    self.groundCache = nil

    local segmentIndex, f, startDistance = self:getStartSegment(startX, startZ, dirX, dirZ, startY)
    if segmentIndex == nil then
        return nil, self:getNoStartText(startX, startZ, dirX, dirZ)
    end

    local a = self.nodes[segmentIndex]
    local fromIndex = a.nextNode
    local b = self.nodes[fromIndex]
    local start = {spline = a.spline, t = a.t + (b.t - a.t) * f}
    start.x, start.y, start.z = getSplinePosition(start.spline, start.t)
    start.runUpIndex = segmentIndex
    start.runUpT = self:getRunUpT(segmentIndex, start)

    local arrivals = self:getArrivals(targetX, targetZ)
    if arrivals == nil then
        return nil, "no road near the target"
    end
    local filterProfile = profile
    if ignoreProfile then
        filterProfile = nil
    end

    return {search = self:newRouteSearch(fromIndex, targetX, targetZ, arrivals, filterProfile, profile), profile = profile,
        start = start, startDistance = startDistance}
end


-- whether the vehicle gets away again from where its path ends: spreads out from there until it
-- has reached enough of the network
function RoadNetwork:newExitSearch(job)
    local index = job.search.arrival
    local node = self.nodes[index]
    local search = self:newRouteSearch(index, node.x, node.z, {}, job.profile, job.profile)
    search.maxReached = math.min(RoadNetwork.EXIT_NODES, math.floor(table.size(self.mainNetwork) * RoadNetwork.EXIT_SHARE))
    -- only that it gets away counts here, not how cleanly
    search.isExitSearch = true

    return search
end


-- true once done, then job.path holds the path or job.reason why there is none. The lines of a
-- trailer are looked at and the path is built in the calls after the search, so they do not add
-- up in one frame. With checkExit set job.isDeadEnd tells in the end whether the vehicle would
-- be stuck there.
function RoadNetwork:continuePathSearch(job, deadline)
    if job.exitSearch ~= nil then
        local isDone = self:continueRouteSearch(job.exitSearch, deadline)
        job.isDeadEnd = job.exitSearch.numReached < job.exitSearch.maxReached
        return isDone
    end

    if not job.isSearched then
        job.isSearched = self:continueRouteSearch(job.search, deadline)
        if not job.isSearched or deadline ~= nil then
            return false
        end
    end

    local search = job.search
    if search.route == nil then
        local parts = {}
        for _, name in ipairs(search.refusedNames) do
            local entry = search.refused[name]
            table.insert(parts, string.format("%d %s first at %.0f %.0f", entry.count, name, entry.x, entry.z))
        end
        job.reason = string.format("no route found, %d nodes reached%s%s", search.numReached, #parts > 0 and ", refused " or "", table.concat(parts, ", "))
        return true
    end

    if not job.isWidened and search.profile ~= nil and search.profile.hasTrailer then
        job.wideLines = job.wideLines or self:newWideLineSearch(search)
        job.isWidened = self:continueWideLineSearch(job.wideLines, deadline)
        if not job.isWidened or deadline ~= nil then
            return false
        end
    end

    local path, reason = self:createPath(search.route, search.edges, job.profile, job.start)
    if path ~= nil then
        path.startDistance = job.startDistance
    end
    job.path, job.reason = path, reason
    if path ~= nil and job.checkExit then
        job.exitSearch = self:newExitSearch(job)
        return false
    end

    return true
end

