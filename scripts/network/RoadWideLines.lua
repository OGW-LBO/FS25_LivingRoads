-- A trailer cuts the corner behind its tractor. Where that takes it too close to a fence, a post
-- or a wall, the combination swings out further at that junction. This is looked at once the
-- route is found and only at its own junctions, by then it is known how it gets to them.

-- With less room than this to anything fixed the lines further out are measured as well. The
-- ground is known by the square metre only, below it a trailer may brush what stands there.
RoadNetwork.WIDE_LINE_MIN_ROOM = 0.5
-- for less than this much more room nobody swings out further
RoadNetwork.WIDE_LINE_MIN_GAIN = 0.1
-- how much further out, and for how many of the best lines
RoadNetwork.WIDE_LINE_SWINGS = {2, 4}
RoadNetwork.WIDE_LINE_RANKS = 5


-- the same line of a junction further out, false where it has no bend that could be moved
local function getWideLine(junction, amount)
    junction.wideLines = junction.wideLines or {}
    local line = junction.wideLines[amount]
    if line == nil then
        local points = RoadNetwork.getSwungPoints(junction.points, amount)
        line = points ~= nil and {points = points, exitT = junction.exitT, entryT = junction.entryT,
            amount = amount, wideKey = string.format("+%d:%d", junction.rank, amount)}
        junction.wideLines[amount] = line
    end

    return line
end


-- the lines further out between the same two nodes, those of the best lines first
local function addWideEdges(edges, fromNode, edge)
    for _, junction in ipairs(edge.junction.group.candidates) do
        if junction.from == fromNode and junction.to == edge.to
            and (junction.rank <= RoadNetwork.WIDE_LINE_RANKS or junction == edge.junction) then
            for _, amount in ipairs(RoadNetwork.WIDE_LINE_SWINGS) do
                local line = getWideLine(junction, amount)
                if line then
                    table.insert(edges, {to = edge.to, cost = edge.cost, kind = edge.kind, junction = line})
                end
            end
        end
    end
end


-- the line with the most room. The first one is that of the route, it stays unless another is
-- clearly better and gets the tyres no further off the roadway.
local function getBestLine(lines)
    local first, best = lines[1], lines[1]
    for k = 2, #lines do
        local line = lines[k]
        if line.free ~= nil and line.road >= math.min(first.road, 0) and line.free >= best.free + RoadNetwork.WIDE_LINE_MIN_GAIN then
            best = line
        end
    end

    return best
end


-- room to anything fixed and to the edge of the roadway, measured on the way this route comes;
-- none for a line further out on which the tractor cannot stay
function RoadNetwork:measureLine(search, fromNode, edge)
    local profile = search.profile
    local points, first = RoadNetwork.getJoinLine(search, fromNode, edge)
    if edge.junction.wideKey ~= nil and RoadSweep.getSwing(points, profile) > RoadNetwork.SWING_GOOD then
        return {edge = edge}
    end
    local free, road = RoadSweep.getMargins({guide = points, points = points, clearance = self:measureClearance(points)}, profile)

    return {edge = edge, free = free.margin, road = road.margin, isTightBefore = free.k ~= nil and free.k < first}
end


function RoadNetwork:newWideLineSearch(search)
    return {search = search, k = 2, edges = nil, lines = nil}
end


-- the line the combination takes at the junction the search has got to, nil when the time is up
local function getDrivenEdge(network, job, deadline)
    local search = job.search
    local fromNode, edge = search.route[job.k - 1], search.edges[job.k]
    local key = RoadNetwork.getApproachKey(search, fromNode)
    edge.wideEdges = edge.wideEdges or {}
    if edge.wideEdges[key] ~= nil then
        return edge.wideEdges[key]
    end

    job.edges, job.lines = job.edges or {edge}, job.lines or {}
    while #job.lines < #job.edges do
        table.insert(job.lines, network:measureLine(search, fromNode, job.edges[#job.lines + 1]))
        -- what stands beside the lane before the junction is passed much the same way on every line
        local first = job.lines[1]
        if #job.lines == 1 and first.free < RoadNetwork.WIDE_LINE_MIN_ROOM and not first.isTightBefore then
            addWideEdges(job.edges, fromNode, edge)
        end
        if deadline ~= nil and getTimeSec() >= deadline then
            return nil
        end
    end

    local first, best = job.lines[1], getBestLine(job.lines)
    job.edges, job.lines = nil, nil
    edge.wideEdges[key] = best.edge
    if best ~= first then
        local group = edge.junction.group
        LivingRoads.logDebug("Junction at %.0f %.0f: %s swings out %d m further, room %.1f m instead of %.1f m", group.x, group.z,
            search.profile.className, best.edge.junction.amount, best.free, first.free)
    end

    return best.edge
end


-- Puts the lines it takes into the route, true once all of its junctions are done. Every call
-- measures at least one line, without a deadline it runs to the end.
function RoadNetwork:continueWideLineSearch(job, deadline)
    local search = job.search
    while job.k <= #search.route do
        local edge = search.edges[job.k]
        if edge and edge.kind == RoadNetwork.EDGE_JUNCTION then
            local driven = getDrivenEdge(self, job, deadline)
            if driven == nil then
                return false
            end
            -- the next junction is measured with the way it comes from this one
            search.edges[job.k], search.cameBy[search.route[job.k]] = driven, driven
        end
        job.k = job.k + 1
    end

    return true
end
