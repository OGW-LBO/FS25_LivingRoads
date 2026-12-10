-- The neighbour combinations on the road and the ones parked for later. Server only.
TrafficPool = {}
local TrafficPool_mt = Class(TrafficPool)

TrafficPool.STATE_DRIVING = 10
TrafficPool.STATE_PARKED = 11

TrafficPool.CHECK_INTERVAL = 1000
TrafficPool.TIPPED_UP_Y = 0.5
TrafficPool.TIPPED_TIME = 4000
TrafficPool.TARGET_MIN_DISTANCE = 150
TrafficPool.ROAD_TARGET_MIN_DISTANCE = 300
TrafficPool.ROAD_TARGET_MAX_DISTANCE = 1500
TrafficPool.MAX_TARGETS = 4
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


function TrafficPool:spawn(centerX, centerZ, minDistance, maxDistance, useSpawnPoints)
    local traffic = self.traffic
    local farmId = traffic:getFarmId()
    if farmId == nil then
        return false, "no neighbour farm"
    end

    local catalog = traffic:getCatalog()
    local vehicleEntry = catalog:pickVehicle()
    if vehicleEntry == nil then
        return false, "no vehicle in the catalog, check the vehicle categories"
    end

    local implementEntry
    if self:getWantsImplement() then
        implementEntry = catalog:pickImplement(vehicleEntry)
    end

    local place = self.places:find(LivingRoads.roadNetwork, traffic.waypoints, centerX, centerZ, minDistance, maxDistance, useSpawnPoints)
    if place == nil then
        return false, "no free place to load"
    end

    if implementEntry ~= nil then
        self.numWithImplement = self.numWithImplement + 1
    else
        self.numSolo = self.numSolo + 1
    end

    local rig = {id = self.nextRigId, farmId = farmId, place = place, vehicleEntry = vehicleEntry, implementEntry = implementEntry}
    self.nextRigId = self.nextRigId + 1
    table.insert(self.rigs, rig)
    traffic.spawner:start(rig)

    local implementText = implementEntry ~= nil and (" with " .. implementEntry.filename) or ""
    return true, string.format("Combination %d: %s%s at %.0f %.0f%s", rig.id, vehicleEntry.filename, implementText,
        place.x, place.z, place.isSpawnPoint and " (spawn point)" or "")
end


-- the parked combination waiting longest goes out again
function TrafficPool:wakeParked()
    for _, rig in ipairs(self.rigs) do
        if rig.state == TrafficPool.STATE_PARKED then
            if self:sendOff(rig) then
                return true, string.format("Combination %d sets off again", rig.id)
            end
            return false, string.format("Combination %d found no route and was removed", rig.id)
        end
    end

    return false, "nothing parked"
end


