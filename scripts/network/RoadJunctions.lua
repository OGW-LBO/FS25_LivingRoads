-- Side roads often end some metres before the road they lead into. The gap is bridged
-- by a bend or, where that hits something, by a way round it.

RoadNetwork.JUNCTION_DISTANCE = 30
RoadNetwork.JUNCTION_MAX_COS = 0.87
RoadNetwork.JUNCTION_HEIGHT = 3
RoadNetwork.JUNCTION_TANGENTS = {35, 30, 25, 18, 12, 8, 5}
RoadNetwork.JUNCTION_OVERLAP = 12
RoadNetwork.JUNCTION_MIN_TANGENT = 4
RoadNetwork.JUNCTION_STEP = 2


-- moves along the lane from fraction f of the segment index -> nextNode, negative distances go back
function RoadNetwork:walkLane(index, f, distance)
    local nodes = self.nodes
    for _ = 1, 100 do
        local b = nodes[index]
        local c = nodes[b.nextNode]
        local length = math.max(MathUtil.vector2Length(c.x - b.x, c.z - b.z), 0.01)
        local pos = f * length + distance
        if pos > length then
            if c.nextNode == nil then
                return index, 1
            end
            distance = pos - length
            index, f = b.nextNode, 0
        elseif pos < 0 then
            if b.prevNode == nil then
                return index, 0
            end
            distance = pos
            index, f = b.prevNode, 1
        else
            return index, pos / length
        end
    end

    return index, f
end


function RoadNetwork:getLanePoint(index, f)
    local b = self.nodes[index]
    local c = self.nodes[b.nextNode]
    return b.x + (c.x - b.x) * f, b.z + (c.z - b.z) * f, b.t + (c.t - b.t) * f
end


-- first crossing per other spline of the ray from x, z along dirX, dirZ with a lane
function RoadNetwork:findLaneCrossings(x, y, z, dirX, dirZ, splineIndex)
    local nodes = self.nodes
    local crossings = {}

    self:forEachNodeNear(x, z, RoadNetwork.JUNCTION_DISTANCE + self.spacing, function(i, b)
        local c = nodes[b.nextNode or 0]
        if c == nil or b.splineIndex == splineIndex or math.abs(b.y - y) > RoadNetwork.JUNCTION_HEIGHT then
            return
        end

        local ex, ez = c.x - b.x, c.z - b.z
        local length = MathUtil.vector2Length(ex, ez)
        local denominator = dirX * ez - dirZ * ex
        if length < 0.01 or math.abs(denominator) < 0.000001 or math.abs((dirX * ex + dirZ * ez) / length) > RoadNetwork.JUNCTION_MAX_COS then
            return
        end

        local wx, wz = b.x - x, b.z - z
        local u = (wx * ez - wz * ex) / denominator
        local f = (wx * dirZ - wz * dirX) / denominator
        if u >= 0 and u <= RoadNetwork.JUNCTION_DISTANCE and f >= 0 and f <= 1 then
            local crossing = crossings[b.splineIndex]
            if crossing == nil or u < crossing.u then
                crossings[b.splineIndex] = {u = u, index = i, f = f, dirX = ex / length, dirZ = ez / length}
            end
        end
    end)

    return crossings
end


local function addCurve(points, x0, z0, cx, cz, x1, z1)
    local length = MathUtil.vector2Length(cx - x0, cz - z0) + MathUtil.vector2Length(x1 - cx, z1 - cz)
    local numSteps = math.max(1, math.ceil(length / RoadNetwork.JUNCTION_STEP))
    for k = 1, numSteps do
        local f = k / numSteps
        local a, b, c = (1 - f) * (1 - f), 2 * f * (1 - f), f * f
        table.insert(points, {a * x0 + b * cx + c * x1, a * z0 + b * cz + c * z1})
    end

    return length
end


-- side roads often end some metres before the road they lead into, mostly where the road
-- forks round an island: the lane bends off into the other road or finds a way round what
-- is in the way. All lines found are kept, RoadJunctionFit picks one per vehicle.
function RoadNetwork:connectJunctions()
    local work = self:startJunctions()
    for i = 1, #self.nodes do
        work.addNode(i)
    end
    while not work.fitNext() do
    end
    work.finish()
end


