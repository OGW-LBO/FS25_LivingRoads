-- Making way: the room beside the path, places wide enough for two to pass, backing a tractor
-- to such a place, and the sign-up with the traffic of the game so its cars brake for us.
--
-- Sides: along the path (-dirZ, dirX) points to the right hand side of the direction of travel.
-- measureClearance gives that side as freeLeft, roadLeft and asphaltLeft.
RoadYield = {}
local RoadYield_mt = Class(RoadYield)

RoadYield.STATION_STEP = 2
RoadYield.SPOT_MARGIN = 3
RoadYield.SHIFT_LENGTH = 8
RoadYield.BACK_DISTANCE = 30
RoadYield.BACK_LOOK_AHEAD = 4
RoadYield.BACK_SPEED = 5
RoadYield.BACK_END_DISTANCE = 0.5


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

    return self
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
        local points, hint = {}, nil
        local lastK = math.floor(path.length / step)
        for k = math.max(0, missingFirst - 1), math.min(lastK, missingLast + 1) do
            local x, _, z, _, _, index = RoadNetwork.getPathPoint(path, k * step, hint)
            hint = index
            table.insert(points, {x, z})
        end
        local clearance = network:measureClearance(points)
        local offset = math.max(0, missingFirst - 1) - 1
        local tolerance = RoadSweep.CELL_TOLERANCE
        for k = missingFirst, missingLast do
            local i = k - offset
            local tyreEdge = clearance.roadLeft[i]
            if clearance.isAsphalt[i] then
                tyreEdge = clearance.asphaltLeft[i]
            end
            local rightFree = clearance.freeLeft[i]
            self.stations[k] = {
                s = k * step,
                road = math.min(tyreEdge - self.halfTrack, rightFree - self.halfWidth) + tolerance,
                verge = rightFree - self.halfWidth + tolerance,
                width = rightFree + clearance.freeRight[i] + 2 * tolerance
            }
        end
    end

    local list = {}
    for k = first, last do
        table.insert(list, self.stations[k])
    end

    return list
end


-- room to the right over a stretch: with the tyres on the roadway, and with them on the verge
function RoadYield:getRoom(fromS, toS)
    local road, verge = math.huge, math.huge
    for _, station in ipairs(self:getStations(fromS, toS)) do
        road = math.min(road, station.road)
        verge = math.min(verge, station.verge)
    end

    return math.max(0, road), math.max(0, verge)
end


-- the first place between fromS and toS where the whole combination can stand with room for
-- a vehicle of otherWidth beside it, with a few metres before it to move over; the front of
-- the vehicle at the returned position
function RoadYield:findSpot(fromS, toS, otherWidth, isBackwards)
    local profile = self.driver.profile
    local needed = profile.width + otherWidth + RoadEncounter.GAP
    local stations = self:getStations(fromS - profile.length - RoadYield.SHIFT_LENGTH, toS + RoadYield.SPOT_MARGIN)
    local step = RoadYield.STATION_STEP
    local stationsBack = math.ceil((profile.length + RoadYield.SHIFT_LENGTH) / step)
    local stationsAhead = math.ceil(RoadYield.SPOT_MARGIN / step)

    local first, last, direction = 1, #stations, 1
    if isBackwards then
        first, last, direction = #stations, 1, -1
    end
    for j = first, last, direction do
        local station = stations[j]
        if station.s >= fromS and station.s <= toS and j - stationsBack >= 1 and j + stationsAhead <= #stations then
            local isWide = true
            for m = j - stationsBack, j + stationsAhead do
                if stations[m].width < needed then
                    isWide = false
                    break
                end
            end
            if isWide then
                local verge = math.huge
                for m = j - stationsBack, j do
                    verge = math.min(verge, stations[m].verge)
                end
                return station.s, math.max(0, verge)
            end
        end
    end

    return nil
end


-- backs a tractor without trailer along its path to backS and holds it there
function RoadYield:updateBackOff(dt, s, backS, sideOffset)
    local driver = self.driver
    local vehicle = driver.vehicle
    local path = driver.path
    local node = vehicle:getAIRootNode()

    if s <= backS + RoadYield.BACK_END_DISTANCE then
        AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, true, 0, 5, RoadDriver.STOP_SPEED, false)
        return true
    end

    local tx, ty, tz, dirX, dirZ = RoadNetwork.getPathPoint(path, math.max(backS, s - RoadYield.BACK_LOOK_AHEAD), driver.pathIndex)
    tx, tz = tx - dirZ * sideOffset, tz + dirX * sideOffset
    local lx, _, lz = worldToLocal(node, tx, ty, tz)
    AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, false, lx, lz, RoadYield.BACK_SPEED, false)

    return false
end


-- the cars of the game only brake for what is signed up with their traffic system, the game
-- does that for every vehicle a player sits in
local function setTrafficPlayer(vehicle, isAdded)
    local trafficSystem = g_currentMission.trafficSystem
    if trafficSystem == nil or trafficSystem.trafficSystemId == nil or trafficSystem.trafficSystemId == 0 then
        return
    end
    if vehicle.components == nil or vehicle.components[1] == nil then
        return
    end

    local node = vehicle.components[1].node
    if isAdded and vehicle.livingRoadsTrafficNode == nil then
        addTrafficSystemPlayer(trafficSystem.trafficSystemId, node)
        vehicle.livingRoadsTrafficNode = node
    elseif not isAdded and vehicle.livingRoadsTrafficNode ~= nil then
        removeTrafficSystemPlayer(trafficSystem.trafficSystemId, vehicle.livingRoadsTrafficNode)
        vehicle.livingRoadsTrafficNode = nil
    end
end


-- the whole combination; a vehicle a player has just got into stays signed up, the game has
-- done that itself
function RoadYield.setTrafficCombination(rootVehicle, isAdded)
    for _, vehicle in ipairs(rootVehicle.childVehicles or {rootVehicle}) do
        local isEntered = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()
        if isAdded or not isEntered then
            setTrafficPlayer(vehicle, isAdded)
        else
            vehicle.livingRoadsTrafficNode = nil
        end
    end
end
