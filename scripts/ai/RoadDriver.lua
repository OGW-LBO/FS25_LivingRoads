-- Drives a vehicle along a path on the road network without a helper job, so there is no
-- helper, no wage, no fuel purchase and no notification. The vehicle runs in the manual
-- driving mode of AIDrivable: every frame the target point is moved ahead along the path
-- and AIDrivable steers towards it with AIVehicleUtil.driveToPoint.
RoadDriver = {}
local RoadDriver_mt = Class(RoadDriver)

RoadDriver.STATE_WAIT_EXIT = 1
RoadDriver.STATE_DRIVE = 2
RoadDriver.STATE_STOPPING = 3
RoadDriver.STATE_FINISHED = 4

RoadDriver.LOOK_AHEAD_MIN = 5
RoadDriver.LOOK_AHEAD_MAX = 20
RoadDriver.LOOK_AHEAD_TIME = 1.0
RoadDriver.DECELERATION = 1.5
RoadDriver.STOP_GAP = 4
RoadDriver.SCAN_RANGE_MIN = 8
RoadDriver.SCAN_RANGE_MAX = 40
RoadDriver.FINISH_DISTANCE = 2
RoadDriver.SEARCH_WINDOW = 25
RoadDriver.STUCK_TIMEOUT = 60000
RoadDriver.STOPPING_TIMEOUT = 8000
RoadDriver.STANDSTILL_SPEED = 0.5
RoadDriver.MAX_DEVIATION = 15
RoadDriver.ON_PATH_DISTANCE = 3
RoadDriver.TRACE_INTERVAL = 1000
-- driveToPoint divides by the speed limit, so a full stop is requested with a speed
-- below its 1 km/h threshold instead of zero
RoadDriver.STOP_SPEED = 0.5


function RoadDriver.new(vehicle, path, profile)
    local self = setmetatable({}, RoadDriver_mt)

    self.vehicle = vehicle
    self.path = path
    self.profile = profile
    self.state = RoadDriver.STATE_WAIT_EXIT
    self.sideOffset = 0
    self.nextTraceTime = 0

    return self
end


function RoadDriver:getIsFinished()
    return self.state == RoadDriver.STATE_FINISHED
end


function RoadDriver:update(dt)
    local vehicle = self.vehicle
    if vehicle.isDeleted or vehicle.isDeleting then
        self.state = RoadDriver.STATE_FINISHED
        return
    end

    local isControlled = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()

    if self.state == RoadDriver.STATE_WAIT_EXIT then
        if not isControlled then
            self:startDriving()
        end
        return
    end

    -- a player who gets in takes over at once
    if isControlled then
        self:release("taken over")
        return
    end

    vehicle:raiseActive()
    self:keepVehicleRunning()

    if self.state == RoadDriver.STATE_DRIVE then
        self:updateDriving(dt)
    elseif self.state == RoadDriver.STATE_STOPPING then
        self:updateStopping(dt)
    end
end


function RoadDriver:keepVehicleRunning()
    local vehicle = self.vehicle

    if vehicle.getIsMotorStarted ~= nil and not vehicle:getIsMotorStarted() and vehicle:getCanMotorRun() then
        vehicle:startMotor()
    end

    -- the motor stops by itself when no player is near and no helper is active
    local motorSpec = vehicle.spec_motorized
    if motorSpec ~= nil and motorSpec.motorStopTimerDuration ~= nil then
        motorSpec.motorStopTimer = motorSpec.motorStopTimerDuration
    end

    -- waiting is handled here, AIDrivable would otherwise report the vehicle as blocked after 5 s
    vehicle.spec_aiDrivable.stuckTime = 0
end


