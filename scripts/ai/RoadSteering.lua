-- Where the vehicle steers to: a point on the line ahead of it, closer in tight bends, as far
-- away as RoadSweep reckons with when it checks a junction.
-- Some vehicles turn less than their wheels promise. The steering watches how far they really
-- turn and asks for that much more. How much it takes with a joint in the middle is known.

RoadSteering = {}
RoadSteering.LOOK_AHEAD_REVERSE = 4
-- one measurement covers these metres, at this curvature and speed (m/s) or more
RoadSteering.SAMPLE_DISTANCE = 3
RoadSteering.SAMPLE_CURVATURE = 0.02
RoadSteering.SAMPLE_SPEED = 1.5
-- how much of a measurement is taken over, and the most it may add up to
RoadSteering.LEARN_RATE = 0.3
RoadSteering.MAX_FACTOR = 3


-- the tightest bend within the furthest look ahead decides how near the point has to be
function RoadSteering.getLookAhead(driver, s, index, leg, speed)
    if not leg.isForward then
        return RoadSteering.LOOK_AHEAD_REVERSE
    end

    local path = driver.path
    local reach = RoadSweep.getLookAhead(speed, 0)
    local curvature = 0
    local i = index
    while i <= path.numPoints and path.s[i] <= s + reach do
        curvature = math.max(curvature, math.abs(RoadNetwork.getPathCurvature(path, i)))
        i = i + 1
    end

    return RoadSweep.getLookAhead(speed, curvature)
end


-- the point in the world and the distance it lies ahead. Beyond the end of a leg it runs on
-- straight, so the steering stays calm while the vehicle comes to a stop.
function RoadSteering.getTarget(driver, s, index, leg, speed, sideOffset)
    local path = driver.path
    local legEndS = path.s[leg.last]
    local lookAhead = RoadSteering.getLookAhead(driver, s, index, leg, speed)
    local x, y, z, dirX, dirZ = RoadNetwork.getPathPoint(path, math.min(s + lookAhead, legEndS), index)

    local overshoot = s + lookAhead - legEndS
    if overshoot > 0 then
        local _, _, _, endDirX, endDirZ = RoadNetwork.getPathPoint(path, legEndS - 0.1, leg.last - 1)
        x, z = x + endDirX * overshoot, z + endDirZ * overshoot
    end

    x, z = RoadSide.getShifted(x, z, dirX, dirZ, sideOffset)

    return x, y, z, lookAhead
end


-- how much more than its wheels promise the vehicle has to be steered to get round
function RoadSteering.getFactor(driver, dt, node, isForward)
    local vehicle = driver.vehicle
    local state = driver.steering
    if state == nil then
        state = {factor = driver.profile.steerFactor or 1, distance = 0, turned = 0, promised = 0}
        driver.steering = state
    end

    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local speed = vehicle:getLastSpeed() / 3.6
    local radius = math.huge
    if isForward and speed > RoadSteering.SAMPLE_SPEED and vehicle.getTurningRadiusByRotTime ~= nil then
        radius = math.abs(vehicle:getTurningRadiusByRotTime(vehicle.rotatedTime or 0))
    end
    if state.dirX == nil or radius > 1 / RoadSteering.SAMPLE_CURVATURE then
        state.distance, state.turned, state.promised = 0, 0, 0
    else
        local distance = speed * dt * 0.001
        state.distance = state.distance + distance
        state.turned = state.turned + math.atan2(state.dirX * dirZ - state.dirZ * dirX, state.dirX * dirX + state.dirZ * dirZ)
        state.promised = state.promised + distance / math.max(radius, 0.5)
        if state.distance > RoadSteering.SAMPLE_DISTANCE then
            local wanted = math.clamp(state.promised / math.max(math.abs(state.turned), 0.001), 1, RoadSteering.MAX_FACTOR)
            state.factor = state.factor + (wanted - state.factor) * RoadSteering.LEARN_RATE
            state.distance, state.turned, state.promised = 0, 0, 0
        end
    end
    state.dirX, state.dirZ = dirX, dirZ

    return state.factor
end


-- forwards the steering aims from the centre the tractor turns about, so the rear axle keeps to
-- the line the way RoadSweep expects it
function RoadSteering.driveTo(driver, dt, x, y, z, isForward, maxSpeed)
    local vehicle = driver.vehicle
    local profile = driver.profile
    if profile.joint ~= nil then
        local lx, lz = RoadArticulation.toLocal(profile.joint, x, z)
        AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, isForward, lx / profile.steerFactor, lz / profile.steerFactor, maxSpeed, false)
        return
    end

    local node = vehicle:getAIRootNode()
    if isForward and profile.steerNode ~= nil then
        node = profile.steerNode
    end

    local lx, _, lz = worldToLocal(node, x, y, z)
    -- a point nearer by that factor asks for a circle tighter by the same factor
    local factor = RoadSteering.getFactor(driver, dt, node, isForward)
    AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, isForward, lx / factor, lz / factor, maxSpeed, false)
end


-- metres left to the end of a leg, also once the vehicle has rolled past it or beside it
function RoadSteering.getRemaining(path, leg, s, x, z)
    local remaining = path.s[leg.last] - s
    if remaining > RoadDriver.LEG_END_NEAR then
        return remaining
    end

    local endX, _, endZ, dirX, dirZ = RoadNetwork.getPathPoint(path, path.s[leg.last] - 0.1, leg.last - 1)

    return math.min(remaining, (endX - x) * dirX + (endZ - z) * dirZ + 0.1)
end
