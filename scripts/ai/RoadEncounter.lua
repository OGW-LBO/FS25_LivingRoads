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
RoadEncounter.RETURN_MARGIN = 2
RoadEncounter.TRAILER_TIMEOUT = 15000
-- the trailer of the waiting one may lag behind by no more than the margin the obstacle
-- scanner of the passing one keeps, else that one stops in front of it
RoadEncounter.TRAILER_TOLERANCE = 0.3
-- close to its place the waiting one stops, also when it only creeps on
RoadEncounter.WAIT_NEAR = 2
RoadEncounter.PASS_STUCK_TIME = 10000
-- held up that long by the passing one itself, the waiting one gets no further
RoadEncounter.PARTNER_BLOCK_TIME = 5000
-- braking from road speed takes longer in the game than on paper
RoadEncounter.LEAD_BRAKING_FACTOR = 1.5

RoadEncounter.ROLE_WAIT = 1
RoadEncounter.ROLE_BACK = 2
RoadEncounter.ROLE_BLOCKED = 3
RoadEncounter.ROLE_PASS = 4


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
    self.holdS = nil
    self:clearRole()

    return self
end


function RoadEncounter:clearRole()
    self.role = nil
    self.roleVehicle = nil
    self.roleOffset = 0
    self.stopS = nil
    self.backS = nil
    self.nearTime = 0
    self.haltS = nil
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


-- the nearest vehicle coming the other way on the path ahead that would touch this one, or
-- that is still beside it; a negative distance means its front is already behind ours
function RoadEncounter:findOncoming(path, s, index, range)
    local profile = self.driver.profile
    local best

    for _, other in ipairs(self:getOthers()) do
        local behind = profile.length + other.length
        if MathUtil.vector2Length(other.x - path.x[index], other.z - path.z[index]) < range + behind then
            local bestI, bestDistance = nil, math.huge
            local i = index
            while i > 1 and path.s[i] > s - behind do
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
                if other.dirX * dirX + other.dirZ * dirZ < RoadEncounter.ONCOMING_DOT and bestDistance < separation + RoadEncounter.NEAR_PATH
                    and distance > -behind and (best == nil or distance < best.distance) then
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
    result.stopS = self.stopS or self.holdS
    -- stopped short of the shift it may roll on into the margin of the wider place
    if self.role == RoadEncounter.ROLE_WAIT and not self:getIsShifted() then
        result.stopS = self.stopS + RoadYield.SPOT_MARGIN
    end
    if self.haltS ~= nil then
        result.stopS = math.min(result.stopS, self.haltS)
    end
    result.backS = self.backS
    result.ignore = nil
    local partner = self.partner
    if partner ~= nil and partner.driver ~= nil then
        -- the waiting one may ignore the other as long as that one holds back as agreed
        local other = partner.driver.encounter
        local isHeldBack = self.role == RoadEncounter.ROLE_WAIT and other.holdS ~= nil and partner.driver.pathS <= other.holdS + 0.5
        if not self.isTight or isHeldBack then
            result.ignore = partner.vehicle
        end
    end

    return result
end


