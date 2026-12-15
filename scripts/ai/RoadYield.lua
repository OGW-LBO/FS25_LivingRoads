-- Making way: the room beside the path, places wide enough for two to pass and backing a
-- tractor to such a place.

-- Sides: along the path (-dirZ, dirX) points to the right hand side of the direction of travel.
-- measureClearance gives that side as freeLeft, roadLeft and asphaltLeft. The own side is the
-- one the traffic keeps to, see RoadSide.

-- The navigation map only knows what the map marks as blocking for the AI, roadside trees
-- often are not. So the verge is also checked for trees, buildings and other fixed objects.
RoadYield = {}
local RoadYield_mt = Class(RoadYield)

RoadYield.STATION_STEP = 2
RoadYield.SPOT_MARGIN = 3
RoadYield.SHIFT_LENGTH = 8
RoadYield.BACK_DISTANCE = 30
RoadYield.BACK_LOOK_AHEAD = 4
RoadYield.BACK_SPEED = 5
RoadYield.BACK_END_DISTANCE = 0.5
RoadYield.VERGE_WIDTH = 1
RoadYield.PROBE_REACH = 6
RoadYield.PROBE_START = 0.5
RoadYield.PROBE_STEP = 0.5
RoadYield.PROBE_GAP = 0.5
RoadYield.ROAD_STEP = 0.5
RoadYield.ROAD_REACH = 5
RoadYield.ROAD_HALF_WIDTH = 1.75
RoadYield.PAINT_TOLERANCE = 1
RoadYield.PROBE_BOTTOM = 0.4
RoadYield.PROBE_HEIGHT = 2.6
-- a deck this far above the ground is a bridge, and this close before one nobody waits: the
-- other one comes off it in the middle and needs the way to move over
RoadYield.BRIDGE_HEIGHT = 0.3
RoadYield.BRIDGE_DISTANCE = 10


function RoadYield.new(driver)
    local self = setmetatable({}, RoadYield_mt)

    self.driver = driver
    self.stations = {}

    local profile = driver.profile
    self.halfWidth = profile.width * 0.5
    local track = 0
    for _, unit in ipairs(profile.units or {}) do
        track = math.max(track, unit.track or 0)
    end
    if track <= 0 then
        track = profile.width
    end
    self.halfTrack = math.min(track, profile.width) * 0.5
    self.probeMask = CollisionFlag.TREE + CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING
    self.hasHit = false
    self.hasRoad = false
    self.roadY = nil

    return self
end


function RoadYield:onRoadRaycast(hitObjectId, _, hitY)
    self.hasRoad = hitObjectId ~= nil and hitObjectId ~= 0
    self.roadY = hitY

    return false
end


-- roads built as objects carry the road collision flag, the game finds them this way as well.
-- The second value tells whether it is a bridge, with the ground well below it.
function RoadYield:getIsRoadObject(x, z, lineY)
    local groundY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local y = math.max(groundY, lineY or groundY)
    self.hasRoad, self.roadY = false, nil
    raycastClosest(x, y + 3, z, 0, -1, 0, 6, "onRoadRaycast", self, CollisionFlag.ROAD)

    return self.hasRoad, self.hasRoad and self.roadY ~= nil and self.roadY - groundY > RoadYield.BRIDGE_HEIGHT
end


-- the painted edge of a narrow road is ragged, in places the line runs just beside the tarmac
function RoadYield:getIsNextToAsphalt(x, z, dirX, dirZ)
    local network = LivingRoads.roadNetwork
    for d = RoadYield.ROAD_STEP, RoadYield.PAINT_TOLERANCE, RoadYield.ROAD_STEP do
        for side = -1, 1, 2 do
            if network:getGroundCell(math.floor(x - dirZ * side * d), math.floor(z + dirX * side * d)).isRoad then
                return true
            end
        end
    end

    return false
end


