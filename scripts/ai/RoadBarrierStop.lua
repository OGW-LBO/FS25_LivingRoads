-- Waiting at a closed barrier or gate: a moving part of the map or of a building that lies across
-- the lane. An open one stands beside or above the lane and is not in the way. Server only.
RoadBarrierStop = {}
local RoadBarrierStop_mt = Class(RoadBarrierStop)

RoadBarrierStop.INTERVAL = 400
-- looked for this far ahead of the front, besides the braking distance
RoadBarrierStop.CHECK_DISTANCE = 15
RoadBarrierStop.MAX_DISTANCE = 40
RoadBarrierStop.STOP_MARGIN = 2
RoadBarrierStop.BOX_LENGTH = 2
RoadBarrierStop.BOX_BOTTOM = 0.6
RoadBarrierStop.BOX_TOP = 3
-- the arm is still on its way up when the lane is free
RoadBarrierStop.OPEN_TIME = 1500


function RoadBarrierStop.new(driver)
    local self = setmetatable({}, RoadBarrierStop_mt)

    self.driver = driver
    self.checkTime = 0
    self.barrierS = nil
    self.holdTime = nil
    self.openTime = nil
    self.hitNode = nil

    return self
end


function RoadBarrierStop.getIsBarrier(nodeId)
    if nodeId == nil or nodeId == 0 or getRigidBodyType(nodeId) ~= RigidBodyType.KINEMATIC then
        return false
    end
    if getCollisionFilterMask(nodeId) == 1 or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.TRIGGER)
        or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.VEHICLE) or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.TRAFFIC_VEHICLE)
        or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.DYNAMIC_OBJECT) or CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.ROAD) then
        return false
    end
    local object = g_currentMission.nodeToObject[nodeId]

    return object == nil or object.getRootVehicle == nil
end


function RoadBarrierStop:onBarrierOverlap(nodeId)
    if not RoadBarrierStop.getIsBarrier(nodeId) then
        return true
    end
    self.hitNode = nodeId

    return false
end


-- path position of the first barrier across the lane, nil if there is none
function RoadBarrierStop:findBarrier(path, frontS, range, sideOffset)
    local length = RoadBarrierStop.BOX_LENGTH
    local halfHeight = (RoadBarrierStop.BOX_TOP - RoadBarrierStop.BOX_BOTTOM) * 0.5
    local halfWidth = self.driver.profile.width * 0.5
    local hint
    self.hitNode = nil
    for k = 1, math.ceil(range / length) do
        local centerS = frontS + (k - 0.5) * length
        if centerS > path.length then
            break
        end
        local x, y, z, dirX, dirZ, index = RoadNetwork.getPathPoint(path, centerS, hint)
        hint = index
        x, z = RoadSide.getShifted(x, z, dirX, dirZ, sideOffset)
        y = math.max(y, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z))
        overlapBox(x, y + RoadBarrierStop.BOX_BOTTOM + halfHeight, z, 0, math.atan2(dirX, dirZ), 0,
            halfWidth, halfHeight, length * 0.5, "onBarrierOverlap", self, CollisionFlag.STATIC_OBJECT, true, true, true, true)
        if self.hitNode ~= nil then
            return centerS - length * 0.5
        end
    end

    return nil
end


-- Returns the path position to wait at, or nil. lead is the distance from the path position to
-- the front, speed in m/s.
function RoadBarrierStop:update(dt, path, s, lead, speed, isForward, sideOffset)
    if not isForward then
        self:release()
        return nil
    end

    if g_time >= self.checkTime then
        self.checkTime = g_time + RoadBarrierStop.INTERVAL
        local range = math.min(speed * speed / (2 * RoadDriver.DECELERATION) + RoadBarrierStop.CHECK_DISTANCE, RoadBarrierStop.MAX_DISTANCE)
        local barrierS = self:findBarrier(path, s + lead, range, sideOffset or 0)
        if barrierS ~= nil then
            self:hold(barrierS)
        elseif self.barrierS ~= nil then
            self.openTime = self.openTime or g_time
        end
    end
    if self.openTime ~= nil and g_time - self.openTime >= RoadBarrierStop.OPEN_TIME then
        self:release()
    end
    if self.barrierS == nil then
        return nil
    end
    self.driver.lightStop:addWait(dt, self.holdTime)

    return self.barrierS - lead - RoadBarrierStop.STOP_MARGIN
end


function RoadBarrierStop:hold(barrierS)
    self.openTime = nil
    if self.barrierS == nil then
        self.holdTime = g_time
        if LivingRoads.debug then
            local x, _, z = getWorldTranslation(self.hitNode)
            LivingRoads.logDebug("%s waits at the closed barrier %s at %.0f %.0f", self.driver.vehicle:getName(), RoadNetwork.getObstacleName(self.hitNode), x, z)
        end
    end
    self.barrierS = barrierS
end


function RoadBarrierStop:release()
    if self.holdTime ~= nil and LivingRoads.debug then
        LivingRoads.logDebug("%s drives on after %.1f s at the barrier", self.driver.vehicle:getName(), (g_time - self.holdTime) / 1000)
    end
    self.barrierS = nil
    self.holdTime = nil
    self.openTime = nil
end
