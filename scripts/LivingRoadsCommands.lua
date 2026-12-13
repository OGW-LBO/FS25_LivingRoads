-- The test commands of the drive: mark a target, drive there, let two vehicles meet, stop, and
-- look at the road network. Part of LivingRoads.

function LivingRoads:consoleCommandSetTarget()
    local player = g_localPlayer
    if player == nil then
        return "No local player"
    end

    local x, z
    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle ~= nil then
        local vx, _, vz = getWorldTranslation(vehicle.rootNode)
        x, z = vx, vz
    else
        x, z = player:getMapPositionAndLookYaw()
    end

    self.markedTarget = {x = x, z = z}

    return string.format("Target marked at %.0f %.0f", x, z)
end


function LivingRoads:consoleCommandDriveTo(xText, zText, mode)
    local x, z = tonumber(xText), tonumber(zText)
    if x == nil or z == nil then
        if self.markedTarget == nil then
            return "Usage: lrDriveTo <x> <z> [any], or mark a target with lrSetTarget first"
        end
        mode = mode or xText
        x, z = self.markedTarget.x, self.markedTarget.z
    end

    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle == nil then
        return "Enter a vehicle first"
    end

    local ignoreProfile = mode == "any"
    if self.isServer then
        local text = self:startDrive(vehicle, x, z, ignoreProfile, nil)
        if self.drivers[vehicle.rootVehicle or vehicle] ~= nil then
            text = text .. "\nLeave the vehicle to start"
        end

        return text
    end

    g_client:getServerConnection():sendEvent(LivingRoadsDriveEvent.new(vehicle, LivingRoadsDriveEvent.ACTION_START, x, z, ignoreProfile))

    return "Sent to server, leave the vehicle to start"
end


-- the first call marks the vehicle, the second sends both to where the other one stands. The
-- marked one waits until the player has left the second, so both set off together.
function LivingRoads:consoleCommandMeet(mode)
    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle == nil then
        return "Enter a vehicle first"
    end
    vehicle = vehicle.rootVehicle or vehicle

    local first = self.meetVehicle
    if first == nil or first == vehicle or first.isDeleted then
        self.meetVehicle = vehicle
        return string.format("%s marked, switch to the second vehicle and enter lrMeet again", vehicle:getName())
    end
    self.meetVehicle = nil

    local ignoreProfile = mode == "any"
    local firstX, _, firstZ = getWorldTranslation(first.rootNode)
    local secondX, _, secondZ = getWorldTranslation(vehicle.rootNode)
    if not self.isServer then
        local connection = g_client:getServerConnection()
        connection:sendEvent(LivingRoadsDriveEvent.new(first, LivingRoadsDriveEvent.ACTION_START, secondX, secondZ, ignoreProfile))
        connection:sendEvent(LivingRoadsDriveEvent.new(vehicle, LivingRoadsDriveEvent.ACTION_START, firstX, firstZ, ignoreProfile))

        return "Sent to server, leave the vehicle to start"
    end

    local firstText = self:startDrive(first, secondX, secondZ, ignoreProfile, nil)
    local firstDriver = self.drivers[first]
    if firstDriver == nil then
        return firstText
    end
    local secondText = self:startDrive(vehicle, firstX, firstZ, ignoreProfile, nil)
    if self.drivers[vehicle] == nil then
        self.drivers[first] = nil
        return firstText .. "\n" .. secondText .. "\nNeither of them sets off"
    end
    firstDriver.startWith = vehicle

    return firstText .. "\n" .. secondText .. "\nLeave the vehicle, both set off together"
end


function LivingRoads:consoleCommandStop()
    local vehicle = LivingRoads.getControlledVehicle()

    if self.isServer then
        return self:stopDrive(vehicle, nil)
    end

    g_client:getServerConnection():sendEvent(LivingRoadsDriveEvent.new(vehicle, LivingRoadsDriveEvent.ACTION_STOP))

    return "Sent to server"
end


function LivingRoads:consoleCommandDebug()
    LivingRoads.debug = not LivingRoads.debug

    return "Debug " .. (LivingRoads.debug and "on" or "off")
end


function LivingRoads:consoleCommandDumpNetwork(x, z)
    self.roadNetwork:ensureBuilt()
    local modSettingsDirectory = LivingRoads.MOD_SETTINGS_DIRECTORY
    if modSettingsDirectory == nil then
        return "No mod settings folder"
    end

    -- the combination the player sits in, else the one last sent on a drive
    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle == nil and self.lastDriveVehicle ~= nil and not self.lastDriveVehicle.isDeleted then
        vehicle = self.lastDriveVehicle
    end
    if vehicle ~= nil then
        vehicle = vehicle.rootVehicle or vehicle
        if vehicle.getAIRootNode == nil then
            vehicle = nil
        end
    end

    createFolder(modSettingsDirectory)
    local filename = modSettingsDirectory .. "roadNetwork.txt"
    if not self.roadNetwork:writeToFile(filename, tonumber(x), tonumber(z), vehicle) then
        return "Could not write " .. filename
    end

    if vehicle ~= nil then
        return string.format("Road network written to %s, with %s", filename, vehicle:getName())
    end
    return "Road network written to " .. filename
end


-- stand or drive up to a traffic light first
function LivingRoads:consoleCommandTrafficLights()
    local player = g_localPlayer
    if player == nil then
        return "No local player"
    end
    if self.trafficLightProbe ~= nil then
        return "Already looking at the traffic lights"
    end

    local x, z = player:getMapPositionAndLookYaw()
    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle ~= nil then
        local vx, _, vz = getWorldTranslation(vehicle.rootNode)
        x, z = vx, vz
    end
    self.trafficLightProbe = RoadTrafficLightProbe.new(x, z)

    return "Looking at the traffic lights for a minute, see the log"
end


function LivingRoads:consoleCommandNetworkInfo()
    self.roadNetwork:ensureBuilt()

    return self.roadNetwork:getInfoText()
end
