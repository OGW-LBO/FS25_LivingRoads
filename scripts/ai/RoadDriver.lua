-- Drives a vehicle along a path on the road network without a helper job, so there is no
-- helper, no wage, no fuel purchase and no notification. Every frame a point ahead on the
-- path is handed to AIVehicleUtil.driveToPoint, forwards or in reverse depending on the
-- leg of the path. Legs end at the turning points of a manoeuvre.
RoadDriver = {}
local RoadDriver_mt = Class(RoadDriver)

RoadDriver.STATE_WAIT_EXIT = 1
RoadDriver.STATE_DRIVE = 2
RoadDriver.STATE_STOPPING = 3
RoadDriver.STATE_FINISHED = 4

RoadDriver.DECELERATION = 1.5
RoadDriver.STOP_GAP = 4
RoadDriver.SCAN_RANGE_MIN = 8
RoadDriver.SCAN_RANGE_MAX = 40
RoadDriver.FINISH_DISTANCE = 2
RoadDriver.LEG_END_DISTANCE = 0.6
RoadDriver.LEG_END_TIMEOUT = 4000
RoadDriver.LEG_END_NEAR = 4
RoadDriver.SEARCH_WINDOW = 25
RoadDriver.STUCK_TIMEOUT = 60000
RoadDriver.STOPPING_TIMEOUT = 8000
RoadDriver.STANDSTILL_SPEED = 0.5
RoadDriver.PARK_TIME = 500
RoadDriver.LEG_END_MARGIN = 0.3
-- further off the line than this, beside the shift for oncoming traffic, is off the road
RoadDriver.MAX_DEVIATION = 6
RoadDriver.ON_PATH_DISTANCE = 3
RoadDriver.TRACE_INTERVAL = 1000
-- only a vehicle this far beside its path or backing up is traced
RoadDriver.TRACE_MIN_DEVIATION = 0.3
-- driveToPoint divides by the speed limit, so a full stop is requested with a speed
-- below its 1 km/h threshold instead of zero
RoadDriver.STOP_SPEED = 0.5


function RoadDriver.new(vehicle, path, profile)
    local self = setmetatable({}, RoadDriver_mt)

    self.vehicle = vehicle
    self.path = path
    self.profile = profile
    self.state = RoadDriver.STATE_WAIT_EXIT
    self.nextTraceTime = 0
    self.startHeldSince = nil

    return self
end


function RoadDriver:getIsFinished()
    return self.state == RoadDriver.STATE_FINISHED
end


function RoadDriver:update(dt)
    local vehicle = self.vehicle
    if vehicle.isDeleted or vehicle.isDeleting then
        if self.gameTraffic ~= nil then
            self.gameTraffic:delete(vehicle.isDeleted)
        end
        self.state = RoadDriver.STATE_FINISHED
        return
    end

    local isControlled = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()

    if self.state == RoadDriver.STATE_WAIT_EXIT then
        local partner = self.startWith
        local isPartnerHeld = partner ~= nil and not partner.isDeleted and partner:getIsControlled()
        if not isControlled and not isPartnerHeld and not self:getIsStartHeld() then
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

    -- the game stops the motor of a vehicle nobody sits in: a while after the last player is
    -- gone, with the automatic motor start at once. Started again every time it only stutters.
    local motorSpec = vehicle.spec_motorized
    if motorSpec ~= nil and motorSpec.motorStopTimerDuration ~= nil then
        motorSpec.motorStopTimer = motorSpec.motorStopTimerDuration
    end
    if motorSpec ~= nil and motorSpec.motorNotRequiredTimer ~= nil then
        motorSpec.motorNotRequiredTimer = 0
    end
end


function RoadDriver:getMovingDirection(leg)
    local dirX, _, dirZ = localDirectionToWorld(self.vehicle:getAIRootNode(), 0, 0, 1)
    if not leg.isForward then
        dirX, dirZ = -dirX, -dirZ
    end

    return dirX, dirZ
end