function RoadDriver:startDriving()
    local vehicle = self.vehicle
    local path = self.path
    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())

    self.pathIndex, self.pathS = RoadNetwork.projectOnPath(path, x, z, 1, path.numPoints)
    self.scanner = RoadObstacleScanner.new(vehicle, self.profile)
    self.isWaiting = false
    self.isOnPath = false
    self.progressS = self.pathS
    self.progressTime = g_time

    self.stats = {
        startTime = g_time,
        startS = self.pathS,
        deviationSum = 0,
        deviationSamples = 0,
        deviationMax = 0,
        deviationX = x,
        deviationZ = z,
        obstacleStops = 0
    }

    -- without a player or helper the vehicle counts as inactive and the wheel physics
    -- (steering, brakes) is no longer updated on the server
    self.previousForceIsActive = vehicle.forceIsActive
    vehicle.forceIsActive = true

    local motor = vehicle.getMotor ~= nil and vehicle:getMotor() or nil
    if motor ~= nil then
        self.previousGearShiftMode = motor.gearShiftMode
        motor:setGearShiftMode(VehicleMotor.SHIFT_MODE_AUTOMATIC)
    end

    local drivableSpec = vehicle.spec_drivable
    if drivableSpec ~= nil then
        self.previousCruiseSpeed = drivableSpec.cruiseControl.speed
    end
    -- driveToPoint never exceeds the cruise control speed
    vehicle:setCruiseControlMaxSpeed(self.profile.maxSpeed, nil)
    vehicle.spec_aiDrivable.cruiseControlLimit = math.huge

    local tx, ty, tz, dirX, dirZ = RoadNetwork.getPathPoint(path, self.pathS + RoadDriver.LOOK_AHEAD_MIN, self.pathIndex)
    vehicle:setAITarget(self, tx, ty, tz, dirX, 0, dirZ, RoadDriver.STOP_SPEED, true)

    self.state = RoadDriver.STATE_DRIVE
end


function RoadDriver:updateDriving(dt)
    local vehicle = self.vehicle
    local spec = vehicle.spec_aiDrivable
    local path = self.path

    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
    local index, s, deviation = RoadNetwork.projectOnPath(path, x, z, self.pathIndex, RoadDriver.SEARCH_WINDOW)
    self.pathIndex, self.pathS = index, s

    -- the start node may lie a bit away, deviation only counts once the vehicle has reached the path
    if not self.isOnPath and deviation < RoadDriver.ON_PATH_DISTANCE then
        self.isOnPath = true
    end

    if self.isOnPath then
        local stats = self.stats
        stats.deviationSum = stats.deviationSum + deviation
        stats.deviationSamples = stats.deviationSamples + 1
        if deviation > stats.deviationMax then
            stats.deviationMax, stats.deviationX, stats.deviationZ = deviation, x, z
        end

        if deviation > RoadDriver.MAX_DEVIATION then
            self:stop("left the road")
            return
        end
    end

    local remaining = path.length - s
    if remaining < RoadDriver.FINISH_DISTANCE then
        self:stop("arrived")
        return
    end

    local speed = vehicle:getLastSpeed() / 3.6
    local lookAhead = math.clamp(RoadDriver.LOOK_AHEAD_MIN + speed * RoadDriver.LOOK_AHEAD_TIME,
        RoadDriver.LOOK_AHEAD_MIN, RoadDriver.LOOK_AHEAD_MAX)
    local tx, ty, tz, dirX, dirZ = RoadNetwork.getPathPoint(path, math.min(s + lookAhead, path.length), index)

    if self.sideOffset ~= 0 then
        tx = tx - dirZ * self.sideOffset
        tz = tz + dirX * self.sideOffset
    end

    spec.targetX, spec.targetY, spec.targetZ = tx, ty, tz
    spec.targetDirX, spec.targetDirZ = dirX, dirZ
    spec.maxSpeed = self:getAllowedSpeed(dt, s, index, remaining)

    if LivingRoads.debug then
        self:drawDebug(x, z, index, s, tx, ty, tz)

        if g_time > self.nextTraceTime then
            self.nextTraceTime = g_time + RoadDriver.TRACE_INTERVAL
            print(string.format("[LivingRoads] trace pos %.1f %.1f, s %.0f/%.0f, point %d, off path %.2f m, %.1f km/h, limit %.1f km/h, look ahead %.1f m",
                x, z, s, path.length, index, deviation, speed * 3.6, spec.maxSpeed, lookAhead))
        end
    end

    if s > self.progressS + 1 then
        self.progressS, self.progressTime = s, g_time
    elseif not self.isWaiting and g_time - self.progressTime > RoadDriver.STUCK_TIMEOUT then
        self:stop("stuck")
    end
end


