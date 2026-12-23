-- The railway crossings of the map and whether a train is on its way to one. Only the train
-- itself counts, not the lights: some of them flash all day. Server only.
RoadCrossings = {}

RoadCrossings.SEARCH_INTERVAL = 10000
RoadCrossings.SPEED_INTERVAL = 250
-- closed once a moving train is this close or gets there within this time (s)
RoadCrossings.CLOSE_DISTANCE = 200
RoadCrossings.CLOSE_TIME = 15
-- slower than this the train stands, m/s
RoadCrossings.STANDING_SPEED = 0.1
-- a train this close to the road still is on the crossing
RoadCrossings.TRAIN_MARGIN = 8
-- the piece of track looked at on both sides of the crossing
RoadCrossings.TRACK_RANGE = 26
RoadCrossings.TRACK_STEP = 2
RoadCrossings.PATH_HEIGHT = 4
-- where a crossing without barriers is stopped at, square to the track
RoadCrossings.STOP_DISTANCE = 7
RoadCrossings.MIN_SINE = 0.35
-- barriers belong to the crossing up to this far before the track and beside the lane
RoadCrossings.BARRIER_RANGE = 30
RoadCrossings.BARRIER_SIDE = 12
-- closer than this no combination is loaded and none has its target on the road
RoadCrossings.KEEP_CLEAR = 25

RoadCrossings.crossings = {}
RoadCrossings.trains = {}
RoadCrossings.searchTime = nil
RoadCrossings.version = 0


function RoadCrossings.reset()
    RoadCrossings.crossings = {}
    RoadCrossings.trains = {}
    RoadCrossings.searchTime = nil
    RoadCrossings.version = RoadCrossings.version + 1
end


local function collectBarriers(node, barriers)
    if getRigidBodyType(node) == RigidBodyType.KINEMATIC then
        local x, _, z = getWorldTranslation(node)
        table.insert(barriers, {x = x, z = z})
    end
    for i = 0, getNumOfChildren(node) - 1 do
        collectBarriers(getChildAt(node, i), barriers)
    end
end


local function newCrossing(train, object)
    local spec = train.spec
    local x, y, z = getWorldTranslation(object.rootNode)
    local crossing = {train = train, time = object.nearestTime, x = x, y = y, z = z, track = {}, barriers = {}}
    local range = RoadCrossings.TRACK_RANGE
    for offset = -range, range, RoadCrossings.TRACK_STEP do
        local px, _, pz = getSplinePosition(spec.spline, (object.nearestTime + offset / spec.splineLength) % 1)
        table.insert(crossing.track, {x = px, z = pz})
    end
    collectBarriers(object.rootNode, crossing.barriers)

    return crossing
end


