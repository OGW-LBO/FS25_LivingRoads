-- Every bridged junction keeps all lines that were found for it, best first. A combination
-- takes a line on which it touches nothing and keeps its tyres on the roadway: of the best
-- lines that it fits through, the one leaving it the most room. Where every line runs a tyre
-- off the roadway, it takes the one that does so least; where it touches something on every
-- line or cannot turn tight enough to stay on any, the junction is shut for it.

RoadNetwork.JUNCTION_GOOD_RADIUS = 10
-- a bend counts once it turns the way by this angle, smaller wiggles are no bend
RoadNetwork.JUNCTION_TURN_ANGLE = math.rad(10)
RoadNetwork.JUNCTION_CURVE_DISTANCE = 3
-- how far a bend is moved at its middle, outwards so that trailers cut less into the inside,
-- inwards where the plain bend runs close to the outer edge
RoadNetwork.JUNCTION_SWINGS = {-2, -1, 1, 2}


-- curvature over a stretch before and after every point, positive to the left
local function getCurvatures(points)
    local n = #points
    local angles = {}
    for k = 1, n do
        local j, m = k, k
        while j > 1 and MathUtil.vector2Length(points[k][1] - points[j][1], points[k][2] - points[j][2]) < RoadNetwork.JUNCTION_CURVE_DISTANCE do
            j = j - 1
        end
        while m < n and MathUtil.vector2Length(points[m][1] - points[k][1], points[m][2] - points[k][2]) < RoadNetwork.JUNCTION_CURVE_DISTANCE do
            m = m + 1
        end
        angles[k] = 0
        if j < k and m > k then
            local ax, az = points[k][1] - points[j][1], points[k][2] - points[j][2]
            local bx, bz = points[m][1] - points[k][1], points[m][2] - points[k][2]
            local la, lb = MathUtil.vector2Length(ax, az), MathUtil.vector2Length(bx, bz)
            if la > 0.01 and lb > 0.01 then
                angles[k] = math.atan2(ax * bz - az * bx, ax * bx + az * bz) / ((la + lb) * 0.5)
            end
        end
    end

    return angles
end


-- tightest radius and number of bends one after the other; a line that bends left, right and
-- left again has three where one would do. A bend the other way only counts once the line
-- has turned back by the full angle, a little wobble does not.
function RoadNetwork.getLineShape(points)
    local minRadius = math.huge
    for _, curvature in ipairs(getCurvatures(points)) do
        if math.abs(curvature) > 0.0001 then
            minRadius = math.min(minRadius, 1 / math.abs(curvature))
        end
    end

    -- the turn at every point between the segments before and after it
    local numBends, direction, against = 0, 0, 0
    local limit = RoadNetwork.JUNCTION_TURN_ANGLE
    local lastX, lastZ
    for k = 2, #points do
        local dx, dz = points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2]
        local angle = 0
        if MathUtil.vector2Length(dx, dz) > 0.1 then
            if lastX ~= nil then
                angle = math.atan2(lastX * dz - lastZ * dx, lastX * dx + lastZ * dz)
            end
            lastX, lastZ = dx, dz
        end
        if direction == 0 then
            against = against + angle
            if math.abs(against) >= limit then
                direction, against, numBends = against > 0 and 1 or -1, 0, 1
            end
        else
            against = math.min(0, against + angle * direction)
            if against <= -limit then
                direction, against, numBends = -direction, 0, numBends + 1
            end
        end
    end

    return minRadius, numBends
end


-- the same bend moved away from its inside, or towards it for a negative amount; most at the
-- middle and not at all at both ends, where it joins the lanes
function RoadNetwork.getSwungPoints(points, amount)
    local n = #points
    if n < 3 then
        return nil
    end

    local turn, length = 0, 0
    for k = 2, n - 1 do
        local ax, az = points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2]
        local bx, bz = points[k + 1][1] - points[k][1], points[k + 1][2] - points[k][2]
        turn = turn + math.atan2(ax * bz - az * bx, ax * bx + az * bz)
    end
    for k = 2, n do
        length = length + MathUtil.vector2Length(points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2])
    end
    if math.abs(turn) < RoadNetwork.JUNCTION_TURN_ANGLE or length < 1 then
        return nil
    end

    local outward = turn > 0 and -1 or 1
    local swung, s = {}, 0
    for k = 1, n do
        if k > 1 then
            s = s + MathUtil.vector2Length(points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2])
        end
        local a, b = points[math.max(1, k - 1)], points[math.min(n, k + 1)]
        local dx, dz = b[1] - a[1], b[2] - a[2]
        local dirLength = math.max(MathUtil.vector2Length(dx, dz), 0.001)
        local offset = outward * amount * math.sin(math.pi * s / length)
        table.insert(swung, {points[k][1] - dz / dirLength * offset, points[k][2] + dx / dirLength * offset})
    end

    return swung
end


-- measured and described once, all that is needed to rank it and to check it per vehicle
function RoadNetwork:prepareJunction(junction, startX, startZ)
    local points = junction.points
    junction.clearance = self:measureClearance(points)
    junction.numOffRoad = junction.clearance.hasRoad and junction.clearance.numOffRoad or 0
    junction.fit = {}

    junction.guide = {}
    if MathUtil.vector2Length(points[1][1] - startX, points[1][2] - startZ) > 0.05 then
        table.insert(junction.guide, {startX, startZ})
    end
    for _, point in ipairs(points) do
        table.insert(junction.guide, point)
    end
    junction.minRadius, junction.numBends = RoadNetwork.getLineShape(junction.guide)