function RoadDriver:getAllowedSpeed(dt, s, index, remaining)
    local path = self.path
    local deceleration = RoadDriver.DECELERATION
    local limit = self.profile:getMaxSpeed(self.vehicle) / 3.6

    -- slow down early enough for every curve within braking distance
    local range = limit * limit / (2 * deceleration) + 10
    for i = index, path.numPoints do
        local distance = path.s[i] - s
        if distance > range then
            break
        end
        limit = math.min(limit, math.sqrt(path.speed[i] * path.speed[i] + 2 * deceleration * math.max(0, distance)))
    end

    limit = math.min(limit, math.sqrt(2 * deceleration * remaining) + 0.5)

    local scanRange = math.clamp(limit * limit / (2 * deceleration) + RoadDriver.STOP_GAP + RoadObstacleScanner.BOX_LENGTH,
        RoadDriver.SCAN_RANGE_MIN, RoadDriver.SCAN_RANGE_MAX)
    local obstacle = self.scanner:update(dt, path, s, scanRange)
    local isWaiting = false
    if obstacle < math.huge then
        local free = obstacle - RoadDriver.STOP_GAP
        if free <= 0 then
            limit = 0
            isWaiting = true
        else
            limit = math.min(limit, math.sqrt(2 * deceleration * free))
        end
    end

    if isWaiting and not self.isWaiting then
        self.stats.obstacleStops = self.stats.obstacleStops + 1
    end
    if self.isWaiting and not isWaiting then
        self.progressTime = g_time
    end
    self.isWaiting = isWaiting

    local speed = limit * 3.6
    if speed < 1.5 then
        return RoadDriver.STOP_SPEED
    end

    return speed
end


-- brake to a standstill on the path before the vehicle is handed back
function RoadDriver:stop(result)
    if self.state == RoadDriver.STATE_WAIT_EXIT then
        self.result = result
        self.state = RoadDriver.STATE_FINISHED
        print(string.format("[LivingRoads] Drive %s before it started", result))
        return
    end
    if self.state ~= RoadDriver.STATE_DRIVE then
        return
    end

    self.result = result
    self.stopTime = g_time
    self.vehicle.spec_aiDrivable.maxSpeed = RoadDriver.STOP_SPEED
    self.state = RoadDriver.STATE_STOPPING
end


function RoadDriver:updateStopping(dt)
    local vehicle = self.vehicle
    vehicle.spec_aiDrivable.maxSpeed = RoadDriver.STOP_SPEED

    if vehicle:getLastSpeed() < RoadDriver.STANDSTILL_SPEED or g_time - self.stopTime > RoadDriver.STOPPING_TIMEOUT then
        self:release(self.result)
    end
end


function RoadDriver:release(result)
    local vehicle = self.vehicle

    vehicle:unsetAITarget()
    vehicle.forceIsActive = self.previousForceIsActive == true
    if self.previousGearShiftMode ~= nil then
        vehicle:getMotor():setGearShiftMode(self.previousGearShiftMode)
    end
    if self.previousCruiseSpeed ~= nil then
        vehicle:setCruiseControlMaxSpeed(self.previousCruiseSpeed, nil)
    end

    self:printStats(result)
    self.state = RoadDriver.STATE_FINISHED
end


function RoadDriver:onTargetReached()
    if self.state == RoadDriver.STATE_DRIVE and self.path.length - self.pathS < RoadDriver.LOOK_AHEAD_MIN then
        self:stop("arrived")
    end
end


function RoadDriver:drawDebug(x, z, index, s, tx, ty, tz)
    local path = self.path

    for i = math.max(1, index - 10), math.min(path.numPoints - 1, index + 60) do
        local y1 = math.max(path.y[i], getTerrainHeightAtWorldPos(g_terrainNode, path.x[i], 0, path.z[i])) + 0.3
        local y2 = math.max(path.y[i + 1], getTerrainHeightAtWorldPos(g_terrainNode, path.x[i + 1], 0, path.z[i + 1])) + 0.3
        drawDebugLine(path.x[i], y1, path.z[i], 0, 1, 0, path.x[i + 1], y2, path.z[i + 1], 0, 1, 0, true)
    end

    local px, py, pz = RoadNetwork.getPathPoint(path, s, index)
    local vy = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    drawDebugLine(x, vy + 0.5, z, 1, 0, 0, px, math.max(py, vy) + 0.5, pz, 1, 0, 0, true)
    drawDebugLine(tx, ty, tz, 0, 0, 1, tx, ty + 3, tz, 0, 0, 1, true)
end


function RoadDriver:printStats(result)
    local stats = self.stats
    if stats == nil then
        return
    end

    local distance = math.max(0, self.pathS - stats.startS)
    local seconds = math.max(0.001, (g_time - stats.startTime) / 1000)
    print(string.format("[LivingRoads] Drive %s after %.0f of %.0f m in %.0f s (%.1f km/h), off path avg %.2f m, max %.2f m at %.0f %.0f, %d obstacle stops",
        result, distance, self.path.length, seconds, distance / seconds * 3.6,
        stats.deviationSum / math.max(1, stats.deviationSamples), stats.deviationMax, stats.deviationX, stats.deviationZ,
        stats.obstacleStops))
end
