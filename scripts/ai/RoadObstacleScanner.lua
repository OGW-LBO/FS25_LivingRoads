-- Checks the road ahead for players and vehicles. Unlike the collision triggers of the
-- field worker, the boxes follow the planned path through curves and reach as far as
-- the vehicle needs to stop.
RoadObstacleScanner = {}
local RoadObstacleScanner_mt = Class(RoadObstacleScanner)

RoadObstacleScanner.INTERVAL = 150
RoadObstacleScanner.BOX_LENGTH = 4
RoadObstacleScanner.BOX_HEIGHT = 2.6
RoadObstacleScanner.GROUND_CLEARANCE = 0.4
RoadObstacleScanner.SIDE_MARGIN = 0.3
-- metres to the side for each metre ahead while the vehicle changes over to another line
RoadObstacleScanner.SHIFT_SLOPE = 0.22

RoadObstacleScanner.HIT_PLAYER = "player"
RoadObstacleScanner.HIT_VEHICLE = "vehicle"
RoadObstacleScanner.HIT_TRAFFIC = "car of the game"


function RoadObstacleScanner.new(vehicle, profile)
    local self = setmetatable({}, RoadObstacleScanner_mt)

    self.rootVehicle = vehicle.rootVehicle or vehicle
    self.profile = profile
    self.timer = 0
    self.distance = math.huge
    self.hasHit = false

    self.mask = CollisionFlag.VEHICLE + CollisionFlag.PLAYER + CollisionFlag.TRAFFIC_VEHICLE

    return self
end


-- lead is the distance from the path position to the leading end of the vehicle, the
-- front or in reverse the back. Boxes are not placed beyond maxS and follow the line moved
-- by sideOffset to the own side, further ahead the one it is on its way to. The passing vehicle
-- is left out, its way past is clear; what it tows is not, a trailer that did not get over to
-- the side has to be seen.
function RoadObstacleScanner:update(dt, path, s, range, lead, maxS, sideOffset, passing, targetOffset)
    self.timer = self.timer - dt
    if self.timer > 0 then
        return self.distance
    end
    self.timer = RoadObstacleScanner.INTERVAL

    self.hitKind, self.hitVehicle, self.hitNode = nil, nil, nil
    self.passing = passing
    sideOffset = sideOffset or 0
    local halfWidth = self.profile.width * 0.5 + (self.sideMargin or RoadObstacleScanner.SIDE_MARGIN)
    self.distance = self:getFreeDistance(path, s + lead, math.min(range, maxS - s - lead), sideOffset, targetOffset or sideOffset, halfWidth)

    return self.distance
end


-- metres along the path until something stands in the way, endless if nothing does
function RoadObstacleScanner:getFreeDistance(path, startS, range, sideOffset, targetOffset, halfWidth)
    local boxLength = RoadObstacleScanner.BOX_LENGTH
    local halfHeight = RoadObstacleScanner.BOX_HEIGHT * 0.5
    local hint

    for k = 1, math.ceil(range / boxLength) do
        local centerS = startS + (k - 0.5) * boxLength
        if centerS > path.length then
            break
        end

        local x, y, z, dirX, dirZ, index = RoadNetwork.getPathPoint(path, centerS, hint)
        hint = index
        local reach = (centerS - startS) * RoadObstacleScanner.SHIFT_SLOPE
        local offset = sideOffset + math.clamp(targetOffset - sideOffset, -reach, reach)
        x, z = RoadSide.getShifted(x, z, dirX, dirZ, offset)
        y = math.max(y, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z))

        self.hasHit = false
        overlapBox(x, y + RoadObstacleScanner.GROUND_CLEARANCE + halfHeight, z, 0, math.atan2(dirX, dirZ), 0,
            halfWidth, halfHeight, boxLength * 0.5, "onObstacleOverlap", self, self.mask, true, true, true, true)

        if self.hasHit then
            return (k - 1) * boxLength
        end
    end

    return math.huge
end


function RoadObstacleScanner:onObstacleOverlap(nodeId)
    if nodeId == nil or nodeId == 0 then
        return true
    end

    local mission = g_currentMission
    if mission.playerSystem ~= nil and mission.playerSystem:getPlayerByRootNode(nodeId) ~= nil then
        self:setHit(RoadObstacleScanner.HIT_PLAYER, nodeId)
        return false
    end

    local object = mission.nodeToObject[nodeId]
    if object ~= nil then
        if object.getRootVehicle ~= nil then
            local rootVehicle = object:getRootVehicle()
            if rootVehicle == self.rootVehicle or rootVehicle == self.ignored or (self.passing ~= nil and object == self.passing) then
                return true
            end
            self.hitVehicle = rootVehicle
        end
        self:setHit(RoadObstacleScanner.HIT_VEHICLE, nodeId)
        return false
    end

    if CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.TRAFFIC_VEHICLE) then
        self:setHit(RoadObstacleScanner.HIT_TRAFFIC, nodeId)
        return false
    end

    return true
end


-- what stands in the way, for the log, a vehicle also for the encounter
function RoadObstacleScanner:setHit(kind, nodeId)
    self.hasHit = true
    self.hitKind, self.hitNode = kind, nodeId
    local x, _, z = getWorldTranslation(nodeId)
    self.hitX, self.hitZ = x, z
end


-- the first thing in the lane on this piece of the path and where it is, without touching what
-- the last look ahead found
function RoadObstacleScanner:getStandingInWay(path, startS, range)
    local hasHit, kind, vehicle, node, x, z = self.hasHit, self.hitKind, self.hitVehicle, self.hitNode, self.hitX, self.hitZ
    self.hitNode, self.hitX, self.hitZ = nil, nil, nil
    self:getFreeDistance(path, startS, range, 0, 0, self.profile.width * 0.5)
    local foundNode, foundX, foundZ = self.hitNode, self.hitX, self.hitZ
    self.hasHit, self.hitKind, self.hitVehicle, self.hitNode, self.hitX, self.hitZ = hasHit, kind, vehicle, node, x, z

    return foundNode, foundX, foundZ
end


-- one box anywhere, with the same rules as the boxes along the path; the vehicle passing us
-- is left out here too, but not what it tows. The ignored one is left out with all it tows.
function RoadObstacleScanner:getIsBoxBlocked(x, y, z, dirX, dirZ, halfWidth, halfLength, ignored)
    self.hasHit = false
    self.ignored = ignored
    y = math.max(y, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z))
    local halfHeight = RoadObstacleScanner.BOX_HEIGHT * 0.5
    overlapBox(x, y + RoadObstacleScanner.GROUND_CLEARANCE + halfHeight, z, 0, math.atan2(dirX, dirZ), 0,
        halfWidth, halfHeight, halfLength, "onObstacleOverlap", self, self.mask, true, true, true, true)
    self.ignored = nil

    return self.hasHit
end
