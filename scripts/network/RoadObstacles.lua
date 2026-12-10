-- Solid things the navigation map of the game does not know: invisible walls at the map edge,
-- collision posts of masts and poles. Lanes running into one are cut, ground cells holding one
-- count as blocked. The mask follows the spline interference check of the game.

RoadNetwork.LANE_PROBE_HEIGHTS = {0.7, 1.8}
RoadNetwork.CELL_PROBE_BOTTOM = 0.5
RoadNetwork.CELL_PROBE_TOP = 2.5
-- cells are probed in blocks first, only a block with something in it is looked at cell by cell
RoadNetwork.PROBE_BLOCK = 4
RoadNetwork.PROBE_BLOCK_SLACK = 0.3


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


-- lanes leaving the terrain are cut a little inside its edge, not every map has a wall there
RoadNetwork.MAP_EDGE_MARGIN = 10
RoadNetwork.MAP_EDGE = "map edge"

function RoadNetwork.getMapEdge()
    local size = g_currentMission ~= nil and g_currentMission.terrainSize or nil
    if size == nil or size <= 2 * RoadNetwork.MAP_EDGE_MARGIN then
        return nil
    end

    return size * 0.5 - RoadNetwork.MAP_EDGE_MARGIN
end


function RoadNetwork:getIsOffMap(x, z)
    local edge = self.mapEdge
    return edge ~= nil and (math.abs(x) > edge or math.abs(z) > edge)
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


function RoadNetwork:getIsBlockClear(x, z)
    local size = RoadNetwork.PROBE_BLOCK
    local blockX, blockZ = math.floor(x / size), math.floor(z / size)
    local key = "block" .. blockX .. ":" .. blockZ
    local isClear = self.groundCache[key]
    if isClear == nil then
        local x0, z0 = blockX * size, blockZ * size
        local minY, maxY = math.huge, -math.huge
        for k = 0, 4 do
            local px, pz = x0 + (k % 2) * size, z0 + math.floor(k / 2) % 2 * size
            if k == 4 then
                px, pz = x0 + size * 0.5, z0 + size * 0.5
            end
            local y = getTerrainHeightAtWorldPos(g_terrainNode, px, 0, pz)
            minY, maxY = math.min(minY, y), math.max(maxY, y)
        end

        local bottom = minY + RoadNetwork.CELL_PROBE_BOTTOM - RoadNetwork.PROBE_BLOCK_SLACK
        local top = maxY + RoadNetwork.CELL_PROBE_TOP + RoadNetwork.PROBE_BLOCK_SLACK
        self.obstacleHit = nil
        self.stats.blockProbes = (self.stats.blockProbes or 0) + 1
        overlapBox(x0 + size * 0.5, (bottom + top) * 0.5, z0 + size * 0.5, 0, 0, 0, size * 0.5, (top - bottom) * 0.5, size * 0.5,
            "onObstacleHit", self, self.obstacleMask, true, true, true, true)
        isClear = self.obstacleHit == nil
        self.groundCache[key] = isClear
    end

    return isClear
end


-- a cell the navigation map leaves free may still hold a post, measured from the terrain
function RoadNetwork:getIsCellObstructed(x, y, z)
    if self:getIsBlockClear(x, z) then
        return false
    end

    local bottom, top = RoadNetwork.CELL_PROBE_BOTTOM, RoadNetwork.CELL_PROBE_TOP
    local halfHeight = (top - bottom) * 0.5
    self.obstacleHit = nil
    self.stats.cellProbes = (self.stats.cellProbes or 0) + 1
    overlapBox(x, y + bottom + halfHeight, z, 0, 0, 0, 0.5, halfHeight, 0.5, "onObstacleHit", self, self.obstacleMask, true, true, true, true)
    local isObstructed = self.obstacleHit ~= nil
    if isObstructed then
        self.stats.obstructedCells = (self.stats.obstructedCells or 0) + 1
    end

    return isObstructed
end