function RoadEncounter:plan(path, s, index, speed)
    local range = math.clamp(RoadEncounter.RANGE_MIN + RoadEncounter.RANGE_TIME * 2 * speed, RoadEncounter.RANGE_MIN, RoadEncounter.RANGE_MAX)
    if self.role ~= nil then
        range = RoadEncounter.RANGE_MAX
    end
    local partner = self:findOncoming(path, s, index, range)
    local other = partner ~= nil and partner.driver ~= nil and partner.driver.encounter or nil
    local ownVehicle = self.driver.vehicle
    if self.role ~= nil and (partner == nil or partner.vehicle ~= self.roleVehicle) then
        local agreed = self:getAgreedPartner()
        if agreed ~= nil then
            self:planAgreed(s, agreed)
            return
        end
        self:clearRole()
    elseif partner == nil or (self.role ~= nil and other ~= nil and other.roleVehicle ~= ownVehicle) then
        self:clearRole()
    end

    self.partner = nil
    self.isTight = false
    self.usesVerge = false
    self.speed = nil
    self.holdS = nil
    self.targetOffset = 0
    if partner == nil then
        self.roadRoom, self.vergeRoom = math.huge, math.huge
        return
    end

    -- the other one as it was before it moved over, its own shift goes to our left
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

    if self.role ~= nil and self.role ~= RoadEncounter.ROLE_PASS then
        self:planMakingWay(s)
        return
    end

    -- each takes half, more where the other has not got the room; one that passes somebody
    -- else keeps the line agreed there, the whole rest is ours
    local share = need
    local isPassingOther = self.role == nil and other ~= nil and other.role == RoadEncounter.ROLE_PASS and other.roleVehicle ~= ownVehicle
    if self.role == RoadEncounter.ROLE_PASS then
        -- held up on its way over, the waiting one may stand short of its line
        share = math.max(0, need - math.min(other.roleOffset, other.offset))
    elseif isPassingOther then
        share = math.max(0, need - other.offset)
    elseif other ~= nil then
        share = math.max(need * 0.5, need - other.vergeRoom)
    end
    self.targetOffset = math.min(share, self.vergeRoom)
    if self.role == RoadEncounter.ROLE_PASS and partner.distance > RoadYield.SHIFT_LENGTH + RoadYield.SPOT_MARGIN + self.driver.profile.front then
        self.targetOffset = 0
    end
    -- side by side no further over than we already are, back to the middle once our front is
    -- past its end, the trailer follows later anyway
    if partner.distance <= 0 then
        self.targetOffset = math.min(self.targetOffset, self.offset)
        self.isTight = false
    end
    if partner.distance < -partner.length - RoadEncounter.RETURN_MARGIN then
        self.targetOffset = 0
    end
    self.usesVerge = share > self.roadRoom
    self.isTight = share > self.vergeRoom

    if isPassingOther then
        -- no room for all of it: stay back until it is through, then the two of us sort it out
        if self.isTight then
            self.holdS = partnerS - self.driver.profile.front - RoadDriver.STOP_GAP
        end
    elseif self.isTight and self.role == nil and partner.distance > 0 then
        self:decide(s, partner, other)
        if self.role ~= RoadEncounter.ROLE_PASS then
            self:planMakingWay(s)
            return
        end
    end

    -- passing one that makes way: hold back until it stands where it was sent to, far enough
    -- off that it does not see us as obstacle and we can still move over once it is there
    local passState
    if self.role == RoadEncounter.ROLE_PASS then
        passState = "passes"
        if not other:getIsInPlace() then
            self.isTight = true
            passState = "holds back"
            if other.role == RoadEncounter.ROLE_WAIT then
                local spotS = partnerS - (other.stopS - other.driver.pathS)
                self.holdS = spotS - RoadYield.SHIFT_LENGTH - RoadYield.SPOT_MARGIN - self.driver.profile.front - RoadDriver.STOP_GAP
            end
        elseif self.isTight then
            passState = "too tight to pass"
        end
    end
    if passState ~= self.passState and passState ~= nil and LivingRoads.debug then
        print(string.format("[LivingRoads] %s %s %s, needs %.1f m to the right, room %.1f m", self.driver.vehicle:getName(), passState,
            partner.vehicle:getName(), share, self.vergeRoom))
    end
    self.passState = passState
    self:checkPassStuck(passState, partner, other)

    self.speed = RoadEncounter.PASS_SPEED
    if self.usesVerge or self.isTight or self.role ~= nil or (other ~= nil and (other.usesVerge or other.isTight)) then
        self.speed = RoadEncounter.VERGE_SPEED
    end
end


-- waiting or backing up: over to the right once at the waiting place, which was checked to be
-- wide enough from a few metres before it; stuck: as far as the road allows
function RoadEncounter:planMakingWay(s)
    local shift = RoadYield.SHIFT_LENGTH
    self.targetOffset = 0
    if self.driver.vehicle:getLastSpeed() < RoadEncounter.MOVING_SPEED * 0.5 then
        self.standingTime = (self.standingTime or 0) + RoadEncounter.INTERVAL
    else
        self.standingTime = 0
    end
    if self.role == RoadEncounter.ROLE_WAIT then
        if s >= self.stopS - self.driver.profile.length - self.yield:getRunUp() then
            self.targetOffset = self.roleOffset
        end
        -- creeping on close to its place for long: it is stopped where it is, the passing one
        -- only goes once it stands
        if s >= self.stopS - RoadEncounter.WAIT_NEAR then
            self.nearTime = (self.nearTime or 0) + RoadEncounter.INTERVAL
            if self.nearTime > RoadEncounter.TRAILER_TIMEOUT and self.haltS == nil then
                self.haltS = s
            end
        end
    elseif self.role == RoadEncounter.ROLE_BACK then
        if s <= self.backS + shift + RoadYield.SPOT_MARGIN then
            self.targetOffset = self.roleOffset
        end
    else
        self.targetOffset = math.min(self.roleOffset, self.vergeRoom)
    end
    self.speed = RoadEncounter.VERGE_SPEED
    self.isTight = true
end


-- standing where it was sent to and really moved over; stopped a little short counts as well
function RoadEncounter:getIsShifted()
    return self.offset >= self.roleOffset - 0.2 and (self.driver.deviation or 0) >= self.roleOffset - 0.5
end


function RoadEncounter:getIsInPlace()
    local driver = self.driver
    local s = driver.pathS
    local isShifted = self:getIsShifted()
    if self.role == RoadEncounter.ROLE_WAIT then
        -- it has to stand, rolling on it can still move into the way of the passing one
        local isStanding = driver.vehicle:getLastSpeed() < RoadEncounter.MOVING_SPEED * 0.5
        if isStanding and driver:getIsHeldBy(self.roleVehicle, RoadEncounter.PARTNER_BLOCK_TIME) then
            return true
        end
        if not isShifted or not isStanding then
            return false
        end
        -- the trailer has to be beside the road too, unless it does not get there at all
        local trailerDeviation = self.yield:getTrailerDeviation()
        return trailerDeviation == nil or trailerDeviation >= self.roleOffset - RoadEncounter.TRAILER_TOLERANCE
            or (self.standingTime or 0) > RoadEncounter.TRAILER_TIMEOUT
    elseif self.role == RoadEncounter.ROLE_BACK then
        return isShifted and s <= self.backS + 1
    end

    return false
