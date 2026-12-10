-- Road layout from the lanes, and the part of the network that can be left again.

RoadNetwork.TWIN_DOT = -0.7
RoadNetwork.TWIN_MAX_DISTANCE = 9
RoadNetwork.TWIN_SAME_LINE = 1.5
-- how far along a lane a fitted line may join or leave it
RoadNetwork.CORNER_LANE_REACH = 60


-- The opposite lane of a road is a separate spline. Its distance tells the road layout:
-- a few metres apart is a two-lane road, on top of each other is a single-lane track.
function RoadNetwork:detectLanes()
    self:startLanes()
    for i = 1, #self.nodes do
        self:detectLaneNode(i)
    end
end


function RoadNetwork:startLanes()
    local stats = self.stats
    stats.doubleLane, stats.singleLane, stats.unknownLane, stats.withMaxWidth, stats.tightSegments = 0, 0, 0, 0, 0
end


function RoadNetwork:detectLaneNode(i)
    local nodes = self.nodes
    local stats = self.stats
    local a = nodes[i]
    local bestDistance, bestX, bestZ = nil, 0, 0

    self:forEachNodeNear(a.x, a.z, RoadNetwork.TWIN_MAX_DISTANCE + self.spacing, function(j, b)
        if j == i or b.splineIndex == a.splineIndex or a.dirX * b.dirX + a.dirZ * b.dirZ > RoadNetwork.TWIN_DOT then
            return
        end

        local footX, footZ, distance = b.x, b.z, MathUtil.vector2Length(b.x - a.x, b.z - a.z)
        if b.nextNode ~= nil then
            local c = nodes[b.nextNode]
            local f
            distance, f = RoadNetwork.getDistanceToSegment(a.x, a.z, b.x, b.z, c.x, c.z)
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


-- Nodes that can be reached and left again. Flooding from a few spread start nodes,
-- one of them might sit in a detached piece.
function RoadNetwork:findMainNetwork()
    local job = self:newMainNetworkSearch()
    while not job.step() do
    end
end


-- One start node per step. Once done, sharp joins the junction fitting left out come back
-- where a road would be lost without them, and the search starts again.
-- a turning place counts for the main network only if a common small tractor gets round in
-- it, else a dead end behind it would count as connected and drives would end there
local MAIN_TURN_PROFILE = {hasTrailer = false, turnRadius = 4.5}


function RoadNetwork:newMainNetworkSearch()
    local nodes = self.nodes
    local job = {}
    local ahead, behind, best, bestCount, bestStart, k

    local function reset()
        ahead, behind, best, bestCount, bestStart, k = nil, nil, {}, 0, nil, 0
    end
    reset()
    self.stats.restoredCornerJoins = self.stats.restoredCornerJoins or 0

    -- the neighbours of every node both ways, with the left out joins if wanted
    local function getLinks(withCorners)
        local forward, backward = {}, {}
        local function link(i, j)
            forward[i] = forward[i] or {}
            table.insert(forward[i], j)
            backward[j] = backward[j] or {}
            table.insert(backward[j], i)
        end
        for i = 1, #nodes do
            for _, edge in ipairs(self.edges[i] or {}) do
                if edge.kind ~= RoadNetwork.EDGE_TURN or RoadNetwork.getTurnGeometry(edge.turn, MAIN_TURN_PROFILE) ~= nil then
                    link(i, edge.to)
                end
            end
        end
        if withCorners then
            for _, corner in ipairs(self.droppedCorners or {}) do
                if not corner.isRestored then
                    link(corner.from, corner.to)
                end
            end
        end
        return forward, backward
    end

    local function flood(start, links)
        local seen = {[start] = true}
        local stack, top = {start}, 1
        while top > 0 do
            local i = stack[top]
            stack[top] = nil
            top = top - 1
            for _, j in ipairs(links[i] or {}) do
                if not seen[j] then
                    seen[j] = true
                    top = top + 1
                    stack[top] = j
                end
            end
        end

        return seen
    end

    local function getBothWays(start, forward, backward)
        local there = flood(start, forward)
        local back = flood(start, backward)
        local set, count = {}, 0
        for i in pairs(there) do
            if back[i] then
                set[i] = true
                count = count + 1
            end
        end
        return set, count
    end

    function job.step()
        if ahead == nil then
            ahead, behind = getLinks(false)
            return false
        end

        if k <= 4 then
            local start = 1 + math.floor(#nodes * k / 5)
            local set, count = getBothWays(start, ahead, behind)
            if count > bestCount then
                best, bestCount, bestStart = set, count, start
            end
            k = k + 1
            return false
        end

        self.mainNetwork = best
        self.stats.mainNodes = bestCount
        if bestStart ~= nil and #(self.droppedCorners or {}) > 0 then
            local withCorners = getBothWays(bestStart, getLinks(true))
            if self:restoreCornerJoins(withCorners) > 0 then
                reset()
                return false
            end
        end

        return true
    end

    return job
end


-- A fitted line leaves a lane some metres before the old join and enters the other one some
-- metres after it. The bit of lane in between is a tip nobody needs. Where other roads feed
-- in right there, more than that is lost: the straight joins touching it are put back.
function RoadNetwork:restoreCornerJoins(withCorners)
    local nodes, main = self.nodes, self.mainNetwork
    local tips = {}
    local function addTip(index, forward)
        local distance = 0
        while index ~= nil and not main[index] and distance <= RoadNetwork.CORNER_LANE_REACH do
            tips[index] = true
            local node = nodes[index]
            local nextIndex = node.prevNode
            if forward then
                nextIndex = node.nextNode
            end
            if nextIndex ~= nil then
                distance = distance + MathUtil.vector2Length(nodes[nextIndex].x - node.x, nodes[nextIndex].z - node.z)
            end
            index = nextIndex
        end
    end
    -- both ends of the join count when they sit at a lane end or start, a fork has two
    for _, corner in ipairs(self.droppedCorners) do
        if not corner.isRestored then
            addTip(corner.at, corner.isIn)
            if not corner.isIn and nodes[corner.to].prevNode == nil then
                addTip(corner.to, true)
            elseif corner.isIn and nodes[corner.from].nextNode == nil then
                addTip(corner.from, false)
            end
        end
    end

    local function getIsLost(index)
        return withCorners[index] and not main[index] and not tips[index]
    end

    local numRestored = 0
    for _, corner in ipairs(self.droppedCorners) do
        if not corner.isRestored and (getIsLost(corner.from) or getIsLost(corner.to)) then
            corner.isRestored = true
            numRestored = numRestored + 1
            self:addEdge(corner.from, corner.to, corner.cost, corner.kind, corner.footX, corner.footZ, corner.footT)
        end
    end
    self.stats.restoredCornerJoins = self.stats.restoredCornerJoins + numRestored

    return numRestored
end
