-- Right of way at junctions. Where the path leaves its lane for another, turning across the
-- oncoming lane or into another road, the combination waits in its own lane while a car of
-- the game is about to come through. Cars that stand are left out, they wait for us. Until
-- the front reaches the other lane it can still stop for a car. Inside the junction the front
-- swings out of the line; there the area beside the front is checked as well, the obstacle
-- scanner only looks ahead along the line. Server only.
RoadJunctionYield = {}
local RoadJunctionYield_mt = Class(RoadJunctionYield)

RoadJunctionYield.INTERVAL = 300
-- how far before the junction the cars are looked for, besides the braking distance
RoadJunctionYield.CHECK_DISTANCE = 20
-- cars are searched this far around the junction. They are followed for the time the front
-- needs to the lane they are on, plus this many seconds for the car to brake
RoadJunctionYield.RANGE = 90
RoadJunctionYield.RANGE_HEIGHT = 15
RoadJunctionYield.ACCELERATION = 1.2
RoadJunctionYield.TIME_TO_BRAKE = 2
RoadJunctionYield.TIME_MAX = 8
RoadJunctionYield.CAR_MARGIN = 2
-- a car beside every lane is only followed straight on, that holds for less time
RoadJunctionYield.TIME_OFF_LANE = 4
RoadJunctionYield.MARGIN_OFF_LANE = 2.5
-- below this a car counts as standing, m/s
RoadJunctionYield.MOVING_SPEED = 1.5
-- the front stops this far before the junction, and may go in this far at least
RoadJunctionYield.STOP_MARGIN = 1
RoadJunctionYield.COMMIT = 1
-- standing on a railway track it goes in further, up to this far before the other lane
RoadJunctionYield.TRACK_MARGIN = 2
-- what the brakes do when it has to be, m/s2
RoadJunctionYield.HARD_BRAKING = 3
-- clear only once no car came for this long, in a queue the next one follows a second or two later
RoadJunctionYield.CLEAR_TIME = 1000
-- after this long the cars are asked to stop this far before the line, on every lane once a
-- car is far enough off to do so; then only those go first that are about to come through
RoadJunctionYield.MAX_WAIT = 15000
-- and after this long it goes anyway, cars beside the known lanes cannot be asked
RoadJunctionYield.LAST_WAIT = 60000
RoadJunctionYield.TIME_ASKING = 2.5
RoadJunctionYield.ASK_DISTANCE = 8
RoadJunctionYield.ASK_BRAKING = 4
-- after backing out of the way a standing car gets this long to drive off
RoadJunctionYield.HOLD_TIME = 15000
-- the box beside the front: from FLANK_BACK behind it to FLANK_AHEAD in front, this much wider
RoadJunctionYield.FLANK_BACK = 4
RoadJunctionYield.FLANK_AHEAD = 1
RoadJunctionYield.FLANK_MARGIN = 0.8


function RoadJunctionYield.new(vehicle, profile, crossingStop)
    local self = setmetatable({}, RoadJunctionYield_mt)

    self.vehicle = vehicle
    self.profile = profile
    self.crossingStop = crossingStop
    self.timer = 0
    self.cars = {}
    self.stopS = nil
    self.asks = nil
    self.isFlankBlocked = false

    return self
end


-- the next junction the front can still stop in or before, and the one it is in
local function findJunctions(path, frontS)
    local ahead, inside = nil, nil
    for _, junction in ipairs(path.junctions or {}) do
        if inside == nil and frontS >= junction.startS - RoadJunctionYield.FLANK_BACK and frontS <= junction.endS then
            inside = junction
        end
        if ahead == nil and frontS < (junction.commitS or junction.startS + RoadJunctionYield.COMMIT) then
            ahead = junction
        end
    end

    return ahead, inside
end


-- the junction whose other lane the front is in
function RoadJunctionYield:getEnteredJunction(path, frontS)
    for _, junction in ipairs(path.junctions or {}) do
        if junction.commitS ~= nil and frontS >= junction.commitS and frontS <= junction.endS then
            return junction
        end
    end

    return nil
end


-- backed out of the junction for a car that stood in the way: the car goes first now
function RoadJunctionYield:giveWayAgain(junction)
    self:setJunction(junction)
    self.holdUntil = g_time + RoadJunctionYield.HOLD_TIME
    self.timer = 0
end


function RoadJunctionYield:setJunction(junction)
    self.junction = junction
    self.firstWait = nil
    self.waitStart = nil
    self.holdUntil = nil
    self.takenJunction = nil
    self.asks = nil
end


