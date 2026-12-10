-- Road layout from the lanes, and the part of the network that can be left again.

RoadNetwork.TWIN_DOT = -0.7
RoadNetwork.TWIN_MAX_DISTANCE = 9
RoadNetwork.TWIN_SAME_LINE = 1.5


-- The opposite lane of a road is a separate spline. Its distance tells the road layout:
-- a few metres apart is a two-lane road, on top of each other is a single-lane track.
function RoadNetwork:detectLanes()
    local nodes = self.nodes
    local stats = self.stats
    stats.doubleLane, stats.singleLane, stats.unknownLane, stats.withMaxWidth, stats.tightSegments = 0, 0, 0, 0, 0

    for i, a in ipairs(nodes) do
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
end


-- Nodes that can be reached and left again. Flooding from a few spread start nodes,
-- one of them might sit in a detached piece.
function RoadNetwork:findMainNetwork()
    local nodes = self.nodes
    local reverse = {}
    for i = 1, #nodes do
        for _, edge in ipairs(self.edges[i] or {}) do
            local list = reverse[edge.to]
            if list == nil then
                list = {}
                reverse[edge.to] = list
            end
            table.insert(list, i)
        end
    end

    local function flood(start, forward)
        local seen = {[start] = true}
        local stack, top = {start}, 1
        while top > 0 do
            local i = stack[top]
            stack[top] = nil
            top = top - 1

            local list
            if forward then
                list = self.edges[i]
            else
                list = reverse[i]
            end

            for _, entry in ipairs(list or {}) do
                local j = entry
                if forward then
                    j = entry.to
                end

                if not seen[j] then
                    seen[j] = true
                    top = top + 1
                    stack[top] = j
                end
            end
        end

        return seen
    end

    local best, bestCount = {}, 0
    for k = 0, 4 do
        local start = 1 + math.floor(#nodes * k / 5)
        local there = flood(start, true)
        local back = flood(start, false)
        local set, count = {}, 0
        for i in pairs(there) do
            if back[i] then
                set[i] = true
                count = count + 1
            end
        end
        if count > bestCount then
            best, bestCount = set, count
        end
    end

    self.mainNetwork = best
    self.stats.mainNodes = bestCount
end
