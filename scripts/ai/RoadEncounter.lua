-- Oncoming traffic. Two vehicles that would touch when they meet both move over to their right
-- hand side and slow down while they pass: on the roadway where it is wide enough, with the
-- wheels on the verge at walking pace where it is not. Where even that is too narrow, one of
-- them waits at a wider place ahead, or a tractor without trailer backs up to one. A vehicle
-- driven by a player is never relied upon to make way, the obstacle scanner still stops in
-- front of it.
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
RoadEncounter.VERGE_SPEED = 6
RoadEncounter.MOVING_SPEED = 2

RoadEncounter.ROLE_WAIT = 1
RoadEncounter.ROLE_BACK = 2
RoadEncounter.ROLE_BLOCKED = 3


function RoadEncounter.new(driver)
    local self = setmetatable({}, RoadEncounter_mt)

    self.driver = driver
    self.yield = RoadYield.new(driver)
    self.timer = 0
    self.offset = 0
    self.targetOffset = 0
    self.partner = nil
    self.isTight = false
    self.usesVerge = false
    self.roadRoom = math.huge
    self.vergeRoom = math.huge
    self.sizes = {}
    self.result = {offset = 0}
    self:clearRole()

    return self
end


function RoadEncounter:clearRole()
    self.role = nil
    self.roleVehicle = nil
    self.roleOffset = 0
    self.stopS = nil
    self.backS = nil
    self.spotDistance = math.huge
end


-- width and length of a vehicle that is not on a drive of its own, with everything attached
function RoadEncounter:getVehicleSize(vehicle)
    local size = self.sizes[vehicle]
    if size == nil then
        size = {width = 0, length = 0}
        for _, child in ipairs(vehicle.childVehicles or {vehicle}) do
            if child.size ~= nil and child.size.width ~= nil then
                size.width = math.max(size.width, child.size.width)
                size.length = size.length + (child.size.length or 0)
            end
        end
        if size.width <= 0 then
            size.width, size.length = 2.5, 5
        end
        self.sizes[vehicle] = size
    end

    return size
end


-- everything that might come the other way: vehicles on a drive, and vehicles a player drives
-- or that are moving
function RoadEncounter:getOthers()
    local others = {}
    local own = self.driver.vehicle

    for vehicle, driver in pairs(LivingRoads.drivers) do
        if driver ~= self.driver and driver.state == RoadDriver.STATE_DRIVE and driver.path ~= nil and driver.encounter ~= nil then
            local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
            local dirX, dirZ = driver:getMovingDirection(driver.path.legs[driver.legIndex])
            table.insert(others, {vehicle = vehicle, driver = driver, x = x, z = z, dirX = dirX, dirZ = dirZ, speed = vehicle:getLastSpeed(),
                width = driver.profile.width, length = driver.profile.length})
        end
    end

    local vehicleSystem = g_currentMission.vehicleSystem
    for _, vehicle in ipairs(vehicleSystem ~= nil and vehicleSystem.vehicles or {}) do
        if vehicle ~= own and vehicle.rootVehicle == vehicle and LivingRoads.drivers[vehicle] == nil and vehicle.rootNode ~= nil
            and not vehicle.isDeleted then
            local isDriven = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()
            local speed = vehicle:getLastSpeed()
            if isDriven or speed > RoadEncounter.MOVING_SPEED then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                local dirX, _, dirZ = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
                if (vehicle.movingDirection or 1) < 0 then
                    dirX, dirZ = -dirX, -dirZ
                end
                local length = MathUtil.vector2Length(dirX, dirZ)
                if length > 0.001 then
                    local size = self:getVehicleSize(vehicle)
                    table.insert(others, {vehicle = vehicle, x = x, z = z, dirX = dirX / length, dirZ = dirZ / length, speed = speed,
                        width = size.width, length = size.length})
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
        if MathUtil.vector2Length(other.x - path.x[index], other.z - path.z[index]) < range + profile.length then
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
                local lateral = (other.x - path.x[bestI]) * -dirZ + (other.z - path.z[bestI]) * dirX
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


-- how far to the right the vehicle should be, the speed it may pass with, where it has to
-- stop or back up to, and the vehicle the obstacle scanner may leave out
function RoadEncounter:update(dt, path, s, index, speed)
    self.timer = self.timer - dt
    if self.timer <= 0 then
        self.timer = RoadEncounter.INTERVAL
        self:plan(path, s, index, speed)
    end

    local step = RoadEncounter.SHIFT_RATE * dt * 0.001
    self.offset = self.offset + math.clamp(self.targetOffset - self.offset, -step, step)

    local result = self.result
    result.offset = self.offset
    result.speed = self.speed
    result.stopS = self.stopS
    result.backS = self.backS
    result.ignore = nil
    if self.partner ~= nil and self.partner.driver ~= nil and not self.isTight then
        result.ignore = self.partner.vehicle
    end

    return result
end


