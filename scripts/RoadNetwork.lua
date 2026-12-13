RoadNetwork = {}
local RoadNetwork_mt = Class(RoadNetwork)

RoadNetwork.NODE_SPACING = 20
RoadNetwork.MAX_NODES = 12000
RoadNetwork.MIN_SPLINE_LENGTH = 2
RoadNetwork.CELL_SIZE = 32
RoadNetwork.JOIN_DISTANCE = 10
RoadNetwork.JOIN_COST = 5
RoadNetwork.TURN_COST = 20
RoadNetwork.DEFAULT_WIDTH = 4

RoadNetwork.EDGE_SPLINE = 1
RoadNetwork.EDGE_JOIN = 2
RoadNetwork.EDGE_SEGMENT = 3
RoadNetwork.EDGE_TURN = 4
RoadNetwork.EDGE_JUNCTION = 5

RoadNetwork.LANES_UNKNOWN = 0
RoadNetwork.LANES_SINGLE = 1
RoadNetwork.LANES_DOUBLE = 2



function RoadNetwork.getDistanceToSegment(px, pz, ax, az, bx, bz)
    local vx, vz = bx - ax, bz - az
    local lengthSq = vx * vx + vz * vz
    if lengthSq < 0.0001 then
        return MathUtil.vector2Length(px - ax, pz - az), 0
    end

    local t = math.clamp(((px - ax) * vx + (pz - az) * vz) / lengthSq, 0, 1)
    return MathUtil.vector2Length(px - ax - vx * t, pz - az - vz * t), t
end


function RoadNetwork.new()
    local self = setmetatable({}, RoadNetwork_mt)

    self.isBuilt = false
    self.nodes = {}
    self.edges = {}
    self.grid = {}
    self.mainNetwork = {}
    self.laneCuts = {}
    self.stats = {}

    return self
end


-- true if a lane cut lies within the given distance, the road behind it ends there
function RoadNetwork:getIsNearLaneCut(x, z, distance)
    for _, cut in ipairs(self.laneCuts) do
        if MathUtil.vector2Length(cut.x - x, cut.z - z) < distance then
            return true
        end
    end

    return false
end


function RoadNetwork.getSplineMaxWidth(spline)
    local width = tonumber(getUserAttribute(spline, "maxWidth"))
    if width == nil then
        local parent = getParent(spline)
        if parent ~= nil and parent ~= 0 then
            width = tonumber(getUserAttribute(parent, "maxWidth"))
        end
    end

    if width ~= nil and width > 0 then
        return width
    end

    return nil
end


function RoadNetwork:getIsReady()
    return self.isBuilt and not self.isBuilding and #self.nodes > 1
end


function RoadNetwork:addNode(x, y, z, dirX, dirZ, spline, t, splineIndex, maxWidth)
    local node = {
        x = x, y = y, z = z,
        dirX = dirX, dirZ = dirZ,
        spline = spline, t = t, splineIndex = splineIndex,
        maxWidth = maxWidth,
        radius = math.huge,
        width = RoadNetwork.DEFAULT_WIDTH,
        laneWidth = RoadNetwork.DEFAULT_WIDTH,
        lanes = RoadNetwork.LANES_UNKNOWN
    }
    table.insert(self.nodes, node)

    return #self.nodes
end


function RoadNetwork:addEdge(from, to, cost, kind, footX, footZ, footT, turn, junction)
    -- one edge per pair of nodes, only the lines of a junction may share their ends
    local key = from * 1000000 + to
    local known = self.edgeKeys[key]
    if known ~= nil and (junction == nil or known ~= RoadNetwork.EDGE_JUNCTION) then
        return
    end
    self.edgeKeys[key] = kind

    local list = self.edges[from]
    if list == nil then
        list = {}
        self.edges[from] = list
    end

    table.insert(list, {to = to, cost = cost, kind = kind, footX = footX, footZ = footZ, footT = footT, turn = turn, junction = junction})
end


-- puts the whole network together at once, see RoadBuild for the version spread over frames
function RoadNetwork:build()
    if self:beginBuild() then
        self:continueBuild(math.huge)
    end

    return self:getIsReady()
end


