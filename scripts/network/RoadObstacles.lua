-- Solid things the navigation map of the game does not know: invisible walls at the map edge,
-- collision posts of masts and poles. Lanes running into one are cut, ground cells holding one
-- count as blocked. The mask follows the spline interference check of the game.

RoadNetwork.LANE_PROBE_HEIGHTS = {0.7, 1.8}
RoadNetwork.CELL_PROBE_BOTTOM = 0.5
RoadNetwork.CELL_PROBE_TOP = 2.5
RoadNetwork.BUILD_SLICE = 0.004


function RoadNetwork.getObstacleMask()
    return CollisionMask.ALL - CollisionFlag.TERRAIN - CollisionFlag.TERRAIN_DELTA - CollisionFlag.TERRAIN_DISPLACEMENT
        - CollisionFlag.TRIGGER - CollisionFlag.FILLABLE - CollisionFlag.VEHICLE - CollisionFlag.TRAFFIC_VEHICLE
        - CollisionFlag.DYNAMIC_OBJECT - CollisionFlag.PLAYER - CollisionFlag.ANIMAL - CollisionFlag.ROAD - CollisionFlag.WATER
        - CollisionFlag.CAMERA_BLOCKING
end


-- only what stands fixed counts: road objects, vehicles, moving parts and shapes without
-- collision are no obstacle, nor are mats lying flat such as placed leaves
function RoadNetwork.getIsObstacle(nodeId)
    if nodeId == nil or nodeId == 0 or nodeId == g_terrainNode then
        return false
    end
    if getCollisionFilterMask(nodeId) == 1 or getRigidBodyType(nodeId) ~= RigidBodyType.STATIC then
        return false
    end

    return not (CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.ROAD) or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.VEHICLE)
        or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.TRAFFIC_VEHICLE) or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.DYNAMIC_OBJECT))
end


function RoadNetwork:onObstacleHit(nodeId)
    if not RoadNetwork.getIsObstacle(nodeId) then
        return true
    end
    self.obstacleHit = nodeId

    return false
end


function RoadNetwork.getObstacleName(nodeId)
    local parent = getParent(nodeId)
    if parent ~= nil and parent ~= 0 then
        return getName(parent) .. "|" .. getName(nodeId)
    end

    return getName(nodeId)
end


-- the obstacle across a piece of lane between two spline points, if any: it has to block
-- low and high, a sign reaching over the edge or a kerb stone does not stop a vehicle
function RoadNetwork:getLaneObstacle(x0, y0, z0, x1, y1, z1)
    local dx, dy, dz = x1 - x0, y1 - y0, z1 - z0
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length < 0.01 then
        return nil
    end
    dx, dy, dz = dx / length, dy / length, dz / length

    local stats = self.stats
    local obstacle = nil
    for _, height in ipairs(RoadNetwork.LANE_PROBE_HEIGHTS) do
        self.obstacleHit = nil
        stats.laneProbes = (stats.laneProbes or 0) + 1
        raycastAll(x0, y0 + height, z0, dx, dy, dz, length, "onObstacleHit", self, self.obstacleMask)
        if self.obstacleHit == nil then
            return nil
        end
        obstacle = obstacle or self.obstacleHit
    end

    return obstacle
end


-- a cell the navigation map leaves free may still hold a post, measured from the terrain
function RoadNetwork:getIsCellObstructed(x, y, z)
    local bottom, top = RoadNetwork.CELL_PROBE_BOTTOM, RoadNetwork.CELL_PROBE_TOP
    local halfHeight = (top - bottom) * 0.5
    self.obstacleHit = nil
    self.stats.cellProbes = (self.stats.cellProbes or 0) + 1
    overlapBox(x, y + bottom + halfHeight, z, 0, 0, 0, 0.5, halfHeight, 0.5, "onObstacleHit", self, self.obstacleMask, true, true, true, true)
    local isObstructed = self.obstacleHit ~= nil
    if isObstructed then
        self.stats.obstructedCells = (self.stats.obstructedCells or 0) + 1
    end
    self:pauseBuild()

    return isObstructed
end


-- The network is worked out a few milliseconds per frame while the game goes on. Whoever
-- needs it at once gets the rest done right away.
function RoadNetwork:updateBuild()
    if not self.isBuilt and self.buildRoutine == nil then
        if coroutine == nil then
            self:build()
            return
        end
        self.buildRoutine = coroutine.create(function()
            self:build()
        end)
        self.isBuilding = true
    end

    if self.buildRoutine ~= nil then
        self:resumeBuild()
    end
end


function RoadNetwork:resumeBuild()
    self.sliceStart = getTimeSec()
    self.buildFrames = (self.buildFrames or 0) + 1
    local isDone, message = coroutine.resume(self.buildRoutine)
    if not isDone then
        self.buildRoutine = nil
        self.isBuilding = false
        error(message, 0)
    end
    if coroutine.status(self.buildRoutine) == "dead" then
        self.buildRoutine = nil
        self.isBuilding = false
    end
end


function RoadNetwork:ensureBuilt()
    if self.buildRoutine ~= nil then
        self.isUrgent = true
        while self.buildRoutine ~= nil do
            self:resumeBuild()
        end
        self.isUrgent = false
    elseif not self.isBuilt then
        self:build()
    end
end


function RoadNetwork:pauseBuild()
    if self.isUrgent or self.buildRoutine == nil or coroutine.running() ~= self.buildRoutine then
        return
    end
    local slice = getTimeSec() - self.sliceStart
    if slice >= RoadNetwork.BUILD_SLICE then
        self.longestSlice = math.max(self.longestSlice or 0, slice)
        coroutine.yield()
    end
end
