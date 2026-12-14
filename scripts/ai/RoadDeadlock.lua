-- The way out when neighbours stand in front of each other and nobody moves any more. One that
-- waits for another already beside it drives on if nothing is ahead of it. Otherwise one
-- without a trailer backs up to a wider place, see RoadEncounterRetreat. Where there is none it
-- backs up straight, whatever was agreed before, and everything is settled anew. Each further
-- try backs up a bit further. Nobody backs up because of a player, that one will move on.
RoadDeadlock = {}
local RoadDeadlock_mt = Class(RoadDeadlock)

RoadDeadlock.STANDING_TIME = 20000
RoadDeadlock.CHECK_INTERVAL = 1000
RoadDeadlock.RANGE = 15
RoadDeadlock.FIRST_DISTANCE = 8
RoadDeadlock.NEXT_DISTANCE = 6
RoadDeadlock.MAX_DISTANCE = 26
-- this far on it is another place
RoadDeadlock.NEW_PLACE_DISTANCE = 30
-- metres that have to be free ahead to drive on, and how long it may take to get past
RoadDeadlock.LEAVE_ROOM = 12
RoadDeadlock.LEAVE_TIME = 15000


function RoadDeadlock.new(driver)
    local self = setmetatable({}, RoadDeadlock_mt)

    self.driver = driver
    self.checkTime = 0
    self.tries = 0
    self.triedS = nil
    self.standingSince = nil
    self.closedTime = 0
    self.isBacking = false
    -- the vehicle it drives on past
    self.leaving = nil
    self.leaveTime = 0

    return self
end


-- waiting for a red light does not count
function RoadDeadlock:getIsStanding()
    if self.standingSince == nil then
        return false
    end
    local closedTime = self.driver.lightStop.closedTime - self.closedTime

    return g_time - self.standingSince - closedTime > RoadDeadlock.STANDING_TIME
end


-- a player on foot or a vehicle that is none of the neighbours stands in the way
function RoadDeadlock:getIsHeldByPlayer()
    local scanner = self.driver.scanner

    return scanner.hitKind == RoadObstacleScanner.HIT_PLAYER
        or (scanner.hitKind == RoadObstacleScanner.HIT_VEHICLE and scanner.hitVehicle ~= nil and LivingRoads.drivers[scanner.hitVehicle] == nil)
end


-- a neighbour close by that does not move either; nothing as long as anybody near still does.
-- The second value is the nearest one ahead that comes the other way.
function RoadDeadlock:getHasStandingNeighbour()
    local own = self.driver
    local node = own.vehicle:getAIRootNode()
    local x, _, z = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local isFound = false
    local opponent, opponentDistance = nil, math.huge

    for vehicle, driver in pairs(LivingRoads.drivers) do
        if driver ~= own and driver.state == RoadDriver.STATE_DRIVE and driver.deadlock ~= nil then
            local otherX, _, otherZ = getWorldTranslation(vehicle:getAIRootNode())
            local reach = RoadDeadlock.RANGE + own.profile.length + driver.profile.length
            local distance = MathUtil.vector2Length(otherX - x, otherZ - z)
            if distance < reach then
                if not driver.deadlock:getIsStanding() then
                    return false
                end
                isFound = true
                local otherDirX, _, otherDirZ = localDirectionToWorld(vehicle:getAIRootNode(), 0, 0, 1)
                if distance < opponentDistance and otherDirX * dirX + otherDirZ * dirZ < RoadEncounter.ONCOMING_DOT
                    and self:getDistanceAhead(vehicle) > 0 then
                    opponent, opponentDistance = driver, distance
                end
            end
        end
    end

    return isFound, opponent
end


-- metres from the line towards the own edge of the road, where the vehicle really stands
function RoadDeadlock:getLateral(s)
    local driver = self.driver
    local lineX, _, lineZ, dirX, dirZ = RoadNetwork.getPathPoint(driver.path, s, driver.pathIndex)
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())

    return RoadSide.getLateral(x - lineX, z - lineZ, dirX, dirZ)
end


-- how far the middle of the other one lies ahead of ours, negative once it is behind
function RoadDeadlock:getDistanceAhead(vehicle)
    local node = self.driver.vehicle:getAIRootNode()
    local x, _, z = getWorldTranslation(node)
    local otherX, _, otherZ = getWorldTranslation(vehicle:getAIRootNode())
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)

    return (otherX - x) * dirX + (otherZ - z) * dirZ
