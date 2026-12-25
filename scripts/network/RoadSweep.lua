-- How much ground a combination covers when it follows a line. The tractor steers at a point
-- ahead of its rear axle the way the driver does, no tighter than it can turn, and every
-- trailer is pulled along behind its hitch. What sticks out to either side of the line is
-- set against the room measured there.

RoadSweep = {}
RoadSweep.STEP = 0.5
RoadSweep.SIDE_STEP = 1
RoadSweep.RUN_IN = 2
RoadSweep.LOOK_AHEAD_MIN = 5
RoadSweep.LOOK_AHEAD_MAX = 20
RoadSweep.LOOK_AHEAD_TIME = 0.8
RoadSweep.LOOK_AHEAD_CURVE_MIN = 3.5
RoadSweep.LOOK_AHEAD_CURVE_FACTOR = 0.3
-- ground is read in cells of one metre, an edge lies anywhere within the cell
RoadSweep.CELL_TOLERANCE = 0.5


-- a far target cuts tight bends, the look ahead shrinks with the radius ahead
function RoadSweep.getLookAhead(speed, curvature)
    local lookAhead = math.clamp(RoadSweep.LOOK_AHEAD_MIN + speed * RoadSweep.LOOK_AHEAD_TIME, RoadSweep.LOOK_AHEAD_MIN, RoadSweep.LOOK_AHEAD_MAX)
    if curvature > 0.001 then
        lookAhead = math.max(RoadSweep.LOOK_AHEAD_CURVE_MIN, math.min(lookAhead, RoadSweep.LOOK_AHEAD_CURVE_FACTOR / curvature))
    end

    return lookAhead
end


