-- Oncoming traffic. Two vehicles that would touch when they meet both move over to their right
-- hand side, as far as the road leaves room there, and slow down while they pass. A vehicle
-- driven by a player is expected to keep right as well but is never relied upon: the obstacle
-- scanner still stops in front of it. Where the room is not enough the vehicles stop before
-- they meet.
--
-- Sides: along the path (-dirZ, dirX) points to the right hand side of the direction of travel.
-- measureClearance gives that side as freeLeft and roadLeft.
RoadEncounter = {}
local RoadEncounter_mt = Class(RoadEncounter)

RoadEncounter.INTERVAL = 200
RoadEncounter.RANGE_MIN = 30
RoadEncounter.RANGE_MAX = 80
RoadEncounter.RANGE_TIME = 4
RoadEncounter.ONCOMING_DOT = -0.5
RoadEncounter.GAP = 0.6
RoadEncounter.NEAR_PATH = 3
RoadEncounter.SHIFT_RATE = 0.8
RoadEncounter.PASS_SPEED = 15
RoadEncounter.MOVING_SPEED = 2
RoadEncounter.MEASURE_STEP = 2


function RoadEncounter.new(driver)
    local self = setmetatable({}, RoadEncounter_mt)

    self.driver = driver
    self.timer = 0
    self.offset = 0
    self.targetOffset = 0
    self.room = math.huge
    self.partner = nil
    self.isTight = false
    self.distance = math.huge
    self.widths = {}

    return self
end


-- width of a vehicle that is not on a drive of its own, with everything attached
function RoadEncounter:getVehicleWidth(vehicle)
    local width = self.widths[vehicle]
    if width == nil then
        width = 0
        for _, child in ipairs(vehicle.childVehicles or {vehicle}) do
            if child.size ~= nil and child.size.width ~= nil then
                width = math.max(width, child.size.width)
            end
        end
        if width <= 0 then
            width = 2.5
        end
        self.widths[vehicle] = width
    end

    return width
end


-- everything that might come the other way: vehicles on a drive, and vehicles a player drives
-- or that are moving
function RoadEncounter:getOthers()
    local others = {}
    local own = self.driver.vehicle

    for vehicle, driver in pairs(LivingRoads.drivers) do
        if driver ~= self.driver and driver.state == RoadDriver.STATE_DRIVE and driver.path ~= nil then
            local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
            local dirX, dirZ = driver:getMovingDirection(driver.path.legs[driver.legIndex])
            table.insert(others, {vehicle = vehicle, driver = driver, x = x, z = z, dirX = dirX, dirZ = dirZ, width = driver.profile.width})
        end
    end

    local vehicleSystem = g_currentMission.vehicleSystem
    for _, vehicle in ipairs(vehicleSystem ~= nil and vehicleSystem.vehicles or {}) do
        if vehicle ~= own and vehicle.rootVehicle == vehicle and LivingRoads.drivers[vehicle] == nil and vehicle.rootNode ~= nil
            and not vehicle.isDeleted then
            local isDriven = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()
            if isDriven or vehicle:getLastSpeed() > RoadEncounter.MOVING_SPEED then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                local dirX, _, dirZ = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
                if (vehicle.movingDirection or 1) < 0 then
                    dirX, dirZ = -dirX, -dirZ
                end
                local length = MathUtil.vector2Length(dirX, dirZ)
                if length > 0.001 then
                    table.insert(others, {vehicle = vehicle, x = x, z = z, dirX = dirX / length, dirZ = dirZ / length,
                        width = self:getVehicleWidth(vehicle)})
                end
            end
        end
    end

    return others
end


-- the nearest vehicle coming the other way on the path ahead that would touch this one
function RoadEncounter:findOncoming(path, s, index, range)
    local profile = self.driver.profile
    local best

    for _, other in ipairs(self:getOthers()) do
        local reach = range + profile.length
        if MathUtil.vector2Length(other.x - path.x[index], other.z - path.z[index]) < reach then
            local bestI, bestDistance = nil, math.huge
            local i = index
            while i > 1 and path.s[i] > s - profile.length do
                i = i - 1
            end
            while i <= path.numPoints and path.s[i] <= s + range do
                local distance = MathUtil.vector2Length(other.x - path.x[i], other.z - path.z[i])
                if distance < bestDistance then
                    bestI, bestDistance = i, distance
                end
                i = i + 1
            end

            if bestI ~= nil then
                local dirX, dirZ = RoadNetwork.getPathHeading(path, bestI)
                local rightX, rightZ = -dirZ, dirX
                local lateral = (other.x - path.x[bestI]) * rightX + (other.z - path.z[bestI]) * rightZ
                local separation = (profile.width + other.width) * 0.5 + RoadEncounter.GAP
                local distance = path.s[bestI] - s
                if other.dirX * dirX + other.dirZ * dirZ < RoadEncounter.ONCOMING_DOT and math.abs(lateral) < separation + RoadEncounter.NEAR_PATH
                    and (best == nil or distance < best.distance) then
                    other.index, other.distance, other.lateral, other.separation = bestI, distance, lateral, separation
                    best = other
                end
            end
        end
    end

    return best
