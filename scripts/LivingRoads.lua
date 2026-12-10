local modDirectory = g_currentModDirectory
local modName = g_currentModName
local modSettingsDirectory = g_currentModSettingsDirectory

source(modDirectory .. "scripts/RoadNetwork.lua")
source(modDirectory .. "scripts/network/RoadSplines.lua")
source(modDirectory .. "scripts/network/RoadClearance.lua")
source(modDirectory .. "scripts/network/RoadObstacles.lua")
source(modDirectory .. "scripts/network/RoadLanes.lua")
source(modDirectory .. "scripts/network/RoadJunctions.lua")
source(modDirectory .. "scripts/network/RoadDetour.lua")
source(modDirectory .. "scripts/network/RoadSweep.lua")
source(modDirectory .. "scripts/network/RoadJunctionFit.lua")
source(modDirectory .. "scripts/network/RoadTurns.lua")
source(modDirectory .. "scripts/network/RoadRouting.lua")
source(modDirectory .. "scripts/network/RoadPath.lua")
source(modDirectory .. "scripts/network/RoadNetworkDump.lua")
source(modDirectory .. "scripts/network/RoadBuild.lua")
source(modDirectory .. "scripts/vehicle/RoadVehicleChain.lua")
source(modDirectory .. "scripts/RoadVehicleProfile.lua")
source(modDirectory .. "scripts/ai/RoadObstacleScanner.lua")
source(modDirectory .. "scripts/ai/RoadYield.lua")
source(modDirectory .. "scripts/ai/RoadEncounter.lua")
source(modDirectory .. "scripts/ai/RoadEncounterAgreement.lua")
source(modDirectory .. "scripts/ai/RoadDriver.lua")
source(modDirectory .. "scripts/ai/RoadDriverDebug.lua")
source(modDirectory .. "scripts/events/LivingRoadsDriveEvent.lua")
source(modDirectory .. "scripts/traffic/TrafficFiles.lua")
source(modDirectory .. "scripts/traffic/TrafficSettings.lua")
source(modDirectory .. "scripts/traffic/TrafficSettingsFiles.lua")
source(modDirectory .. "scripts/traffic/TrafficWaypoints.lua")
source(modDirectory .. "scripts/traffic/TrafficMapIcons.lua")
source(modDirectory .. "scripts/traffic/TrafficMapRigs.lua")
source(modDirectory .. "scripts/traffic/TrafficCharacters.lua")
source(modDirectory .. "scripts/traffic/TrafficCatalog.lua")
source(modDirectory .. "scripts/traffic/TrafficFarm.lua")
source(modDirectory .. "scripts/traffic/TrafficSpawnPlaces.lua")
source(modDirectory .. "scripts/traffic/TrafficSpawner.lua")
source(modDirectory .. "scripts/traffic/TrafficPool.lua")
source(modDirectory .. "scripts/traffic/TrafficParking.lua")
source(modDirectory .. "scripts/traffic/TrafficRegulars.lua")
source(modDirectory .. "scripts/traffic/TrafficScheduler.lua")
source(modDirectory .. "scripts/traffic/TrafficInput.lua")
source(modDirectory .. "scripts/traffic/TrafficData.lua")
source(modDirectory .. "scripts/gui/TrafficSettingsPage.lua")
source(modDirectory .. "scripts/gui/TrafficWaypointPage.lua")
source(modDirectory .. "scripts/gui/TrafficWaypointActions.lua")
source(modDirectory .. "scripts/traffic/TrafficConsole.lua")
source(modDirectory .. "scripts/events/LivingRoadsWaypointEvent.lua")
source(modDirectory .. "scripts/events/LivingRoadsSettingsEvent.lua")

LivingRoads = {}
LivingRoads.MOD_NAME = modName
LivingRoads.debug = false


function LivingRoads:loadMap(filename)
    self.isServer = g_currentMission:getIsServer()
    self.drivers = {}

    if self.isServer then
        self.roadNetwork = RoadNetwork.new()
        addConsoleCommand("lrNetworkInfo", "Shows the Living Roads road network", "consoleCommandNetworkInfo", self)
        addConsoleCommand("lrDebug", "Toggles path drawing and drive trace of Living Roads", "consoleCommandDebug", self)
        addConsoleCommand("lrDumpNetwork", "Writes the Living Roads road network to the mod settings folder, with the navigation map round [x z]", "consoleCommandDumpNetwork", self)
        addConsoleCommand("lrSpawn", "Loads neighbour combinations near the player [count], or sends a parked one off again [wake]", "consoleCommandSpawn", TrafficConsole)
        addConsoleCommand("lrTraffic", "Shows the neighbour combinations and the parked ones", "consoleCommandTraffic", TrafficConsole)
    end

    addConsoleCommand("lrDriveTo", "Drives the current vehicle over the road network to <x> <z> or the marked target [any]", "consoleCommandDriveTo", self)
    addConsoleCommand("lrSetTarget", "Marks the current position as target for lrDriveTo", "consoleCommandSetTarget", self)
    addConsoleCommand("lrStop", "Stops the Living Roads drive of the current vehicle, outside a vehicle all drives", "consoleCommandStop", self)
    addConsoleCommand("lrMeet", "Sends two vehicles towards each other, enter it in the first and then in the second vehicle [any]", "consoleCommandMeet", self)
    addConsoleCommand("lrSettings", "Shows the traffic settings or sets one [name value]", "consoleCommandSettings", TrafficConsole)
    addConsoleCommand("lrTrafficMap", "Shows the neighbour combinations on the map, admins only", "consoleCommandTrafficMap", TrafficConsole)

    TrafficData.installHooks()
    TrafficData.instance = TrafficData.new(modSettingsDirectory, self.isServer)
    TrafficData.instance:load()
