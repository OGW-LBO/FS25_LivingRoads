-- A vehicle that got caught on something the scanner does not know, a fence post or a wall,
-- backs up along its line once and tries again. From a standstill it steers at a closer point
-- and keeps nearer to the line. Only without a trailer and only where the way behind is free.
RoadRecovery = {}
local RoadRecovery_mt = Class(RoadRecovery)

RoadRecovery.WAIT_TIME = 8000
RoadRecovery.CHECK_INTERVAL = 1000
RoadRecovery.BACK_TIMEOUT = 20000
RoadRecovery.BACK_DISTANCE = 8
-- backing up less than this leads past the same spot again
RoadRecovery.MIN_DISTANCE = 5
RoadRecovery.SAFETY_DISTANCE = 1
RoadRecovery.CAUGHT_SPEED = 1
-- this far on it is another place and worth another try
RoadRecovery.NEW_PLACE_DISTANCE = 30


function RoadRecovery.new(driver)
    local self = setmetatable({}, RoadRecovery_mt)

    self.driver = driver
    self.checkTime = 0

    return self
end


-- neither vehicles and players nor fixed objects within the box, its middle at s on the line,
-- or beside it by the offset towards the own edge of the road
function RoadRecovery:getIsFree(s, offset)
    local driver = self.driver
    local x, y, z, dirX, dirZ = RoadNetwork.getPathPoint(driver.path, s, driver.pathIndex)
    x, z = RoadSide.getShifted(x, z, dirX, dirZ, offset or 0)
    local halfWidth = driver.profile.width * 0.5
    if driver.scanner:getIsBoxBlocked(x, y, z, dirX, dirZ, halfWidth + RoadObstacleScanner.SIDE_MARGIN, RoadYield.STATION_STEP * 0.5) then
        return false
    end

    return not driver.encounter.yield:getIsBlocked(x, z, dirX, dirZ, 1, -halfWidth, halfWidth)
end


function RoadRecovery:getIsBacking()
    return self.backS ~= nil
end


function RoadRecovery:startBacking(s, distance, offset)
    self.backS = s - distance
    self.backOffset = offset or 0
    self.backTime = g_time
end


-- how far of the wanted distance it can back up, never beyond the start of the leg, and not
-- onto the lane behind the start before it got onto the path
function RoadRecovery:getFreeDistance(s, leg, wanted, offset)
    local driver = self.driver
    local step = RoadYield.STATION_STEP
    local rearS = s + driver.profile.back
    local firstS = driver.path.s[leg.first]
    if not driver.isOnPath then
        firstS = math.max(firstS, driver.path.startS or firstS)
    end
    local reach = math.min(wanted + RoadRecovery.SAFETY_DISTANCE, rearS - firstS)
    local free = 0
    while free < reach do
        if not self:getIsFree(rearS - free - step * 0.5, offset) then
            break
        end
        free = free + step
    end

    return math.min(free, reach) - RoadRecovery.SAFETY_DISTANCE
end


function RoadRecovery:getIsCaught(leg, speed)
    local driver = self.driver

    return leg.isForward and driver.isOnPath and not driver.isWaiting and driver.encounter.role == nil
        and not driver.profile.hasTrailer and speed * 3.6 < RoadRecovery.CAUGHT_SPEED
        and g_time - driver.progressTime > RoadRecovery.WAIT_TIME
end


-- true while it backs up, the driver leaves the vehicle alone then
function RoadRecovery:update(dt, s, leg, speed)
    if self.backS ~= nil then
        return self:updateBacking(dt, s, speed)
    end
    if self.triedS ~= nil then
        if s < self.triedS + RoadRecovery.NEW_PLACE_DISTANCE then
            return false
        end
        self.triedS = nil
    end
    if g_time < self.checkTime or not self:getIsCaught(leg, speed) then
        return false
    end

    self.checkTime = g_time + RoadRecovery.CHECK_INTERVAL
    local distance = self:getFreeDistance(s, leg, RoadRecovery.BACK_DISTANCE)
    if distance < RoadRecovery.MIN_DISTANCE then
        return false
    end

    self.triedS = s
    self:startBacking(s, distance)
    local vehicle = self.driver.vehicle
    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
    print(string.format("[LivingRoads] %s got caught at %.0f %.0f, backs up %.1f m for another try", vehicle:getName(), x, z, distance))

    return true
end


function RoadRecovery:updateBacking(dt, s, speed)
    local driver = self.driver
    local isOver = driver.encounter.role ~= nil or g_time - self.backTime > RoadRecovery.BACK_TIMEOUT
    if not isOver and s > self.backS + RoadYield.BACK_END_DISTANCE then
        isOver = not self:getIsFree(s + driver.profile.back - RoadYield.STATION_STEP * 0.5, self.backOffset)
    end
    if isOver then
        self.backS = nil
        return false
    end

    local isThere = driver.encounter.yield:updateBackOff(dt, s, self.backS, self.backOffset)
    if isThere and speed * 3.6 < RoadDriver.STANDSTILL_SPEED then
        self.backS = nil
    end

    return true
end
