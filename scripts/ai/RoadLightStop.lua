-- Stopping at the traffic lights of the map. At red the front stops short of the point where
-- the cars of the game stop. When a light changes close ahead it is settled once whether the
-- vehicle can still stop, beyond the point it drives on and clears the junction. Server only.
RoadLightStop = {}
local RoadLightStop_mt = Class(RoadLightStop)

-- looked for this far ahead of the front, besides the braking distance
RoadLightStop.CHECK_DISTANCE = 20
RoadLightStop.STOP_MARGIN = 1
-- a front that slid over the point by less than this still waits
RoadLightStop.OVERRUN = 3
-- whoever can stop with this braking does, m/s2: at amber and at red
RoadLightStop.AMBER_BRAKING = 2.5
RoadLightStop.RED_BRAKING = 3
-- a light that shows red for longer than this is broken
RoadLightStop.MAX_HOLD = 180000
-- cars standing within this way before a light wait for it, and need a moment to get going
RoadLightStop.QUEUE_RANGE = 60
RoadLightStop.QUEUE_TIME = 8000
-- at a crossing or barrier that stays closed for longer the waiting counts as being stuck
RoadLightStop.MAX_WAIT = 600000


function RoadLightStop.new(driver)
    local self = setmetatable({}, RoadLightStop_mt)

    self.driver = driver
    self.stop = nil
    self.isHeld = nil
    self.holdTime = nil
    self.isQueueing = false
    -- ms with a closed light close ahead, standing there is nothing to worry about
    self.closedTime = 0

    return self
end


function RoadLightStop:getNextStop(path, frontS)
    for _, stop in ipairs(RoadTrafficLights.getPathStops(path)) do
        local overrun = stop == self.stop and self.isHeld and RoadLightStop.OVERRUN or 0
        if frontS < stop.s + overrun then
            return stop
        end
    end

    return nil
end


function RoadLightStop:release()
    if self.holdTime ~= nil and LivingRoads.debug then
        LivingRoads.logDebug("%s drives on after %.1f s at the traffic light", self.driver.vehicle:getName(), (g_time - self.holdTime) / 1000)
    end
    self.isHeld = nil
    self.holdTime = nil
end


-- waiting at a railway crossing or a barrier since holdTime counts like a red light
function RoadLightStop:addWait(dt, holdTime)
    self.isQueueing = true
    if g_time - holdTime < RoadLightStop.MAX_WAIT then
        self.closedTime = self.closedTime + dt
    end
end


-- Returns the path position to stop at, or nil. lead is the distance from the path position to
-- the front, speed in m/s.
function RoadLightStop:update(dt, path, s, lead, speed, isForward)
    local frontS = s + lead
    local stop = isForward and self:getNextStop(path, frontS) or nil
    if stop ~= self.stop then
        self:release()
        self.stop = stop
    end
    self.isQueueing = false
    if stop == nil then
        return nil
    end

    local room = stop.s - frontS
    local movement = stop.point.movement
    local isClosed = RoadTrafficLights.getIsClosed(stop.point)
    if room < RoadLightStop.QUEUE_RANGE then
        self.isQueueing = isClosed or movement.changeTime ~= nil and g_time - movement.changeTime < RoadLightStop.QUEUE_TIME
        if isClosed then
            self.closedTime = self.closedTime + dt
        end
    end
    if not isClosed then
        self:release()
        return nil
    end

    -- a light close behind a railway track is waited for before the crossing
    local waitS = self.driver.crossingStop:getWaitS(path, stop.s - RoadLightStop.STOP_MARGIN, frontS, speed)
    if self.isHeld == nil then
        local waitRoom = waitS + RoadLightStop.STOP_MARGIN - frontS
        if waitRoom > speed * speed / (2 * RoadDriver.DECELERATION) + RoadLightStop.CHECK_DISTANCE then
            return nil
        end
        local braking = movement.state == RoadTrafficLights.AMBER and RoadLightStop.AMBER_BRAKING or RoadLightStop.RED_BRAKING
        self.isHeld = speed * speed / (2 * braking) <= room
        if self.isHeld then
            self.holdTime = g_time
            if LivingRoads.debug then
                LivingRoads.logDebug("%s stops at the traffic light at %.0f %.0f, %.0f m ahead", self.driver.vehicle:getName(),
                    stop.point.x, stop.point.z, room)
            end
        end
    elseif self.isHeld and g_time - self.holdTime > RoadLightStop.MAX_HOLD then
        self:release()
        self.isHeld = false
    end

    if not self.isHeld or waitS == math.huge then
        return nil
    end

    return waitS - lead
end
