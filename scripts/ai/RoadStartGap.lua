-- A drive does not begin right behind a neighbour that stands in the lane ahead: that one may
-- be waiting for somebody to pass and have to back up, which a vehicle close behind prevents.
-- After a while it goes anyway, the neighbour may simply stand in a queue. One that is close
-- behind already starts at once: driving, it backs up as well when the two need the room.
RoadStartGap = {}

RoadStartGap.DISTANCE = 25
RoadStartGap.CLOSE_DISTANCE = 12
RoadStartGap.HALF_WIDTH = 3
RoadStartGap.MAX_WAIT = 60000
-- km/h
RoadStartGap.STANDING_SPEED = 2


function RoadStartGap.getHasNeighbourAhead(driver)
    local node = driver.vehicle:getAIRootNode()
    local x, _, z = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local length = MathUtil.vector2Length(dirX, dirZ)
    if length < 0.01 then
        return false
    end
    dirX, dirZ = dirX / length, dirZ / length

    for vehicle, other in pairs(LivingRoads.drivers) do
        if other ~= driver and other.state == RoadDriver.STATE_DRIVE and not vehicle.isDeleted
            and vehicle:getLastSpeed() < RoadStartGap.STANDING_SPEED then
            local otherX, _, otherZ = getWorldTranslation(vehicle:getAIRootNode())
            local toX, toZ = otherX - x, otherZ - z
            local ahead = toX * dirX + toZ * dirZ
            if ahead > RoadStartGap.CLOSE_DISTANCE and ahead < RoadStartGap.DISTANCE + driver.profile.front and math.abs(toX * dirZ - toZ * dirX) < RoadStartGap.HALF_WIDTH then
                return true
            end
        end
    end

    return false
end


function RoadDriver:getIsStartHeld()
    if not RoadStartGap.getHasNeighbourAhead(self) then
        if self.startHeldSince ~= nil then
            print(string.format("[LivingRoads] %s sets off, the neighbour ahead has moved on", self.vehicle:getName()))
        end
        self.startHeldSince = nil
        return false
    end
    if self.startHeldSince == nil then
        self.startHeldSince = g_time
        print(string.format("[LivingRoads] %s waits before setting off, a neighbour stands right ahead", self.vehicle:getName()))
    end

    return g_time - self.startHeldSince < RoadStartGap.MAX_WAIT
end