-- train systems are placeables, a new one may turn up and an old one go at any time
function RoadCrossings.search()
    if RoadCrossings.searchTime ~= nil and g_time < RoadCrossings.searchTime then
        return
    end
    RoadCrossings.searchTime = g_time + RoadCrossings.SEARCH_INTERVAL

    local system = g_currentMission.placeableSystem
    local isChanged, found = false, {}
    for _, placeable in ipairs(system ~= nil and system.placeables or {}) do
        local spec = placeable.spec_trainSystem
        if spec ~= nil and spec.railroadCrossings ~= nil and spec.spline ~= nil and (spec.splineLength or 0) > 0 then
            found[placeable] = true
            if RoadCrossings.trains[placeable] == nil then
                RoadCrossings.trains[placeable] = {spec = spec, speed = 0}
                isChanged = true
            end
        end
    end
    for placeable in pairs(RoadCrossings.trains) do
        if not found[placeable] then
            RoadCrossings.trains[placeable] = nil
            isChanged = true
        end
    end
    if not isChanged then
        return
    end

    RoadCrossings.crossings = {}
    RoadCrossings.version = RoadCrossings.version + 1
    for _, train in pairs(RoadCrossings.trains) do
        for _, object in ipairs(train.spec.railroadCrossings) do
            if object.nearestTime ~= nil and object.rootNode ~= nil and entityExists(object.rootNode) then
                table.insert(RoadCrossings.crossings, newCrossing(train, object))
            end
        end
    end
    LivingRoads.logDebug("%d railway crossings on the map", #RoadCrossings.crossings)
end


function RoadCrossings.getIsNear(x, z, distance)
    RoadCrossings.search()
    for _, crossing in ipairs(RoadCrossings.crossings) do
        if MathUtil.vector2Length(crossing.x - x, crossing.z - z) < distance then
            return true
        end
    end

    return false
end


-- the shorter way round the closed track from one place to the other, in metres
local function getTrackDistance(from, to, length)
    local distance = (to - from) % 1
    if distance > 0.5 then
        distance = distance - 1
    end

    return distance * length
end


-- measured over a while, the game keeps the last speed of a train that has stopped
local function updateSpeed(train)
    local spec = train.spec
    if train.checkTime == nil or spec.splineTime < 0 then
        train.checkTime, train.lastTime, train.speed = g_time, spec.splineTime, 0
        return
    end
    local passed = g_time - train.checkTime
    if passed >= RoadCrossings.SPEED_INTERVAL then
        train.speed = getTrackDistance(train.lastTime, spec.splineTime, spec.splineLength) / passed * 1000
        train.checkTime, train.lastTime = g_time, spec.splineTime
    end
end


-- a train on the crossing or on its way there; one that stands further off closes nothing
function RoadCrossings.getIsClosed(crossing)
    local train = crossing.train
    local spec = train.spec
    if spec.railroadVehicles == nil or #spec.railroadVehicles == 0 or spec.splineTime < 0 then
        return false
    end
    updateSpeed(train)

    local length = spec.splineLength
    local toHead = getTrackDistance(spec.splineTime, crossing.time, length)
    local toTail = getTrackDistance(spec.splineEndTime, crossing.time, length)
    local nearest, furthest = math.min(toHead, toTail), math.max(toHead, toTail)
    local margin = RoadCrossings.TRAIN_MARGIN
    if nearest <= margin and furthest >= -margin and furthest - nearest < length * 0.5 then
        return true
    end

    local speed = math.abs(train.speed)
    if speed < RoadCrossings.STANDING_SPEED then
        return false
    end
    local ahead = train.speed > 0 and nearest or -furthest

    return ahead > 0 and ahead < math.max(RoadCrossings.CLOSE_DISTANCE, speed * RoadCrossings.CLOSE_TIME)
end


-- how far along a to b the track is crossed, nil if it is not, and the sine of the angle
local function getIntersection(ax, az, bx, bz, track)
    local dx, dz = bx - ax, bz - az
    for i = 1, #track - 1 do
        local p, q = track[i], track[i + 1]
        local ex, ez = q.x - p.x, q.z - p.z
        local cross = dx * ez - dz * ex
        if math.abs(cross) > 0.0001 then
            local f = ((p.x - ax) * ez - (p.z - az) * ex) / cross
            local g = ((p.x - ax) * dz - (p.z - az) * dx) / cross
            if f >= 0 and f < 1 and g >= 0 and g <= 1 then
                return f, math.abs(cross) / (MathUtil.vector2Length(dx, dz) * MathUtil.vector2Length(ex, ez))
            end
        end
    end

    return nil
end


-- the first barrier on the way to the track, without one a fixed distance before it
local function getStopS(path, crossing, trackS, index, sine)
    local stopS = trackS - RoadCrossings.STOP_DISTANCE / math.max(sine, RoadCrossings.MIN_SINE)
    local firstS = trackS - RoadCrossings.BARRIER_RANGE
    for _, barrier in ipairs(crossing.barriers) do
        local bestS, bestDistance = nil, RoadCrossings.BARRIER_SIDE
        local i = index
        while i >= 1 and path.s[i + 1] > firstS do
            local distance, f = RoadNetwork.getDistanceToSegment(barrier.x, barrier.z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1])
            local s = path.s[i] + (path.s[i + 1] - path.s[i]) * f
            if distance < bestDistance and s < trackS then
                bestS, bestDistance = s, distance
            end
            i = i - 1
        end
        if bestS ~= nil and bestS > firstS then
            stopS = math.min(stopS, bestS)
        end
    end

    return stopS
end


local function addPathStops(path, crossing, stops)
    local range = RoadCrossings.TRACK_RANGE
    for i = 1, path.numPoints - 1 do
        local ax, az, bx, bz = path.x[i], path.z[i], path.x[i + 1], path.z[i + 1]
        if crossing.x > math.min(ax, bx) - range and crossing.x < math.max(ax, bx) + range
            and crossing.z > math.min(az, bz) - range and crossing.z < math.max(az, bz) + range
            and math.abs(path.y[i] - crossing.y) < RoadCrossings.PATH_HEIGHT and not path.isReverse[i] then
            local f, sine = getIntersection(ax, az, bx, bz, crossing.track)
            if f ~= nil then
                local trackS = path.s[i] + (path.s[i + 1] - path.s[i]) * f
                table.insert(stops, {s = getStopS(path, crossing, trackS, i, sine), trackS = trackS, crossing = crossing})
            end
        end
    end
end


-- the crossings on the path in the order it reaches them
function RoadCrossings.getPathStops(path)
    RoadCrossings.search()
    if path.crossingStops == nil or path.crossingVersion ~= RoadCrossings.version then
        path.crossingStops, path.crossingVersion = {}, RoadCrossings.version
        for _, crossing in ipairs(RoadCrossings.crossings) do
            addPathStops(path, crossing, path.crossingStops)
        end
        table.sort(path.crossingStops, function(a, b)
            return a.s < b.s
        end)
    end

    return path.crossingStops
end