end


-- too narrow to pass: one of the two decides for both. The one with the nearer wider place
-- waits there, else a tractor without trailer backs up to one, else both stay where they are.
function RoadEncounter:decide(s, partner, other)
    local ownVehicle = self.driver.vehicle
    local margin = RoadDriver.STOP_GAP + 2 * RoadYield.SPOT_MARGIN
    local separation = partner.separation
    local otherS = other ~= nil and other.driver.pathS or nil

    -- a place both can still brake for first, else one closer that is only reached a bit short
    local spotS, spotVerge, otherSpot, otherVerge
    local ownDistance, otherDistance = math.huge, math.huge
    for _, withBraking in ipairs({true, false}) do
        spotS, spotVerge = self.yield:findSpot(s + self:getSpotLead(withBraking), s + partner.distance - margin, separation, false)
        ownDistance = spotS ~= nil and spotS - s or math.huge
        if other ~= nil then
            otherSpot, otherVerge = other.yield:findSpot(otherS + other:getSpotLead(withBraking), otherS + partner.distance - margin, separation, false)
            otherDistance = otherSpot ~= nil and otherSpot - otherS or math.huge
        end
        if ownDistance < math.huge or otherDistance < math.huge then
            break
        end
    end

    if ownDistance < math.huge or otherDistance < math.huge then
        if ownDistance < otherDistance or (ownDistance == otherDistance and ownVehicle.rootNode < partner.vehicle.rootNode) then
            self:setRole(RoadEncounter.ROLE_WAIT, partner.vehicle, spotVerge, spotS)
            if other ~= nil then
                other:setRole(RoadEncounter.ROLE_PASS, ownVehicle, 0)
            end
        else
            other:setRole(RoadEncounter.ROLE_WAIT, ownVehicle, otherVerge, otherSpot)
            self:setRole(RoadEncounter.ROLE_PASS, partner.vehicle, 0)
        end
        return
    end

    if self:tryBackingUp(s, separation, partner.vehicle) then
        if other ~= nil then
            other:setRole(RoadEncounter.ROLE_PASS, ownVehicle, 0)
        end
        return
    end
    if other ~= nil and other:tryBackingUp(otherS, separation, ownVehicle) then
        self:setRole(RoadEncounter.ROLE_PASS, partner.vehicle, 0)
        return
    end

    self:setRole(RoadEncounter.ROLE_BLOCKED, partner.vehicle, self.vergeRoom)
    if other ~= nil then
        local _, otherRoom = other.yield:getRoom(otherS, otherS + partner.distance)
        other:setRole(RoadEncounter.ROLE_BLOCKED, ownVehicle, otherRoom)
    end
    local path = self.driver.path
    print(string.format("[LivingRoads] %s and %s cannot pass each other at %.0f %.0f, no wider place near", ownVehicle:getName(),
        partner.vehicle:getName(), path.x[partner.index], path.z[partner.index]))
end


-- a waiting place has to lie far enough ahead to move over on the way there, a vehicle that
-- has already stopped cannot move sideways any more. The run up is driven at verge speed, so a
-- fast one also needs the way to brake down to it.
function RoadEncounter:getSpotLead(withBraking)
    local lead = self.driver.profile.length + self.yield:getRunUp()
    if withBraking then
        local speed = self.driver.vehicle:getLastSpeed() / 3.6
        local slowSpeed = RoadEncounter.VERGE_SPEED / 3.6
        local braking = math.max(0, speed * speed - slowSpeed * slowSpeed) / (2 * RoadDriver.DECELERATION)
        lead = lead + braking * RoadEncounter.LEAD_BRAKING_FACTOR
    end

    return lead
end


-- only a tractor without trailer backs up, at most BACK_DISTANCE along its own path, and on
-- past the wider place by the few metres it needs to move over
function RoadEncounter:tryBackingUp(s, separation, otherVehicle)
    local profile = self.driver.profile
    if profile.hasTrailer then
        return false
    end

    local spotS, verge = self.yield:findSpot(math.max(profile.length, s - RoadYield.BACK_DISTANCE + RoadYield.SHIFT_LENGTH), s, separation, true)
    if spotS == nil then
        return false
    end
    self:setRole(RoadEncounter.ROLE_BACK, otherVehicle, verge, spotS - RoadYield.SHIFT_LENGTH)

    return true
end


function RoadEncounter:setRole(role, vehicle, offset, spotS)
    local isNew = role ~= self.role or vehicle ~= self.roleVehicle
    self.role = role
    self.roleVehicle = vehicle
    self.roleOffset = offset
    self.stopS = role == RoadEncounter.ROLE_WAIT and spotS or nil
    self.backS = role == RoadEncounter.ROLE_BACK and spotS or nil
    -- where it was stopped belongs to the place it waited at before
    self.nearTime = 0
    self.haltS = nil

    if isNew and LivingRoads.debug then
        self:printRole(spotS)
    end
end
