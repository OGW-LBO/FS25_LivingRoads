-- A car of the game that has stopped in front of us inside a junction waits for us, and we
-- wait for the car. The combination backs out of the other lane again, lets the car go and
-- then gives way like before. Only without a trailer, and only where the way behind is free.
-- Signing off from the game traffic does not help, the car stops for the vehicle as well.
RoadStandoff = {}
local RoadStandoff_mt = Class(RoadStandoff)

RoadStandoff.WAIT_TIME = 6000
RoadStandoff.CHECK_INTERVAL = 1000
-- a car that moved further than this is getting on
RoadStandoff.STANDING_DISTANCE = 0.5


function RoadStandoff.new(driver)
    local self = setmetatable({}, RoadStandoff_mt)

    self.driver = driver
    self.checkTime = 0
    self.isBacking = false

    return self
end


function RoadStandoff:reset()
    self.since = nil
    self.carX, self.carZ = nil, nil
end


-- true once the same car has been standing in the way for a while
function RoadStandoff:getIsStandoff(leg)
    local driver = self.driver
    local scanner = driver.scanner
    if not leg.isForward or not driver.isWaiting or driver.profile.hasTrailer or driver.encounter.role ~= nil then
        self:reset()
        return false
    end

    -- the scanner forgets its hit for a moment while only the flank is blocked
    if scanner.hitKind ~= nil then
        if scanner.hitKind ~= RoadObstacleScanner.HIT_TRAFFIC then
            self:reset()
            return false
        end
        if self.since == nil or MathUtil.vector2Length(scanner.hitX - self.carX, scanner.hitZ - self.carZ) > RoadStandoff.STANDING_DISTANCE then
            self.since = g_time
            self.carX, self.carZ = scanner.hitX, scanner.hitZ
        end
    end

    return self.since ~= nil and g_time - self.since > RoadStandoff.WAIT_TIME
end


function RoadStandoff:update(s, leg)
    local driver = self.driver
    if self.isBacking then
        if driver.recovery:getIsBacking() then
            return
        end
        self.isBacking = false
        self:reset()
        driver.junctionYield:giveWayAgain(self.junction)
    end

    if driver.carPass.isActive or driver.recovery:getIsBacking() then
        self:reset()
        return
    end

    if not self:getIsStandoff(leg) or g_time < self.checkTime then
        return
    end
    self.checkTime = g_time + RoadStandoff.CHECK_INTERVAL

    local frontS = s + driver.profile.front
    local junction = driver.junctionYield:getEnteredJunction(driver.path, frontS)
    if junction == nil then
        return
    end

    -- as far as the stopping point, at least out of the other lane
    local wanted = frontS - junction.startS + RoadJunctionYield.STOP_MARGIN
    local free = driver.recovery:getFreeDistance(s, leg, wanted)
    if free < frontS - junction.commitS then
        return
    end

    self.junction = junction
    self.isBacking = true
    driver.recovery:startBacking(s, free)
    print(string.format("[LivingRoads] %s and a car of the game at %.0f %.0f wait for each other, backs up %.1f m",
        driver.vehicle:getName(), self.carX, self.carZ, free))
end