-- how far from the line the tyres may go without leaving the road: the tarmac painted on the
-- terrain, but at least half the width of a usual road, a road object, else a farm track
function RoadYield:getTyreEdge(x, z, dirX, dirZ, side, isAsphalt, asphaltEdge, roadEdge, lineY)
    if isAsphalt then
        return math.max(asphaltEdge, RoadYield.ROAD_HALF_WIDTH), "tarmac"
    end
    local isRoadObject, isBridge = self:getIsRoadObject(x, z, lineY)
    if isRoadObject then
        local kind = isBridge and "bridge" or "road object"
        local step = RoadYield.ROAD_STEP
        for d = step, RoadYield.ROAD_REACH, step do
            if not self:getIsRoadObject(x - dirZ * side * d, z + dirX * side * d, lineY) then
                return d - step, kind
            end
        end
        return RoadYield.ROAD_REACH, kind
    end

    if self:getIsNextToAsphalt(x, z, dirX, dirZ) then
        return RoadYield.ROAD_HALF_WIDTH, "tarmac"
    end

    return math.min(roadEdge, RoadYield.ROAD_HALF_WIDTH), "track"
end


function RoadYield:onProbeOverlap(nodeId)
    if nodeId == nil or nodeId == 0 then
        return true
    end
    self.hasHit = true

    return false
end


function RoadYield:getIsBlocked(x, z, dirX, dirZ, side, fromD, toD)
    local d = (fromD + toD) * 0.5
    local px, pz = x - dirZ * side * d, z + dirX * side * d
    local halfHeight = RoadYield.PROBE_HEIGHT * 0.5
    local y = getTerrainHeightAtWorldPos(g_terrainNode, px, 0, pz) + RoadYield.PROBE_BOTTOM + halfHeight
    self.hasHit = false
    overlapBox(px, y, pz, 0, math.atan2(dirX, dirZ), 0, (toD - fromD) * 0.5, halfHeight, RoadYield.STATION_STEP * 0.5,
        "onProbeOverlap", self, self.probeMask, true, true, true, true)

    return self.hasHit
end


-- free distance to one side, shortened to the first tree or fixed object; side 1 is right.
-- The second value tells whether an object was found, its distance is exact.
function RoadYield:probeSide(x, z, dirX, dirZ, side, free)
    local reach = math.min(free, RoadYield.PROBE_REACH)
    local start = RoadYield.PROBE_START
    if reach <= start or not self:getIsBlocked(x, z, dirX, dirZ, side, start, reach) then
        return free, false
    end

    local step = RoadYield.PROBE_STEP
    for d = start, reach - step, step do
        if self:getIsBlocked(x, z, dirX, dirZ, side, d, d + step) then
            return math.max(0, d - RoadYield.PROBE_GAP), true
        end
    end

    return free, false
end


-- room on both sides every few metres along the path, measured once and kept for the drive
function RoadYield:getStations(fromS, toS)
    local path = self.driver.path
    local network = LivingRoads.roadNetwork
    local step = RoadYield.STATION_STEP
    local first = math.max(0, math.floor(math.max(0, fromS) / step))
    local last = math.floor(math.min(path.length, toS) / step)
    if network == nil or last < first then
        return {}
    end

    local missingFirst, missingLast
    for k = first, last do
        if self.stations[k] == nil then
            missingFirst = missingFirst or k
            missingLast = k
        end
    end

    if missingFirst ~= nil then
        local points, directions, heights, curvatures, hint = {}, {}, {}, {}, nil
        local lastK = math.floor(path.length / step)
        for k = math.max(0, missingFirst - 1), math.min(lastK, missingLast + 1) do
            local x, y, z, dirX, dirZ, index = RoadNetwork.getPathPoint(path, k * step, hint)
            hint = index
            table.insert(points, {x, z})
            table.insert(heights, y)
            table.insert(directions, {dirX, dirZ})
            table.insert(curvatures, math.abs(RoadNetwork.getPathCurvature(path, index)))
        end
        local clearance = network:measureClearance(points)
        local offset = math.max(0, missingFirst - 1) - 1
        for k = missingFirst, missingLast do
            local i = k - offset
            local x, z = points[i][1], points[i][2]
            local dirX, dirZ = directions[i][1], directions[i][2]
            local right = self:measureSide(x, z, dirX, dirZ, 1, clearance.isAsphalt[i], clearance.freeLeft[i], clearance.asphaltLeft[i], clearance.roadLeft[i], heights[i])
            local left = self:measureSide(x, z, dirX, dirZ, -1, clearance.isAsphalt[i], clearance.freeRight[i], clearance.asphaltRight[i], clearance.roadRight[i], heights[i])
            local own, other = right, left
            if RoadSide.sign == RoadSide.LEFT then
                own, other = left, right
            end
            self.stations[k] = {s = k * step, x = x, z = z, curvature = curvatures[i], road = own.road, verge = own.verge, otherVerge = other.verge,
                navFree = own.navFree, obstacle = own.obstacle, tyreEdge = own.tyreEdge, kind = own.kind}
        end
    end

    local list = {}
    for k = first, last do
        table.insert(list, self.stations[k])
    end

    return list
