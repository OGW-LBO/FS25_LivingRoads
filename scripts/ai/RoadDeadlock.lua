-- The way out when neighbours stand in front of each other and nobody moves any more. One that
-- waits for another already beside it drives on if nothing is ahead of it. Otherwise one
-- without a trailer backs up to a wider place, see RoadEncounterRetreat. Where there is none it
-- backs up straight, whatever was agreed before, and everything is settled anew. Each further
-- try backs up a bit further. One behind two that are stuck backs up to the edge where it can
-- and stays there until the oncoming one is past. Nobody backs up because of a player, that one
-- will move on.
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
-- how long one that made room waits at the edge for the oncoming one to get past
RoadDeadlock.ROOM_TIME = 45000
-- the one with the room behind it has this long to use it before anybody else tries
RoadDeadlock.FIRST_TIME = 10000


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
    -- the one ahead it made room for, the oncoming one that has to get past, and where it stays
    -- until then
    self.first = nil
    self.roomFor = nil
    self.roomS = nil
    self.roomTime = 0

    return self
end


-- waiting for a red light does not count, making room for the others does
function RoadDeadlock:getIsStanding()
    if self.roomS ~= nil then
        return true
    end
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
-- The second value is the nearest one ahead that comes the other way, the third one all that
-- stand near.
function RoadDeadlock:getHasStandingNeighbour()
    local own = self.driver
    local node = own.vehicle:getAIRootNode()
    local x, _, z = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local isFound = false
    local others = {}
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
                others[driver] = true
                local otherDirX, _, otherDirZ = localDirectionToWorld(vehicle:getAIRootNode(), 0, 0, 1)
                if distance < opponentDistance and otherDirX * dirX + otherDirZ * dirZ < RoadEncounter.ONCOMING_DOT
                    and self:getDistanceAhead(vehicle) > 0 then
                    opponent, opponentDistance = driver, distance
                end
            end
        end
    end

    return isFound, opponent, others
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


-- the nearest one ahead that goes the same way, nil if it is not free to back up itself
function RoadDeadlock:findFirst(others)
    local dirX, _, dirZ = localDirectionToWorld(self.driver.vehicle:getAIRootNode(), 0, 0, 1)
    local first, firstDistance = nil, math.huge
    for other in pairs(others) do
        local distance = self:getDistanceAhead(other.vehicle)
        if distance > 0 and distance < firstDistance then
            local otherDirX, _, otherDirZ = localDirectionToWorld(other.vehicle:getAIRootNode(), 0, 0, 1)
            if otherDirX * dirX + otherDirZ * dirZ > -RoadEncounter.ONCOMING_DOT then
                first, firstDistance = other, distance
            end
        end
    end
    if first ~= nil and first.profile.hasTrailer then
        return nil
    end

    return first
end


-- room was made for somebody else who has not had the time to use it yet
function RoadDeadlock:getIsOthersTurn(others)
    for other in pairs(others) do
        local deadlock = other.deadlock
        if deadlock.roomS ~= nil and deadlock.first ~= self.driver and g_time - deadlock.roomTime < RoadDeadlock.FIRST_TIME then
            return true
        end
    end

    return false
end


-- how far back and to the side it can stand so that the oncoming one gets past, nil without the
-- room for that
function RoadDeadlock:findRoomAside(s, leg, opponent)
    local driver = self.driver
    local encounter = driver.encounter
    local separation = (driver.profile.width + opponent.profile.width) * 0.5 + RoadEncounter.GAP
    local wanted = separation + RoadEncounter.STANDING_RESERVE
    local distance = math.max(RoadDeadlock.FIRST_DISTANCE, encounter:getShiftWay(wanted))
    local _, verge = encounter.yield:getRoom(s - distance + driver.profile.back, s - distance + driver.profile.front)
    local offset = math.min(wanted, verge)
    if offset < separation - RoadEncounter.PASS_SHARE then
        return nil
    end
    local free = driver.recovery:getFreeDistance(s, leg, distance, offset)
    if free < distance - RoadYield.STATION_STEP then
        return nil
    end

    return free, offset
end


-- true until the oncoming one is past or gone
function RoadDeadlock:getIsMakingRoom()
    if g_time - self.roomTime > RoadDeadlock.ROOM_TIME then
        return false
    end
    local other = self.roomFor
    if LivingRoads.drivers[other.vehicle] ~= other or other.vehicle.isDeleted then
        return false
    end

    return self:getDistanceAhead(other.vehicle) > self.driver.profile.back + other.profile.back
end


function RoadDeadlock:stopMakingRoom()
    self.roomFor, self.first, self.roomS = nil, nil, nil
    self.roomTime = 0
    self.standingSince = nil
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
        if not self.isBacking and self.roomFor ~= nil then
            self.roomS, self.roomTime = s, g_time
        end
        return
    end
    if self.roomS ~= nil then
        if not self:getIsMakingRoom() then
            self:stopMakingRoom()
        end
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
    local isFound, opponent, others = self:getHasStandingNeighbour()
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
    if driver.profile.hasTrailer or self:getIsOthersTurn(others) then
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

    -- with nobody ahead to make room for it is settled anew with the one it meets
    self.first = opponent ~= nil and self:findFirst(others) or nil
    self.roomFor = nil
    if self.first ~= nil then
        local asideDistance, asideOffset = self:findRoomAside(s, leg, opponent)
        if asideDistance ~= nil then
            self.roomFor = opponent
            distance, lateral = asideDistance, asideOffset
        end
    end

    self.tries = self.tries + 1
    self.triedS = s
    self.isBacking = true
    if opponent ~= nil then
        driver.encounter:setFailed(opponent.vehicle, s)
        opponent.encounter:setFailed(driver.vehicle, opponent.pathS)
    end
    -- the others near wait for their turn to try
    self.standingSince = nil
    driver.encounter:clearRole()
    driver.recovery:startBacking(s, distance, lateral)
    local x, _, z = getWorldTranslation(driver.vehicle:getAIRootNode())
    print(string.format("[LivingRoads] %s and others wait for each other at %.0f %.0f, backs up %.1f m%s", driver.vehicle:getName(), x, z, distance,
        self.roomFor ~= nil and " to the edge and stays there" or ""))
end
