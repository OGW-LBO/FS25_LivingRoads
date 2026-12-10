-- Drives a vehicle along a path on the road network. The vehicle runs in the manual
-- driving mode of AIDrivable (no navigation agent): every frame the target point is moved
-- ahead along the path and AIDrivable steers towards it with AIVehicleUtil.driveToPoint.
AITaskFollowRoad = {}
local AITaskFollowRoad_mt = Class(AITaskFollowRoad, AITask)

AITaskFollowRoad.STATE_PREPARE = 1
AITaskFollowRoad.STATE_DRIVE = 2

AITaskFollowRoad.PREPARE_TIMEOUT = 10000
AITaskFollowRoad.LOOK_AHEAD_MIN = 5
AITaskFollowRoad.LOOK_AHEAD_MAX = 20
AITaskFollowRoad.LOOK_AHEAD_TIME = 1.0
AITaskFollowRoad.DECELERATION = 1.5
AITaskFollowRoad.STOP_GAP = 4
AITaskFollowRoad.SCAN_RANGE_MIN = 8
AITaskFollowRoad.SCAN_RANGE_MAX = 40
AITaskFollowRoad.FINISH_DISTANCE = 2
AITaskFollowRoad.SEARCH_WINDOW = 25
AITaskFollowRoad.STUCK_TIMEOUT = 60000
AITaskFollowRoad.MAX_DEVIATION = 15
AITaskFollowRoad.ON_PATH_DISTANCE = 3
AITaskFollowRoad.TRACE_INTERVAL = 1000
-- driveToPoint divides by the speed limit, so a full stop is requested with a speed
-- below its 1 km/h threshold instead of zero
AITaskFollowRoad.STOP_SPEED = 0.5


function AITaskFollowRoad.new(isServer, job, customMt)
    local self = AITask.new(isServer, job, customMt or AITaskFollowRoad_mt)

    self.vehicle = nil
    self.state = AITaskFollowRoad.STATE_PREPARE
    self.sideOffset = 0

    return self
end


function AITaskFollowRoad:reset()
    self.vehicle = nil
    self.path = nil
    self.profile = nil
    self.scanner = nil
    self.sideOffset = 0

    AITaskFollowRoad:superClass().reset(self)
end


function AITaskFollowRoad:setVehicle(vehicle)
    self.vehicle = vehicle
end


function AITaskFollowRoad:start()
    AITaskFollowRoad:superClass().start(self)

    if self.isServer then
        self.path = self.job.path
        self.profile = self.job.profile
        self.state = AITaskFollowRoad.STATE_PREPARE
        self.prepareTimer = 0
        self.result = nil

        if self.vehicle == nil or self.path == nil then
            print(string.format("[LivingRoads] Drive cancelled at start: vehicle %s, path %s", tostring(self.vehicle ~= nil), tostring(self.path ~= nil)))
            self.isFinished = true
            return
        end

        self.vehicle:prepareForAIDriving()
    end
end


function AITaskFollowRoad:stop(wasJobStopped)
    AITaskFollowRoad:superClass().stop(self, wasJobStopped)

    if self.isServer and self.vehicle ~= nil then
        self.vehicle:unsetAITarget()

        if self.state == AITaskFollowRoad.STATE_DRIVE then
            self:printStats(self.result or "stopped")
        else
            print("[LivingRoads] Drive ended before the vehicle was ready")
        end
    end
end


function AITaskFollowRoad:update(dt)
    if not self.isServer or self.isFinished then
        return
    end

    if self.state == AITaskFollowRoad.STATE_PREPARE then
        local isReady, blockingVehicle = self.vehicle:getIsAIReadyToDrive()

        if LivingRoads.debug and g_time > (self.nextTraceTime or 0) then
            self.nextTraceTime = g_time + AITaskFollowRoad.TRACE_INTERVAL
            print(string.format("[LivingRoads] trace preparing: ready %s, still preparing %s, blocked by %s, waited %.0f s",
                tostring(isReady), tostring(self.vehicle:getIsAIPreparingToDrive()),
                blockingVehicle ~= nil and blockingVehicle:getName() or "-", self.prepareTimer / 1000))
        end

        if isReady then
            self:startDriving()
        elseif not self.vehicle:getIsAIPreparingToDrive() then
            self.prepareTimer = self.prepareTimer + dt
            if self.prepareTimer > AITaskFollowRoad.PREPARE_TIMEOUT then
                self.vehicle:stopCurrentAIJob(AIMessageErrorCouldNotPrepare.new(blockingVehicle or self.vehicle))
            end
        end
    else
        self:updateDriving(dt)
    end
