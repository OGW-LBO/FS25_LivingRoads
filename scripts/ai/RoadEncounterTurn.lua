-- Turning with a reverse leg takes the whole junction. The one turning claims it shortly before,
-- everybody else stops outside, at a wider place if there is one, until it is under way again.
-- Whoever is in there already drives out first.
RoadEncounter.TURN_LEAD = 20
RoadEncounter.TURN_RANGE = 60
RoadEncounter.TURN_MARGIN = 1.5
RoadEncounter.TURN_TIMEOUT = 20000
RoadEncounter.TURN_SPOT_RANGE = 40


-- the stretches of our path that belong to a turning manoeuvre
function RoadEncounter:getTurnZones(path)
    if self.turnPath ~= path then
        self.turnPath = path
        self.turnZones = {}
        for _, leg in ipairs(path.legs) do
            if not leg.isForward then
                local fromS = math.max(0, path.s[leg.first] - RoadEncounter.TURN_LEAD)
                local first = leg.first
                while first > 1 and path.s[first] > fromS do
                    first = first - 1
                end
                local middle = leg.first
                local radius = 0
                for i = first, leg.last do
                    radius = math.max(radius, MathUtil.vector2Length(path.x[i] - path.x[middle], path.z[i] - path.z[middle]))
                end
                table.insert(self.turnZones, {fromS = fromS, toS = path.s[leg.last], first = first, last = leg.last,
                    x = path.x[middle], z = path.z[middle], radius = radius})
            end
        end
    end

    return self.turnZones
end


-- where on our path ahead we would get in the way of the one turning, nil if nowhere
function RoadEncounter:getTurnEntry(turner, zone)
    local path, s = self.driver.path, self.driver.pathS
    local turnPath = turner.path
    local reach = (self.driver.profile.width + turner.profile.width) * 0.5 + RoadEncounter.TURN_MARGIN
    local i = self.driver.pathIndex
    while i > 1 and path.s[i] > s - self.driver.profile.length do
        i = i - 1
    end

    while i <= path.numPoints and path.s[i] <= s + RoadEncounter.RANGE_MAX do
        -- most of the path is nowhere near
        if MathUtil.vector2Length(path.x[i] - zone.x, path.z[i] - zone.z) < zone.radius + reach then
            for k = zone.first, zone.last do
                if MathUtil.vector2Length(path.x[i] - turnPath.x[k], path.z[i] - turnPath.z[k]) < reach then
                    return path.s[i]
                end
            end
        end
        i = i + 1
    end

    return nil
end


function RoadEncounter:getTurnHoldS(entryS)
    return entryS - self.driver.profile.front - RoadDriver.STOP_GAP
end


-- nobody in there, and nobody too close to stop before it
function RoadEncounter:getIsTurnFree(zone)
    for _, driver in pairs(LivingRoads.drivers) do
        if driver ~= self.driver and driver.state == RoadDriver.STATE_DRIVE and driver.path ~= nil and driver.encounter ~= nil
            and driver.pathS ~= nil then
            local claim = driver.encounter.turnClaim
            local entryS = driver.encounter:getTurnEntry(self.driver, zone)
            if entryS ~= nil then
                local speed = driver.vehicle:getLastSpeed() / 3.6
                local braking = speed * speed / (2 * RoadDriver.DECELERATION)
                if claim ~= nil or driver.encounter:getTurnHoldS(entryS) < driver.pathS + braking - 1 then
                    return false
                end
            end
        end
    end

    return true
end


-- true while the junction is ours, nothing is settled with anybody then
function RoadEncounter:updateTurnClaim(path, s)
    local claim = self.turnClaim
    if claim ~= nil then
        -- under way forwards again it is ordinary oncoming traffic
        if path.legs[self.driver.legIndex].first < claim.last then
            return true
        end
        self.turnClaim = nil
    end

    for _, zone in ipairs(self:getTurnZones(path)) do
        if s < zone.toS and s > zone.fromS - RoadEncounter.TURN_RANGE then
            local isWaiting = self.driver.vehicle:getLastSpeed() < RoadEncounter.MOVING_SPEED * 0.5
            self.turnWaitTime = isWaiting and (self.turnWaitTime or 0) + RoadEncounter.INTERVAL or 0
            if self:getIsTurnFree(zone) or self.turnWaitTime > RoadEncounter.TURN_TIMEOUT then
                self.turnClaim = zone
                self.turnWaitTime = 0
                self:clearRole()
                return true
            end
            self.turnHoldS = math.max(s, zone.fromS)
        end
    end

    return false
end


-- stops before a junction somebody else turns in, over to the right where there is room
function RoadEncounter:checkTurnClaims(s)
    local claims = self.turnStops or {}
    local stops = {}
    for _, driver in pairs(LivingRoads.drivers) do
        local claim = driver ~= self.driver and driver.encounter ~= nil and driver.state == RoadDriver.STATE_DRIVE and driver.encounter.turnClaim or nil
        if claim ~= nil then
            local stop = claims[claim]
            if stop == nil then
                stop = self:getTurnStop(driver, claim, s)
            end
            stops[claim] = stop
            if stop ~= nil and s <= stop.holdS + 1 then
                self.turnHoldS = math.min(self.turnHoldS or math.huge, stop.holdS)
                if s >= stop.holdS - self.driver.profile.length - self.yield:getRunUp() then
                    self.turnOffset = math.max(self.turnOffset, stop.offset)
                end
            end
        end
    end
    self.turnStops = stops
end


function RoadEncounter:getTurnStop(turner, zone, s)
    local entryS = self:getTurnEntry(turner, zone)
    if entryS == nil then
        return nil
    end

    local holdS = self:getTurnHoldS(entryS)
    local separation = (self.driver.profile.width + turner.profile.width) * 0.5 + RoadEncounter.GAP
    local fromS = math.max(s + self:getSpotLead(true), holdS - RoadEncounter.TURN_SPOT_RANGE)
    local spotS, verge = self.yield:findSpot(fromS, math.min(holdS, self:getSpotLimit()), separation, false)
    if spotS ~= nil then
        return {holdS = spotS, offset = verge}
    end
    local _, room = self.yield:getRoom(holdS - self.driver.profile.length, holdS)

    return {holdS = holdS, offset = math.min(room, separation * 0.5)}
end


-- waiting places only before the next manoeuvre and on the leg we are on
function RoadEncounter:getSpotLimit()
    local driver = self.driver
    local path = driver.path
    local limit = path.s[path.legs[driver.legIndex].last]
    for _, zone in ipairs(self:getTurnZones(path)) do
        if zone.toS > driver.pathS then
            limit = math.min(limit, zone.fromS)
        end
    end

    return limit
end
