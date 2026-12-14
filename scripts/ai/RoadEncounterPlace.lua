-- Too narrow for two: who makes way, and where.
RoadEncounter.FOLLOWER_DISTANCE = 15
RoadEncounter.ASIDE_SHIFT = 0.5


-- too narrow to pass: one of the two decides for both. The one with the nearer wider place
-- waits there, else a tractor without trailer backs up to one, else both stay where they are.
function RoadEncounter:decide(s, partner, other)
    local ownVehicle = self.driver.vehicle
    local margin = RoadDriver.STOP_GAP + 2 * RoadYield.SPOT_MARGIN
    local separation = partner.separation
    local otherS = other ~= nil and other.driver.pathS or nil

    if other ~= nil and other:getIsBound(ownVehicle) then
        self:holdBack(partner)
        return
    end
    if other ~= nil and self:getIsAside(other) then
        self:setRole(RoadEncounter.ROLE_WAIT, partner.vehicle, math.max(0, self.offset), s)
        other:setRole(RoadEncounter.ROLE_PASS, ownVehicle, 0)
        return
    end

    -- a place both can still brake for first, else one closer that is only reached a bit short
    local spotS, spotVerge, otherSpot, otherVerge
    local ownDistance, otherDistance = math.huge, math.huge
    for _, withBraking in ipairs({true, false}) do
        spotS, spotVerge = self.yield:findSpot(s + self:getSpotLead(withBraking), math.min(s + partner.distance - margin, self:getSpotLimit()), separation, false)
        ownDistance = spotS ~= nil and spotS - s or math.huge
        if other ~= nil then
            otherSpot, otherVerge = other.yield:findSpot(otherS + other:getSpotLead(withBraking),
                math.min(otherS + partner.distance - margin, other:getSpotLimit()), separation, false)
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
    if spotS == nil or not self:getIsFreeBehind(s, spotS - RoadYield.SHIFT_LENGTH) then
        return false
    end
    self:setRole(RoadEncounter.ROLE_BACK, otherVehicle, verge, spotS - RoadYield.SHIFT_LENGTH)

    return true
end


-- neither something standing in the way back nor a vehicle that follows us
function RoadEncounter:getIsFreeBehind(s, backS)
    local driver = self.driver
    local distance = s - backS
    if driver.recovery:getFreeDistance(s, driver.path.legs[driver.legIndex], distance) < distance then
        return false
    end

    local reach = distance + driver.profile.length + RoadEncounter.FOLLOWER_DISTANCE
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())
    local dirX, _, dirZ = localDirectionToWorld(driver.vehicle:getAIRootNode(), 0, 0, 1)
    for _, other in ipairs(self:getOthers()) do
        local toX, toZ = other.x - x, other.z - z
        if other.dirX * dirX + other.dirZ * dirZ > -RoadEncounter.ONCOMING_DOT and toX * dirX + toZ * dirZ < 0
            and MathUtil.vector2Length(toX, toZ) < reach + other.length then
            return false
        end
    end

    return true
end


-- settled with a third one already, that comes first
function RoadEncounter:getIsBound(vehicle)
    local deadlock = self.driver.deadlock
    if deadlock.isBacking or deadlock.leaving ~= nil or deadlock.roomS ~= nil then
        return true
    end

    return self.role ~= nil and self.role ~= RoadEncounter.ROLE_BLOCKED and self.roleVehicle ~= vehicle and self:getAgreedPartner() ~= nil
end


-- standing beside the road already, far enough over for the other one to get past
function RoadEncounter:getIsAside(other)
    local driver = self.driver
    if driver.vehicle:getLastSpeed() >= RoadEncounter.MOVING_SPEED * 0.5 or (driver.deviation or 0) < RoadEncounter.ASIDE_SHIFT then
        return false
    end

    local path = other.driver.path
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())
    local index, distance = other.driver.pathIndex, math.huge
    for i = other.driver.pathIndex, path.numPoints do
        if path.s[i] > other.driver.pathS + RoadEncounter.RANGE_MAX then
            break
        end
        local d = MathUtil.vector2Length(path.x[i] - x, path.z[i] - z)
        if d < distance then
            index, distance = i, d
        end
    end
    local _, room = other.yield:getRoom(path.s[index] - driver.profile.front, path.s[index] + driver.profile.length)

    return other:measureShift(path, index, driver.vehicle) <= room
end


-- stops short of the other one and leaves it as much room as there is
function RoadEncounter:holdBack(partner)
    self.holdS = self.driver.path.s[partner.index] - self:getPartnerFront(partner) - RoadDriver.STOP_GAP
        - self:getShiftWay(RoadEncounter.PASS_SHARE) - self.driver.profile.front
    self.targetOffset = math.min(partner.separation, self.vergeRoom)
end