-- lead is the distance from the path position to the front, holdS where the front stops for a
-- traffic light. Returns the path position to stop at, or nil, and whether something stands
-- beside the front.
function RoadJunctionYield:update(dt, path, s, lead, speed, isForward, scanner, holdS)
    self.timer = self.timer - dt
    if self.timer > 0 then
        return self.stopS, self.isFlankBlocked
    end
    self.timer = RoadJunctionYield.INTERVAL

    self.stopS, self.commitS, self.isFlankBlocked = nil, nil, false
    if not isForward then
        self.cars = {}
        self.asks = nil
        return nil, false
    end

    local frontS = s + lead
    local ahead, inside = findJunctions(path, frontS)
    if inside ~= nil then
        self.isFlankBlocked = self:getIsFlankBlocked(scanner)
    end
    -- the wait for the cars starts anew once the light is green
    if holdS ~= nil and ahead ~= nil and (ahead.commitS or ahead.startS + RoadJunctionYield.COMMIT) > holdS then
        if ahead == self.junction then
            self:setJunction(nil)
        end
        ahead = nil
    end
    -- across, the cars may go on
    if self.asks ~= nil and frontS > self.askEndS then
        self.asks = nil
    end

    -- for a junction close behind a railway track the wait is before the crossing
    local waitS, isOnTrack = math.huge, false
    if ahead ~= nil then
        waitS, isOnTrack = self.crossingStop:getWaitS(path, ahead.startS - RoadJunctionYield.STOP_MARGIN, frontS, speed)
    end
    local reach = speed * speed / (2 * RoadDriver.DECELERATION) + RoadJunctionYield.CHECK_DISTANCE
    if waitS + RoadJunctionYield.STOP_MARGIN - frontS > reach then
        self.cars = {}
        self.waitStart = nil
        return nil, self.isFlankBlocked
    end
    if ahead ~= self.junction then
        -- still crossing the last one, the cars there go on standing
        local asks = self.asks
        self:setJunction(ahead)
        self.asks = asks
    end
    RoadJunctionLanes.prepare(LivingRoads.roadNetwork, path, ahead, self.profile, RoadJunctionYield.COMMIT)
    self.commitS = ahead.commitS
    self.frontS, self.speed = frontS, speed
    local isTrackBetween = isOnTrack or waitS < ahead.startS - RoadJunctionYield.STOP_MARGIN
    -- too late to wait before the crossing: the cars let it through at once, and what room there is
    -- before the other lane is used
    if isOnTrack then
        waitS = math.max(waitS, ahead.commitS - RoadJunctionYield.TRACK_MARGIN)
        self:startAsking(path, ahead, "from the railway crossing")
    end

    if ahead ~= self.takenJunction and self:getHasToWait(path, ahead, frontS, speed, isTrackBetween) then
        self.stopS = waitS - lead
    end

    return self.stopS, self.isFlankBlocked
end


function RoadJunctionYield.getTimeAhead(distance, speed)
    local a = RoadJunctionYield.ACCELERATION
    local time = (math.sqrt(speed * speed + 2 * a * math.max(0, distance)) - speed) / a

    return math.min(time + RoadJunctionYield.TIME_TO_BRAKE, RoadJunctionYield.TIME_MAX)
end


function RoadJunctionYield:getHasToWait(path, junction, frontS, speed, isTrackBetween)
    local waited = self.firstWait ~= nil and g_time - self.firstWait or 0
    local isAsking = waited > RoadJunctionYield.MAX_WAIT
    local car = self:findCar(path, junction)

    if waited > RoadJunctionYield.LAST_WAIT then
        self:onClear(path, junction, true)
        return false
    elseif car ~= nil then
        self.lastCarTime = g_time
        -- in the junction already and too fast to stop before the other lane
        if frontS > junction.startS and speed * speed / (2 * RoadJunctionYield.HARD_BRAKING) > junction.commitS - frontS then
            self.waitStart = nil
            return false
        end
    elseif self.waitStart == nil or g_time - self.lastCarTime >= RoadJunctionYield.CLEAR_TIME then
        -- over the track it is still a long way there, the cars stay in view
        self:onClear(path, junction, isAsking and not isTrackBetween)
        return false
    end

    if self.waitStart == nil then
        self.waitStart = g_time
        self.firstWait = self.firstWait or g_time
        if LivingRoads.debug then
            LivingRoads.logDebug("%s gives way at the junction at %.0f %.0f to a car of the game at %.0f %.0f",
                self.vehicle:getName(), path.x[junction.first], path.z[junction.first], car.x, car.z)
        end
    end
    if isAsking then
        self:startAsking(path, junction, "after waiting 15 s")
    end

    return true
end


-- until the front is across
function RoadJunctionYield:startAsking(path, junction, reason)
    if self.asks ~= nil then
        return
    end
    self.asks = {}
    self.askEndS = junction.endS
    LivingRoads.logDebug("%s asks for the way at the junction at %.0f %.0f %s",
        self.vehicle:getName(), path.x[junction.first], path.z[junction.first], reason)
end


function RoadJunctionYield:onClear(path, junction, isAsking)
    if self.waitStart ~= nil and LivingRoads.debug then
        LivingRoads.logDebug("Junction clear after %.1f s", (g_time - self.waitStart) / 1000)
    end
    self.waitStart = nil
    self.holdUntil = nil
    if isAsking then
        self.takenJunction = junction
        LivingRoads.logDebug("%s takes the junction at %.0f %.0f",
            self.vehicle:getName(), path.x[junction.first], path.z[junction.first])
    end
end


