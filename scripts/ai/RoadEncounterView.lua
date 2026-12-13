-- Who else is on the road: vehicles on a drive of their own, and those a player drives.


-- width and length of a vehicle that is not on a drive of its own, with everything attached
function RoadEncounter:getVehicleSize(vehicle)
    local size = self.sizes[vehicle]
    if size == nil then
        size = {width = 0, length = 0}
        for _, child in ipairs(vehicle.childVehicles or {vehicle}) do
            if child.size ~= nil and child.size.width ~= nil then
                size.width = math.max(size.width, child.size.width)
                size.length = size.length + (child.size.length or 0)
            end
        end
        if size.width <= 0 then
            size.width, size.length = 2.5, 5
        end
        self.sizes[vehicle] = size
    end

    return size
end


-- everything that might come the other way: vehicles on a drive, and vehicles a player drives
-- or that are moving
function RoadEncounter:getOthers()
    local others = {}
    local own = self.driver.vehicle

    for vehicle, driver in pairs(LivingRoads.drivers) do
        if driver ~= self.driver and driver.state == RoadDriver.STATE_DRIVE and driver.path ~= nil and driver.encounter ~= nil
            and driver.encounter.turnClaim == nil then
            local x, _, z = getWorldTranslation(vehicle:getAIRootNode())
            local dirX, dirZ = driver:getMovingDirection(driver.path.legs[driver.legIndex])
            table.insert(others, {vehicle = vehicle, driver = driver, x = x, z = z, dirX = dirX, dirZ = dirZ, speed = vehicle:getLastSpeed(),
                width = driver.profile.width, length = driver.profile.length})
        end
    end

    local vehicleSystem = g_currentMission.vehicleSystem
    for _, vehicle in ipairs(vehicleSystem ~= nil and vehicleSystem.vehicles or {}) do
        if vehicle ~= own and vehicle.rootVehicle == vehicle and LivingRoads.drivers[vehicle] == nil and vehicle.rootNode ~= nil
            and not vehicle.isDeleted then
            local isDriven = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()
            local speed = vehicle:getLastSpeed()
            if isDriven or speed > RoadEncounter.MOVING_SPEED then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                local dirX, _, dirZ = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
                if (vehicle.movingDirection or 1) < 0 then
                    dirX, dirZ = -dirX, -dirZ
                end
                local length = MathUtil.vector2Length(dirX, dirZ)
                if length > 0.001 then
                    local size = self:getVehicleSize(vehicle)
                    table.insert(others, {vehicle = vehicle, x = x, z = z, dirX = dirX / length, dirZ = dirZ / length, speed = speed,
                        width = size.width, length = size.length})
                end
            end
        end
    end

    return others
end


-- the nearest vehicle coming the other way on the path ahead that would touch this one, or
-- that is still beside it; a negative distance means its front is already behind ours
function RoadEncounter:findOncoming(path, s, index, range)
    local profile = self.driver.profile
    local leg = path.legs[self.driver.legIndex]
    local best
    self.oncoming = {}

    for _, other in ipairs(self:getOthers()) do
        local behind = profile.length + other.length
        if MathUtil.vector2Length(other.x - path.x[index], other.z - path.z[index]) < range + behind then
            local bestI, bestDistance = nil, math.huge
            local i = index
            while i > leg.first and path.s[i] > s - behind do
                i = i - 1
            end
            while i <= leg.last and path.s[i] <= s + range do
                local distance = MathUtil.vector2Length(other.x - path.x[i], other.z - path.z[i])
                if distance < bestDistance then
                    bestI, bestDistance = i, distance
                end
                i = i + 1
            end

            if bestI ~= nil then
                local dirX, dirZ = RoadNetwork.getPathHeading(path, bestI)
                local lateral = RoadSide.getLateral(other.x - path.x[bestI], other.z - path.z[bestI], dirX, dirZ)
                local separation = (profile.width + other.width) * 0.5 + RoadEncounter.GAP
                local distance = path.s[bestI] - s
                if other.dirX * dirX + other.dirZ * dirZ < RoadEncounter.ONCOMING_DOT and bestDistance < separation + RoadEncounter.NEAR_PATH
                    and distance > -behind then
                    other.index, other.distance, other.lateral, other.separation = bestI, distance, lateral, separation
                    other.lineLateral = self:getLineLateral(path, bestI, other)
                    table.insert(self.oncoming, other)
                    if best == nil or distance < best.distance then
                        best = other
                    end
                end
            end
        end
    end

    return best
end


-- how far the line of the other one lies to the own side of ours where it is now. What it has
-- moved over so far is left out, the two would chase each other's movements otherwise.
function RoadEncounter:getLineLateral(path, index, other)
    local driver = other.driver
    if driver == nil then
        return other.lateral
    end

    local dirX, dirZ = RoadNetwork.getPathHeading(path, index)
    local x, _, z = RoadNetwork.getPathPoint(driver.path, driver.pathS, driver.pathIndex)

    return RoadSide.getLateral(x - path.x[index], z - path.z[index], dirX, dirZ)
end
