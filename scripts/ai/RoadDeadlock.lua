-- The way out when neighbours stand in front of each other and nobody moves any more: one of
-- them without a trailer backs up, whatever was agreed before, and everything is settled anew.
-- Each further try backs up a bit further.
RoadDeadlock = {}
local RoadDeadlock_mt = Class(RoadDeadlock)

RoadDeadlock.STANDING_TIME = 20000
RoadDeadlock.CHECK_INTERVAL = 1000
RoadDeadlock.RANGE = 15
RoadDeadlock.FIRST_DISTANCE = 8
RoadDeadlock.NEXT_DISTANCE = 6
RoadDeadlock.MAX_DISTANCE = 26
-- this far on it is another place
RoadDeadlock.NEW_PLACE_DISTANCE = 30


function RoadDeadlock.new(driver)
    local self = setmetatable({}, RoadDeadlock_mt)

    self.driver = driver
    self.checkTime = 0
    self.tries = 0
    self.triedS = nil
    self.standingSince = nil
    self.closedTime = 0
    self.isBacking = false

    return self
end


-- waiting for a red light does not count
function RoadDeadlock:getIsStanding()
    if self.standingSince == nil then
        return false
    end
    local closedTime = self.driver.lightStop.closedTime - self.closedTime

    return g_time - self.standingSince - closedTime > RoadDeadlock.STANDING_TIME
end


-- a neighbour close by that does not move either; nothing as long as anybody near still does
function RoadDeadlock:getHasStandingNeighbour()
    local own = self.driver
    local x, _, z = getWorldTranslation(own.vehicle:getAIRootNode())
    local isFound = false

    for vehicle, driver in pairs(LivingRoads.drivers) do
        if driver ~= own and driver.state == RoadDriver.STATE_DRIVE and driver.deadlock ~= nil then
            local otherX, _, otherZ = getWorldTranslation(vehicle:getAIRootNode())
            local reach = RoadDeadlock.RANGE + own.profile.length + driver.profile.length
            if MathUtil.vector2Length(otherX - x, otherZ - z) < reach then
                if not driver.deadlock:getIsStanding() then
                    return false
                end
                isFound = true
            end
        end
    end

    return isFound
end


function RoadDeadlock:update(s, leg, speed)
    local driver = self.driver
    if speed * 3.6 >= RoadDriver.STANDSTILL_SPEED then
        self.standingSince = nil
    elseif self.standingSince == nil then
        self.standingSince = g_time
        self.closedTime = driver.lightStop.closedTime
    end
    if self.isBacking then
        self.isBacking = driver.recovery:getIsBacking()
        return
    end

    if not leg.isForward or driver.profile.hasTrailer or not self:getIsStanding() or g_time < self.checkTime
        or driver.encounter.turnClaim ~= nil then
        return
    end
    self.checkTime = g_time + RoadDeadlock.CHECK_INTERVAL
    if not self:getHasStandingNeighbour() then
        return
    end

    if self.triedS == nil or math.abs(s - self.triedS) > RoadDeadlock.NEW_PLACE_DISTANCE then
        self.tries = 0
    end
    local wanted = math.min(RoadDeadlock.MAX_DISTANCE, RoadDeadlock.FIRST_DISTANCE + self.tries * RoadDeadlock.NEXT_DISTANCE)
    local distance = driver.recovery:getFreeDistance(s, leg, wanted)
    if distance < RoadRecovery.MIN_DISTANCE then
        return
    end

    self.tries = self.tries + 1
    self.triedS = s
    self.isBacking = true
    -- the others near wait for their turn to try
    self.standingSince = nil
    driver.encounter:clearRole()
    driver.recovery:startBacking(s, distance)
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())
    print(string.format("[LivingRoads] %s and others wait for each other at %.0f %.0f, backs up %.1f m", driver.vehicle:getName(), x, z, distance))
end
