-- Getting past a car of the game that stands with one side in our way: on a road whose lanes
-- lie close together, or waiting for somebody at a junction. The way past is measured with the
-- boxes of the obstacle scanner. If moving over to the own side is enough, the vehicle creeps by
-- with less room to the side than usual. A car in front of us in our own lane is waited for,
-- it is not overtaken.
RoadCarPass = {}
local RoadCarPass_mt = Class(RoadCarPass)

RoadCarPass.WAIT_TIME = 3000
RoadCarPass.CHECK_INTERVAL = 1000
-- how far ahead of the front the way is measured, in steps of this length
RoadCarPass.RANGE = 28
RoadCarPass.STEP = 2
RoadCarPass.SHIFT_STEP = 0.2
-- room left to the car when the way is planned, and the least while driving past
RoadCarPass.CLEARANCE = 0.25
RoadCarPass.SIDE_MARGIN = 0.1
-- in a bend the front swings out and a trailer cuts in, no more than this is added for it
RoadCarPass.SWING_MAX = 0.6
RoadCarPass.MAX_SHIFT = 2.6
-- a car that points the same way has to leave most of the lane free
RoadCarPass.MAX_SHIFT_SAME_WAY = 1
RoadCarPass.SPEED = 5
RoadCarPass.STANDING_DISTANCE = 0.5
-- held up again for this long the vehicle goes back to waiting
RoadCarPass.HELD_TIME = 8000
RoadCarPass.RETRY_TIME = 15000
-- backs up this much further with every try
RoadCarPass.RUN_UP_STEP = 2


function RoadCarPass.new(driver)
    local self = setmetatable({}, RoadCarPass_mt)

    self.driver = driver
    self.checkTime = 0
    self.offset = 0
    self.tries = 0
    self.isActive = false

    return self
end


function RoadCarPass:stop()
    self.isActive = false
    self.offset = 0
    self.tries = 0
    self.endS = nil
    self.since = nil
    self.heldSince = nil
    self.driver.scanner.sideMargin = nil
end


-- the same car has been standing in the way for a while
function RoadCarPass:getIsCarStanding(leg)
    local driver = self.driver
    local scanner = driver.scanner
    -- a car before a red light waits for the light
    if not leg.isForward or not driver.isWaiting or scanner.hitKind ~= RoadObstacleScanner.HIT_TRAFFIC or driver.lightStop.isQueueing then
        self.since = nil
        return false
    end
    if self.since == nil or MathUtil.vector2Length(scanner.hitX - self.carX, scanner.hitZ - self.carZ) > RoadCarPass.STANDING_DISTANCE then
        self.since = g_time
        self.carX, self.carZ = scanner.hitX, scanner.hitZ
    end

    return g_time - self.since > RoadCarPass.WAIT_TIME
end


function RoadCarPass:getMaxShift(index)
    local node = self.driver.scanner.hitNode
    if node == nil or not entityExists(node) then
        return RoadCarPass.MAX_SHIFT_SAME_WAY
    end
    local carX, _, carZ = localDirectionToWorld(node, 0, 0, 1)
    local dirX, dirZ = RoadNetwork.getPathHeading(self.driver.path, index)

    return carX * dirX + carZ * dirZ < 0 and RoadCarPass.MAX_SHIFT or RoadCarPass.MAX_SHIFT_SAME_WAY
end


-- the length that sticks out of the line in a bend: up to the front, or to the axle of a trailer
-- about halfway back
local function getSwingLength(profile)
    if profile.hasTrailer then
        return math.max(profile.front, (profile.length - profile.front) * 0.5)
    end

    return profile.front
end