function RoadDriver:startDriving()
    local vehicle = self.vehicle
    local path = self.path
    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())

    self.legIndex = 1
    local leg = path.legs[1]
    local headingX, headingZ = self:getMovingDirection(leg)
    self.pathIndex, self.pathS = RoadNetwork.projectOnPath(path, x, z, path.startIndex or 1, RoadDriver.SEARCH_WINDOW, leg.first, leg.last, headingX, headingZ)
    self.scanner = RoadObstacleScanner.new(vehicle, self.profile)
    self.lightStop = RoadLightStop.new(self)
    self.crossingStop = RoadCrossingStop.new(self)
    self.barrierStop = RoadBarrierStop.new(self)
    self.junctionYield = RoadJunctionYield.new(vehicle, self.profile, self.crossingStop)
    self.lights = RoadLights.new(vehicle)
    self.encounter = RoadEncounter.new(self)
    self.recovery = RoadRecovery.new(self)
    self.standoff = RoadStandoff.new(self)
    self.deadlock = RoadDeadlock.new(self)
    self.carPass = RoadCarPass.new(self)
    self.noEncounter = {offset = 0}
    self.isWaiting = false
    self.isOnPath = false
    self.progressS = self.pathS
    self.progressTime = g_time
    self.legEndTime = nil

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
        -- with manual direction change a negative acceleration only brakes, helpers are
        -- exempt from it but this drive is no helper job
        self.previousGearShiftMode = motor.gearShiftMode
        self.previousDirectionChangeMode = motor.directionChangeMode
        motor:setGearShiftMode(VehicleMotor.SHIFT_MODE_AUTOMATIC)
        motor:setDirectionChangeMode(VehicleMotor.DIRECTION_CHANGE_MODE_AUTOMATIC)
    end

    local drivableSpec = vehicle.spec_drivable
    if drivableSpec ~= nil then
        self.previousCruiseSpeed = drivableSpec.cruiseControl.speed
    end
    -- driveToPoint never exceeds the cruise control speed
    vehicle:setCruiseControlMaxSpeed(self.profile.maxSpeed, nil)
    self.gameTraffic = RoadGameTraffic.new(vehicle)
    self.gameTraffic:signUp()

    self.state = RoadDriver.STATE_DRIVE
end


function RoadDriver:updateDriving(dt)
    local vehicle = self.vehicle
    self.lights:update(dt)
    local path = self.path
    local leg = path.legs[self.legIndex]
    local isLastLeg = self.legIndex == #path.legs

    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
    local headingX, headingZ = self:getMovingDirection(leg)
    local index, s, deviation = RoadNetwork.projectOnPath(path, x, z, self.pathIndex, RoadDriver.SEARCH_WINDOW, leg.first, leg.last, headingX, headingZ)
    self.pathIndex, self.pathS, self.deviation = index, s, deviation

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

        -- measured from where the vehicle was sent to when it makes way
        local offset = self.encounter ~= nil and math.abs(self.encounter.offset or 0) or 0
        if deviation - offset > RoadDriver.MAX_DEVIATION then
            self:stop("left the road")
            return
        end
    end

    local speed = vehicle:getLastSpeed() / 3.6

    -- oncoming traffic moves the line to the own side, only while driving forwards
    local pass = self.noEncounter
    if leg.isForward then
        pass = self.encounter:update(dt, path, s, index, speed)
    else
        self.encounter.offset = 0
    end
    if self.encounter:getIsHolding() then
        self.progressTime = g_time
    end
    self.carPass:update(s, index, leg)
    self.standoff:update(s, leg)
    self.deadlock:update(s, leg, speed)
    if self.recovery:update(dt, s, leg, speed) then
        self.gameTraffic:update(path, s, index, self.profile.front, 0, true)
        self.gameTraffic:askForWay(nil)
        return
    end
    if pass.backS ~= nil then
        self.encounter.yield:updateBackOff(dt, s, pass.backS, pass.offset)
        return
    end
    local remaining = path.s[leg.last] - s
    if not isLastLeg then
        remaining = RoadSteering.getRemaining(path, leg, s, x, z)
    end

    if isLastLeg then
        if remaining < RoadDriver.FINISH_DISTANCE then
            self:stop("arrived")
            return
        end
    elseif self:getIsLegEndReached(remaining, speed) then
        self:startNextLeg()
        return
    end

    local tx, ty, tz, lookAhead = RoadSteering.getTarget(self, s, index, leg, speed, pass.offset)
    local maxSpeed = self:getAllowedSpeed(dt, s, index, remaining, leg, pass)
    RoadSteering.driveTo(self, dt, tx, ty, tz, leg.isForward, maxSpeed)

    if LivingRoads.debug then
        self:drawDebug(x, z, index, s, tx, ty, tz, leg)

        if g_time > self.nextTraceTime and (deviation >= RoadDriver.TRACE_MIN_DEVIATION or not leg.isForward) then
            self.nextTraceTime = g_time + RoadDriver.TRACE_INTERVAL
            LivingRoads.logDebug("Trace pos %.1f %.1f, s %.0f/%.0f, leg %d/%d %s, off path %.2f m, %.1f km/h, limit %.1f km/h, look ahead %.1f m",
                x, z, s, path.length, self.legIndex, #path.legs, leg.isForward and "forward" or "reverse",
                deviation, speed * 3.6, maxSpeed, lookAhead)
        end
    end

    if s > self.progressS + 1 then
        self.progressS, self.progressTime = s, g_time
    elseif not self.isWaiting and g_time - self.progressTime > RoadDriver.STUCK_TIMEOUT then
        self:stop("stuck")
    end
