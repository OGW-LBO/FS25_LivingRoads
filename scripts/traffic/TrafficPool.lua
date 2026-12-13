-- The neighbour combinations on the road and the ones parked for later. Server only.
TrafficPool = {}
local TrafficPool_mt = Class(TrafficPool)

TrafficPool.STATE_DRIVING = 10
TrafficPool.STATE_PARKED = 11
-- no target found while a player looks on: it waits and tries again, it only goes out of sight;
-- on the roadway only while someone stands close by and not longer than a stuck drive
TrafficPool.STATE_WAITING = 12
-- one target after the other until a route is found, each search spread over frames
TrafficPool.STATE_ROUTING = 13
-- time per frame for the route searches of all combinations together, like the network build
TrafficPool.ROUTE_SLICE = 0.008

TrafficPool.CHECK_INTERVAL = 1000
TrafficPool.TIPPED_UP_Y = 0.5
TrafficPool.TIPPED_TIME = 4000
-- a drive that waits on purpose is not stuck for the driver, so the pool watches the progress
-- along the path: going to and fro is no progress, a planned reverse leg still counts up
TrafficPool.STUCK_TIME = 120000
TrafficPool.STUCK_DISTANCE = 3
-- with fewer waypoints than this every drive would end at the same few places
TrafficPool.MIN_WAYPOINT_TARGETS = 5
TrafficPool.WAYPOINT_ROAD_DISTANCE = 30
TrafficPool.TARGET_MIN_DISTANCE = 150
TrafficPool.ROAD_TARGET_MIN_DISTANCE = 300
TrafficPool.ROAD_TARGET_MAX_DISTANCE = 1500
TrafficPool.MAX_TARGETS = 8
-- the road behind a lane cut ends, the way back out of there is often too tight
TrafficPool.TARGET_CUT_DISTANCE = 150
TrafficPool.WAIT_RETRY_TIME = 20000
TrafficPool.ROAD_WAIT_TIME = 120000
TrafficPool.ROAD_TARGET_CHECKS = 60
-- parked combinations must not stand on a lane, nobody would move them away
TrafficPool.OFF_ROAD_DISTANCE = 3.5
TrafficPool.ROAD_SEARCH_DISTANCE = 30


function TrafficPool.new(traffic)
    local self = setmetatable({}, TrafficPool_mt)

    self.traffic = traffic
    self.rigs = {}
    self.places = TrafficSpawnPlaces.new()
    self.nextRigId = 1
    self.numWithImplement = 0
    self.numSolo = 0
    self.checkTime = 0

    return self
end


-- the engine deletes the vehicles with the mission, only loads still running are stopped
function TrafficPool:delete()
    for _, rig in ipairs(self.rigs) do
        rig.isRemoved = true
        if rig.loadingData ~= nil then
            rig.loadingData:cancelLoading()
        end
    end
    self.rigs = {}
end


-- on the road or about to be: loading, coupling and driving
function TrafficPool:getNumActive()
    local count = 0
    for _, rig in ipairs(self.rigs) do
        if rig.state ~= TrafficPool.STATE_PARKED then
            count = count + 1
        end
    end

    return count
end


function TrafficPool:getNumParked()
    local count = 0
    for _, rig in ipairs(self.rigs) do
        if rig.state == TrafficPool.STATE_PARKED then
            count = count + 1
        end
    end

    return count
end


-- the trailer share follows trailerChance over all combinations sent out so far
function TrafficPool:getWantsImplement()
    local chance = self.traffic.settings:get("trailerChance") / 100
    local total = self.numWithImplement + self.numSolo

    return chance > 0 and (total == 0 or self.numWithImplement / total < chance)
end


