-- Two that stand in front of each other and cannot get past: the one with the nearer wider
-- place behind it backs up there and right over to the edge, the other one stays where it is
-- until that has happened.
RoadEncounter.RETREAT_DISTANCE = 60
-- without a wider place that near it backs up on to behind the narrow stretch
RoadEncounter.RETREAT_FAR_DISTANCE = 150
RoadEncounter.CLEAR_DISTANCE = 1
-- stood in each other's way here once, passing without the other one backing up is not tried again
RoadEncounter.FAILED_DISTANCE = 30


-- the place to back up to and how far to the side, nil if there is none or the way is not free
function RoadEncounter:findRetreat(s, separation, vehicle)
    local driver = self.driver
    local leg = driver.path.legs[driver.legIndex]
    if driver.profile.hasTrailer or not leg.isForward or self.turnClaim ~= nil then
        return nil
    end

    local firstS = driver.path.s[leg.first] + driver.profile.length + RoadYield.SHIFT_LENGTH
    local toS = s - math.max(0, self:getOverlap(vehicle))
    local fromS = math.max(firstS, s - RoadEncounter.RETREAT_DISTANCE)
    local spotS = self.yield:findSpot(fromS, toS, separation, true)
    if spotS == nil then
        fromS = math.max(firstS, s - RoadEncounter.RETREAT_FAR_DISTANCE)
        spotS = self.yield:findSpot(fromS, toS, separation, true)
    end
    if spotS == nil then
        return nil
    end
    local wanted = separation + RoadEncounter.STANDING_RESERVE
    local backS = math.max(fromS, spotS - self:getShiftWay(wanted))
    local _, verge = self.yield:getRoom(backS - driver.profile.length, spotS)
    if verge < separation - RoadEncounter.PASS_SHARE or not self:getIsFreeBehind(s, backS) then
        return nil
    end

    return backS, math.min(wanted, verge)
end


-- whatever the two agreed before has not worked out; false if neither of them has a place or
-- one of them has an agreement with a third one, that comes first
function RoadEncounter:settleStandoff(other)
    if self:getIsBound(other.driver.vehicle) or other:getIsBound(self.driver.vehicle) then
        return false
    end

    local s, otherS = self.driver.pathS, other.driver.pathS
    local separation = (self.driver.profile.width + other.driver.profile.width) * 0.5 + RoadEncounter.GAP
    local backS, offset = self:findRetreat(s, separation, other.driver.vehicle)
    local otherBackS, otherOffset = other:findRetreat(otherS, separation, self.driver.vehicle)
    if backS == nil and otherBackS == nil then
        return false
    end

    local backing, passing = self, other
    if backS == nil or (otherBackS ~= nil and otherS - otherBackS < s - backS) then
        backing, passing = other, self
        s, backS, offset = otherS, otherBackS, otherOffset
    end
    backing:setRole(RoadEncounter.ROLE_BACK, passing.driver.vehicle, offset, backS)
    passing:setFailed(backing.driver.vehicle, passing.driver.pathS)
    backing.isRetreat = true
    backing.offset = math.max(0, backing.driver.deadlock:getLateral(s))
    passing:setRole(RoadEncounter.ROLE_PASS, backing.driver.vehicle, 0)

    local vehicle = backing.driver.vehicle
    local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
    print(string.format("[LivingRoads] %s and %s stand in each other's way at %.0f %.0f, %s backs up %.1f m to a wider place", vehicle:getName(),
        passing.driver.vehicle:getName(), x, z, vehicle:getName(), s - backS))

    return true
end


function RoadEncounter:setFailed(vehicle, s)
    self.failedVehicle, self.failedS = vehicle, s
end


function RoadEncounter:getHasFailed(vehicle, s)
    return self.failedVehicle == vehicle and math.abs(s - self.failedS) < RoadEncounter.FAILED_DISTANCE
end


-- metres to back up until the fronts are clear of each other; before that the front would swing
-- into the other one while it moves over
function RoadEncounter:getOverlap(vehicle)
    local driver = LivingRoads.drivers[vehicle]
    if driver == nil then
        return 0
    end

    return self.driver.profile.front + driver.profile.front + RoadEncounter.CLEAR_DISTANCE - self.driver.deadlock:getDistanceAhead(vehicle)
end


-- on the way back it keeps to the side it stands on, towards the middle it would swing into the
-- other one; less only where the road gets narrower
function RoadEncounter:getRetreatOffset(s)
    local _, verge = self.yield:getRoom(s - self.driver.profile.length - RoadYield.SHIFT_LENGTH, s)

    return math.min(self.offset, verge)
end


-- where to stay while the other one backs up: it must not be followed
function RoadEncounter:getStandbackS(s, partner, lastHoldS)
    local distance = self:getPartnerFront(partner) + RoadDriver.STOP_GAP + self:getShiftWay(RoadEncounter.PASS_SHARE) + self.driver.profile.front

    return math.max(s, math.min(self.driver.path.s[partner.index] - distance, lastHoldS or math.huge))
end
