-- Text dump of the road network for checking it outside the game, see tools/.

-- plain text dump for checking the network outside the game: splines every metre, nodes, edges,
-- and the combination of the given vehicle
function RoadNetwork:writeToFile(filename, areaX, areaZ, vehicle)
    if not self:getIsReady() then
        return false
    end

    local file = io.open(filename, "w")
    if file == nil then
        return false
    end

    for splineIndex, spline in ipairs(g_currentMission.aiSystem.roadSplines) do
        local length = getSplineLength(spline) or 0
        file:write(string.format("S %d %.1f %s\n", splineIndex, length, tostring(getUserAttribute(spline, "maxWidth"))))
        if length > 0 then
            local t = 0
            local x, _, z = getSplinePosition(spline, 0)
            file:write(string.format("P %d %.2f %.2f\n", splineIndex, x, z))
            while t < 1 do
                local nx, _, nz, nt = getSplinePositionWithDistance(spline, t, 1, true, 0.01)
                if nt == nil or nt <= t then
                    break
                end
                file:write(string.format("P %d %.2f %.2f\n", splineIndex, nx, nz))
                t = nt
            end
        end
    end

    for i, node in ipairs(self.nodes) do
        file:write(string.format("N %d %d %.4f %.2f %.2f %.2f %.3f %.3f %d %d %.1f %d %s\n", i, node.splineIndex, node.t, node.x, node.y, node.z,
            node.dirX, node.dirZ, node.prevNode or 0, node.nextNode or 0, node.width, node.lanes, tostring(self.mainNetwork[i] == true)))
    end

    for i, list in pairs(self.edges) do
        for _, edge in ipairs(list) do
            file:write(string.format("E %d %d %d %.1f\n", i, edge.to, edge.kind, edge.cost))
        end
    end

    -- every bridged junction with the room measured at each of its points
    for i, list in pairs(self.edges) do
        for _, edge in ipairs(list) do
            local junction = edge.junction
            if edge.kind == RoadNetwork.EDGE_JUNCTION and junction.clearance ~= nil then
                file:write(string.format("J %d %d %d %d %d\n", i, edge.to, junction.isDetour and 1 or 0, #junction.points, junction.rank or 0))
                local clearance = junction.clearance
                for k, point in ipairs(junction.points) do
                    file:write(string.format("Q %.2f %.2f %.2f %.2f %.2f %.2f\n", point[1], point[2],
                        clearance.freeLeft[k], clearance.freeRight[k], clearance.roadLeft[k], clearance.roadRight[k]))
                end
            end
        end
    end

    if vehicle ~= nil then
        RoadVehicleChain.writeToFile(file, vehicle)
    end

    -- ground cells round every junction, blocked junction and the given area
    local map = self.navigationMap
    if map ~= nil then
        local areas = {}
        for _, position in ipairs(self.blockedJunctionPositions or {}) do
            table.insert(areas, position)
        end
        for _, list in pairs(self.edges) do
            for _, edge in ipairs(list) do
                if edge.kind == RoadNetwork.EDGE_JUNCTION then
                    local point = edge.junction.points[math.ceil(#edge.junction.points / 2)]
                    table.insert(areas, {point[1], point[2]})
                end
            end
        end
        if areaX ~= nil then
            table.insert(areas, {areaX, areaZ})
        end

        local done = {}
        for _, area in ipairs(areas) do
            local cx, cz = math.floor(area[1]), math.floor(area[2])
            for x = cx - 40, cx + 40 do
                for z = cz - 40, cz + 40 do
                    local key = x * 100000 + z
                    if not done[key] then
                        done[key] = true
                        local ground = self:getGroundCell(x, z)
                        file:write(string.format("B %d %d %d %d %d\n", x, z, ground.isBlocking and 1 or 0, math.floor((ground.cost or 0) + 0.5), ground.isRoad and 1 or 0))
                    end
                end
            end
        end
    end

    file:close()
    self.groundCache = nil
    return true
end
