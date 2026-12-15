-- Oncoming traffic. Two vehicles that would touch when they meet both move over to their own side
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
-- metres driven for each metre to the side, and what the steering needs to get going
RoadEncounter.SHIFT_SLOPE = 4
RoadEncounter.SHIFT_RUN_IN = 2
-- the passing one moves over by this much at most if that spares the waiting one the verge
RoadEncounter.PASS_SHARE = 1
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
    self.bridgeRoom = math.huge
    self.sizes = {}
    self.result = {offset = 0}
    self.holdS = nil
    self.turnHoldS = nil
    self.turnOffset = 0
    self.failedVehicle, self.failedS = nil, nil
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
    self.columnTime = nil
    self.isColumnOverdue = false
    self.isRetreat = false
end


-- how far to its own side the vehicle should be, the speed it may pass with, where it has to
-- stop or back up to, and the vehicle the obstacle scanner may leave out
function RoadEncounter:update(dt, path, s, index, speed)
    self.timer = self.timer - dt
    if self.timer <= 0 then
        self.timer = RoadEncounter.INTERVAL
        self:plan(path, s, index, speed)
        self.bridgeRoom = self.yield:getBridgeRoom(s)
    end

    local step = RoadEncounter.SHIFT_RATE * dt * 0.001
    local carPass = self.driver.carPass
    local targetOffset = math.min(math.max(self.targetOffset, self.turnOffset, carPass.offset), self.bridgeRoom)
    self.offset = self.offset + math.clamp(targetOffset - self.offset, -step, step)

    local result = self.result
    result.offset = self.offset
    result.targetOffset = targetOffset
    result.speed = self.speed or carPass.isActive and RoadCarPass.SPEED or nil
    result.stopS = self.stopS or self.holdS
    -- stopped short of the shift it may roll on into the margin of the wider place
    if self.role == RoadEncounter.ROLE_WAIT and not self:getIsShifted() then
        result.stopS = self.stopS + RoadYield.SPOT_MARGIN
    end
    if self.haltS ~= nil then
        result.stopS = math.min(result.stopS, self.haltS)
    end
    if self.turnHoldS ~= nil then
        result.stopS = math.min(result.stopS or math.huge, self.turnHoldS)
    end
    result.backS = self.backS
    result.ignore = nil
    local partner = self.partner
    if partner ~= nil and partner.driver ~= nil then
        -- the waiting one may ignore the other as long as that one holds back as agreed
        local other = partner.driver.encounter
        local isHeldBack = self.role == RoadEncounter.ROLE_WAIT and other.holdS ~= nil and partner.driver.pathS <= other.holdS + 0.5
        if isHeldBack or not self.isTight and partner.speed >= RoadEncounter.MOVING_SPEED then
            result.ignore = partner.vehicle
        end
    end

    return result
end