end


function RoadYield:measureSide(x, z, dirX, dirZ, side, isAsphalt, navFree, asphaltEdge, roadEdge, lineY)
    local free, isObject = self:probeSide(x, z, dirX, dirZ, side, navFree)
    local tyreEdge, kind = self:getTyreEdge(x, z, dirX, dirZ, side, isAsphalt, asphaltEdge, roadEdge, lineY)
    local room = self:getSideRoom(free, isObject, tyreEdge, kind)
    room.navFree, room.obstacle, room.tyreEdge, room.kind = navFree, isObject and free or nil, tyreEdge, kind

    return room
end


-- how far the vehicle may move to one side: with the tyres on the road, and with the outer
-- tyres up to VERGE_WIDTH beyond it. The body always keeps clear of obstacles; the cells of
-- the navigation map are a metre wide, an object found by the probe is where it is.
-- On a bridge the railing stands at the edge, nothing of the vehicle goes beyond that.
function RoadYield:getSideRoom(free, isObject, tyreEdge, kind)
    if kind == "bridge" then
        local room = math.min(tyreEdge, free) - self.halfWidth
        return {road = room, verge = room}
    end

    local tolerance = RoadSweep.CELL_TOLERANCE
    local body = free - self.halfWidth
    if not isObject then
        body = body + tolerance
    end

    return {
        road = math.min(tyreEdge - self.halfTrack + tolerance, body),
        verge = math.min(tyreEdge + RoadYield.VERGE_WIDTH - self.halfTrack + tolerance, body)
    }
end


-- metres to move over before the waiting place, with a trailer once more the length of the
-- combination so the trailer is beside the road as well when the tractor stops
function RoadYield:getRunUp()
    local profile = self.driver.profile
    if profile.hasTrailer then
        return RoadYield.SHIFT_LENGTH + profile.length
    end

    return RoadYield.SHIFT_LENGTH
end


-- how far the last trailer stands beside the line, nil without trailer
function RoadYield:getTrailerDeviation()
    local driver = self.driver
    local vehicle = driver.vehicle
    local rootX, _, rootZ = getWorldTranslation(vehicle.rootNode)
    local lastX, lastZ
    local lastDistance = 0
    for _, child in ipairs(vehicle.childVehicles or {}) do
        if child ~= vehicle and child.rootNode ~= nil then
            local x, _, z = getWorldTranslation(child.rootNode)
            local distance = MathUtil.vector2Length(x - rootX, z - rootZ)
            if distance > lastDistance then
                lastX, lastZ, lastDistance = x, z, distance
            end
        end
    end
    if lastX == nil then
        return nil
    end

    local path = driver.path
    local leg = path.legs[driver.legIndex]
    local headingX, headingZ = driver:getMovingDirection(leg)
    local firstIndex = driver.pathIndex
    while firstIndex > leg.first and path.s[firstIndex] > driver.pathS - lastDistance - RoadYield.SHIFT_LENGTH do
        firstIndex = firstIndex - 1
    end
    local _, _, deviation = RoadNetwork.projectOnPath(path, lastX, lastZ, firstIndex, RoadDriver.SEARCH_WINDOW, leg.first, leg.last, headingX, headingZ)

    return deviation
end


-- what was measured at a place, for the log
function RoadYield:getStationText(s)
    local station = self.stations[math.floor(s / RoadYield.STATION_STEP)]
    if station == nil then
        return "not measured"
    end
    local obstacle = station.obstacle ~= nil and string.format("%.1f m", station.obstacle) or "none"

    return string.format("at %.0f %.0f free %.1f m, obstacle %s, tyre edge %.1f m (%s)", station.x, station.z, station.navFree, obstacle,
        station.tyreEdge, station.kind)
end