-- isHidden: only where no player sees the place
function TrafficPool:spawn(centerX, centerZ, minDistance, maxDistance, useSpawnPoints, isHidden)
    local traffic = self.traffic
    local farmId = traffic:getFarmId()
    if farmId == nil then
        return false, "no neighbour farm"
    end

    -- the regulars of the farm first, strangers once these have their share
    local catalog = traffic:getCatalog()
    local hasRegularRoom = traffic.regulars:getHasRoom(self.rigs, traffic.scheduler:getTargetCount())
    local regular, vehicleEntry
    if hasRegularRoom then
        regular, vehicleEntry = traffic.regulars:pick(catalog, self.rigs)
    end
    if regular == nil then
        vehicleEntry = catalog:pickVehicle()
        if vehicleEntry == nil then
            return false, "no vehicle in the catalog, check the vehicle categories"
        end
    end
    -- a regular too takes whatever fits this time, or goes alone
    local implementEntry
    if self:getWantsImplement() then
        implementEntry = catalog:pickImplement(vehicleEntry)
    end

    self.places.isHiddenOnly = isHidden == true
    local startTime = TrafficTiming.start()
    local place = self.places:find(LivingRoads.roadNetwork, traffic.waypoints, centerX, centerZ, minDistance, maxDistance, useSpawnPoints)
    TrafficTiming.measure(startTime, "Spawn place search")
    self.places.isHiddenOnly = false
    if place == nil then
        return false, "no free place to load"
    end

    if implementEntry ~= nil then
        self.numWithImplement = self.numWithImplement + 1
    else
        self.numSolo = self.numSolo + 1
    end

    local settings = traffic.settings
    local hopsMin = settings:get("patrolHopsMin")
    if regular == nil and hasRegularRoom then
        regular = traffic.regulars:add(vehicleEntry)
    end
    traffic.regulars.wasLastRegular = regular ~= nil
    local rig = {id = self.nextRigId, farmId = farmId, place = place, vehicleEntry = vehicleEntry, implementEntry = implementEntry,
        regular = regular, hopsLeft = math.random(hopsMin, math.max(hopsMin, settings:get("patrolHopsMax")))}
    self.nextRigId = self.nextRigId + 1
    table.insert(self.rigs, rig)
    startTime = TrafficTiming.start()
    local level = TrafficGuard.enter(TrafficGuard.RIG, rig)
    traffic.spawner:start(rig)
    TrafficGuard.leave(level)
    TrafficTiming.measure(startTime, "Combination %d load start", rig.id)

    local implementText = implementEntry ~= nil and (" with " .. implementEntry.filename) or ""
    return true, string.format("Combination %d%s: %s%s at %.0f %.0f%s", rig.id, regular ~= nil and " (regular)" or "", vehicleEntry.filename,
        implementText, place.x, place.z, place.isSpawnPoint and " (spawn point)" or "")
end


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
                and not network:getIsNearLaneCut(node.x, node.z, TrafficPool.TARGET_CUT_DISTANCE) then
                table.insert(targets, node)
            end
        end
    end

    for i = #targets, 2, -1 do
        local j = math.random(i)
        targets[i], targets[j] = targets[j], targets[i]
    end

    return targets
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
    rig.routeReason = "no target"
    rig.state = TrafficPool.STATE_ROUTING
end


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
        rig.routeReason = LivingRoads:finishDriveSearch(job)
        local driver = LivingRoads.drivers[tractor]
        if driver ~= nil then
            rig.pendingTargets = nil
            rig.driver = driver
            rig.target = rig.routeTarget
            rig.state = TrafficPool.STATE_DRIVING
            rig.movedTime = nil
        end
        return
    end

    local index = rig.targetIndex + 1
    local target = rig.pendingTargets[index]
    if target ~= nil and index <= TrafficPool.MAX_TARGETS then
        rig.targetIndex = index
        local reason
        rig.routeJob, reason = LivingRoads:startDriveSearch(tractor, target.x, target.z, false, nil)
        rig.routeTarget = target
        if rig.routeJob == nil then
            rig.routeReason = reason
        end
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
        print(string.format("[LivingRoads] Combination %d waits, %s", rig.id, reason))
    end
    rig.state = TrafficPool.STATE_WAITING
    rig.retryTime = g_time + TrafficPool.WAIT_RETRY_TIME
end


function TrafficPool:getIsOffRoad(x, z)
    local network = LivingRoads.roadNetwork
    local index = network:getNearestNode(x, z, TrafficPool.ROAD_SEARCH_DISTANCE)
    if index == nil then
        return true
    end

    local node = network.nodes[index]
    for _, otherIndex in pairs({previous = node.prevNode, following = node.nextNode}) do
        local other = network.nodes[otherIndex]
        if RoadNetwork.getDistanceToSegment(x, z, node.x, node.z, other.x, other.z) < TrafficPool.OFF_ROAD_DISTANCE then
            return false
        end
    end

    return MathUtil.vector2Length(node.x - x, node.z - z) >= TrafficPool.OFF_ROAD_DISTANCE
end


function TrafficPool:onDriveFinished(rig)
    local result = rig.driver.result
    rig.driver = nil

    -- a player sits in it, it is no longer ours to delete
    if rig.tractor:getIsControlled() then
        table.removeElement(self.rigs, rig)
        print(string.format("[LivingRoads] Combination %d left to the player", rig.id))
        return
    end

    if result ~= "arrived" then
        self:removeRig(rig, tostring(result))
        return
    end

    -- After its round, or with more on the road than the hour allows, the combination goes
    -- home: it vanishes where nobody sees it. In sight it parks or drives on instead.
    rig.hopsLeft = (rig.hopsLeft or 1) - 1
    local x, _, z = getWorldTranslation(rig.tractor.rootNode)
    local isRoundDone = rig.hopsLeft <= 0
    local isSurplus = self.traffic.scheduler ~= nil and self.traffic.scheduler:getIsSurplus()
    if (isRoundDone or isSurplus) and not TrafficScheduler.getIsSeen(x, z) then
        self:removeRig(rig, isRoundDone and "round done" or "more on the road than the hour allows")
    elseif not isRoundDone and self:getCanPark(x, z) then
        self:park(rig, x, z)
    else
        self:sendOff(rig)
    end
