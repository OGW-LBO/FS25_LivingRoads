-- Where a combination is loaded: a spawn point set by an admin, else a straight piece of road.
-- With a player close to all spawn points the road further away has to do.
-- It is loaded right there, clients on a dedicated server would see a later move as a flight.
TrafficSpawnPlaces = {}
local TrafficSpawnPlaces_mt = Class(TrafficSpawnPlaces)

TrafficSpawnPlaces.RESERVE_TIME = 45000
-- no new combination near one that drives or was just loaded, they would start head on
TrafficSpawnPlaces.RESERVE_DISTANCE = 80
TrafficSpawnPlaces.STRAIGHT_DOT = 0.97
TrafficSpawnPlaces.MAX_ROAD_CHECKS = 80
TrafficSpawnPlaces.PLAYER_DISTANCE = 30
-- free box for the whole combination: from 3 m ahead of the tractor centre back along the road
TrafficSpawnPlaces.FREE_LENGTH = 17
TrafficSpawnPlaces.FREE_WIDTH = 4
TrafficSpawnPlaces.FREE_AHEAD = 3
TrafficSpawnPlaces.FREE_BOTTOM = 0.3
TrafficSpawnPlaces.FREE_HEIGHT = 2
TrafficSpawnPlaces.HEIGHT_OFFSET = 0.1
-- the road surface is searched from above the lane down to a little below it
TrafficSpawnPlaces.SURFACE_ABOVE = 4
TrafficSpawnPlaces.SURFACE_BELOW = 2
TrafficSpawnPlaces.SPAWN_ROAD_DISTANCE = 40


function TrafficSpawnPlaces.new()
    local self = setmetatable({}, TrafficSpawnPlaces_mt)

    self.reservations = {}
    self.warnedSpawnPoints = {}
    self.lastBlockedText = nil
    self.freeMask = CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT + CollisionFlag.PLAYER + CollisionFlag.TREE
        + CollisionFlag.BUILDING + CollisionFlag.TRAFFIC_VEHICLE

    return self
end


function TrafficSpawnPlaces:getIsReserved(x, z)
    for i = #self.reservations, 1, -1 do
        local reservation = self.reservations[i]
        if reservation.time < g_time then
            table.remove(self.reservations, i)
        elseif MathUtil.vector2Length(reservation.x - x, reservation.z - z) < TrafficSpawnPlaces.RESERVE_DISTANCE then
            return true
        end
    end

    return false
end


function TrafficSpawnPlaces:reserve(x, z)
    table.insert(self.reservations, {x = x, z = z, time = g_time + TrafficSpawnPlaces.RESERVE_TIME})
end


function TrafficSpawnPlaces:onHeightRaycast(hitObjectId, x, y, z)
    if hitObjectId ~= nil and hitObjectId ~= 0 then
        self.hitY = y
    end

    return false
end


-- The road surface at a lane, on a bridge it lies far above the terrain. Nil if there is nothing
-- to stand on near a lane high above the ground.
function TrafficSpawnPlaces:getHeight(x, z, laneY)
    local terrainY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local baseY = math.max(terrainY, laneY)
    self.hitY = nil
    raycastClosest(x, baseY + TrafficSpawnPlaces.SURFACE_ABOVE, z, 0, -1, 0, TrafficSpawnPlaces.SURFACE_ABOVE + TrafficSpawnPlaces.SURFACE_BELOW,
        "onHeightRaycast", self, CollisionFlag.ROAD + CollisionFlag.TERRAIN)

    if self.hitY == nil and baseY - terrainY > TrafficSpawnPlaces.SURFACE_BELOW then
        return nil
    end

    return math.max(terrainY, self.hitY or terrainY) + TrafficSpawnPlaces.HEIGHT_OFFSET
end


function TrafficSpawnPlaces:onFreeOverlap(hitObjectId)
    if hitObjectId ~= nil and hitObjectId ~= 0 then
        self.isBlocked = true
        return false
    end

    return true
end