end


function AITaskFollowRoad:startDriving()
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

    local tx, ty, tz, dirX, dirZ = RoadNetwork.getPathPoint(path, self.pathS + AITaskFollowRoad.LOOK_AHEAD_MIN, self.pathIndex)
    vehicle:setAITarget(self, tx, ty, tz, dirX, 0, dirZ, AITaskFollowRoad.STOP_SPEED, true)

    self.state = AITaskFollowRoad.STATE_DRIVE
end


function AITaskFollowRoad:updateDriving(dt)
    local vehicle = self.vehicle
    local spec = vehicle.spec_aiDrivable
    local path = self.path

    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
    local index, s, deviation = RoadNetwork.projectOnPath(path, x, z, self.pathIndex, AITaskFollowRoad.SEARCH_WINDOW)
    self.pathIndex, self.pathS = index, s

    -- the start node may lie a bit away, deviation only counts once the vehicle has reached the path
    if not self.isOnPath and deviation < AITaskFollowRoad.ON_PATH_DISTANCE then
        self.isOnPath = true
    end

    if self.isOnPath then
        local stats = self.stats
        stats.deviationSum = stats.deviationSum + deviation
        stats.deviationSamples = stats.deviationSamples + 1
        if deviation > stats.deviationMax then
            stats.deviationMax, stats.deviationX, stats.deviationZ = deviation, x, z
        end

        if deviation > AITaskFollowRoad.MAX_DEVIATION then
            self.result = "left the road"
            vehicle:stopCurrentAIJob(AIMessageErrorBlockedByObject.new())
            return
        end
    end

    local remaining = path.length - s
    if remaining < AITaskFollowRoad.FINISH_DISTANCE then
        self:finish()
        return
    end

    local speed = vehicle:getLastSpeed() / 3.6
    local lookAhead = math.clamp(AITaskFollowRoad.LOOK_AHEAD_MIN + speed * AITaskFollowRoad.LOOK_AHEAD_TIME,
        AITaskFollowRoad.LOOK_AHEAD_MIN, AITaskFollowRoad.LOOK_AHEAD_MAX)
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

        if g_time > (self.nextTraceTime or 0) then
            self.nextTraceTime = g_time + AITaskFollowRoad.TRACE_INTERVAL
            print(string.format("[LivingRoads] trace pos %.1f %.1f, s %.0f/%.0f, point %d, off path %.2f m, %.1f km/h, limit %.1f km/h, look ahead %.1f m",
                x, z, s, path.length, index, deviation, speed * 3.6, spec.maxSpeed, lookAhead))
        end
    end

    if s > self.progressS + 1 then
        self.progressS, self.progressTime = s, g_time
    elseif not self.isWaiting and g_time - self.progressTime > AITaskFollowRoad.STUCK_TIMEOUT then
        self.result = "stuck"
        vehicle:stopCurrentAIJob(AIMessageErrorBlockedByObject.new())
    end
end


function AITaskFollowRoad:getAllowedSpeed(dt, s, index, remaining)
    local path = self.path
    local deceleration = AITaskFollowRoad.DECELERATION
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

    local scanRange = math.clamp(limit * limit / (2 * deceleration) + AITaskFollowRoad.STOP_GAP + RoadObstacleScanner.BOX_LENGTH,
        AITaskFollowRoad.SCAN_RANGE_MIN, AITaskFollowRoad.SCAN_RANGE_MAX)
    local obstacle = self.scanner:update(dt, path, s, scanRange)
    local isWaiting = false
    if obstacle < math.huge then
        local free = obstacle - AITaskFollowRoad.STOP_GAP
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
        return AITaskFollowRoad.STOP_SPEED
    end

    return speed
end


function AITaskFollowRoad:drawDebug(x, z, index, s, tx, ty, tz)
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


function AITaskFollowRoad:onTargetReached()
    if self.state == AITaskFollowRoad.STATE_DRIVE and self.path.length - self.pathS < AITaskFollowRoad.LOOK_AHEAD_MIN then
        self:finish()
    end
end


function AITaskFollowRoad:finish()
    self.result = "arrived"
    self.isFinished = true
end


function AITaskFollowRoad:printStats(result)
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
