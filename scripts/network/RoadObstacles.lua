-- Solid things the navigation map of the game does not know: invisible walls at the map edge,
-- collision posts of masts and poles. Lanes running into one are cut, ground cells holding one
-- count as blocked. The mask follows the spline interference check of the game.

RoadNetwork.LANE_PROBE_HEIGHTS = {0.7, 1.8}
RoadNetwork.CELL_PROBE_BOTTOM = 0.5
RoadNetwork.CELL_PROBE_TOP = 2.5


function RoadNetwork.getObstacleMask()
    return CollisionMask.ALL - CollisionFlag.TERRAIN - CollisionFlag.TERRAIN_DELTA - CollisionFlag.TERRAIN_DISPLACEMENT
        - CollisionFlag.TRIGGER - CollisionFlag.FILLABLE - CollisionFlag.VEHICLE - CollisionFlag.TRAFFIC_VEHICLE
        - CollisionFlag.DYNAMIC_OBJECT - CollisionFlag.PLAYER - CollisionFlag.ANIMAL - CollisionFlag.ROAD - CollisionFlag.WATER
        - CollisionFlag.CAMERA_BLOCKING
end


-- road objects, vehicles and shapes without collision are no obstacle
function RoadNetwork.getIsObstacle(nodeId)
    if nodeId == nil or nodeId == 0 or nodeId == g_terrainNode then
        return false
    end
    if getCollisionFilterMask(nodeId) == 1 then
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


-- the obstacle across a piece of lane between two spline points, if any
function RoadNetwork:getLaneObstacle(x0, y0, z0, x1, y1, z1)
    local dx, dy, dz = x1 - x0, y1 - y0, z1 - z0
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length < 0.01 then
        return nil
    end
    dx, dy, dz = dx / length, dy / length, dz / length

    local stats = self.stats
    for _, height in ipairs(RoadNetwork.LANE_PROBE_HEIGHTS) do
        self.obstacleHit = nil
        stats.laneProbes = (stats.laneProbes or 0) + 1
        raycastAll(x0, y0 + height, z0, dx, dy, dz, length, "onObstacleHit", self, self.obstacleMask)
        if self.obstacleHit ~= nil then
            return self.obstacleHit
        end
    end

    return nil
end


-- a cell the navigation map leaves free may still hold a post, measured from the terrain
function RoadNetwork:getIsCellObstructed(x, y, z)
    local bottom, top = RoadNetwork.CELL_PROBE_BOTTOM, RoadNetwork.CELL_PROBE_TOP
    local halfHeight = (top - bottom) * 0.5
    self.obstacleHit = nil
    self.stats.cellProbes = (self.stats.cellProbes or 0) + 1
    overlapBox(x, y + bottom + halfHeight, z, 0, 0, 0, 0.5, halfHeight, 0.5, "onObstacleHit", self, self.obstacleMask, true, true, true, true)

    if self.obstacleHit ~= nil then
        self.stats.obstructedCells = (self.stats.obstructedCells or 0) + 1
        return true
    end

    return false
end