function RoadEncounter:plan(path, s, index, speed)
    self.turnHoldS = nil
    self.turnOffset = 0
    local deadlock = self.driver.deadlock
    if deadlock.isBacking or deadlock.leaving ~= nil or deadlock.roomS ~= nil or self:updateTurnClaim(path, s) then
        self.partner = nil
        self.isTight, self.usesVerge = false, false
        self.roadRoom, self.vergeRoom = math.huge, math.huge
        self.speed, self.holdS = nil, deadlock.roomS
        self.targetOffset = 0
        if deadlock.leaving ~= nil or deadlock.roomS ~= nil then
            self.speed = RoadEncounter.VERGE_SPEED
            self.targetOffset = self.offset
        end
        return
    end
    self:checkTurnClaims(s)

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
    local lastHoldS = self.holdS
    self.holdS = nil
    self.targetOffset = 0
    if partner == nil then
        self.roadRoom, self.vergeRoom = math.huge, math.huge
        return
    end

    local need = partner.separation + (partner.lineLateral or partner.lateral)
    if need <= 0 and self.role == nil then
        return
    end
    self.partner = partner
    if other ~= nil and other.driver.deadlock.isBacking and partner.distance > 0 then
        self.isTight = true
        self.speed = RoadEncounter.VERGE_SPEED
        self.targetOffset = self.offset
        self.holdS = self:getStandbackS(s, partner, lastHoldS)
        return
    end

    -- room where the two will be side by side: round a vehicle that stands, else all the way to it
    local partnerS = path.s[partner.index]
    local partnerFront = self:getPartnerFront(partner)
    local fromS = s
    local measured
    if partner.speed < RoadEncounter.MOVING_SPEED then
        fromS = math.max(s, partnerS - partnerFront)
        measured = self:measureShift(path, partner.index, partner.vehicle)
    end
    self.roadRoom, self.vergeRoom = self.yield:getRoom(fromS, partnerS + partner.length)
    -- in a bend the own front swings out on the way past
    local needed = nil
    if measured ~= nil then
        local curvature = RoadBend.getMaxCurvature(path, fromS, partnerS + partner.length, index)
        needed = measured + RoadBend.getSwing(RoadBend.getSwingLength(self.driver.profile), curvature)
    end

    if self.role ~= nil and self.role ~= RoadEncounter.ROLE_PASS then
        self:planMakingWay(s)
        return
    end

    -- each takes half, more where the other has not got the room; one that passes somebody
    -- else keeps the line agreed there, the whole rest is ours
    local share = need
    local isFree = false
    local isPassingOther = self.role == nil and other ~= nil and other.role == RoadEncounter.ROLE_PASS and other.roleVehicle ~= ownVehicle
    if self.role == RoadEncounter.ROLE_PASS then
        -- held up on its way over, the waiting one may stand short of its line
        share = math.max(0, need - math.min(other.roleOffset, other.offset))
        if needed ~= nil then
            -- it stands: what counts is the room it really leaves
            share = needed
            isFree = needed <= self.vergeRoom and not other.isRetreat and not self:getHasFailed(partner.vehicle, s)
        end
    elseif isPassingOther then
        share = math.max(0, need - other.offset)
    elseif needed ~= nil and needed <= self.vergeRoom then
        share = needed
    elseif other ~= nil then
        share = math.max(need * 0.5, need - other.vergeRoom)
    end
    local reserve = needed ~= nil and share == needed and share > 0 and RoadEncounter.STANDING_RESERVE or 0
    self.targetOffset = math.min(share + reserve, self.vergeRoom)
    if self.role == RoadEncounter.ROLE_PASS and partner.distance > self:getShiftWay(share) + partnerFront + self.driver.profile.front
        + RoadDriver.STOP_GAP + RoadObstacleScanner.BOX_LENGTH then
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
    local isColumnFree, columnShift = self:checkColumn(path, partner)
    self.targetOffset = math.max(self.targetOffset, columnShift)
    if partner.distance <= 0 then
        self.targetOffset = math.max(self.targetOffset, self:getNextShift(path, partner))
    end
    self.usesVerge = share > self.roadRoom
    self.isTight = share > self.vergeRoom
    if self.role == nil and other ~= nil and not isPassingOther and not self.isTight then
        self.isTight = self:getIsTooLate(partner, share, other, need - share)
    end

    if isPassingOther then
        -- no room for all of it: stay back until it is through, then the two of us sort it out
        if self.isTight then
            self.holdS = partnerS - self.driver.profile.front - RoadDriver.STOP_GAP
        end
    elseif self.isTight and self.role == nil and partner.distance > 0 then
        self:decide(s, partner, other)
        if self.role ~= nil and self.role ~= RoadEncounter.ROLE_PASS then
            self:planMakingWay(s)
            return
        end
    end

    -- passing one that makes way: hold back until it stands where it was sent to, far enough
    -- off that it does not see us as obstacle and we can still move over once it is there
    local passState
    if self.role == RoadEncounter.ROLE_PASS then
        passState = "passes"
        if isFree and not isColumnFree and partner.distance > 0 and not self:getIsColumnOverdue() then
            isFree = false
        end
        if isFree and other.role == RoadEncounter.ROLE_WAIT then
            other.haltS = other.haltS or other.driver.pathS
        elseif isFree and other.role == RoadEncounter.ROLE_BACK then
            other.backS = math.max(other.backS, other.driver.pathS)
        end
        if not isFree and (not isColumnFree or not other:getIsInPlace()) then
            self.isTight = true
            passState = "holds back"
            if other.role == RoadEncounter.ROLE_WAIT then
                local spotS = partnerS - (other.stopS - other.driver.pathS)
                self.holdS = spotS - partnerFront - RoadDriver.STOP_GAP - self:getShiftWay(RoadEncounter.PASS_SHARE) - self.driver.profile.front
            else
                self.holdS = self:getStandbackS(s, partner, lastHoldS)
            end
        elseif self.isTight then
            passState = "too tight to pass"
        end
    end
    if passState ~= self.passState and passState ~= nil and LivingRoads.debug then
        print(string.format("[LivingRoads] %s %s %s, needs %.1f m to the %s, room %.1f m", self.driver.vehicle:getName(), passState,
            partner.vehicle:getName(), share, RoadSide.getName(), self.vergeRoom))
    end
    self.passState = passState
    self:checkPassStuck(passState, partner, other)

    self.speed = RoadEncounter.PASS_SPEED
    if self.usesVerge or self.isTight or self.role ~= nil or measured ~= nil or (other ~= nil and (other.usesVerge or other.isTight)) then
        self.speed = RoadEncounter.VERGE_SPEED
    end
end


-- standing still on purpose: as agreed with another one or outside a junction somebody turns in
function RoadEncounter:getIsHolding()
    return self.role ~= nil and self.role ~= RoadEncounter.ROLE_BLOCKED or self.turnHoldS ~= nil or self.holdS ~= nil
end


function RoadEncounter:getPartnerFront(partner)
    local driver = partner.driver

    return driver ~= nil and driver.profile.front or partner.length * 0.5
end


-- metres it takes to get over to the side by that much
function RoadEncounter:getShiftWay(shift)
    return math.max(RoadYield.SHIFT_LENGTH, RoadEncounter.SHIFT_RUN_IN + shift * RoadEncounter.SHIFT_SLOPE)
end


-- waiting or backing up: over to the side once at the waiting place, which was checked to be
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
        -- somebody came up behind, no further then
        if s > self.backS + 1 and not self.driver.recovery:getIsFree(s + self.driver.profile.back - RoadYield.STATION_STEP * 0.5) then
            self.backS = s
        end
        if self.isRetreat then
            shift = self:getShiftWay(self.roleOffset)
        end
        -- once at its place it stays as far over as it was sent, behind it the road may be narrower
        if self.isRetreat and s > self.backS + 1 and (s > self.backS + shift + RoadYield.SPOT_MARGIN or self:getOverlap(self.roleVehicle) > 0) then
            self.targetOffset = self:getRetreatOffset(s)
        elseif s <= self.backS + shift + RoadYield.SPOT_MARGIN then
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
    self.columnTime = nil
    self.isColumnOverdue = false
    self.isRetreat = false

    if isNew and LivingRoads.debug then
        self:printRole(spotS)
    end
end