end


-- on the tarmac first, then with as few bends as possible, a plain bend before a way round,
-- then a comfortable radius; among comfortable ways round the one joining earliest
local function getIsBetter(a, b)
    if a.numOffRoad ~= b.numOffRoad then
        return a.numOffRoad < b.numOffRoad
    end
    if a.numBends ~= b.numBends then
        return a.numBends < b.numBends
    end
    if (a.isDetour == true) ~= (b.isDetour == true) then
        return not a.isDetour
    end
    local isGood = a.minRadius >= RoadNetwork.JUNCTION_GOOD_RADIUS
    local isOtherGood = b.minRadius >= RoadNetwork.JUNCTION_GOOD_RADIUS
    if isGood ~= isOtherGood then
        return isGood
    end
    if not isGood and a.minRadius ~= b.minRadius then
        return a.minRadius > b.minRadius
    end

    return a.order < b.order
end


function RoadNetwork.rankJunctions(group)
    for order, junction in ipairs(group.candidates) do
        junction.order = order
    end
    table.sort(group.candidates, getIsBetter)
    for rank, junction in ipairs(group.candidates) do
        junction.rank = rank
    end
end


-- room left to anything blocking and to the edge of the roadway, and how far the vehicle
-- swings out. The room takes by far the longest to measure, for a line on which the vehicle
-- swings out further than maxSwing it is left out and nil.
function RoadNetwork.getJunctionFit(junction, profile, maxSwing)
    local fit = junction.fit[profile.key]
    if fit == nil then
        fit = {swing = RoadNetwork.getJunctionSwing(junction, profile)}
        junction.fit[profile.key] = fit
    end
    if fit.free == nil and (maxSwing == nil or fit.swing <= maxSwing) then
        local free, road = RoadSweep.getMargins(junction, profile)
        fit.free, fit.road, fit.freeWorst, fit.roadWorst = free.margin, road.margin, free, road
    end

    return fit.free, fit.road, fit.swing
end


local function getIsMeasured(junction, profile, maxSwing)
    local fit = junction.fit[profile.key]
    return fit ~= nil and (fit.free ~= nil or fit.swing > maxSwing)
end


local function getIsSameKind(a, b)
    return a.numOffRoad == b.numOffRoad and a.numBends == b.numBends and (a.isDetour == true) == (b.isDetour == true)
end


-- the line this combination takes at the junction, false where it fits through none. With a
-- deadline it returns nil once the time is up and a line is still unchecked, after at least
-- one check; the checks done so far are kept.
function RoadNetwork.getJunctionChoice(group, profile, deadline)
    local choice = group.choice[profile.key]
    if choice == nil then
        local hasChecked = false
        local function getIsTimeUp(junction, maxSwing)
            if getIsMeasured(junction, profile, maxSwing) then
                return false
            end
            local isTimeUp = deadline ~= nil and hasChecked and getTimeSec() >= deadline
            hasChecked = true
            return isTimeUp
        end

        choice = false
        local bestRoad, bestRoom = -math.huge, -math.huge
        local isOnRoadway = false
        for _, junction in ipairs(group.candidates) do
            if isOnRoadway and not getIsSameKind(junction, choice) then
                break
            end
            if getIsTimeUp(junction, RoadNetwork.SWING_GOOD) then
                return nil
            end
            local free, road, swing = RoadNetwork.getJunctionFit(junction, profile, RoadNetwork.SWING_GOOD)
            if swing <= RoadNetwork.SWING_GOOD and free >= 0 then
                if road >= 0 then
                    if not isOnRoadway or math.min(free, road) > bestRoom then
                        choice, bestRoom = junction, math.min(free, road)
                    end
                    isOnRoadway = true
                elseif not isOnRoadway and road > bestRoad then
                    choice, bestRoad = junction, road
                end
            end
        end

        -- where none of these fits, the one on which it swings out least
        local bestFree, bestSwing, leastSwing = -math.huge, math.huge, math.huge
        local closest
        if not choice then
            for _, junction in ipairs(group.candidates) do
                if getIsTimeUp(junction, RoadNetwork.SWING_MAX) then
                    return nil
                end
                local free, road, swing = RoadNetwork.getJunctionFit(junction, profile, RoadNetwork.SWING_MAX)
                if swing <= RoadNetwork.SWING_MAX then
                    if free >= 0 and swing < bestSwing then
                        choice, bestSwing, bestRoad, isOnRoadway = junction, swing, road, road >= 0
                    end
                    if free > bestFree then
                        bestFree, closest = free, junction
                    end
                end
                leastSwing = math.min(leastSwing, swing)
            end
        end
        group.choice[profile.key] = choice

        if not choice and closest == nil then
            LivingRoads.logDebug("Junction at %.0f %.0f too tight for %s with a turning radius of %.1f m, it would swing out by %.1f m",
                group.x, group.z, profile.className, profile.turnRadius, leastSwing)
        elseif not choice then
            LivingRoads.logDebug("Junction at %.0f %.0f too tight for %s, %.1f m short: %s", group.x, group.z, profile.className, -bestFree,
                RoadSweep.getMarginText(closest, closest.fit[profile.key].freeWorst, "body"))
        elseif not isOnRoadway then
            LivingRoads.logDebug("Junction at %.0f %.0f: %s leaves the roadway by %.1f m: %s", group.x, group.z, profile.className, -bestRoad,
                RoadSweep.getMarginText(choice, choice.fit[profile.key].roadWorst, "tyres"))
        end
    end

    return choice
end