end


-- room to the right of the path from here to beyond the meeting point, for the bodies against
-- anything blocking and for the tyres against the edge of the roadway
function RoadEncounter:measureRoom(path, index, lastIndex)
    local network = LivingRoads.roadNetwork
    if network == nil then
        return 0
    end

    local points = {}
    local lastS = -math.huge
    for i = index, math.min(lastIndex, path.numPoints) do
        if path.s[i] - lastS >= RoadEncounter.MEASURE_STEP then
            table.insert(points, {path.x[i], path.z[i]})
            lastS = path.s[i]
        end
    end
    if #points < 2 then
        return 0
    end

    local clearance = network:measureClearance(points)
    local profile = self.driver.profile
    local track = profile.width
    for _, unit in ipairs(profile.units or {}) do
        track = math.max(track, unit.track or 0)
    end
    track = math.min(track, profile.width)

    local room = math.huge
    for k = 1, #points do
        room = math.min(room, clearance.freeLeft[k] - profile.width * 0.5)
        if clearance.isOnRoad[k] then
            room = math.min(room, clearance.roadLeft[k] - track * 0.5)
        end
    end

    return math.max(0, room + RoadSweep.CELL_TOLERANCE)
end


-- how far to the right the vehicle should be, the speed it may pass with, and the vehicle the
-- obstacle scanner may leave out because both have agreed on enough room
function RoadEncounter:update(dt, path, s, index, speed)
    self.timer = self.timer - dt
    if self.timer <= 0 then
        self.timer = RoadEncounter.INTERVAL
        self:plan(path, s, index, speed)
    end

    local step = RoadEncounter.SHIFT_RATE * dt * 0.001
    self.offset = self.offset + math.clamp(self.targetOffset - self.offset, -step, step)

    local partner = self.partner
    local maxSpeed
    if partner ~= nil then
        maxSpeed = RoadEncounter.PASS_SPEED
    end

    local ignore
    if partner ~= nil and partner.driver ~= nil and not self.isTight then
        ignore = partner.vehicle
    end

    return self.offset, maxSpeed, ignore
end


function RoadEncounter:plan(path, s, index, speed)
    local range = math.clamp(RoadEncounter.RANGE_MIN + RoadEncounter.RANGE_TIME * 2 * speed, RoadEncounter.RANGE_MIN, RoadEncounter.RANGE_MAX)
    local partner = self:findOncoming(path, s, index, range)
    local previous = self.partner
    self.partner = nil
    self.isTight = false
    self.targetOffset = 0
    self.distance = math.huge
    if partner == nil then
        self.room = math.huge
        return
    end

    -- the other vehicle as it was before it moved over: its own shift goes to our left
    local otherShift = 0
    if partner.driver ~= nil and partner.driver.encounter ~= nil then
        otherShift = partner.driver.encounter.offset
    end
    local need = partner.separation + partner.lateral + otherShift
    if need <= 0 then
        return
    end

    if previous == nil or previous.vehicle ~= partner.vehicle then
        local lastIndex = partner.index
        local lastS = path.s[partner.index] + self.driver.profile.length
        while lastIndex < path.numPoints and path.s[lastIndex] < lastS do
            lastIndex = lastIndex + 1
        end
        self.room = self:measureRoom(path, index, lastIndex)
    end

    -- a vehicle on a drive takes half, less where it has no room; anyone else is not counted on
    local share = need
    if partner.driver ~= nil then
        local otherRoom = math.huge
        if partner.driver.encounter ~= nil then
            otherRoom = partner.driver.encounter.room
        end
        share = need - math.min(otherRoom, need * 0.5)
    end

    self.partner = partner
    self.distance = partner.distance
    self.targetOffset = math.min(share, self.room)
    self.isTight = share > self.room

    if LivingRoads.debug and (previous == nil or previous.vehicle ~= partner.vehicle) then
        print(string.format("[LivingRoads] %s meets %s in %.0f m: needs %.1f m to the right, room %.1f m%s",
            self.driver.vehicle:getName(), partner.vehicle:getName(), partner.distance, share, self.room, self.isTight and ", too tight" or ""))
    end
end
