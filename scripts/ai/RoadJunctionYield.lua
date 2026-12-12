-- Right of way at junctions. Where the path leaves its lane for another, turning across the
-- oncoming lane or into another road, the combination waits in its own lane while a car of
-- the game is about to come through. Cars that stand are left out, they wait for us. Inside
-- the junction the front swings out of the line; there the area beside the front is checked
-- as well, the obstacle scanner only looks ahead along the line. Server only.
RoadJunctionYield = {}
local RoadJunctionYield_mt = Class(RoadJunctionYield)

RoadJunctionYield.INTERVAL = 300
-- how far before the junction the cars are looked for, besides the braking distance
RoadJunctionYield.CHECK_DISTANCE = 20
-- cars are searched this far around the junction and followed this many seconds ahead
RoadJunctionYield.RANGE = 35
RoadJunctionYield.TIME_AHEAD = 4
RoadJunctionYield.CAR_MARGIN = 2.5
-- below this a car counts as standing, m/s
RoadJunctionYield.MOVING_SPEED = 1.5
-- the front stops this far before the junction, and has gone in once it is past by COMMIT
RoadJunctionYield.STOP_MARGIN = 1
RoadJunctionYield.COMMIT = 1
-- clear only once no car came for this long, in a queue the next one follows a second or two later
RoadJunctionYield.CLEAR_TIME = 1000
-- after this long the junction is taken anyway, the scanners still watch the way
RoadJunctionYield.MAX_WAIT = 30000
-- the box beside the front: from FLANK_BACK behind it to FLANK_AHEAD in front, this much wider
RoadJunctionYield.FLANK_BACK = 4
RoadJunctionYield.FLANK_AHEAD = 1
RoadJunctionYield.FLANK_MARGIN = 0.8
RoadJunctionYield.BOX_HEIGHT = 3


function RoadJunctionYield.new(vehicle, profile)
    local self = setmetatable({}, RoadJunctionYield_mt)

    self.vehicle = vehicle
    self.profile = profile
    self.timer = 0
    self.cars = {}
    self.stopS = nil
    self.isFlankBlocked = false

    return self
end


-- the next junction the front has not gone into yet, and the one it is in
local function findJunctions(path, frontS)
    local ahead, inside = nil, nil
    for _, junction in ipairs(path.junctions or {}) do
        if inside == nil and frontS >= junction.startS - RoadJunctionYield.FLANK_BACK and frontS <= junction.endS then
            inside = junction
        end
        if ahead == nil and frontS < junction.startS + RoadJunctionYield.COMMIT then
            ahead = junction
        end
    end

    return ahead, inside
end


-- lead is the distance from the path position to the front. Returns the path position to stop
-- at, or nil, and whether something stands beside the front.
function RoadJunctionYield:update(dt, path, s, lead, speed, isForward, scanner)
    self.timer = self.timer - dt
    if self.timer > 0 then
        return self.stopS, self.isFlankBlocked
    end
    self.timer = RoadJunctionYield.INTERVAL

    self.stopS, self.isFlankBlocked = nil, false
    if not isForward then
        self.cars = {}
        return nil, false
    end

    local frontS = s + lead
    local ahead, inside = findJunctions(path, frontS)
    if inside ~= nil then
        self.isFlankBlocked = self:getIsFlankBlocked(scanner)
    end

    local reach = speed * speed / (2 * RoadDriver.DECELERATION) + RoadJunctionYield.CHECK_DISTANCE
    if ahead == nil or ahead.startS - frontS > reach or ahead == self.takenJunction then
        self.cars = {}
        self.waitStart = nil
        return nil, self.isFlankBlocked
    end

    local car = self:findCar(path, ahead)
    if car ~= nil then
        self.lastCarTime = g_time
    elseif self.waitStart == nil or g_time - self.lastCarTime >= RoadJunctionYield.CLEAR_TIME then
        if self.waitStart ~= nil and LivingRoads.debug then
            print(string.format("[LivingRoads] Junction clear after %.1f s", (g_time - self.waitStart) / 1000))
        end
        self.waitStart = nil
        return nil, self.isFlankBlocked
    end

    if self.waitStart == nil then
        self.waitStart = g_time
        if LivingRoads.debug then
            print(string.format("[LivingRoads] %s gives way at the junction at %.0f %.0f to a car of the game at %.0f %.0f",
                self.vehicle:getName(), path.x[ahead.first], path.z[ahead.first], car.x, car.z))
        end
    elseif g_time - self.waitStart > RoadJunctionYield.MAX_WAIT then
        self.takenJunction = ahead
        self.waitStart = nil
        print(string.format("[LivingRoads] %s takes the junction at %.0f %.0f after waiting %d s",
            self.vehicle:getName(), path.x[ahead.first], path.z[ahead.first], RoadJunctionYield.MAX_WAIT / 1000))
        return nil, self.isFlankBlocked
    end

    self.stopS = ahead.startS - lead - RoadJunctionYield.STOP_MARGIN

    return self.stopS, self.isFlankBlocked
