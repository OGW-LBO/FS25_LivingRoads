-- Several vehicles one behind the other. The one passing needs a way past all of them: caught
-- between the first and the second it would block everybody.
RoadEncounter.COLUMN_GAP = 30
RoadEncounter.COLUMN_TIMEOUT = 20000
-- nearer than this the next one is met before it would be worth going back to the middle
RoadEncounter.NEXT_DISTANCE = 45


-- the vehicles following our partner: whether all of them stand far enough over, and how far
-- we have to be over for those we are about to reach
function RoadEncounter:checkColumn(path, partner)
    local isFree, shift = true, 0
    local lastDistance = partner.distance
    table.sort(self.oncoming, function(a, b)
        return a.distance < b.distance
    end)

    for _, follower in ipairs(self.oncoming) do
        if follower.distance > partner.distance then
            if follower.distance - lastDistance > RoadEncounter.COLUMN_GAP then
                break
            end
            lastDistance = follower.distance

            local front = self:getPartnerFront(follower)
            local followerS = path.s[follower.index]
            local _, room = self.yield:getRoom(followerS - front, followerS + follower.length)
            local needed = math.huge
            if follower.speed < RoadEncounter.MOVING_SPEED then
                needed = self:measureShift(path, follower.index, follower.vehicle)
            end
            if needed > room then
                isFree = false
            elseif follower.distance < self:getShiftWay(needed) + front + self.driver.profile.front + RoadDriver.STOP_GAP + RoadObstacleScanner.BOX_LENGTH then
                shift = math.max(shift, needed)
            end
        end
    end

    return isFree, shift
end


-- how far to be over for the one that comes next, while we are still beside the first
function RoadEncounter:getNextShift(path, partner)
    local shift = 0
    for _, follower in ipairs(self.oncoming) do
        if follower ~= partner and follower.distance > 0 and follower.distance < RoadEncounter.NEXT_DISTANCE then
            local need = follower.separation + (follower.lineLateral or follower.lateral)
            local _, room = self.yield:getRoom(self.driver.pathS, path.s[follower.index])
            shift = math.max(shift, math.min(need * 0.5, room))
        end
    end

    return shift
end


-- held back for long enough: on to the gap behind the first one, the rest is settled there
function RoadEncounter:getIsColumnOverdue()
    if self.isColumnOverdue then
        return true
    end
    if self.driver.vehicle:getLastSpeed() >= RoadEncounter.MOVING_SPEED * 0.5 then
        self.columnTime = nil
        return false
    end
    self.columnTime = self.columnTime or g_time

    self.isColumnOverdue = g_time - self.columnTime > RoadEncounter.COLUMN_TIMEOUT

    return self.isColumnOverdue
end