-- lane ends are searched node by node, the lines found are fitted group by group, so the
-- work can be spread over several frames
function RoadNetwork:startJunctions()
    local nodes = self.nodes
    self.stats.junctions = 0
    self.stats.blockedJunctions = 0
    self.blockedJunctionPositions = {}
    self.stats.detours = 0

    local hasIncoming = {}
    for _, list in pairs(self.edges) do
        for _, edge in ipairs(list) do
            hasIncoming[edge.to] = true
        end
    end

    -- the side lane often ends right at the tip of an island, a wide bend leaves it earlier
    local function bendOut(i, a, crossing, tangent)
        local crossX, crossZ = self:getLanePoint(crossing.index, crossing.f)
        local entryIndex, entryF = self:walkLane(crossing.index, crossing.f, math.max(tangent, RoadNetwork.JUNCTION_MIN_TANGENT))
        local entryX, entryZ, entryT = self:getLanePoint(entryIndex, entryF)

        local result = {to = nodes[entryIndex].nextNode, junction = {entryT = entryT}}
        local points, startX, startZ, bendX, bendZ
        local length = crossing.u - tangent
        if length < 0 then
            if a.prevNode == nil then
                return nil
            end
            local exitIndex, exitF = self:walkLane(a.prevNode, 1, length)
            local exitT
            bendX, bendZ, exitT = self:getLanePoint(exitIndex, exitF)
            startX, startZ = bendX, bendZ
            points = {{bendX, bendZ}}
            result.from = exitIndex
            result.junction.exitT = exitT
            length = 0
        else
            bendX, bendZ = crossX - a.dirX * tangent, crossZ - a.dirZ * tangent
            startX, startZ = a.x, a.z
            points = {}
            if length > 0.5 then
                table.insert(points, {bendX, bendZ})
            end
            result.from = i
        end

        length = length + addCurve(points, bendX, bendZ, crossX, crossZ, entryX, entryZ)
        if not self:getIsPolylineClear(startX, startZ, points) then
            return nil
        end
        result.junction.points = points
        result.length = length
        result.startX, result.startZ = startX, startZ

        return result
    end

    local function bendIn(i, a, crossing, tangent)
        local crossX, crossZ = self:getLanePoint(crossing.index, crossing.f)
        local exitIndex, exitF = self:walkLane(crossing.index, crossing.f, -math.max(tangent, RoadNetwork.JUNCTION_MIN_TANGENT))
        local exitX, exitZ, exitT = self:getLanePoint(exitIndex, exitF)
        local points = {{exitX, exitZ}}
        local result = {from = exitIndex, junction = {exitT = exitT, points = points}}

        local endX, endZ
        local rest = crossing.u - tangent
        if rest < 0 then
            if a.nextNode == nil then
                return nil
            end
            local entryIndex, entryF = self:walkLane(i, 0, -rest)
            local entryT
            endX, endZ, entryT = self:getLanePoint(entryIndex, entryF)
            result.to = nodes[entryIndex].nextNode
            result.junction.entryT = entryT
            rest = 0
        else
            endX, endZ = crossX + a.dirX * tangent, crossZ + a.dirZ * tangent
            result.to = i
        end

        result.length = addCurve(points, exitX, exitZ, crossX, crossZ, endX, endZ) + rest
        local clearX, clearZ
        if result.to == i then
            clearX, clearZ = a.x, a.z
        end
        if not self:getIsPolylineClear(exitX, exitZ, points, clearX, clearZ) then
            return nil
        end
        result.startX, result.startZ = exitX, exitZ

        return result
    end

    -- the way round leaves and joins both lanes some metres away from the junction
    local function findDetourWith(isOut, i, a, crossing, entryDistance)
        local laneIndex, laneF, laneT, startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ
        local result = {junction = {isDetour = true}}
        if isOut then
            if a.prevNode == nil then
                return nil
            end
            local exitIndex, exitF = self:walkLane(a.prevNode, 1, -RoadNetwork.DETOUR_LANE_DISTANCE)
            startX, startZ, result.junction.exitT = self:getLanePoint(exitIndex, exitF)
            startDirX, startDirZ = a.dirX, a.dirZ
            result.from = exitIndex

            laneIndex, laneF = self:walkLane(crossing.index, crossing.f, entryDistance)
            endX, endZ, laneT = self:getLanePoint(laneIndex, laneF)
            endDirX, endDirZ = crossing.dirX, crossing.dirZ
            result.to = nodes[laneIndex].nextNode
            result.junction.entryT = laneT
        else
            if a.nextNode == nil then
                return nil
            end
            laneIndex, laneF = self:walkLane(crossing.index, crossing.f, -entryDistance)
            startX, startZ, result.junction.exitT = self:getLanePoint(laneIndex, laneF)
            startDirX, startDirZ = crossing.dirX, crossing.dirZ
            result.from = laneIndex

            local entryIndex, entryF = self:walkLane(i, 0, RoadNetwork.DETOUR_LANE_DISTANCE)
            endX, endZ, result.junction.entryT = self:getLanePoint(entryIndex, entryF)
            endDirX, endDirZ = a.dirX, a.dirZ
            result.to = nodes[entryIndex].nextNode
        end

        local points = self:findDetour(startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ)
        if points == nil then
            return nil
        end

        local length, lastX, lastZ = 0, startX, startZ
        for _, point in ipairs(points) do
            length = length + MathUtil.vector2Length(point[1] - lastX, point[2] - lastZ)
            lastX, lastZ = point[1], point[2]
        end
        table.insert(points, 1, {startX, startZ})
        result.junction.points = points
        result.length = length

        return result
    end

    -- every bend that is clear along its line and every way round, the vehicles pick from them
    local function findCandidates(bend, i, a, crossing)
        local candidates = {}
        local lastTangent
        for _, maxTangent in ipairs(RoadNetwork.JUNCTION_TANGENTS) do
            local tangent = math.min(crossing.u + RoadNetwork.JUNCTION_OVERLAP, maxTangent)
            if tangent ~= lastTangent then
                local result = bend(i, a, crossing, tangent)
                if result ~= nil then
                    table.insert(candidates, result)
                    for _, amount in ipairs(RoadNetwork.JUNCTION_SWINGS) do
                        local points = RoadNetwork.getSwungPoints(result.junction.points, amount)
                        if points ~= nil and self:getIsPolylineClear(result.startX, result.startZ, points) then
                            local junction = {points = points, exitT = result.junction.exitT, entryT = result.junction.entryT, swing = amount}
                            table.insert(candidates, {from = result.from, to = result.to, length = result.length, startX = result.startX,
                                startZ = result.startZ, junction = junction})
                        end
                    end
                end
                lastTangent = tangent
            end
        end

        for _, entryDistance in ipairs(RoadNetwork.DETOUR_ENTRY_DISTANCES) do
            local result = findDetourWith(bend == bendOut, i, a, crossing, entryDistance)
            if result ~= nil then
                result.startX, result.startZ = result.junction.points[1][1], result.junction.points[1][2]
                table.insert(candidates, result)
            end
        end

        if #candidates == 0 then
            self.stats.blockedJunctions = self.stats.blockedJunctions + 1
            table.insert(self.blockedJunctionPositions, {a.x, a.z})
            print(string.format("[LivingRoads] Junction at %.0f %.0f blocked, spline %d to %d", a.x, a.z, a.splineIndex, nodes[crossing.index].splineIndex))
        end

        return candidates
    end

    local groups = {}
    local function addGroup(candidates, a, dirX, dirZ, otherX, otherZ)
        if #candidates > 0 then
            table.insert(groups, {x = a.x, z = a.z, candidates = candidates, choice = {}, dirX = dirX, dirZ = dirZ, otherX = otherX, otherZ = otherZ})
        end
    end

    local work = {groups = groups}
    function work.addNode(i)
        local a = nodes[i]
        local hasOutgoing = a.nextNode ~= nil or #(self.edges[i] or {}) > 0

        if not hasOutgoing then
            for _, crossing in pairs(self:findLaneCrossings(a.x, a.y, a.z, a.dirX, a.dirZ, a.splineIndex)) do
                addGroup(findCandidates(bendOut, i, a, crossing), a, a.dirX, a.dirZ, crossing.dirX, crossing.dirZ)
            end
        end

        if a.prevNode == nil and not hasIncoming[i] then
            for _, crossing in pairs(self:findLaneCrossings(a.x, a.y, a.z, -a.dirX, -a.dirZ, a.splineIndex)) do
                addGroup(findCandidates(bendIn, i, a, crossing), a, crossing.dirX, crossing.dirZ, a.dirX, a.dirZ)
            end
        end
    end

    -- added afterwards, a bridged lane end must not count as connected for the next one
    local narrowest, narrowestX, narrowestZ, numOffRoad, numLines = math.huge, 0, 0, 0, 0
    -- one line per call, then the group as a whole; true once all groups are done
    local groupIndex, entryIndex, entries = 1, 1, nil
    function work.fitNext()
        local group = groups[groupIndex]
        if group == nil then
            return true
        end
        if entries == nil then
            entries = group.candidates
            group.candidates = {}
        end
        local entry = entries[entryIndex]
        if entry ~= nil then
            entry.junction.group = group
            entry.junction.entry = entry
            self:prepareJunction(entry.junction, entry.startX, entry.startZ)
            table.insert(group.candidates, entry.junction)
            entryIndex = entryIndex + 1
            return false
        end
        groupIndex, entryIndex, entries = groupIndex + 1, 1, nil
        RoadNetwork.rankJunctions(group)

        local turnCost = RoadNetwork.TURN_COST * math.acos(math.clamp(group.dirX * group.otherX + group.dirZ * group.otherZ, -1, 1))
        for _, junction in ipairs(group.candidates) do
            local entry = junction.entry
            junction.entry = nil
            self:addEdge(entry.from, entry.to, entry.length + RoadNetwork.JOIN_COST + turnCost, RoadNetwork.EDGE_JUNCTION, nil, nil, nil, nil, junction)
            numLines = numLines + 1
        end

        local best = group.candidates[1]
        self.stats.junctions = self.stats.junctions + 1
        if best.isDetour then
            self.stats.detours = self.stats.detours + 1
        end
        for k, point in ipairs(best.points) do
            local free = best.clearance.freeLeft[k] + best.clearance.freeRight[k]
            if free < narrowest then
                narrowest, narrowestX, narrowestZ = free, point[1], point[2]
            end
        end
        if best.numOffRoad > 0 then
            numOffRoad = numOffRoad + 1
        end

        return false
    end

    function work.finish()
        if #groups > 0 then
            print(string.format("[LivingRoads] Junction room: %d lines for %d junctions, narrowest gap %.1f m at %.0f %.0f, %d best lines partly off the tarmac",
                numLines, #groups, narrowest, narrowestX, narrowestZ, numOffRoad))
        end
    end

    return work
end