end


-- the cars of the game around the junction, with their speed from the last search
function RoadJunctionYield:findCar(path, junction)
    local x0, z0 = path.x[junction.first], path.z[junction.first]
    local x1, _, z1 = RoadNetwork.getPathPoint(path, junction.endS, junction.first)
    local dx, dz = x1 - x0, z1 - z0
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.1 then
        dx, dz, length = RoadNetwork.getPathHeading(path, junction.first)
        length = 1
    end
    local cx, cz = (x0 + x1) * 0.5, (z0 + z1) * 0.5
    local cy = getTerrainHeightAtWorldPos(g_terrainNode, cx, 0, cz) + RoadJunctionYield.BOX_HEIGHT * 0.5
    local range = RoadJunctionYield.RANGE

    self.found = {}
    overlapBox(cx, cy, cz, 0, math.atan2(dx / length, dz / length), 0, range, RoadJunctionYield.BOX_HEIGHT, length * 0.5 + range,
        "onCarOverlap", self, CollisionFlag.TRAFFIC_VEHICLE, true, true, true, true)

    local now = g_time
    local cars = {}
    local conflict = nil
    for node in pairs(self.found) do
        local x, _, z = getWorldTranslation(node)
        local car = {x = x, z = z, time = now}
        local last = self.cars[node]
        if last ~= nil and now > last.time then
            local seconds = (now - last.time) / 1000
            car.vx, car.vz = (x - last.x) / seconds, (z - last.z) / seconds
        end
        cars[node] = car
        if conflict == nil and self:getIsInTheWay(path, junction, car) then
            conflict = car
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


local function getSegmentDistance(px, pz, ax, az, bx, bz)
    local abx, abz = bx - ax, bz - az
    local lengthSq = abx * abx + abz * abz
    local t = 0
    if lengthSq > 0.0001 then
        t = math.clamp(((px - ax) * abx + (pz - az) * abz) / lengthSq, 0, 1)
    end

    return MathUtil.vector2Length(px - (ax + abx * t), pz - (az + abz * t))
end


-- a moving car whose way within the next seconds comes close to the junction line; a car
-- seen for the first time only while it is already on the line
function RoadJunctionYield:getIsInTheWay(path, junction, car)
    local margin = self.profile.width * 0.5 + RoadJunctionYield.CAR_MARGIN
    local ex, ez = car.x, car.z
    if car.vx ~= nil then
        local speed = MathUtil.vector2Length(car.vx, car.vz)
        if speed < RoadJunctionYield.MOVING_SPEED then
            return false
        end

        -- a car behind the front going our way follows us
        local hx, hz = RoadNetwork.getPathHeading(path, junction.first)
        local fx, fz = path.x[junction.first], path.z[junction.first]
        if (car.x - fx) * hx + (car.z - fz) * hz < 0 and (car.vx * hx + car.vz * hz) / speed > 0.7 then
            return false
        end

        ex, ez = car.x + car.vx * RoadJunctionYield.TIME_AHEAD, car.z + car.vz * RoadJunctionYield.TIME_AHEAD
    end

    local i = junction.first
    while i <= path.numPoints and path.s[i] <= junction.endS do
        if getSegmentDistance(path.x[i], path.z[i], car.x, car.z, ex, ez) < margin then
            return true
        end
        i = i + 1
    end

    return false
end


-- something beside the front, the own combination left out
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
    local halfWidth = self.profile.width * 0.5 + RoadJunctionYield.FLANK_MARGIN

    return scanner:getIsBoxBlocked(x + dirX * centre, y, z + dirZ * centre, dirX, dirZ, halfWidth, (back + ahead) * 0.5)
end