end


function TrafficPool:getIsTipped(rig)
    local upY = 1
    for _, vehicle in ipairs(rig.vehicles) do
        if not vehicle.isDeleted then
            local _, vehicleUpY = localDirectionToWorld(vehicle.rootNode, 0, 1, 0)
            upY = math.min(upY, vehicleUpY)
        end
    end

    if upY >= TrafficPool.TIPPED_UP_Y then
        rig.tippedTime = nil
        return false
    end
    rig.tippedTime = rig.tippedTime or g_time

    return g_time - rig.tippedTime > TrafficPool.TIPPED_TIME
end


-- waiting for a red light does not count
function TrafficPool:getIsStuck(rig)
    local pathS = rig.driver.pathS or 0
    local closedTime = rig.driver.lightStop ~= nil and rig.driver.lightStop.closedTime or 0
    if rig.movedTime == nil or pathS > rig.bestPathS + TrafficPool.STUCK_DISTANCE then
        rig.bestPathS, rig.movedTime, rig.closedTime = pathS, g_time, closedTime
        return false
    end

    return g_time - rig.movedTime - (closedTime - rig.closedTime) > TrafficPool.STUCK_TIME
end


function TrafficPool:update(dt)
    local spawner = self.traffic.spawner
    local isCheckDue = g_time >= self.checkTime
    if isCheckDue then
        self.checkTime = g_time + TrafficPool.CHECK_INTERVAL
    end

    local routeDeadline
    for i = #self.rigs, 1, -1 do
        local rig = self.rigs[i]
        local state = rig.state
        local level = TrafficGuard.enter(TrafficGuard.RIG, rig)

        if state == TrafficSpawner.STATE_FAILED then
            self:removeRig(rig, rig.failReason)
        elseif state == TrafficSpawner.STATE_IMPLEMENT_WAIT then
            spawner:updateImplementWait(rig)
        elseif state == TrafficSpawner.STATE_ATTACH then
            local startTime = TrafficTiming.start()
            spawner:attach(rig)
            TrafficTiming.measure(startTime, "Combination %d coupling", rig.id)
        elseif state == TrafficSpawner.STATE_READY then
            self:sendOff(rig)
        elseif state == TrafficPool.STATE_DRIVING or state == TrafficPool.STATE_PARKED then
            if rig.tractor.isDeleted then
                self:removeRig(rig, "vehicle gone")
            elseif isCheckDue and self:getIsTipped(rig) then
                self:removeRig(rig, "tipped over")
            elseif isCheckDue and state == TrafficPool.STATE_DRIVING and self:getIsStuck(rig) then
                self:removeRig(rig, "no progress for 2 minutes")
            elseif state == TrafficPool.STATE_DRIVING and rig.driver:getIsFinished() then
                self:onDriveFinished(rig)
            end
        elseif state == TrafficPool.STATE_ROUTING
            or state == TrafficPool.STATE_WAITING and g_time >= rig.retryTime then
            if rig.tractor.isDeleted then
                self:removeRig(rig, "vehicle gone")
            elseif rig.tractor:getIsControlled() then
                rig.routeJob = nil
                table.removeElement(self.rigs, rig)
                print(string.format("[LivingRoads] Combination %d left to the player", rig.id))
            elseif state == TrafficPool.STATE_ROUTING then
                routeDeadline = routeDeadline or getTimeSec() + TrafficPool.ROUTE_SLICE
                self:tryNextTarget(rig, routeDeadline)
            else
                self:sendOff(rig)
            end
        end
        TrafficGuard.leave(level)
    end
end


function TrafficPool:removeRig(rig, reason)
    local level = TrafficGuard.enter(TrafficGuard.RIG, rig, TrafficGuard.STAGE_REMOVE)
    -- a route search still running ends with the combination
    rig.routeJob = nil
    rig.pendingTargets = nil
    local tractor = rig.tractor
    if tractor ~= nil and not tractor.isDeleted then
        local driver = LivingRoads.drivers[tractor]
        if driver ~= nil then
            driver:release("removed")
            LivingRoads.drivers[tractor] = nil
        end
    end

    local startTime = TrafficTiming.start()
    TrafficSpawner.deleteRig(rig)
    TrafficTiming.measure(startTime, "Combination %d delete", rig.id)
    table.removeElement(self.rigs, rig)
    TrafficGuard.leave(level)
    print(string.format("[LivingRoads] Combination %d removed: %s", rig.id, tostring(reason)))
end


function TrafficPool:removeAll(reason)
    local count = #self.rigs
    for i = #self.rigs, 1, -1 do
        self:removeRig(self.rigs[i], reason or "removed by admin")
    end

    return count
end