function TrafficSpawnPlaces:getIsFree(x, y, z, ry)
    local dirX, dirZ = math.sin(ry), math.cos(ry)
    local back = TrafficSpawnPlaces.FREE_LENGTH * 0.5 - TrafficSpawnPlaces.FREE_AHEAD
    local halfHeight = TrafficSpawnPlaces.FREE_HEIGHT * 0.5

    self.isBlocked = false
    overlapBox(x - dirX * back, y + TrafficSpawnPlaces.FREE_BOTTOM + halfHeight, z - dirZ * back, 0, ry, 0,
        TrafficSpawnPlaces.FREE_WIDTH * 0.5, halfHeight, TrafficSpawnPlaces.FREE_LENGTH * 0.5,
        "onFreeOverlap", self, self.freeMask, true, true, true, true)

    return not self.isBlocked
end


function TrafficSpawnPlaces.getIsNearPlayer(x, z)
    local playerSystem = g_currentMission.playerSystem
    for _, player in pairs(playerSystem ~= nil and playerSystem.players or {}) do
        if player.rootNode ~= nil and player.rootNode ~= 0 then
            local px, _, pz = getWorldTranslation(player.rootNode)
            if MathUtil.vector2Length(px - x, pz - z) < TrafficSpawnPlaces.PLAYER_DISTANCE then
                return true
            end
        end
    end

    return false
end


local function shuffle(list)
    for i = #list, 2, -1 do
        local j = math.random(i)
        list[i], list[j] = list[j], list[i]
    end

    return list
end


function TrafficSpawnPlaces.getIsNearTraffic(x, z)
    for vehicle in pairs(LivingRoads.drivers) do
        if not vehicle.isDeleted then
            local vehicleX, _, vehicleZ = getWorldTranslation(vehicle.rootNode)
            if MathUtil.vector2Length(vehicleX - x, vehicleZ - z) < TrafficSpawnPlaces.RESERVE_DISTANCE then
                return true
            end
        end
    end

    return false
end


-- the lane nodes near a spawn point that run the way it points, nearest first
function TrafficSpawnPlaces.getSpawnPointNodes(network, waypoint)
    local dirX, dirZ = math.sin(waypoint.ry), math.cos(waypoint.ry)
    local nodes = {}
    network:forEachNodeNear(waypoint.x, waypoint.z, TrafficSpawnPlaces.SPAWN_ROAD_DISTANCE, function(index, node)
        local distance = MathUtil.vector2Length(node.x - waypoint.x, node.z - waypoint.z)
        if distance <= TrafficSpawnPlaces.SPAWN_ROAD_DISTANCE and node.dirX * dirX + node.dirZ * dirZ >= 0 then
            table.insert(nodes, {index = index, distance = distance})
        end
    end)
    table.sort(nodes, function(a, b) return a.distance < b.distance end)

    return nodes
end


