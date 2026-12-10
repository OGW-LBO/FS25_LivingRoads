-- Ground along the road network: what the navigation map of the game blocks, where the
-- tarmac is and how much room there is to both sides of a line.

RoadNetwork.CLEAR_STEP = 1
RoadNetwork.ROAD_DEPTH = 0.1
RoadNetwork.CLEARANCE_RANGE = 8
RoadNetwork.CLEARANCE_STEP = 0.25


-- the vehicle navigation map of the game knows fences, trees and buildings; only the line
-- itself is checked here, whether a vehicle fits beside it is up to RoadSweep
function RoadNetwork:getIsLineClear(x0, z0, x1, z1)
    local map = self.navigationMap
    if map == nil then
        return true
    end

    local dx, dz = x1 - x0, z1 - z0
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.01 then
        return true
    end

    local numSteps = math.max(1, math.ceil(length / RoadNetwork.CLEAR_STEP))
    for k = 0, numSteps do
        local f = k / numSteps
        local x, z = x0 + dx * f, z0 + dz * f
        local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        local _, isBlocking = getVehicleNavigationMapCostAtWorldPos(map, x, y, z)
        if isBlocking then
            return false
        end
    end

    return true
end


function RoadNetwork:getIsPolylineClear(x, z, points, endX, endZ)
    for _, point in ipairs(points) do
        if not self:getIsLineClear(x, z, point[1], point[2]) then
            return false
        end
        x, z = point[1], point[2]
    end

    return endX == nil or self:getIsLineClear(x, z, endX, endZ)
end


-- tarmac is hard ground the way tyres see it, roads built as objects are not found this way
function RoadNetwork.getIsRoadSurface(x, y, z)
    local _, _, _, depth = getTerrainAttributesAtWorldPos(g_terrainNode, x, y, z, true, true, true, true, false)
    return depth ~= nil and depth < RoadNetwork.ROAD_DEPTH
end


-- ground of the square metre cell from cellX, cellZ on, read once and kept while the network
-- is built
function RoadNetwork:getGroundCell(cellX, cellZ)
    if self.groundCache == nil then
        self.groundCache = {}
    end
    local key = cellX * 100000 + cellZ
    local ground = self.groundCache[key]
    if ground == nil then
        local x, z = cellX + 0.5, cellZ + 0.5
        local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        local cost, isBlocking = 0, false
        if self.navigationMap ~= nil then
            cost, isBlocking = getVehicleNavigationMapCostAtWorldPos(self.navigationMap, x, y, z)
        end
        isBlocking = isBlocking == true or (self.obstacleMask ~= nil and self:getIsCellObstructed(x, y, z))
        ground = {cost = cost, isBlocking = isBlocking, isRoad = not isBlocking and RoadNetwork.getIsRoadSurface(x, y, z)}
        self.groundCache[key] = ground
    end

    return ground
end


-- room to the left and right of every point of a line, square to it: up to the next blocked
-- cell of the navigation map and up to the edge of the roadway, never further than the range.
-- The roadway is tarmac and whatever the navigation map finds as easy to drive on as the
-- cheapest ground under the line, gravel tracks and yards, but not verges and meadows.
function RoadNetwork:measureClearance(points)
    local range, step = RoadNetwork.CLEARANCE_RANGE, RoadNetwork.CLEARANCE_STEP
    local clearance = {freeLeft = {}, freeRight = {}, roadLeft = {}, roadRight = {}, asphaltLeft = {}, asphaltRight = {}, isOnRoad = {},
        isAsphalt = {}, numOffRoad = 0, hasRoad = false}
    local n = #points

    local baseCost = math.huge
    for _, point in ipairs(points) do
        local ground = self:getGroundCell(math.floor(point[1]), math.floor(point[2]))
        if not ground.isBlocking and ground.cost ~= nil and ground.cost > 0 then
            baseCost = math.min(baseCost, ground.cost)
        end
    end
    local function getIsRoadway(ground)
        return not ground.isBlocking and (ground.isRoad or (ground.cost ~= nil and ground.cost <= baseCost))
    end

    for i = 1, n do
        local a, b = points[math.max(1, i - 1)], points[math.min(n, i + 1)]
        local dx, dz = b[1] - a[1], b[2] - a[2]
        local length = MathUtil.vector2Length(dx, dz)
        if length > 0.01 then
            dx, dz = dx / length, dz / length
        end
        local x, z = points[i][1], points[i][2]
        local ground = self:getGroundCell(math.floor(x), math.floor(z))
        if ground.isRoad then
            clearance.hasRoad = true
        else
            clearance.numOffRoad = clearance.numOffRoad + 1
        end
        local isOnRoad = getIsRoadway(ground)
        clearance.isOnRoad[i] = isOnRoad
        clearance.isAsphalt[i] = ground.isRoad == true

        for side = 1, -1, -2 do
            local nx, nz = -dz * side, dx * side
            local free, road, asphalt = range, range, range
            if not isOnRoad then
                road = 0
            end
            if not ground.isRoad then
                asphalt = 0
            end
            local isRoadFound, isAsphaltFound = not isOnRoad, not ground.isRoad
            for d = step, range, step do
                local cell = self:getGroundCell(math.floor(x + nx * d), math.floor(z + nz * d))
                if not isRoadFound and not getIsRoadway(cell) then
                    road = d - step
                    isRoadFound = true
                end
                if not isAsphaltFound and not cell.isRoad then
                    asphalt = d - step
                    isAsphaltFound = true
                end
                if cell.isBlocking then
                    free = d - step
                    break
                end
            end
            road = math.min(road, free)
            asphalt = math.min(asphalt, free)
            if side == 1 then
                clearance.freeLeft[i], clearance.roadLeft[i], clearance.asphaltLeft[i] = free, road, asphalt
            else
                clearance.freeRight[i], clearance.roadRight[i], clearance.asphaltRight[i] = free, road, asphalt
            end
        end
    end

    return clearance
end


-- smallest values along the whole line
function RoadNetwork.getClearanceMinimum(clearance)
    local result = {freeLeft = math.huge, freeRight = math.huge, roadLeft = math.huge, roadRight = math.huge}
    for key in pairs(result) do
        for _, value in ipairs(clearance[key]) do
            result[key] = math.min(result[key], value)
        end
    end

    return result
end
