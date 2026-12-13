-- The two lanes of a turning place the way they really run. Between two nodes a lane may bend
-- by several metres, a manoeuvre laid out along the straight connection would start and end
-- beside the road.

RoadNetwork.TURN_LINE_STEP = 2
RoadNetwork.TURN_LINE_ROUNDS = 4


-- points of a lane from node a to node b of the same spline, with the spline time of each
local function addLane(line, a, b)
    if a == nil or b == nil or a.spline ~= b.spline or b.t <= a.t then
        return false
    end

    local length = MathUtil.vector2Length(b.x - a.x, b.z - a.z)
    local numSteps = math.max(1, math.ceil(length / RoadNetwork.TURN_LINE_STEP))
    for k = #line == 0 and 0 or 1, numSteps do
        local t = a.t + (b.t - a.t) * k / numSteps
        local x, _, z = getSplinePosition(a.spline, t)
        table.insert(line, {x, z, t})
    end

    return true
end


-- a lane that ends at the junction is carried on straight over the gap
local function addGap(line, atStart, distance)
    local first, second = line[1], line[2]
    if not atStart then
        first, second = line[#line], line[#line - 1]
    end
    local dx, dz = first[1] - second[1], first[2] - second[2]
    local length = MathUtil.vector2Length(dx, dz)
    if length < 0.01 then
        return
    end

    local point = {first[1] + dx / length * distance, first[2] + dz / length * distance, first[3]}
    table.insert(line, atStart and 1 or #line + 1, point)
end


local function getCrossing(lineS, lineT)
    for i = 1, #lineS - 1 do
        local a, b = lineS[i], lineS[i + 1]
        local sx, sz = b[1] - a[1], b[2] - a[2]
        for k = 1, #lineT - 1 do
            local c, d = lineT[k], lineT[k + 1]
            local tx, tz = d[1] - c[1], d[2] - c[2]
            local cross = sx * tz - sz * tx
            if math.abs(cross) > 0.000001 then
                local wx, wz = c[1] - a[1], c[2] - a[2]
                local f, g = (wx * tz - wz * tx) / cross, (wx * sz - wz * sx) / cross
                if f >= 0 and f <= 1 and g >= 0 and g <= 1 then
                    return i, k, a[1] + sx * f, a[2] + sz * f
                end
            end
        end
    end

    return nil
end


-- from the crossing into S and from the crossing back along T, nil where the lanes do not meet
local function getLines(turn)
    local s0, s1, t0, t1 = turn.nodeS0, turn.nodeS1, turn.nodeT0, turn.nodeT1
    local lineS, lineT = {}, {}
    if not addLane(lineS, s0, s1) then
        return nil
    end
    addLane(lineT, turn.nodeBefore, t0)
    if not addLane(lineT, t0, t1) then
        return nil
    end
    if s0.prevNode == nil then
        addGap(lineS, true, RoadNetwork.TURN_END_TOLERANCE)
    end
    if t1.nextNode == nil then
        addGap(lineT, false, RoadNetwork.TURN_END_TOLERANCE)
    end

    local i, k, x, z = getCrossing(lineS, lineT)
    if i == nil then
        return nil
    end

    -- The drive comes in over the start of S and goes on over the end of T. With the crossing in
    -- the gap before or behind them the manoeuvre has to reach at least that far, else the line
    -- would jump back to a point the vehicle has already passed.
    local lines = {x = x, z = z, s = {}, t = {}, minS = 0, minT = 0}
    if s0.prevNode == nil and i == 1 then
        lines.minS = MathUtil.vector2Length(s0.x - x, s0.z - z)
    end
    if t1.nextNode == nil and k == #lineT - 1 then
        lines.minT = MathUtil.vector2Length(t1.x - x, t1.z - z)
    end
    for n = i + 1, #lineS do
        table.insert(lines.s, lineS[n])
    end
    for n = k, 1, -1 do
        table.insert(lines.t, lineT[n])
    end

    return lines
end


-- the point of a line at this distance from the crossing
local function getPointAt(line, x, z, distance)
    local lastX, lastZ, lastT, last = x, z, line[1][3], 0
    for _, point in ipairs(line) do
        local reach = MathUtil.vector2Length(point[1] - x, point[2] - z)
        if reach >= distance then
            local f = (distance - last) / math.max(reach - last, 0.001)
            return lastX + (point[1] - lastX) * f, lastZ + (point[2] - lastZ) * f, lastT + (point[3] - lastT) * f
        end
        lastX, lastZ, lastT, last = point[1], point[2], point[3], reach
    end

    return nil
end


-- the manoeuvre for this vehicle with its start and its end on the lanes: the room it takes
-- depends on the angle and the angle on how far along the lanes it reaches
function RoadNetwork.getTurnOnLanes(turn, profile)
    if turn.lines == nil then
        turn.lines = getLines(turn) or false
    end
    local lines = turn.lines
    if not lines then
        return nil
    end

    local x, z = lines.x, lines.z
    local sDirX, sDirZ, tDirX, tDirZ = turn.sDirX, turn.sDirZ, turn.tDirX, turn.tDirZ
    local startX, startZ, startT, backX, backZ, endT
    for _ = 1, RoadNetwork.TURN_LINE_ROUNDS do
        local reach = RoadNetwork.getTurnReach(sDirX, sDirZ, tDirX, tDirZ, profile)
        local reachS, reachT = math.max(reach, lines.minS), math.max(reach, lines.minT)
        startX, startZ, startT = getPointAt(lines.s, x, z, reachS)
        backX, backZ, endT = getPointAt(lines.t, x, z, reachT)
        if startX == nil or backX == nil then
            return nil
        end
        sDirX, sDirZ = (startX - x) / reachS, (startZ - z) / reachS
        tDirX, tDirZ = (x - backX) / reachT, (z - backZ) / reachT
    end

    local geometry = RoadNetwork.makeTurnGeometry({x = x, z = z, sDirX = sDirX, sDirZ = sDirZ, tDirX = tDirX, tDirZ = tDirZ,
        a = 0, lengthS = math.huge, backRoom = math.huge}, profile)
    if geometry ~= nil then
        geometry.startX, geometry.startZ, geometry.startT = startX, startZ, startT
        geometry.endX, geometry.endZ, geometry.endT = backX, backZ, endT
    end

    return geometry
end