-- The drive can only start on a lane, so a spawn point loads on the road next to it. The second
-- value is true while a point was used a moment ago and only has to be waited for.
function TrafficSpawnPlaces:findSpawnPoint(network, waypoints)
    local candidates = {}
    for _, waypoint in ipairs(waypoints.waypoints) do
        if waypoint.category == TrafficWaypoints.CATEGORY_SPAWN then
            local nodes = TrafficSpawnPlaces.getSpawnPointNodes(network, waypoint)
            if #nodes > 0 then
                table.insert(candidates, {waypoint = waypoint, nodes = nodes})
            elseif not self.warnedSpawnPoints[waypoint] then
                self.warnedSpawnPoints[waypoint] = true
                LivingRoads.logDebug("Spawn point at %.0f %.0f has no lane in its direction within %d m, it is not used",
                    waypoint.x, waypoint.z, TrafficSpawnPlaces.SPAWN_ROAD_DISTANCE)
            end
        end
    end

    local isReserved, numSeen = false, 0
    for _, candidate in ipairs(shuffle(candidates)) do
        if self:getIsReserved(candidate.waypoint.x, candidate.waypoint.z) then
            isReserved = true
        else
            local isSeen = false
            for _, entry in ipairs(candidate.nodes) do
                local place, isNodeSeen = self:getRoadPlace(network, entry.index)
                if place ~= nil then
                    place.isSpawnPoint = true
                    place.spawnPoint = candidate.waypoint
                    self.lastBlockedText = nil
                    return place
                end
                isSeen = isSeen or isNodeSeen
            end
            if isSeen then
                numSeen = numSeen + 1
            end
        end
    end

    if #candidates > 0 and not isReserved then
        self:printBlocked(#candidates, numSeen)
    end

    return nil, isReserved
end


-- told again only when it changes, the search runs every few minutes
function TrafficSpawnPlaces:printBlocked(numPoints, numSeen)
    local text = string.format("%d in sight of a player, %d without room", numSeen, numPoints - numSeen)
    if text ~= self.lastBlockedText then
        self.lastBlockedText = text
        LivingRoads.logDebug("None of the %d spawn points is free (%s), looking for a place on the road", numPoints, text)
    end
end


-- a node of the main network whose lane runs straight before and after it; without a place the
-- second value tells whether a player is in the way
function TrafficSpawnPlaces:getRoadPlace(network, index)
    local nodes = network.nodes
    local node = nodes[index]
    if not network.mainNetwork[index] or node.prevNode == nil or node.nextNode == nil then
        return nil
    end

    local previous, nextNode = nodes[node.prevNode], nodes[node.nextNode]
    local inX, inZ = MathUtil.vector2Normalize(node.x - previous.x, node.z - previous.z)
    local outX, outZ = MathUtil.vector2Normalize(nextNode.x - node.x, nextNode.z - node.z)
    if inX * outX + inZ * outZ < TrafficSpawnPlaces.STRAIGHT_DOT then
        return nil
    end
    if TrafficSpawnPlaces.getIsNearPlayer(node.x, node.z) or (self.isHiddenOnly and TrafficScheduler.getIsSeen(node.x, node.z)) then
        return nil, true
    end
    if self:getIsReserved(node.x, node.z) or TrafficSpawnPlaces.getIsNearTraffic(node.x, node.z)
        or RoadCrossings.getIsNear(node.x, node.z, RoadCrossings.KEEP_CLEAR) then
        return nil
    end

    -- the drive has to start on the main network, as the routing will see it from there
    local segmentIndex = network:getStartSegment(node.x, node.z, outX, outZ, node.y)
    if segmentIndex == nil or not network.mainNetwork[segmentIndex] or not network.mainNetwork[nodes[segmentIndex].nextNode] then
        return nil
    end

    local ry = math.atan2(outX, outZ)
    local y = self:getHeight(node.x, node.z, node.y)
    if y == nil or not self:getIsFree(node.x, y, node.z, ry) then
        return nil
    end

    return {x = node.x, y = y, z = node.z, ry = ry}
end


-- with a centre only nodes between the two distances count, else any node of the network
function TrafficSpawnPlaces:findRoadPlace(network, centerX, centerZ, minDistance, maxDistance)
    local candidates = {}
    if centerX ~= nil then
        network:forEachNodeNear(centerX, centerZ, maxDistance, function(index, node)
            local distance = MathUtil.vector2Length(node.x - centerX, node.z - centerZ)
            if distance >= minDistance and distance <= maxDistance then
                table.insert(candidates, index)
            end
        end)
        shuffle(candidates)
    else
        for _ = 1, TrafficSpawnPlaces.MAX_ROAD_CHECKS do
            table.insert(candidates, math.random(#network.nodes))
        end
    end

    for i = 1, math.min(#candidates, TrafficSpawnPlaces.MAX_ROAD_CHECKS) do
        local place = self:getRoadPlace(network, candidates[i])
        if place ~= nil then
            return place
        end
    end

    return nil
end


-- spawn points set by an admin come first, unless the caller wants a place near the centre
-- (the test command)
function TrafficSpawnPlaces:find(network, waypoints, centerX, centerZ, minDistance, maxDistance, useSpawnPoints)
    local place, isReserved
    if useSpawnPoints then
        place, isReserved = self:findSpawnPoint(network, waypoints)
    end
    if place == nil and not isReserved then
        place = self:findRoadPlace(network, centerX, centerZ, minDistance, maxDistance)
    end

    if place ~= nil then
        self:reserve(place.x, place.z)
        if place.spawnPoint ~= nil then
            self:reserve(place.spawnPoint.x, place.spawnPoint.z)
        end
    end

    return place
end