end


-- a leg ends once the vehicle stands at its end, or has been crawling there for a while
function RoadDriver:getIsLegEndReached(remaining, speed)
    if remaining > RoadDriver.LEG_END_DISTANCE * 3 then
        self.legEndTime = nil
        return false
    end

    self.legEndTime = self.legEndTime or g_time
    if remaining < RoadDriver.LEG_END_DISTANCE and speed * 3.6 < RoadDriver.STANDSTILL_SPEED then
        return true
    end

    return g_time - self.legEndTime > RoadDriver.LEG_END_TIMEOUT
end


function RoadDriver:startNextLeg()
    self.legIndex = self.legIndex + 1
    self.legEndTime = nil
    self.pathIndex = self.path.legs[self.legIndex].first
    self.progressTime = g_time

    if LivingRoads.debug then
        local leg = self.path.legs[self.legIndex]
        LivingRoads.logDebug("Leg %d/%d %s from s %.0f", self.legIndex, #self.path.legs,
            leg.isForward and "forward" or "reverse", self.path.s[leg.first])
    end
end


function RoadDriver:getAllowedSpeed(dt, s, index, remaining, leg, pass)
    local path = self.path
    local deceleration = RoadDriver.DECELERATION
    local limit = self.profile:getMaxSpeed(self.vehicle) / 3.6
    if pass.speed ~= nil then
        limit = math.min(limit, pass.speed / 3.6)
    end
    if pass.stopS ~= nil then
        limit = math.min(limit, math.sqrt(2 * deceleration * math.max(0, pass.stopS - s)))
    end
    if not leg.isForward then
        limit = math.min(limit, RoadNetwork.REVERSE_SPEED / 3.6)
    end

    -- slow down early enough for every curve within braking distance
    local range = limit * limit / (2 * deceleration) + 10
    for i = index, leg.last do
        local distance = path.s[i] - s
        if distance > range then
            break
        end
        limit = math.min(limit, math.sqrt(path.speed[i] * path.speed[i] + 2 * deceleration * math.max(0, distance)))
    end
    -- and no faster before the rear is out of the curve as well
    if leg.isForward then
        local i = index
        while i > leg.first and path.s[i] > s + self.profile.back do
            limit = math.min(limit, path.speed[i])
            i = i - 1
        end
    end

    -- the end of the route and every turning point is a stop, a turning point exactly
    if leg == path.legs[#path.legs] then
        limit = math.min(limit, math.sqrt(2 * deceleration * math.max(0, remaining)) + 0.5)
    else
        limit = math.min(limit, math.sqrt(2 * deceleration * math.max(0, remaining - RoadDriver.LEG_END_MARGIN)))
    end

    local lead = self.profile.front
    if not leg.isForward then
        lead = -self.profile.back
    end
    local scanRange = math.clamp(limit * limit / (2 * deceleration) + RoadDriver.STOP_GAP + RoadObstacleScanner.BOX_LENGTH,
        RoadDriver.SCAN_RANGE_MIN, RoadDriver.SCAN_RANGE_MAX)
    -- looked at from where the vehicle really is, it may lag behind the line it was given
    local obstacle = self.scanner:update(dt, path, s, scanRange, lead, path.s[leg.last] + lead, math.min(pass.offset, self.deviation), pass.ignore,
        pass.targetOffset)
    -- at a junction the cars of the game go first, and nothing may stand beside the front; what
    -- lies behind a red light or a closed barrier is looked at once the way is open
    local speed = self.vehicle:getLastSpeed() / 3.6
    local lightS = self.lightStop:update(dt, path, s, lead, speed, leg.isForward)
    local crossingS = self.crossingStop:update(dt, path, s, lead, speed, leg.isForward)
    local barrierS = self.barrierStop:update(dt, path, s, lead, speed, leg.isForward, pass.offset)
    if crossingS ~= nil or barrierS ~= nil then
        lightS = math.min(lightS or math.huge, crossingS or math.huge, barrierS or math.huge)
    end
    local holdS = lightS ~= nil and lightS + lead or nil
    local yieldS, isFlankBlocked = self.junctionYield:update(dt, path, s, lead, speed, leg.isForward, self.scanner, holdS)
    if lightS ~= nil then
        yieldS = math.min(yieldS or lightS, lightS)
    end
    if yieldS ~= nil then
        limit = math.min(limit, math.sqrt(2 * deceleration * math.max(0, yieldS - s)))
        self.progressTime = g_time
    end
    if isFlankBlocked then
        obstacle = 0
    end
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
        self.waitStartTime = g_time
        if LivingRoads.debug then
            self:printObstacleStop(obstacle)
        end
    end
    if self.isWaiting and not isWaiting then
        self.progressTime = g_time
        if LivingRoads.debug then
            LivingRoads.logDebug("Way free again after %.1f s", (g_time - self.waitStartTime) / 1000)
        end
    end
    self.isWaiting = isWaiting
    -- standing for whatever reason the point ahead stays at the front, a car of the game that
    -- braked for it could wait for us for ever
    self.gameTraffic:update(path, s, index, lead, pass.offset or 0, yieldS ~= nil or isWaiting, self.junctionYield.commitS)
    self.gameTraffic:askForWay(self.junctionYield.asks)

    local maxSpeed = limit * 3.6
    if maxSpeed < 1.5 then
        return RoadDriver.STOP_SPEED
    end

    return maxSpeed
end


-- brake to a standstill before the vehicle is handed back
function RoadDriver:stop(result)
    if self.state == RoadDriver.STATE_WAIT_EXIT then
        self.result = result
        self.state = RoadDriver.STATE_FINISHED
        LivingRoads.logDebug("Drive %s before it started", result)
        return
    end
    if self.state ~= RoadDriver.STATE_DRIVE then
        return
    end

    self.result = result
    self.stopTime = g_time
    self.state = RoadDriver.STATE_STOPPING
end


-- brakes down first and holds the handbrake for a moment once the vehicle stands, the
-- wheel physics keeps the last brake state after the vehicle went inactive again
function RoadDriver:updateStopping(dt)
    local vehicle = self.vehicle
    local isStanding = vehicle:getLastSpeed() < RoadDriver.STANDSTILL_SPEED

    if isStanding or g_time - self.stopTime > RoadDriver.STOPPING_TIMEOUT then
        self.parkTime = self.parkTime or g_time
    end

    if self.parkTime == nil then
        AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, true, 0, 5, RoadDriver.STOP_SPEED, true)
    else
        AIVehicleUtil.driveToPoint(vehicle, dt, 0, false, true, 0, 5, RoadDriver.STOP_SPEED, true)
        if g_time - self.parkTime > RoadDriver.PARK_TIME then
            self:release(self.result)
        end
    end
end


function RoadDriver:release(result)
    local vehicle = self.vehicle
    if self.gameTraffic ~= nil then
        self.gameTraffic:delete(false)
    end
    if self.lights ~= nil then
        self.lights:switchOff()
    end

    vehicle.forceIsActive = self.previousForceIsActive == true
    if vehicle.setCruiseControlState ~= nil then
        vehicle:setCruiseControlState(Drivable.CRUISECONTROL_STATE_OFF)
    end
    if self.previousGearShiftMode ~= nil then
        vehicle:getMotor():setGearShiftMode(self.previousGearShiftMode)
    end
    if self.previousDirectionChangeMode ~= nil then
        vehicle:getMotor():setDirectionChangeMode(self.previousDirectionChangeMode)
    end
    if self.previousCruiseSpeed ~= nil then
        vehicle:setCruiseControlMaxSpeed(self.previousCruiseSpeed, nil)
    end

    self:printStats(result)
    self.state = RoadDriver.STATE_FINISHED
end


-- standing for longer than time (ms) in front of that vehicle
function RoadDriver:getIsHeldBy(vehicle, time)
    return self.isWaiting and self.scanner.hitVehicle == vehicle and g_time - self.waitStartTime > time
end