function TrafficPool:getTargets(x, z)
    local targets = {}
    for _, waypoint in ipairs(self.traffic.waypoints.waypoints) do
        if waypoint.category ~= TrafficWaypoints.CATEGORY_SPAWN
            and MathUtil.vector2Length(waypoint.x - x, waypoint.z - z) >= TrafficPool.TARGET_MIN_DISTANCE then
            table.insert(targets, waypoint)
        end
    end

    -- without waypoints any place of the main network will do
    if #targets == 0 then
        local network = LivingRoads.roadNetwork
        for _ = 1, TrafficPool.ROAD_TARGET_CHECKS do
            local index = math.random(#network.nodes)
            local node = network.nodes[index]
            local distance = MathUtil.vector2Length(node.x - x, node.z - z)
            if network.mainNetwork[index] and distance >= TrafficPool.ROAD_TARGET_MIN_DISTANCE and distance <= TrafficPool.ROAD_TARGET_MAX_DISTANCE then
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


function TrafficPool:sendOff(rig)
    local tractor = rig.tractor
    local x, _, z = getWorldTranslation(tractor.rootNode)

    local targets = self:getTargets(x, z)
    local reason = "no target"
    for i = 1, math.min(#targets, TrafficPool.MAX_TARGETS) do
        reason = LivingRoads:startDrive(tractor, targets[i].x, targets[i].z, false, nil)
        local driver = LivingRoads.drivers[tractor]
        if driver ~= nil then
            rig.driver = driver
            rig.state = TrafficPool.STATE_DRIVING
            return true
        end
    end

    self:removeRig(rig, tostring(reason))

    return false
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

    local settings = self.traffic.settings
    local maxParked = math.max(settings:get("poolSize"), settings:get("trafficLimit"))
    local x, _, z = getWorldTranslation(rig.tractor.rootNode)
    if result ~= "arrived" or settings:get("poolSize") <= 0 or self:getNumParked() >= maxParked or not self:getIsOffRoad(x, z) then
        self:removeRig(rig, tostring(result))
        return
    end

    rig.state = TrafficPool.STATE_PARKED
    rig.parkedDay = g_currentMission.environment.currentMonotonicDay
    rig.tractor:stopMotor()
    print(string.format("[LivingRoads] Combination %d parked at %.0f %.0f", rig.id, x, z))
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


function TrafficPool:update(dt)
    local spawner = self.traffic.spawner
    local isCheckDue = g_time >= self.checkTime
    if isCheckDue then
        self.checkTime = g_time + TrafficPool.CHECK_INTERVAL
    end

    for i = #self.rigs, 1, -1 do
        local rig = self.rigs[i]
        local state = rig.state

        if state == TrafficSpawner.STATE_FAILED then
            self:removeRig(rig, rig.failReason)
        elseif state == TrafficSpawner.STATE_ATTACH then
            spawner:attach(rig)
        elseif state == TrafficSpawner.STATE_READY then
            self:sendOff(rig)
        elseif state == TrafficPool.STATE_DRIVING or state == TrafficPool.STATE_PARKED then
            if rig.tractor.isDeleted then
                self:removeRig(rig, "vehicle gone")
            elseif isCheckDue and self:getIsTipped(rig) then
                self:removeRig(rig, "tipped over")
            elseif state == TrafficPool.STATE_DRIVING and rig.driver:getIsFinished() then
                self:onDriveFinished(rig)
            end
        end
    end
end


function TrafficPool:removeRig(rig, reason)
    local tractor = rig.tractor
    if tractor ~= nil and not tractor.isDeleted then
        local driver = LivingRoads.drivers[tractor]
        if driver ~= nil then
            driver:release("removed")
            LivingRoads.drivers[tractor] = nil
        end
    end

    TrafficSpawner.deleteRig(rig)
    table.removeElement(self.rigs, rig)
    print(string.format("[LivingRoads] Combination %d removed: %s", rig.id, tostring(reason)))
end


function TrafficPool:removeAll()
    local count = #self.rigs
    for i = #self.rigs, 1, -1 do
        self:removeRig(self.rigs[i], "removed by admin")
    end

    return count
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


function TrafficPool:getText()
    local names = {
        [TrafficSpawner.STATE_LOADING] = "loading", [TrafficSpawner.STATE_ATTACH] = "coupling",
        [TrafficSpawner.STATE_READY] = "ready", [TrafficSpawner.STATE_FAILED] = "failed",
        [TrafficPool.STATE_DRIVING] = "driving", [TrafficPool.STATE_PARKED] = "parked",
    }

    local lines = {string.format("%d combinations, %d parked, %d with and %d without implement sent so far",
        #self.rigs, self:getNumParked(), self.numWithImplement, self.numSolo)}
    for _, rig in ipairs(self.rigs) do
        local position = ""
        if rig.tractor ~= nil and not rig.tractor.isDeleted then
            local x, _, z = getWorldTranslation(rig.tractor.rootNode)
            position = string.format(" at %.0f %.0f", x, z)
        end
        local implementName = ""
        if rig.implementEntry ~= nil then
            implementName = rig.implement ~= nil and (" + " .. rig.implement:getName()) or " + (implement)"
        end
        local tractorName = rig.tractor ~= nil and rig.tractor:getName() or rig.vehicleEntry.filename
        table.insert(lines, string.format("%d: %s%s, %s%s", rig.id, tractorName, implementName, names[rig.state] or "?", position))
    end

    return table.concat(lines, "\n")
end