function RoadEncounter:plan(path, s, index, speed)
    local range = math.clamp(RoadEncounter.RANGE_MIN + RoadEncounter.RANGE_TIME * 2 * speed, RoadEncounter.RANGE_MIN, RoadEncounter.RANGE_MAX)
    local partner = self:findOncoming(path, s, index, range)
    if partner == nil or (self.roleVehicle ~= nil and partner.vehicle ~= self.roleVehicle) then
        self:clearRole()
    end

    self.partner = nil
    self.isTight = false
    self.usesVerge = false
    self.speed = nil
    self.targetOffset = 0
    if partner == nil then
        self.roadRoom, self.vergeRoom = math.huge, math.huge
        return
    end

    -- the other one as it was before it moved over, its own shift goes to our left
    local other = partner.driver ~= nil and partner.driver.encounter or nil
    local need = partner.separation + partner.lateral + (other ~= nil and other.offset or 0)
    if need <= 0 and self.role == nil then
        return
    end
    self.partner = partner

    -- room where the two will be side by side: round a vehicle that stands, else all the way to it
    local partnerS = path.s[partner.index]
    local fromS = s
    if partner.speed < RoadEncounter.MOVING_SPEED then
        fromS = math.max(s, partnerS - RoadYield.SPOT_MARGIN)
    end
    self.roadRoom, self.vergeRoom = self.yield:getRoom(fromS, partnerS + partner.length)

    -- both waiting for each other: the one with the higher node goes
    if self.role == RoadEncounter.ROLE_WAIT and other ~= nil and other.role == RoadEncounter.ROLE_WAIT
        and self.driver.vehicle.rootNode > partner.vehicle.rootNode then
        self:clearRole()
    end
    -- on the way to the waiting place only as far over as the road allows until there, backing
    -- up straight and moving over once there
    if self.role ~= nil then
        self.targetOffset = self.roleOffset
        self.speed = RoadEncounter.VERGE_SPEED
        self.isTight = true
        if self.role == RoadEncounter.ROLE_WAIT and s < self.stopS - 1 then
            local _, verge = self.yield:getRoom(s, self.stopS)
            self.targetOffset = math.min(self.roleOffset, verge)
        elseif self.role == RoadEncounter.ROLE_BACK and s > self.backS + 1 then
            self.targetOffset = 0
        end
        return
    end

    -- each takes half, more where the other has not got the room
    local share = need
    local otherMakesWay = other ~= nil and (other.role == RoadEncounter.ROLE_WAIT or other.role == RoadEncounter.ROLE_BACK)
    if otherMakesWay then
        share = math.max(0, need - other.roleOffset)
    elseif other ~= nil then
        share = math.max(need * 0.5, need - other.vergeRoom)
    end

    self.speed = RoadEncounter.PASS_SPEED
    if share <= self.roadRoom then
        self.targetOffset = share
    elseif share <= self.vergeRoom then
        self.targetOffset = share
        self.usesVerge = true
    else
        self.targetOffset = self.vergeRoom
        self.isTight = true
        if not otherMakesWay then
            self:chooseRole(s, partner, other)
        end
    end

    if self.usesVerge or self.isTight or (other ~= nil and (other.usesVerge or other.isTight)) then
        self.speed = RoadEncounter.VERGE_SPEED
    end
end


-- too narrow to pass here: wait at a wider place ahead, back up to one, or give up
function RoadEncounter:chooseRole(s, partner, other)
    local path = self.driver.path
    local profile = self.driver.profile
    local ownNode, otherNode = self.driver.vehicle.rootNode, partner.vehicle.rootNode
    local toS = path.s[partner.index] - 2 * RoadYield.SPOT_MARGIN

    local spotS, spotVerge = self.yield:findSpot(s, toS, partner.width, false)
    self.spotDistance = spotS ~= nil and spotS - s or math.huge

    local isWaiting = false
    if spotS ~= nil then
        local otherDistance = other ~= nil and other.spotDistance or math.huge
        isWaiting = self.spotDistance < otherDistance or (self.spotDistance == otherDistance and ownNode < otherNode)
    end
    if isWaiting then
        self:setRole(RoadEncounter.ROLE_WAIT, partner, spotVerge)
        self.stopS = spotS
        return
    end
    if other ~= nil and other.spotDistance < math.huge then
        return
    end

    -- nowhere to wait ahead: a tractor without trailer backs up, of two the lower node
    local otherBacks = other ~= nil and not other.driver.profile.hasTrailer and other.driver.vehicle.rootNode < ownNode
    if not profile.hasTrailer and not otherBacks then
        local backS, backVerge = self.yield:findSpot(math.max(path.s[1] + profile.length, s - RoadYield.BACK_DISTANCE), s, partner.width, true)
        if backS ~= nil then
            self:setRole(RoadEncounter.ROLE_BACK, partner, backVerge)
            self.backS = backS
            return
        end
    end

    if other == nil or (other.role ~= RoadEncounter.ROLE_BACK and not otherBacks) then
        self:setRole(RoadEncounter.ROLE_BLOCKED, partner, self.vergeRoom)
        local x, z = path.x[partner.index], path.z[partner.index]
        print(string.format("[LivingRoads] %s and %s cannot pass each other at %.0f %.0f, no wider place near", self.driver.vehicle:getName(),
            partner.vehicle:getName(), x, z))
    end
end


function RoadEncounter:setRole(role, partner, offset)
    self.role = role
    self.roleVehicle = partner.vehicle
    self.roleOffset = offset

    if LivingRoads.debug then
        local names = {"waits", "backs up", "is stuck"}
        print(string.format("[LivingRoads] %s %s for %s, %.1f m to the right", self.driver.vehicle:getName(), names[role], partner.vehicle:getName(), offset))
    end
end