-- the line the tractor follows: straight in, the driven points, straight out far enough for
-- the whole combination to leave the measured points behind
local function getGuide(guide, profile)
    local gx, gz = {}, {}
    local function add(x, z)
        local m = #gx
        if m == 0 or MathUtil.vector2Length(x - gx[m], z - gz[m]) > 0.05 then
            table.insert(gx, x)
            table.insert(gz, z)
        end
    end

    local first, second = guide[1], guide[2]
    local last, beforeLast = guide[#guide], guide[#guide - 1]
    local inX, inZ = second[1] - first[1], second[2] - first[2]
    local outX, outZ = last[1] - beforeLast[1], last[2] - beforeLast[2]
    local inLength, outLength = math.max(MathUtil.vector2Length(inX, inZ), 0.01), math.max(MathUtil.vector2Length(outX, outZ), 0.01)
    local runIn = profile.length + RoadSweep.RUN_IN
    local runOut = profile.length + RoadSweep.LOOK_AHEAD_MAX + RoadSweep.RUN_IN

    add(first[1] - inX / inLength * runIn, first[2] - inZ / inLength * runIn)
    for _, point in ipairs(guide) do
        add(point[1], point[2])
    end
    add(last[1] + outX / outLength * runOut, last[2] + outZ / outLength * runOut)

    local gs, gk = {0}, {0}
    for m = 2, #gx do
        gs[m] = gs[m - 1] + MathUtil.vector2Length(gx[m] - gx[m - 1], gz[m] - gz[m - 1])
        gk[m] = 0
        if m < #gx then
            local ax, az = gx[m] - gx[m - 1], gz[m] - gz[m - 1]
            local bx, bz = gx[m + 1] - gx[m], gz[m + 1] - gz[m]
            local length = (MathUtil.vector2Length(ax, az) + MathUtil.vector2Length(bx, bz)) * 0.5
            gk[m] = math.abs(math.atan2(ax * bz - az * bx, ax * bx + az * bz)) / math.max(length, 0.01)
        end
    end

    return gx, gz, gs, gk, runIn
end


-- The tractor driving along a guide, shared by the sweep and the check of how far it swings
-- out. step moves it on and is false once the guide is done.
local function newRun(guide, profile)
    local gx, gz, gs, gk, runIn = getGuide(guide, profile)
    local numGuide = #gx

    local segment = 1
    local function project(x, z)
        while segment < numGuide - 1 do
            local dx, dz = gx[segment + 1] - gx[segment], gz[segment + 1] - gz[segment]
            if (x - gx[segment + 1]) * dx + (z - gz[segment + 1]) * dz <= 0 then
                break
            end
            segment = segment + 1
        end
        local dx, dz = gx[segment + 1] - gx[segment], gz[segment + 1] - gz[segment]
        local length = math.max(MathUtil.vector2Length(dx, dz), 0.001)
        local f = math.clamp(((x - gx[segment]) * dx + (z - gz[segment]) * dz) / (length * length), 0, 1)
        return gs[segment] + f * length
    end

    local function getPointAt(s)
        local m = segment
        while m < numGuide - 1 and gs[m + 1] < s do
            m = m + 1
        end
        local length = math.max(gs[m + 1] - gs[m], 0.001)
        local f = math.clamp((s - gs[m]) / length, 0, 1)
        return gx[m] + (gx[m + 1] - gx[m]) * f, gz[m] + (gz[m + 1] - gz[m]) * f
    end

    local function getCurvatureAhead(s0, s1)
        local curvature = 0
        for m = segment, numGuide do
            if gs[m] > s1 then
                break
            end
            if gs[m] >= s0 then
                curvature = math.max(curvature, gk[m])
            end
        end
        return curvature
    end

    local maxCurvature = 1 / math.max(profile.turnRadius, 0.1)
    local lateralAcceleration = profile.lateralAcceleration
    if profile.hasTrailer then
        lateralAcceleration = lateralAcceleration * RoadNetwork.TRAILER_CURVE_FACTOR
    end
    local maxSpeed = profile.maxSpeed / 3.6
    local endS = gs[numGuide] - RoadSweep.LOOK_AHEAD_MAX
    local step = RoadSweep.STEP
    local stepsLeft = math.ceil(gs[numGuide] / step)

    local run = {startS = runIn, endS = gs[numGuide] - profile.length - RoadSweep.LOOK_AHEAD_MAX - RoadSweep.RUN_IN}

    function run.getStart()
        local dx, dz = gx[2] - gx[1], gz[2] - gz[1]
        local length = math.max(MathUtil.vector2Length(dx, dz), 0.001)
        return {x = gx[1], z = gz[1], dirX = dx / length, dirZ = dz / length}
    end

    -- where the tractor is along the guide and how far beside it
    function run.getOffset(tractor)
        local s = project(tractor.x, tractor.z)
        local x, z = getPointAt(s)
        return s, MathUtil.vector2Length(tractor.x - x, tractor.z - z)
    end

    function run.step(tractor)
        local s = project(tractor.x, tractor.z)
        if s >= endS or stepsLeft <= 0 then
            return false
        end
        stepsLeft = stepsLeft - 1

        -- the driver slows down for the bends ahead and looks less far
        local curvature = getCurvatureAhead(s, s + RoadSweep.getLookAhead(maxSpeed, 0))
        local speed = maxSpeed
        if curvature > 0.0001 then
            speed = math.min(speed, math.sqrt(lateralAcceleration / curvature))
        end
        local tx, tz = getPointAt(s + RoadSweep.getLookAhead(speed, curvature) + profile.steerOffset)

        local dx, dz = tx - tractor.x, tz - tractor.z
        local forward = dx * tractor.dirX + dz * tractor.dirZ
        local side = dz * tractor.dirX - dx * tractor.dirZ
        local steer = 0
        if forward <= 0 then
            steer = side >= 0 and maxCurvature or -maxCurvature
        elseif dx * dx + dz * dz > 0.0001 then
            steer = math.clamp(2 * side / (dx * dx + dz * dz), -maxCurvature, maxCurvature)
        end

        -- half the turn before the step, half after it
        local c, sn = math.cos(steer * step * 0.5), math.sin(steer * step * 0.5)
        tractor.dirX, tractor.dirZ = tractor.dirX * c - tractor.dirZ * sn, tractor.dirZ * c + tractor.dirX * sn
        tractor.x, tractor.z = tractor.x + tractor.dirX * step, tractor.z + tractor.dirZ * step
        tractor.dirX, tractor.dirZ = tractor.dirX * c - tractor.dirZ * sn, tractor.dirZ * c + tractor.dirX * sn

        return true
    end

    return run
end


-- the furthest the rear axle of the tractor gets away from the guide
function RoadSweep.getSwing(guide, profile)
    if #guide < 2 then
        return 0
    end
    local run = newRun(guide, profile)
    local tractor = run.getStart()
    local swing = 0
    while run.step(tractor) do
        local s, offset = run.getOffset(tractor)
        if s > run.startS and s < run.endS then
            swing = math.max(swing, offset)
        end
    end

    return swing
end


-- distance to each side of the measured points the combination needs while it drives along
-- guide, once for the bodies and once for the tyres; points is the measured part of the guide.
-- trace, if given, collects every sampled point for the tools on the PC
function RoadSweep.getEnvelope(guide, points, profile, trace, isTyresOnly)
    local n = #points
    local body = {left = {}, right = {}, leftUnit = {}, rightUnit = {}}
    local tyres = {left = {}, right = {}, leftUnit = {}, rightUnit = {}}
    for k = 1, n do
        body.left[k], body.right[k], tyres.left[k], tyres.right[k] = 0, 0, 0, 0
    end
    if #guide < 2 or n < 2 then
        return body, tyres
    end

    local run = newRun(guide, profile)

    -- direction and spacing of the measured points
    local dirsX, dirsZ, spacing = {}, {}, math.huge
    for k = 1, n do
        local a, b = points[math.max(1, k - 1)], points[math.min(n, k + 1)]
        local dx, dz = b[1] - a[1], b[2] - a[2]
        local length = math.max(MathUtil.vector2Length(dx, dz), 0.001)
        dirsX[k], dirsZ[k] = dx / length, dz / length
        if k > 1 then
            spacing = math.min(spacing, math.max(MathUtil.vector2Length(points[k][1] - points[k - 1][1], points[k][2] - points[k - 1][2]), 0.5))
        end
    end

    local hints, reaches = {}, {}
    local function record(need, unitIndex, x, z, reach)
        if trace ~= nil then
            table.insert(trace, {x, z, need == body and 1 or 2})
        end
        local hint = hints[unitIndex]
        local best, bestK = math.huge, hint
        for k = math.max(1, hint - reach), math.min(n, hint + reach) do
            local dx, dz = x - points[k][1], z - points[k][2]
            local distance = dx * dx + dz * dz
            if distance < best then
                best, bestK = distance, k
            end
        end
        local dx, dz = x - points[bestK][1], z - points[bestK][2]
        local along = dx * dirsX[bestK] + dz * dirsZ[bestK]
        if (bestK == 1 and along < -spacing * 0.5) or (bestK == n and along > spacing * 0.5) then
            return
        end
        local side = dz * dirsX[bestK] - dx * dirsZ[bestK]
        if side > need.left[bestK] then
            need.left[bestK], need.leftUnit[bestK] = side, unitIndex
        elseif -side > need.right[bestK] then
            need.right[bestK], need.rightUnit[bestK] = -side, unitIndex
        end
    end

    -- both sides of a unit from back to front at least every side step
    local function recordSides(need, j, axle, from, to, halfWidth)
        local leftX, leftZ = -axle.dirZ * halfWidth, axle.dirX * halfWidth
        local u = from
        while true do
            local cx, cz = axle.x + axle.dirX * u, axle.z + axle.dirZ * u
            record(need, j, cx + leftX, cz + leftZ, reaches[j])
            record(need, j, cx - leftX, cz - leftZ, reaches[j])
            if u >= to then
                break
            end
            u = math.min(u + RoadSweep.SIDE_STEP, to)
        end
    end

    -- the combination starts stretched out on the way in
    local units = profile.units
    local axles = {run.getStart()}
    for j = 2, #units do
        local prev, unit = axles[j - 1], units[j]
        local back = unit.hitch + unit.length
        table.insert(axles, {x = prev.x - prev.dirX * back, z = prev.z - prev.dirZ * back, dirX = prev.dirX, dirZ = prev.dirZ})
    end

    for j, unit in ipairs(units) do
        hints[j] = 1
        reaches[j] = math.ceil(math.max(unit.front, -unit.back, unit.width) / spacing) + 2
    end

    local tractor = axles[1]
    while run.step(tractor) do
        for j = 2, #units do
            local prev, axle, unit = axles[j - 1], axles[j], units[j]
            local hitchX, hitchZ = prev.x - prev.dirX * unit.hitch, prev.z - prev.dirZ * unit.hitch
            local hx, hz = hitchX - axle.x, hitchZ - axle.z
            local length = MathUtil.vector2Length(hx, hz)
            if length > 0.001 then
                axle.dirX, axle.dirZ = hx / length, hz / length
            end
            axle.x, axle.z = hitchX - axle.dirX * unit.length, hitchZ - axle.dirZ * unit.length
        end

        -- outline of every unit, sampled along both sides
        for j, unit in ipairs(units) do
            local axle = axles[j]
            local hint = hints[j]
            local function distanceTo(k)
                return MathUtil.vector2Length(axle.x - points[k][1], axle.z - points[k][2])
            end
            while hint < n and distanceTo(hint + 1) < distanceTo(hint) do
                hint = hint + 1
            end
            hints[j] = hint

            if distanceTo(hint) < math.max(unit.front, -unit.back) + unit.width + spacing then
                if not isTyresOnly then
                    recordSides(body, j, axle, unit.back, unit.front, unit.width * 0.5)
                end
                recordSides(tyres, j, axle, unit.wheelBack or 0, unit.wheelFront or 0, (unit.track or unit.width) * 0.5)
            end
        end
    end

    return body, tyres
end


-- the narrowest margins left along a junction line, negative where the combination does not
-- fit: first between the bodies and anything the navigation map blocks, then, where the line
-- runs on the roadway, between the tyres and its edge. Each comes with the place where it is
-- tightest, for the log.
function RoadSweep.getMargins(junction, profile)
    local body, tyres = RoadSweep.getEnvelope(junction.guide, junction.points, profile)
    local clearance = junction.clearance
    local free = {margin = math.huge}
    local road = {margin = math.huge}
    local function check(worst, k, isLeft, room, need)
        local wanted = isLeft and need.left[k] or need.right[k]
        if room - wanted < worst.margin then
            worst.margin, worst.k, worst.isLeft, worst.room, worst.need = room - wanted, k, isLeft, room, wanted
            worst.unit = (isLeft and need.leftUnit[k] or need.rightUnit[k]) or 1
        end
    end
    for k = 1, #junction.points do
        check(free, k, true, clearance.freeLeft[k], body)
        check(free, k, false, clearance.freeRight[k], body)
        if clearance.isOnRoad[k] then
            check(road, k, true, clearance.roadLeft[k], tyres)
            check(road, k, false, clearance.roadRight[k], tyres)
        end
    end
    free.margin = free.margin + RoadSweep.CELL_TOLERANCE
    road.margin = road.margin + RoadSweep.CELL_TOLERANCE

    return free, road
end


-- how far the tyres get beside the roadway along points, where the line itself runs on it
function RoadSweep.getOffRoad(points, clearance, profile)
    local _, tyres = RoadSweep.getEnvelope(points, points, profile, nil, true)
    local offRoad = 0
    for k = 1, #points do
        if clearance.isOnRoad[k] then
            offRoad = math.max(offRoad, tyres.left[k] - clearance.roadLeft[k], tyres.right[k] - clearance.roadRight[k])
        end
    end

    return math.max(0, offRoad - RoadSweep.CELL_TOLERANCE)
end


-- where a margin is tightest, in words for the log
function RoadSweep.getMarginText(junction, worst, what)
    if worst.k == nil then
        return ""
    end
    local point = junction.points[worst.k]
    local link = worst.unit == 1 and "tractor" or string.format("link %d", worst.unit)

    return string.format("%s of the %s on the %s at %.0f %.0f needs %.1f m, room %.1f m", what, link, worst.isLeft and "right" or "left",
        point[1], point[2], worst.need, worst.room)
end
