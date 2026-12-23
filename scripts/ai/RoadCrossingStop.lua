-- Stopping before a railway crossing while a train comes or stands on it, and as long as there is
-- no room for the whole vehicle behind the track. Server only.
RoadCrossingStop = {}
local RoadCrossingStop_mt = Class(RoadCrossingStop)

-- looked for this far ahead of the front, besides the braking distance
RoadCrossingStop.CHECK_DISTANCE = 20
RoadCrossingStop.STOP_MARGIN = 2
-- a front that slid over the point by less than this still waits
RoadCrossingStop.OVERRUN = 1
-- whoever can stop with this braking does, m/s2
RoadCrossingStop.BRAKING = 3
RoadCrossingStop.ROOM_INTERVAL = 400
-- something that moved less than this between two looks stands
RoadCrossingStop.STANDING_DISTANCE = 0.3
-- the room behind the track begins here
RoadCrossingStop.TRACK_CLEARANCE = 5


function RoadCrossingStop.new(driver)
    local self = setmetatable({}, RoadCrossingStop_mt)

    self.driver = driver
    self:reset()

    return self
end


function RoadCrossingStop:reset()
    self.stop = nil
    self.isHeld = nil
    self.holdTime = nil
    self.isRoomTaken = false
    self.roomTime = 0
    self.roomNode = nil
    self.roomX, self.roomZ = nil, nil
end


function RoadCrossingStop:getNextStop(path, frontS)
    for _, stop in ipairs(RoadCrossings.getPathStops(path)) do
        local overrun = stop == self.stop and self.isHeld and RoadCrossingStop.OVERRUN or 0
        if frontS < stop.s + overrun then
            return stop
        end
    end

    return nil
end


function RoadCrossingStop:release()
    if self.holdTime ~= nil and LivingRoads.debug then
        LivingRoads.logDebug("%s drives on after %.1f s at the railway crossing", self.driver.vehicle:getName(), (g_time - self.holdTime) / 1000)
    end
    self.isHeld = nil
    self.holdTime = nil
end


-- something stands where the vehicle would have to go to get its rear off the track
function RoadCrossingStop:updateRoom(path, stop)
    if g_time < self.roomTime then
        return
    end
    self.roomTime = g_time + RoadCrossingStop.ROOM_INTERVAL

    local driver = self.driver
    local profile = driver.profile
    local node, x, z = driver.scanner:getStandingInWay(path, stop.trackS, RoadCrossingStop.TRACK_CLEARANCE + profile.length)
    self.isRoomTaken = node ~= nil and node == self.roomNode
        and MathUtil.vector2Length(x - self.roomX, z - self.roomZ) < RoadCrossingStop.STANDING_DISTANCE
    self.roomNode, self.roomX, self.roomZ = node, x, z
end


-- Returns the path position to stop at, or nil. lead is the distance from the path position to
-- the front, speed in m/s.
function RoadCrossingStop:update(dt, path, s, lead, speed, isForward)
    local frontS = s + lead
    local stop = isForward and self:getNextStop(path, frontS) or nil
    if stop ~= self.stop then
        self:release()
        self:reset()
        self.stop = stop
    end
    if stop == nil then
        return nil
    end

    local room = stop.s - frontS
    if self.isHeld == nil and room > speed * speed / (2 * RoadDriver.DECELERATION) + RoadCrossingStop.CHECK_DISTANCE then
        return nil
    end

    local isClosed = RoadCrossings.getIsClosed(stop.crossing)
    self:updateRoom(path, stop)
    if not isClosed and not self.isRoomTaken then
        self:release()
        return nil
    end

    if self.isHeld == nil then
        self.isHeld = speed * speed / (2 * RoadCrossingStop.BRAKING) <= room
        if self.isHeld then
            self.holdTime = g_time
            if LivingRoads.debug then
                LivingRoads.logDebug("%s stops at the railway crossing at %.0f %.0f, %.0f m ahead, %s", self.driver.vehicle:getName(),
                    stop.crossing.x, stop.crossing.z, room, isClosed and "train" or "no room behind it")
            end
        end
    end
    if not self.isHeld then
        return nil
    end
    if isClosed then
        self.driver.lightStop:addWait(dt, self.holdTime)
    end

    return stop.s - lead - RoadCrossingStop.STOP_MARGIN
end
