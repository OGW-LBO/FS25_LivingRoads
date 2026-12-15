-- A car of the game that has stopped in front of us inside a junction waits for us, and we
-- wait for the car. The combination backs out of the other lane again, lets the car go and
-- then gives way like before. A car that noses out of a road joining ours, right at our front,
-- waits as well: backed up once out of its way, we wait until it has gone. Only without a
-- trailer, and only where the way behind is free.
-- Signing off from the game traffic does not help, the car stops for the vehicle as well.
RoadStandoff = {}
local RoadStandoff_mt = Class(RoadStandoff)

RoadStandoff.WAIT_TIME = 6000
RoadStandoff.CHECK_INTERVAL = 1000
-- a car that moved further than this is getting on
RoadStandoff.STANDING_DISTANCE = 0.5
-- outside a junction of our own: this far back the front is out of the way of the car
RoadStandoff.CLEAR_DISTANCE = 8
-- a car ahead pointing about our way waits for something else
RoadStandoff.SAME_WAY_DOT = 0.7


function RoadStandoff.new(driver)
    local self = setmetatable({}, RoadStandoff_mt)

    self.driver = driver
    self.checkTime = 0
    self.isBacking = false
    self.junction = nil
    self.clearedX, self.clearedZ = nil, nil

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
        if self.junction ~= nil then
            driver.junctionYield:giveWayAgain(self.junction)
        end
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
        self:backOutOfWay(s, leg)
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


-- the car stands right at the front, else we stopped for it as for any other; once for each car
function RoadStandoff:backOutOfWay(s, leg)
    local driver = self.driver
    local scanner = driver.scanner
    if scanner.distance == nil or scanner.distance >= RoadObstacleScanner.BOX_LENGTH or driver.lightStop.isQueueing
        or self:getIsCarSameWay() then
        return
    end
    if self.clearedX ~= nil and MathUtil.vector2Length(self.carX - self.clearedX, self.carZ - self.clearedZ) < RoadStandoff.STANDING_DISTANCE then
        return
    end
    local free = driver.recovery:getFreeDistance(s, leg, RoadStandoff.CLEAR_DISTANCE)
    if free < RoadRecovery.MIN_DISTANCE then
        return
    end

    self.junction = nil
    self.clearedX, self.clearedZ = self.carX, self.carZ
    self.isBacking = true
    driver.recovery:startBacking(s, free)
    print(string.format("[LivingRoads] %s and a car of the game at %.0f %.0f beside the road wait for each other, backs up %.1f m",
        driver.vehicle:getName(), self.carX, self.carZ, free))
end


function RoadStandoff:getIsCarSameWay()
    local driver = self.driver
    local node = driver.scanner.hitNode
    if node == nil or not entityExists(node) then
        return false
    end
    local carX, _, carZ = localDirectionToWorld(node, 0, 0, 1)
    local dirX, dirZ = RoadNetwork.getPathHeading(driver.path, driver.pathIndex)

    return carX * dirX + carZ * dirZ > RoadStandoff.SAME_WAY_DOT
end