function RoadNetwork:beginBuild()
    self.buildStart = getTimeSec()
    self.sliceStart = self.buildStart
    self.buildFrames, self.longestSlice = 1, 0
    self.isBuilt = true
    self.obstacleMask = RoadNetwork.getObstacleMask()
    self.mapEdge = RoadNetwork.getMapEdge()
    self.nodes = {}
    self.edges = {}
    self.edgeKeys = {}
    self.connections = nil
    self.grid = {}
    self.mainNetwork = {}
    self.laneCuts = {}
    self.stats = {}
    self.cornerJoins = {}

    local aiSystem = g_currentMission.aiSystem
    local splines = aiSystem ~= nil and aiSystem.roadSplines or nil
    if splines == nil or #splines == 0 then
        print("[LivingRoads] No AI road splines found on this map")
        return false
    end

    local totalLength = 0
    for _, spline in ipairs(splines) do
        totalLength = totalLength + (getSplineLength(spline) or 0)
    end
    self.splines = splines
    self.stats.totalLength = totalLength

    -- on very large maps the spacing grows instead of cutting the network off somewhere
    self.spacing = math.max(RoadNetwork.NODE_SPACING, math.ceil(totalLength / RoadNetwork.MAX_NODES))
    self.buildState = {stages = self:getBuildStages(), stage = 1, index = 0}
    self.isBuilding = true

    return true
end


function RoadNetwork:sampleSplineAt(splineIndex)
    local spline = self.splines[splineIndex]
    local length = getSplineLength(spline)
    if length ~= nil and length >= RoadNetwork.MIN_SPLINE_LENGTH then
        self:sampleSpline(spline, splineIndex, self.spacing)
    end
end


function RoadNetwork:fillGrid()
    if #self.nodes < 2 then
        print("[LivingRoads] AI road network too small")
        return false
    end

    self.cellSize = math.max(RoadNetwork.CELL_SIZE, self.spacing * 1.5)
    for index, node in ipairs(self.nodes) do
        local key = math.floor(node.x / self.cellSize) .. ":" .. math.floor(node.z / self.cellSize)
        local cell = self.grid[key]
        if cell == nil then
            cell = {}
            self.grid[key] = cell
        end
        table.insert(cell, index)
    end
    self.navigationMap = g_currentMission.aiSystem:getNavigationMap()

    return true
end


function RoadNetwork:printBuildStats()
    local stats = self.stats
    print(string.format("[LivingRoads] Road network: %d splines, %.1f km, %d nodes every %d m, %d%% reachable both ways, %d turning places, %d bridged junctions (%d round obstacles), %d blocked",
        #self.splines, stats.totalLength / 1000, #self.nodes, self.spacing, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5), stats.turns, stats.junctions, stats.detours, stats.blockedJunctions))
    print(string.format("[LivingRoads] Lanes: %d two-lane, %d single-lane, %d one-way, %d with maxWidth, %d segments tighter than 8 m",
        stats.doubleLane, stats.singleLane, stats.unknownLane, stats.withMaxWidth, stats.tightSegments))
    if (stats.restoredCornerJoins or 0) > 0 then
        print(string.format("[LivingRoads] %d sharp joins kept straight, the fitted lines alone would cut off a road", stats.restoredCornerJoins))
    end
end


function RoadNetwork:forEachNodeNear(x, z, range, callback)
    local cellSize = self.cellSize
    local cx, cz = math.floor(x / cellSize), math.floor(z / cellSize)
    local reach = math.max(1, math.ceil(range / cellSize))

    for ox = -reach, reach do
        for oz = -reach, reach do
            local cell = self.grid[(cx + ox) .. ":" .. (cz + oz)]
            if cell ~= nil then
                for _, index in ipairs(cell) do
                    callback(index, self.nodes[index])
                end
            end
        end
    end
end


function RoadNetwork:getInfoText()
    if not self:getIsReady() then
        return "Road network not available"
    end

    local stats = self.stats
    return string.format("%d nodes, %.1f km, %d%% reachable both ways, %d two-lane / %d single-lane / %d one-way nodes",
        #self.nodes, stats.totalLength / 1000, math.floor(stats.mainNodes * 100 / #self.nodes + 0.5),
        stats.doubleLane, stats.singleLane, stats.unknownLane)
end
