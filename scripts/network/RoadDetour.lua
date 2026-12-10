-- Ways round islands and fences where a lane ends short of the road it leads into.

RoadNetwork.DETOUR_LANE_DISTANCE = 15
RoadNetwork.DETOUR_ENTRY_DISTANCES = {10, 15, 20, 30, 40}
RoadNetwork.DETOUR_LEAD = 6
RoadNetwork.DETOUR_MARGIN = 12
RoadNetwork.DETOUR_CLEARANCE = 2
RoadNetwork.DETOUR_MAX_CELLS = 15000
RoadNetwork.DETOUR_BAND_ITERATIONS = 400
RoadNetwork.DETOUR_BAND_SETTLED = 0.01
RoadNetwork.DETOUR_STEP = 2
RoadNetwork.DETOUR_CENTER_RANGE = 6
RoadNetwork.DETOUR_CENTER_COST = 0.15
RoadNetwork.DETOUR_EDGE_RANGE = 2.5
RoadNetwork.DETOUR_EDGE_KEEP = 1.5
RoadNetwork.DETOUR_EDGE_COST = 0.3
RoadNetwork.DETOUR_ROUGH_COST = 1.5
RoadNetwork.DETOUR_OFF_ROAD_COST = 1.5


-- where the simple bends hit an island or a fence, a way is searched cell by cell over the
-- navigation map, kept clear of anything blocking and bent as evenly as a flexible slat
function RoadNetwork:findDetour(startX, startZ, startDirX, startDirZ, endX, endZ, endDirX, endDirZ)
    local map = self.navigationMap
    if map == nil then
        return nil
    end

    local lead = RoadNetwork.DETOUR_LEAD
    local ax, az = startX + startDirX * lead, startZ + startDirZ * lead
    local bx, bz = endX - endDirX * lead, endZ - endDirZ * lead
    local margin = RoadNetwork.DETOUR_MARGIN
    local minX, minZ = math.floor(math.min(startX, endX) - margin), math.floor(math.min(startZ, endZ) - margin)
    local width = math.floor(math.max(startX, endX) + margin) - minX + 1
    local height = math.floor(math.max(startZ, endZ) + margin) - minZ + 1
    if width * height > RoadNetwork.DETOUR_MAX_CELLS then
        return nil
    end

    -- a cell covers one square metre from its corner on
    -- roadside strips and anything but tarmac cost more, the way keeps to the road itself
    local blocked, costs, offRoad, baseCost, hasRoad = {}, {}, {}, math.huge, false
    for gx = 0, width - 1 do
        for gz = 0, height - 1 do
            local ground = self:getGroundCell(minX + gx, minZ + gz)
            local key = gx * height + gz
            if ground.isBlocking then
                blocked[key] = true
            else
                costs[key] = ground.cost
                if ground.cost ~= nil and ground.cost > 0 then
                    baseCost = math.min(baseCost, ground.cost)
                end
                if ground.isRoad then
                    hasRoad = true
                else
                    offRoad[key] = true
                end
            end
        end
    end
    local function getRoughness(key)
        local roughness = 1
        local cost = costs[key]
        if cost ~= nil and baseCost ~= math.huge and cost > baseCost then
            roughness = roughness + RoadNetwork.DETOUR_ROUGH_COST
        end
        if hasRoad and offRoad[key] then
            roughness = roughness + RoadNetwork.DETOUR_OFF_ROAD_COST
        end
        return roughness
    end

    local reach = math.ceil(RoadNetwork.DETOUR_CLEARANCE)
    local clearanceSq = RoadNetwork.DETOUR_CLEARANCE * RoadNetwork.DETOUR_CLEARANCE
    local free = {}
    local function getIsCellFree(gx, gz)
        if gx < reach or gz < reach or gx >= width - reach or gz >= height - reach then
            return false
        end
        local key = gx * height + gz
        if free[key] == nil then
            local isFree = true
            for ox = -reach, reach do
                for oz = -reach, reach do
                    if ox * ox + oz * oz <= clearanceSq and blocked[(gx + ox) * height + gz + oz] then
                        isFree = false
                    end
                end
            end
            free[key] = isFree
        end
        return free[key]
    end

    local function getIsPointFree(x, z)
        return getIsCellFree(math.floor(x) - minX, math.floor(z) - minZ)
    end

    -- distance of every cell to the nearest source cell, up to range
    local function getDistances(sources, range)
        local distance = {}
        local queue, first = {}, 1
        for key in pairs(sources) do
            distance[key] = 0
            table.insert(queue, key)
        end
        while first <= #queue do
            local key = queue[first]
            first = first + 1
            local gx, gz = math.floor(key / height), key % height
            local d = distance[key]
            if d < range then
                for ox = -1, 1 do
                    for oz = -1, 1 do
                        local x, z = gx + ox, gz + oz
                        if (ox ~= 0 or oz ~= 0) and x >= 0 and z >= 0 and x < width and z < height then
                            local nextKey = x * height + z
                            local nd = d + ((ox ~= 0 and oz ~= 0) and 1.414 or 1)
                            if distance[nextKey] == nil or nd < distance[nextKey] then
                                distance[nextKey] = nd
                                table.insert(queue, nextKey)
                            end
                        end
                    end
                end
            end
        end
        return distance
    end

    -- the way keeps to the middle of a gap and away from the edge of the tarmac
    local range = RoadNetwork.DETOUR_CENTER_RANGE
    local distance = getDistances(blocked, range)
    local edgeRange = RoadNetwork.DETOUR_EDGE_RANGE
    local edges = {}
    if hasRoad then
        for key in pairs(offRoad) do
            edges[key] = true
        end
        for key in pairs(blocked) do
            edges[key] = true
        end
    end
    local edgeDistance = getDistances(edges, edgeRange)
    local function getEdgeDistance(x, z)
        return math.min(edgeDistance[(math.floor(x) - minX) * height + math.floor(z) - minZ] or edgeRange, edgeRange)
    end

    local function getIsSegmentFree(x0, z0, x1, z1)
        local length = MathUtil.vector2Length(x1 - x0, z1 - z0)
        local numSteps = math.max(1, math.ceil(length * 2))
        for k = 0, numSteps do
            local f = k / numSteps
            if not getIsPointFree(x0 + (x1 - x0) * f, z0 + (z1 - z0) * f) then
                return false
            end
        end
        return true
    end

    if not getIsSegmentFree(startX, startZ, ax, az) or not getIsSegmentFree(bx, bz, endX, endZ) then
        return nil
    end

    local startGX, startGZ = math.floor(ax) - minX, math.floor(az) - minZ
    local goalGX, goalGZ = math.floor(bx) - minX, math.floor(bz) - minZ
    local startCell, goalCell = startGX * height + startGZ, goalGX * height + goalGZ

    local open, openSize = {}, 0
    local function push(cell, value)
        openSize = openSize + 1
        open[openSize] = {cell, value}
        local pos = openSize
        while pos > 1 do
            local parent = math.floor(pos / 2)
            if open[parent][2] <= open[pos][2] then
                break
            end
            open[parent], open[pos] = open[pos], open[parent]
            pos = parent
        end
    end
    local function pop()
        local top = open[1]
        open[1] = open[openSize]
        open[openSize] = nil
        openSize = openSize - 1
        local pos = 1
        while true do
            local l, r, smallest = pos * 2, pos * 2 + 1, pos
            if l <= openSize and open[l][2] < open[smallest][2] then smallest = l end
            if r <= openSize and open[r][2] < open[smallest][2] then smallest = r end
            if smallest == pos then
                break
            end
            open[smallest], open[pos] = open[pos], open[smallest]
            pos = smallest
        end
        return top[1]
    end

    local cost, cameFrom, closed = {[startCell] = 0}, {}, {}
    push(startCell, 0)
    local found = false
    while openSize > 0 do
        local cell = pop()
        if cell == goalCell then
            found = true
            break
        end
        if not closed[cell] then
            closed[cell] = true
            local gx, gz = math.floor(cell / height), cell % height
            for ox = -1, 1 do
                for oz = -1, 1 do
                    -- diagonal steps only where they cut no blocked corner
                    if (ox ~= 0 or oz ~= 0) and getIsCellFree(gx + ox, gz + oz)
                        and (ox == 0 or oz == 0 or (getIsCellFree(gx + ox, gz) and getIsCellFree(gx, gz + oz))) then
                        local nextCell = (gx + ox) * height + gz + oz
                        local newCost = cost[cell] + ((ox ~= 0 and oz ~= 0) and 1.414 or 1) * getRoughness(nextCell)
                            * (1 + RoadNetwork.DETOUR_CENTER_COST * (range - math.min(distance[nextCell] or range, range))
                                + RoadNetwork.DETOUR_EDGE_COST * (edgeRange - math.min(edgeDistance[nextCell] or edgeRange, edgeRange)))
                        if cost[nextCell] == nil or newCost < cost[nextCell] then
                            cost[nextCell] = newCost
                            cameFrom[nextCell] = cell
                            push(nextCell, newCost + MathUtil.vector2Length(gx + ox - goalGX, gz + oz - goalGZ))
                        end
                    end
                end
            end
        end
    end
    if not found then
        return nil
    end

    -- the first and last two points hold the direction of the lanes, all others may move
    local band = {}
    for k = 0, lead do
        table.insert(band, {startX + startDirX * k, startZ + startDirZ * k})
    end
    local cells = {}
    local cell = cameFrom[goalCell]
    while cell ~= nil and cell ~= startCell do
        table.insert(cells, 1, {minX + math.floor(cell / height) + 0.5, minZ + cell % height + 0.5})
        cell = cameFrom[cell]
    end
    for _, point in ipairs(cells) do
        table.insert(band, point)
    end
    for k = lead, 0, -1 do
        table.insert(band, {endX - endDirX * k, endZ - endDirZ * k})
    end

    local function getIsPointOffRoad(x, z)
        return hasRoad and offRoad[(math.floor(x) - minX) * height + math.floor(z) - minZ] == true
    end

    for _ = 1, RoadNetwork.DETOUR_BAND_ITERATIONS do
        local moved = 0
        for m = 3, #band - 2 do
            local p0, p1, point, p3, p4 = band[m - 2], band[m - 1], band[m], band[m + 1], band[m + 2]
            local tx = (4 * (p1[1] + p3[1]) - p0[1] - p4[1]) / 6
            local tz = (4 * (p1[2] + p3[2]) - p0[2] - p4[2]) / 6
            local nx, nz = point[1] + (tx - point[1]) * 0.5, point[2] + (tz - point[2]) * 0.5
            -- smoothing would cut every corner: a point on the road stays on it and comes no
            -- closer to its edge than it already is, unless it keeps well away from it
            if getIsSegmentFree(p1[1], p1[2], nx, nz) and getIsSegmentFree(nx, nz, p3[1], p3[2])
                and (not getIsPointOffRoad(nx, nz) or getIsPointOffRoad(point[1], point[2]))
                and getEdgeDistance(nx, nz) >= math.min(getEdgeDistance(point[1], point[2]), RoadNetwork.DETOUR_EDGE_KEEP) then
                moved = math.max(moved, MathUtil.vector2Length(nx - point[1], nz - point[2]))
                point[1], point[2] = nx, nz
            end
        end
        if moved < RoadNetwork.DETOUR_BAND_SETTLED then
            break
        end
    end

    -- evenly spaced again, every point must lie on drivable ground; whether a vehicle manages the
    -- bends is up to RoadSweep
    local points = {}
    local step = RoadNetwork.DETOUR_STEP
    local lastX, lastZ = startX, startZ
    local rest = 0
    for m = 2, #band do
        local x0, z0 = band[m - 1][1], band[m - 1][2]
        local x1, z1 = band[m][1], band[m][2]
        local length = MathUtil.vector2Length(x1 - x0, z1 - z0)
        local pos = step - rest
        while pos <= length do
            local f = pos / length
            table.insert(points, {x0 + (x1 - x0) * f, z0 + (z1 - z0) * f})
            pos = pos + step
        end
        rest = length - (pos - step)
    end
    table.insert(points, {endX, endZ})

    local lastDirX, lastDirZ = startDirX, startDirZ
    local minRadius = math.huge
    for m = 1, #points do
        local nextX, nextZ = endX + endDirX * step, endZ + endDirZ * step
        if m < #points then
            nextX, nextZ = points[m + 1][1], points[m + 1][2]
        end
        if not getIsSegmentFree(lastX, lastZ, points[m][1], points[m][2]) then
            return nil
        end
        local dx, dz = nextX - points[m][1], nextZ - points[m][2]
        local length = MathUtil.vector2Length(dx, dz)
        if length > 0.05 then
            dx, dz = dx / length, dz / length
            local angle = math.acos(math.clamp(lastDirX * dx + lastDirZ * dz, -1, 1))
            if angle > 0.01 then
                minRadius = math.min(minRadius, step / angle)
            end
            lastDirX, lastDirZ = dx, dz
        end
        lastX, lastZ = points[m][1], points[m][2]
    end

    local numOffRoad = 0
    for _, point in ipairs(points) do
        if getIsPointOffRoad(point[1], point[2]) then
            numOffRoad = numOffRoad + 1
        end
    end

    return points, minRadius, numOffRoad
end
