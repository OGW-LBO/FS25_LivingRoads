-- Turning places for vehicles without a trailer: forward into one lane, reversing out
-- onto the other.

RoadNetwork.TURN_SEARCH_DISTANCE = 40
RoadNetwork.TURN_MAX_COS = 0.71
RoadNetwork.TURN_END_TOLERANCE = 8
RoadNetwork.TURN_MANOEUVRE_COST = 80
RoadNetwork.TURN_RADIUS_FACTOR = 1.15
RoadNetwork.TURN_MARGIN = 2
RoadNetwork.TURN_ARC_STEP = 1


-- Turning places where a lane S meets a lane T at an angle, at a junction or crossing.
-- The vehicle drives forward into S, reverses on an arc onto T and drives off along T.
-- X is the intersection of both lane lines, the geometry depends on the vehicle and is
-- worked out in getTurnGeometry.
function RoadNetwork:connectTurns()
    local nodes = self.nodes
    local tolerance = RoadNetwork.TURN_END_TOLERANCE
    self.stats.turns = 0

    for i, s0 in ipairs(nodes) do
        self:pauseBuild()
        local s1 = s0.nextNode ~= nil and nodes[s0.nextNode] or nil
        local lengthS = s1 ~= nil and MathUtil.vector2Length(s1.x - s0.x, s1.z - s0.z) or 0

        if lengthS > 1 then
            local sDirX, sDirZ = (s1.x - s0.x) / lengthS, (s1.z - s0.z) / lengthS

            self:forEachNodeNear(s0.x, s0.z, RoadNetwork.TURN_SEARCH_DISTANCE, function(j, u)
                if u.splineIndex == s0.splineIndex or u.prevNode == nil then
                    return
                end

                local p = nodes[u.prevNode]
                local lengthT = MathUtil.vector2Length(u.x - p.x, u.z - p.z)
                if lengthT < 1 or math.abs(s0.y - p.y) > 3 then
                    return
                end

                local tDirX, tDirZ = (u.x - p.x) / lengthT, (u.z - p.z) / lengthT
                local cross = sDirX * tDirZ - sDirZ * tDirX
                if math.abs(sDirX * tDirX + sDirZ * tDirZ) > RoadNetwork.TURN_MAX_COS or math.abs(cross) < 0.1 then
                    return
                end

                local wx, wz = p.x - s0.x, p.z - s0.z
                local a = (wx * tDirZ - wz * tDirX) / cross
                local b = (wx * sDirZ - wz * sDirX) / cross

                -- X has to lie on this segment of both lanes, beyond it only where a lane ends
                local minA = s0.prevNode == nil and -tolerance or 0
                local minB = p.prevNode == nil and -tolerance or 0
                local maxB = u.nextNode == nil and lengthT + tolerance or lengthT
                if a < minA or a > lengthS or b < minB or b > maxB then
                    return
                end

                local turn = {
                    x = s0.x + sDirX * a, z = s0.z + sDirZ * a,
                    sDirX = sDirX, sDirZ = sDirZ, tDirX = tDirX, tDirZ = tDirZ,
                    a = a, lengthS = lengthS,
                    -- room on T behind X, a lane that goes on before p offers more
                    backRoom = b + (p.prevNode ~= nil and self.spacing or 0)
                }

                local cost = RoadNetwork.TURN_MANOEUVRE_COST + MathUtil.vector2Length(u.x - s0.x, u.z - s0.z)
                self:addEdge(i, j, cost, RoadNetwork.EDGE_TURN, nil, nil, nil, turn)
                self.stats.turns = self.stats.turns + 1
            end)
        end
    end
end


-- Fillet of radius r between the ray from X into S and the ray from X back along T.
-- Returns nil if the vehicle cannot turn here.
function RoadNetwork.getTurnGeometry(turn, profile)
    if profile.hasTrailer then
        return nil
    end

    local radius = profile.turnRadius * RoadNetwork.TURN_RADIUS_FACTOR
    local r1x, r1z = turn.sDirX, turn.sDirZ
    local r2x, r2z = -turn.tDirX, -turn.tDirZ
    local alpha = math.acos(math.clamp(r1x * r2x + r1z * r2z, -1, 1))
    local tangent = radius / math.tan(alpha * 0.5)

    local forward = tangent + RoadNetwork.TURN_MARGIN
    local back = tangent + RoadNetwork.TURN_MARGIN
    if turn.a + forward > turn.lengthS or back > turn.backRoom then
        return nil
    end

    local geometry = {
        f = (turn.a + forward) / turn.lengthS,
        startX = turn.x + r1x * forward, startZ = turn.z + r1z * forward,
        endX = turn.x + r2x * back, endZ = turn.z + r2z * back,
        points = {}
    }

    local ax, az = turn.x + r1x * tangent, turn.z + r1z * tangent
    local bx, bz = turn.x + r2x * tangent, turn.z + r2z * tangent
    local bisectorLength = MathUtil.vector2Length(r1x + r2x, r1z + r2z)
    local bisectorX, bisectorZ = (r1x + r2x) / bisectorLength, (r1z + r2z) / bisectorLength
    local centerDistance = radius / math.sin(alpha * 0.5)
    local cx, cz = turn.x + bisectorX * centerDistance, turn.z + bisectorZ * centerDistance

    local angleA = math.atan2(ax - cx, az - cz)
    local angleB = math.atan2(bx - cx, bz - cz)
    local sweep = angleB - angleA
    if sweep > math.pi then
        sweep = sweep - 2 * math.pi
    elseif sweep < -math.pi then
        sweep = sweep + 2 * math.pi
    end

    local numSteps = math.max(2, math.ceil(math.abs(sweep) * radius / RoadNetwork.TURN_ARC_STEP))
    for k = 0, numSteps do
        local angle = angleA + sweep * k / numSteps
        table.insert(geometry.points, {cx + math.sin(angle) * radius, cz + math.cos(angle) * radius})
    end

    return geometry
end