end


-- it waits, but the other one is beside it and the way ahead is free where it stands
function RoadDeadlock:getCanLeave(s, leg, lateral)
    local driver = self.driver
    local profile = driver.profile
    local encounter = driver.encounter
    local partner = encounter.roleVehicle
    if encounter.role ~= RoadEncounter.ROLE_WAIT or partner == nil or partner.isDeleted or LivingRoads.drivers[partner] == nil
        or self:getDistanceAhead(partner) > profile.front then
        return false
    end

    local frontS = s + profile.front
    local room = math.min(RoadDeadlock.LEAVE_ROOM, driver.path.s[leg.last] - s)
    local _, verge = encounter.yield:getRoom(frontS, frontS + room)
    if verge < lateral - RoadObstacleScanner.SIDE_MARGIN then
        return false
    end
    local scanner = driver.scanner
    scanner.passing = nil

    return scanner:getFreeDistance(driver.path, frontS, room, lateral, lateral, profile.width * 0.5 + RoadObstacleScanner.SIDE_MARGIN) == math.huge
end


-- keeps to the side until the other one is behind
function RoadDeadlock:updateLeaving()
    local partner = LivingRoads.drivers[self.leaving]
    if partner == nil or self.leaving.isDeleted or g_time - self.leaveTime > RoadDeadlock.LEAVE_TIME
        or self:getDistanceAhead(self.leaving) < -(self.driver.profile.length + partner.profile.length) then
        self.leaving = nil
        self.driver.scanner.beside = nil
    end
end


function RoadDeadlock:update(s, leg, speed)
    local driver = self.driver
    if speed * 3.6 >= RoadDriver.STANDSTILL_SPEED then
        self.standingSince = nil
    elseif self.standingSince == nil then
        self.standingSince = g_time
        self.closedTime = driver.lightStop.closedTime
    end
    if self.isBacking then
        self.isBacking = driver.recovery:getIsBacking()
        return
    end

    if self.leaving ~= nil then
        self:updateLeaving()
        return
    end

    if not leg.isForward or not self:getIsStanding() or g_time < self.checkTime
        or driver.encounter.turnClaim ~= nil then
        return
    end
    self.checkTime = g_time + RoadDeadlock.CHECK_INTERVAL
    if self:getIsHeldByPlayer() then
        self.standingSince = nil
        return
    end
    local isFound, opponent = self:getHasStandingNeighbour()
    if not isFound then
        return
    end

    local lateral = self:getLateral(s)
    if self:getCanLeave(s, leg, lateral) then
        self.leaving, self.leaveTime = driver.encounter.roleVehicle, g_time
        self.standingSince = nil
        driver.scanner.beside = self.leaving
        driver.encounter:clearRole()
        print(string.format("[LivingRoads] %s drives on beside %s, the way ahead is free", driver.vehicle:getName(), self.leaving:getName()))
        return
    end
    if opponent ~= nil and driver.encounter:settleStandoff(opponent.encounter) then
        self.standingSince, opponent.deadlock.standingSince = nil, nil
        return
    end
    if driver.profile.hasTrailer then
        return
    end

    if self.triedS == nil or math.abs(s - self.triedS) > RoadDeadlock.NEW_PLACE_DISTANCE then
        self.tries = 0
    end
    local wanted = math.min(RoadDeadlock.MAX_DISTANCE, RoadDeadlock.FIRST_DISTANCE + self.tries * RoadDeadlock.NEXT_DISTANCE)
    -- beside the line where it stands, the other one may stand on the line itself
    local distance = driver.recovery:getFreeDistance(s, leg, wanted, lateral)
    if distance < RoadRecovery.MIN_DISTANCE then
        lateral = 0
        distance = driver.recovery:getFreeDistance(s, leg, wanted, lateral)
    end
    if distance < RoadRecovery.MIN_DISTANCE then
        return
    end

    self.tries = self.tries + 1
    self.triedS = s
    self.isBacking = true
    -- the others near wait for their turn to try
    self.standingSince = nil
    driver.encounter:clearRole()
    driver.recovery:startBacking(s, distance, lateral)
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())
    print(string.format("[LivingRoads] %s and others wait for each other at %.0f %.0f, backs up %.1f m", driver.vehicle:getName(), x, z, distance))
end