-- the cars of the game around the junction, with their speed from the last search
function RoadJunctionYield:findCar(path, junction)
    local middle = junction.line[math.ceil(#junction.line * 0.5)]
    local range = RoadJunctionYield.RANGE

    self.found = {}
    overlapBox(middle.x, middle.y, middle.z, 0, 0, 0, range, RoadJunctionYield.RANGE_HEIGHT, range,
        "onCarOverlap", self, CollisionFlag.TRAFFIC_VEHICLE, true, true, true, true)

    local now = g_time
    local cars = {}
    local conflict = nil
    for node in pairs(self.found) do
        local x, y, z = getWorldTranslation(node)
        local car = {x = x, y = y, z = z, time = now}
        local last = self.cars[node]
        if last ~= nil and now > last.time then
            local seconds = (now - last.time) / 1000
            car.vx, car.vz = (x - last.x) / seconds, (z - last.z) / seconds
        end
        cars[node] = car
        if (conflict == nil or self.asks ~= nil) and self:getIsComing(path, junction, car) then
            conflict = conflict or car
        end
    end
    self.cars = cars

    return conflict
end


function RoadJunctionYield:onCarOverlap(nodeId)
    if nodeId ~= nil and nodeId ~= 0 and CollisionFlag.getHasGroupFlagSet(nodeId, CollisionFlag.TRAFFIC_VEHICLE) then
        self.found[nodeId] = true
    end

    return true
end


-- Whether a moving car comes close to the junction line within the next seconds. A car seen
-- for the first time and, after backing out, one that stands only count on the line.
function RoadJunctionYield:getIsComing(path, junction, car)
    local halfWidth = self.profile.width * 0.5
    local speed = car.vx ~= nil and MathUtil.vector2Length(car.vx, car.vz) or 0
    if speed < RoadJunctionYield.MOVING_SPEED then
        local isHeld = self.holdUntil ~= nil and g_time < self.holdUntil
        if car.vx ~= nil and not isHeld then
            return false
        end

        return RoadJunctionLanes.getContactDistance(junction, {car}, halfWidth + RoadJunctionYield.CAR_MARGIN) ~= nil
    end

    local dirX, dirZ = car.vx / speed, car.vz / speed
    local margin = RoadJunctionYield.CAR_MARGIN
    local track, splineIndex = RoadJunctionLanes.getTrack(LivingRoads.roadNetwork, car.x, car.y, car.z, dirX, dirZ, speed * RoadJunctionYield.TIME_MAX)

    -- a car behind the front going our way on the own road follows us
    if splineIndex == nil or junction.isOwnLane[splineIndex] then
        local hx, hz = RoadNetwork.getPathHeading(path, junction.first)
        local fx, fz = path.x[junction.first], path.z[junction.first]
        if (car.x - fx) * hx + (car.z - fz) * hz < 0 and dirX * hx + dirZ * hz > 0.7 then
            return false
        end
    end

    if splineIndex == nil then
        margin = RoadJunctionYield.MARGIN_OFF_LANE
    end
    local distance, contactS = RoadJunctionLanes.getContactDistance(junction, track, halfWidth + margin)
    if distance == nil then
        return false
    end
    -- the lanes further across are reached later than the first one
    local time = RoadJunctionYield.getTimeAhead(math.max(junction.commitS, contactS) - self.frontS, self.speed)
    if splineIndex == nil then
        time = math.min(time, RoadJunctionYield.TIME_OFF_LANE)
    end
    if distance >= speed * time then
        return false
    end
    if splineIndex ~= nil and self.asks ~= nil then
        self:askCar(path, junction, splineIndex, track, distance, speed)
        if self.asks[splineIndex] ~= nil then
            time = RoadJunctionYield.TIME_ASKING
        end
    end

    return distance < speed * time
end


-- a car that comes towards us on the road we turn into has to get out of it first
function RoadJunctionYield:askCar(path, junction, lane, track, distance, speed)
    local room = distance - RoadJunctionYield.ASK_DISTANCE
    if self.asks[lane] ~= nil or room < speed * speed / (2 * RoadJunctionYield.ASK_BRAKING) then
        return
    end

    local point = RoadJunctionLanes.getTrackPoint(track, room)
    local margin = self.profile.width * 0.5 + RoadJunctionYield.CAR_MARGIN
    if not RoadJunctionLanes.getIsOnPath(path, junction, point, margin) then
        self.asks[lane] = point
    end
end


-- something beside the front, the own combination left out and the one we drive on past
function RoadJunctionYield:getIsFlankBlocked(scanner)
    local node = self.vehicle:getAIRootNode()
    local x, y, z = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local length = MathUtil.vector2Length(dirX, dirZ)
    if length < 0.01 then
        return false
    end
    dirX, dirZ = dirX / length, dirZ / length

    local back, ahead = RoadJunctionYield.FLANK_BACK, RoadJunctionYield.FLANK_AHEAD
    local centre = self.profile.front + (ahead - back) * 0.5
    local halfWidth = self.profile.width * 0.5 + (scanner.sideMargin or RoadJunctionYield.FLANK_MARGIN)

    return scanner:getIsBoxBlocked(x + dirX * centre, y, z + dirZ * centre, dirX, dirZ, halfWidth, (back + ahead) * 0.5, scanner.beside)
end
