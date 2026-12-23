-- Where the neighbour combinations drive to, part of TrafficPool: picks the targets and searches
-- the routes to them one after the other.

function TrafficPool:getTargets(x, z)
    -- waypoints only count where their road belongs to the main network
    local network = LivingRoads.roadNetwork
    local targets = {}
    for _, waypoint in ipairs(self.traffic.waypoints.waypoints) do
        if waypoint.category ~= TrafficWaypoints.CATEGORY_SPAWN
            and MathUtil.vector2Length(waypoint.x - x, waypoint.z - z) >= TrafficPool.TARGET_MIN_DISTANCE then
            local index = network:getNearestNode(waypoint.x, waypoint.z, TrafficPool.WAYPOINT_ROAD_DISTANCE)
            if index ~= nil and network.mainNetwork[index] then
                table.insert(targets, waypoint)
            end
        end
    end

    -- with few waypoints places of the main network are mixed in
    if #targets < TrafficPool.MIN_WAYPOINT_TARGETS then
        for _ = 1, TrafficPool.ROAD_TARGET_CHECKS do
            local index = math.random(#network.nodes)
            local node = network.nodes[index]
            local distance = MathUtil.vector2Length(node.x - x, node.z - z)
            if network.mainNetwork[index] and distance >= TrafficPool.ROAD_TARGET_MIN_DISTANCE and distance <= TrafficPool.ROAD_TARGET_MAX_DISTANCE
                and not network:getIsNearLaneCut(node.x, node.z, TrafficPool.TARGET_CUT_DISTANCE)
                and not RoadCrossings.getIsNear(node.x, node.z, RoadCrossings.KEEP_CLEAR + RoadNetwork.ARRIVAL_DISTANCE) then
                table.insert(targets, node)
            end
        end
    end

    for i = #targets, 2, -1 do
        local j = math.random(i)
        targets[i], targets[j] = targets[j], targets[i]
    end

    return self:sortOutNarrowTargets(network, targets)
end


-- places of the road network on a stretch too narrow for two come last: one that arrives there
-- stands in the way of everybody else. Measured only until there are enough others.
function TrafficPool:sortOutNarrowTargets(network, targets)
    local sorted, narrow = {}, {}
    for _, target in ipairs(targets) do
        if target.category == nil and #sorted < TrafficPool.MAX_TARGETS and not TrafficPool.getIsRoadWide(network, target) then
            table.insert(narrow, target)
        else
            table.insert(sorted, target)
        end
    end
    for _, target in ipairs(narrow) do
        table.insert(sorted, target)
    end

    return sorted
end


function TrafficPool.getIsRoadWide(network, node)
    local points = {}
    for k = -1, 1 do
        table.insert(points, {node.x + node.dirX * k * TrafficPool.WIDTH_STEP, node.z + node.dirZ * k * TrafficPool.WIDTH_STEP})
    end
    local clearance = network:measureClearance(points)
    for i = 1, #points do
        if clearance.roadLeft[i] + clearance.roadRight[i] < TrafficPool.NARROW_WIDTH then
            return false
        end
    end

    return true
end


-- picks the targets now, the routes are searched from the next frame on, see tryNextTarget
function TrafficPool:sendOff(rig)
    local x, _, z = getWorldTranslation(rig.tractor.rootNode)

    local startTime = TrafficTiming.start()
    local targets = self:getTargets(x, z)
    TrafficTiming.measure(startTime, "Combination %d target search", rig.id)

    rig.isRetry = rig.state == TrafficPool.STATE_WAITING
    rig.pendingTargets = targets
    rig.targetIndex = 0
    rig.deadEndJob = nil
    rig.routeReason = "no target"
    rig.state = TrafficPool.STATE_ROUTING
end


function TrafficPool:startFoundDrive(rig, job)
    rig.deadEndJob = nil
    rig.routeReason = LivingRoads:finishDriveSearch(job)
    local driver = LivingRoads.drivers[rig.tractor]
    if driver ~= nil then
        rig.pendingTargets = nil
        rig.driver = driver
        rig.target = job.target
        rig.state = TrafficPool.STATE_DRIVING
        rig.movedTime = nil
    end
end


-- a target the combination does not get away from again is only taken when all the others fail
function TrafficPool:tryNextTarget(rig, deadline)
    local tractor = rig.tractor
    local job = rig.routeJob
    if job ~= nil then
        local startTime = TrafficTiming.start()
        local isDone = LivingRoads.roadNetwork:continuePathSearch(job, deadline)
        TrafficTiming.measure(startTime, "Combination %d route %d", rig.id, rig.targetIndex)
        if not isDone then
            return
        end

        rig.routeJob = nil
        if job.isDeadEnd then
            rig.deadEndJob = rig.deadEndJob or job
        else
            self:startFoundDrive(rig, job)
        end
        return
    end

    local index = rig.targetIndex + 1
    local target = rig.pendingTargets[index]
    if target ~= nil and index <= TrafficPool.MAX_TARGETS then
        rig.targetIndex = index
        local reason
        rig.routeJob, reason = LivingRoads:startDriveSearch(tractor, target.x, target.z, false, nil)
        if rig.routeJob == nil then
            rig.routeReason = reason
        else
            rig.routeJob.target, rig.routeJob.checkExit = target, true
        end
        return
    end
    if rig.deadEndJob ~= nil then
        self:startFoundDrive(rig, rig.deadEndJob)
        return
    end

    rig.pendingTargets = nil
    local reason = tostring(rig.routeReason)
    local x, _, z = getWorldTranslation(tractor.rootNode)
    if not TrafficScheduler.getIsSeen(x, z) then
        self:removeRig(rig, reason)
        return
    end

    if not rig.isRetry then
        rig.waitStart = g_time
    end
    -- standing on the roadway it holds up everybody behind it
    if not self:getIsOffRoad(x, z) and (not TrafficScheduler.getIsNear(x, z, TrafficScheduler.SIGHT_NEAR)
        or g_time - rig.waitStart >= TrafficPool.ROAD_WAIT_TIME) then
        self:removeRig(rig, "no route, stood on the road, " .. reason)
        return
    end

    if not rig.isRetry then
        LivingRoads.logDebug("Combination %d waits, %s", rig.id, reason)
    end
    rig.state = TrafficPool.STATE_WAITING
    rig.retryTime = g_time + TrafficPool.WAIT_RETRY_TIME
end