-- room to the own side over a stretch: with the tyres on the roadway, and with them on the verge
function RoadYield:getRoom(fromS, toS)
    local road, verge = math.huge, math.huge
    for _, station in ipairs(self:getStations(fromS, toS)) do
        road = math.min(road, station.road)
        verge = math.min(verge, station.verge)
    end

    return math.max(0, road), math.max(0, verge)
end


-- the first place between fromS and toS where the whole combination can stand far enough to
-- the side that the other one gets past, with a few metres before it to move over; the front
-- of the vehicle at the returned position. Both together have to make up separation. A place
-- inside a junction is only taken if there is no other, one right before a bridge never.
function RoadYield:findSpot(fromS, toS, separation, isBackwards)
    local profile = self.driver.profile
    local runUp = self:getRunUp()
    local stations = self:getStations(fromS - profile.length - runUp, toS + RoadYield.BRIDGE_DISTANCE)
    local step = RoadYield.STATION_STEP
    local stationsBack = math.ceil((profile.length + runUp) / step)
    local stationsAhead = math.ceil(RoadYield.SPOT_MARGIN / step)
    -- in a bend both swing out of their lines, the other one taken as long as this one
    local swingLength = RoadBend.getSwingLength(profile)

    local junctionS, junctionShift
    local first, last, direction = 1, #stations, 1
    if isBackwards then
        first, last, direction = #stations, 1, -1
    end
    for j = first, last, direction do
        local station = stations[j]
        if station.s >= fromS and station.s <= toS and j - stationsBack >= 1 and j + stationsAhead <= #stations then
            local isWide = not self:getIsBeforeBridge(stations, j)
            for m = j - stationsBack, j + stationsAhead do
                if stations[m].verge + stations[m].otherVerge < separation + 2 * RoadBend.getSwing(swingLength, stations[m].curvature) then
                    isWide = false
                    break
                end
            end
            if isWide then
                local verge, otherVerge = math.huge, math.huge
                for m = j - stationsBack, j do
                    verge = math.min(verge, stations[m].verge)
                    otherVerge = math.min(otherVerge, stations[m].otherVerge)
                end
                -- no further onto the verge than needed, the one passing moves over a bit as well
                local share = math.clamp(otherVerge, 0, RoadEncounter.PASS_SHARE)
                local shift = math.clamp(separation - share, 0, math.max(0, verge))
                if not self:getIsInJunction(station.s) then
                    return station.s, shift
                end
                if junctionS == nil then
                    junctionS, junctionShift = station.s, shift
                end
            end
        end
    end

    return junctionS, junctionShift
end


-- how far to the side it may be on a bridge it stands on or is about to reach, else endless
function RoadYield:getBridgeRoom(s)
    local profile = self.driver.profile
    local room = math.huge
    for _, station in ipairs(self:getStations(s + profile.back, s + profile.front + RoadYield.BRIDGE_DISTANCE)) do
        if station.kind == "bridge" then
            room = math.min(room, math.max(0, station.road))
        end
    end

    return room
end


function RoadYield:getIsBeforeBridge(stations, j)
    for m = j, math.min(#stations, j + math.ceil(RoadYield.BRIDGE_DISTANCE / RoadYield.STATION_STEP)) do
        if stations[m].kind == "bridge" then
            return true
        end
    end

    return false
end


-- whether the combination would stand in a junction with its front there
function RoadYield:getIsInJunction(s)
    local profile = self.driver.profile
    for _, junction in ipairs(self.driver.path.junctions or {}) do
        if s + profile.front > junction.startS and s + profile.front - profile.length < junction.endS then
            return true
        end
    end

    return false
end


-- backs a tractor without trailer along its path to backS and holds it there
function RoadYield:updateBackOff(dt, s, backS, sideOffset)
    local driver = self.driver
    local vehicle = driver.vehicle
    local path = driver.path

    if s <= backS + RoadYield.BACK_END_DISTANCE then
        AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, true, 0, 5, RoadDriver.STOP_SPEED, false)
        return true
    end

    local tx, ty, tz, dirX, dirZ = RoadNetwork.getPathPoint(path, math.max(backS, s - RoadYield.BACK_LOOK_AHEAD), driver.pathIndex)
    tx, tz = RoadSide.getShifted(tx, tz, dirX, dirZ, sideOffset)
    RoadSteering.driveTo(driver, dt, tx, ty, tz, false, RoadYield.BACK_SPEED)

    return false
end
