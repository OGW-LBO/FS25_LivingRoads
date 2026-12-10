-- Parking of the neighbour combinations, part of TrafficPool. A combination parks off the road
-- at its target for a while that depends on the kind of waypoint, counted in game minutes.

TrafficPool.PARK_MINUTES = {
    [TrafficWaypoints.CATEGORY_SHORT] = {2, 5},
    [TrafficWaypoints.CATEGORY_NORMAL] = {5, 15},
    [TrafficWaypoints.CATEGORY_LONG] = {20, 60},
}
TrafficPool.DAY_LENGTH = 24 * 60 * 60 * 1000


-- game time in ms, it runs on over midnight
function TrafficPool.getGameTime()
    local environment = g_currentMission.environment

    return environment.currentMonotonicDay * TrafficPool.DAY_LENGTH + environment.dayTime
end


-- road targets carry no kind, they count as normal
function TrafficPool:getParkMinutes(target)
    local category = target ~= nil and target.category or nil
    local range = TrafficPool.PARK_MINUTES[category] or TrafficPool.PARK_MINUTES[TrafficWaypoints.CATEGORY_NORMAL]
    local minutes = range[1] + math.random() * (range[2] - range[1])

    return minutes * self.traffic.settings:get("parkTimeFactor")
end


function TrafficPool:getCanPark(x, z)
    local settings = self.traffic.settings
    local maxParked = math.max(settings:get("poolSize"), settings:get("trafficLimit"))

    return settings:get("parkenAktiv") and settings:get("poolSize") > 0 and self:getNumParked() < maxParked and self:getIsOffRoad(x, z)
end


function TrafficPool:park(rig, x, z)
    local minutes = self:getParkMinutes(rig.target)
    rig.state = TrafficPool.STATE_PARKED
    rig.parkedDay = g_currentMission.environment.currentMonotonicDay
    rig.parkedUntil = TrafficPool.getGameTime() + minutes * 60000
    rig.tractor:stopMotor()
    print(string.format("[LivingRoads] Combination %d parked at %.0f %.0f for %.0f game minutes", rig.id, x, z, minutes))
end


-- parked and done with its break
function TrafficPool:getNumReadyParked()
    local now = TrafficPool.getGameTime()
    local count = 0
    for _, rig in ipairs(self.rigs) do
        if rig.state == TrafficPool.STATE_PARKED and rig.parkedUntil <= now then
            count = count + 1
        end
    end

    return count
end


-- the combination whose break ended first goes out again, isForced takes it before its time
function TrafficPool:wakeParked(isForced)
    local now = TrafficPool.getGameTime()
    local chosen
    for _, rig in ipairs(self.rigs) do
        if rig.state == TrafficPool.STATE_PARKED and (isForced or rig.parkedUntil <= now)
            and (chosen == nil or rig.parkedUntil < chosen.parkedUntil) then
            chosen = rig
        end
    end
    if chosen == nil then
        return false, "nothing parked whose break is over"
    end

    if self:sendOff(chosen) then
        return true, string.format("Combination %d sets off again", chosen.id)
    end
    if chosen.state == TrafficPool.STATE_WAITING then
        return false, string.format("Combination %d found no route and waits", chosen.id)
    end

    return false, string.format("Combination %d found no route and was removed", chosen.id)
end


-- parked combinations do not stay for ever, the month change clears the old ones
function TrafficPool:onPeriodChanged()
    local days = self.traffic.settings:get("aufraeumenMinTage")
    if days <= 0 then
        return
    end

    local today = g_currentMission.environment.currentMonotonicDay
    for i = #self.rigs, 1, -1 do
        local rig = self.rigs[i]
        if rig.state == TrafficPool.STATE_PARKED and today - rig.parkedDay >= days then
            self:removeRig(rig, "month change")
        end
    end
end