-- how far to the own side the whole way past is free, and where the last car ends on the path;
-- nil where that is further than allowed
function RoadCarPass:measure(frontS, index, maxShift)
    local driver = self.driver
    local path, profile, scanner = driver.path, driver.profile, driver.scanner
    local halfLength = RoadCarPass.STEP * 0.5
    local swingLength = getSwingLength(profile)
    local shift, lastS = 0, nil

    for k = 1, math.ceil(RoadCarPass.RANGE / RoadCarPass.STEP) do
        local s = frontS + (k - 0.5) * RoadCarPass.STEP
        if s > path.length then
            break
        end
        local x, y, z, dirX, dirZ, pointIndex = RoadNetwork.getPathPoint(path, s, index)
        local swing = math.min(RoadCarPass.SWING_MAX, swingLength * swingLength * 0.5 * math.abs(RoadNetwork.getPathCurvature(path, pointIndex)))
        local halfWidth = profile.width * 0.5 + RoadCarPass.CLEARANCE + swing
        if scanner:getIsBoxBlocked(x, y, z, dirX, dirZ, halfWidth, halfLength) then
            lastS = s + halfLength
            local boxX, boxZ = RoadSide.getShifted(x, z, dirX, dirZ, shift)
            while scanner:getIsBoxBlocked(boxX, y, boxZ, dirX, dirZ, halfWidth, halfLength) do
                shift = shift + RoadCarPass.SHIFT_STEP
                boxX, boxZ = RoadSide.getShifted(x, z, dirX, dirZ, shift)
                if shift > maxShift then
                    return nil
                end
            end
        elseif lastS ~= nil and s - lastS > profile.length then
            break
        end
    end

    return shift, lastS
end


-- metres to back up until the vehicle gets over to the side in time, 0 if it does from here,
-- nil where it does not fit at all
function RoadCarPass:getMissingWay(s, shift, lastS)
    local driver = self.driver
    local frontS = s + driver.profile.front
    local halfWidth = driver.profile.width * 0.5 + RoadCarPass.SIDE_MARGIN
    local offset = math.min(driver.encounter.offset, driver.deviation)
    local distance = driver.scanner:getFreeDistance(driver.path, frontS, lastS - frontS, offset, shift, halfWidth)
    if distance == math.huge then
        return 0
    end
    local missing = (shift - offset) / RoadObstacleScanner.SHIFT_SLOPE - distance
    if missing <= 0 then
        return nil
    end

    return missing
end


function RoadCarPass:plan(s, index)
    local driver = self.driver
    local profile = driver.profile
    local frontS = s + profile.front
    local shift, lastS = self:measure(frontS, index, self:getMaxShift(index))
    if shift == nil or lastS == nil then
        return false
    end
    local _, room = driver.encounter.yield:getRoom(frontS, lastS + profile.length)
    if shift > room then
        return false
    end

    local missing = self:getMissingWay(s, shift, lastS)
    if missing == nil then
        return false
    elseif missing > 0 then
        local wanted = math.max(missing, RoadYield.STATION_STEP) + self.tries * RoadCarPass.RUN_UP_STEP
        if driver.isWaiting and not profile.hasTrailer and driver.recovery:getFreeDistance(s, driver.path.legs[driver.legIndex], wanted) >= wanted then
            driver.recovery:startBacking(s, wanted)
            self.tries = self.tries + 1
        end
        return false
    end

    self.offset = math.max(self.offset, shift)
    self.endS = math.max(self.endS or 0, lastS - profile.front + profile.length)

    return true
end


function RoadCarPass:start(s)
    self.isActive = true
    self.driver.scanner.sideMargin = RoadCarPass.SIDE_MARGIN
    print(string.format("[LivingRoads] %s drives past a standing car of the game at %.0f %.0f, %.1f m to the %s for %.0f m",
        self.driver.vehicle:getName(), self.carX, self.carZ, self.offset, RoadSide.getName(), self.endS - s))
end


function RoadCarPass:updatePassing(s, index)
    local driver = self.driver
    if s > self.endS or driver.encounter.partner ~= nil then
        self:stop()
        return
    end
    if not driver.isWaiting then
        self.heldSince = nil
    elseif self.heldSince == nil then
        self.heldSince = g_time
    elseif g_time - self.heldSince > RoadCarPass.HELD_TIME then
        self:stop()
        self.checkTime = g_time + RoadCarPass.RETRY_TIME
        return
    end
    -- the next car may stand further out than the first one
    if g_time >= self.checkTime then
        self.checkTime = g_time + RoadCarPass.CHECK_INTERVAL
        self:plan(s, index)
    end
end


function RoadCarPass:update(s, index, leg)
    local driver = self.driver
    if driver.recovery:getIsBacking() then
        return
    end
    if self.isActive then
        self:updatePassing(s, index)
        return
    end

    if not self:getIsCarStanding(leg) or g_time < self.checkTime then
        return
    end
    self.checkTime = g_time + RoadCarPass.CHECK_INTERVAL
    local encounter = driver.encounter
    if encounter.partner == nil and encounter.role == nil and not encounter:getIsHolding() and self:plan(s, index) then
        self:start(s)
    end
end