end


function LivingRoads:deleteMap()
    removeConsoleCommand("lrDriveTo")
    removeConsoleCommand("lrSetTarget")
    removeConsoleCommand("lrStop")
    removeConsoleCommand("lrMeet")
    removeConsoleCommand("lrSettings")
    removeConsoleCommand("lrTrafficMap")
    if TrafficData.instance ~= nil then
        TrafficData.instance:delete()
        TrafficData.instance = nil
    end
    if self.isServer then
        removeConsoleCommand("lrNetworkInfo")
        removeConsoleCommand("lrDebug")
        removeConsoleCommand("lrDumpNetwork")
        removeConsoleCommand("lrSpawn")
        removeConsoleCommand("lrTraffic")
    end

    self.roadNetwork = nil
    self.drivers = {}
end


function LivingRoads:update(dt)
    local traffic = TrafficData.instance
    if traffic ~= nil and traffic.mapRigs ~= nil then
        traffic.mapRigs:update(dt)
        traffic.characters:update(dt)
    end
    if not self.isServer then
        return
    end

    self.roadNetwork:updateBuild()

    for vehicle, driver in pairs(self.drivers) do
        driver:update(dt)
        if driver:getIsFinished() then
            self.drivers[vehicle] = nil
        end
    end

    if TrafficData.instance ~= nil then
        TrafficData.instance:update(dt)
    end
end


function LivingRoads:startDrive(vehicle, x, z, ignoreProfile, connection)
    if not self.isServer then
        return "Server only"
    end
    if connection ~= nil and not LivingRoads.getIsAdminConnection(connection) then
        return "Admin rights required"
    end

    vehicle = vehicle.rootVehicle or vehicle
    if vehicle.setAITarget == nil or vehicle.spec_aiDrivable == nil or vehicle.startMotor == nil then
        return "This vehicle cannot drive on its own"
    end
    if vehicle:getIsAIActive() then
        return "A helper is driving this vehicle"
    end
    if self.drivers[vehicle] ~= nil then
        return "This vehicle is already on a drive"
    end

    self.roadNetwork:ensureBuilt()

    local profile = RoadVehicleProfile.new(vehicle)
    self.lastDriveVehicle = vehicle
    local node = vehicle:getAIRootNode()
    local vx, _, vz = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)

    local path, reason = self.roadNetwork:findPath(vx, vz, dirX, dirZ, x, z, profile, ignoreProfile)
    if path == nil then
        return string.format("No route for %s (%s): %s", vehicle:getName(), profile:toString(), reason)
    end

    self.drivers[vehicle] = RoadDriver.new(vehicle, path, profile)

    local text = string.format("Drive started: %s (%s) from %.0f %.0f to %.0f %.0f, %.0f m over %d nodes, start node %.1f m away, %d joins, %d turns",
        vehicle:getName(), profile:toString(), vx, vz, x, z, path.length, path.numNodes, path.startDistance, path.numJoins, path.numTurns)
    print("[LivingRoads] " .. text)

    return text
end


-- without a vehicle all drives are stopped
function LivingRoads:stopDrive(vehicle, connection)
    if not self.isServer then
        return "Server only"
    end
    if connection ~= nil and not LivingRoads.getIsAdminConnection(connection) then
        return "Admin rights required"
    end

    if vehicle == nil then
        local numDrives = 0
        for _, driver in pairs(self.drivers) do
            driver:stop("stopped")
            numDrives = numDrives + 1
        end

        return string.format("%d drives stopped", numDrives)
    end

    local driver = self.drivers[vehicle.rootVehicle or vehicle]
    if driver == nil then
        return "No Living Roads drive on this vehicle"
    end

    driver:stop("stopped")

    return "Drive stopped"
end


function LivingRoads:removeTraffic(connection)
    if not LivingRoads.getIsAdminConnection(connection) then
        return "Admin rights required"
    end

    local numRigs, numDrives = TrafficData.instance:removeAllTraffic()

    return string.format("%d combinations removed, %d drives stopped", numRigs, numDrives)
end


function LivingRoads.getIsAdminConnection(connection)
    local userManager = g_currentMission.userManager
    if userManager == nil then
        return false
    end

    local user = userManager:getUserByConnection(connection)
    return user ~= nil and user:getIsMasterUser()
end


function LivingRoads.getControlledVehicle()
    local player = g_localPlayer
    if player == nil or player.getCurrentVehicle == nil then
        return nil
    end

    return player:getCurrentVehicle()
end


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


function LivingRoads:consoleCommandNetworkInfo()
    self.roadNetwork:ensureBuilt()

    return self.roadNetwork:getInfoText()
end


addModEventListener(LivingRoads)
