local modDirectory = g_currentModDirectory
local modSettingsDirectory = g_currentModSettingsDirectory

source(modDirectory .. "scripts/RoadNetwork.lua")
source(modDirectory .. "scripts/network/RoadSplines.lua")
source(modDirectory .. "scripts/network/RoadClearance.lua")
source(modDirectory .. "scripts/network/RoadObstacles.lua")
source(modDirectory .. "scripts/network/RoadLanes.lua")
source(modDirectory .. "scripts/network/RoadJunctions.lua")
source(modDirectory .. "scripts/network/RoadDetour.lua")
source(modDirectory .. "scripts/network/RoadSweep.lua")
source(modDirectory .. "scripts/network/RoadSwing.lua")
source(modDirectory .. "scripts/network/RoadJunctionFit.lua")
source(modDirectory .. "scripts/network/RoadTurns.lua")
source(modDirectory .. "scripts/network/RoadTurnLines.lua")
source(modDirectory .. "scripts/network/RoadStart.lua")
source(modDirectory .. "scripts/network/RoadRouting.lua")
source(modDirectory .. "scripts/network/RoadWideLines.lua")
source(modDirectory .. "scripts/network/RoadPath.lua")
source(modDirectory .. "scripts/network/RoadMapJunctions.lua")
source(modDirectory .. "scripts/network/RoadNetworkDump.lua")
source(modDirectory .. "scripts/network/RoadBuild.lua")
source(modDirectory .. "scripts/network/RoadMapProfile.lua")
source(modDirectory .. "scripts/network/RoadTrafficLightFile.lua")
source(modDirectory .. "scripts/network/RoadTrafficLights.lua")
source(modDirectory .. "scripts/network/RoadCrossings.lua")
source(modDirectory .. "scripts/network/RoadTrafficLightProbe.lua")
source(modDirectory .. "scripts/vehicle/RoadVehicleChain.lua")
source(modDirectory .. "scripts/vehicle/RoadArticulation.lua")
source(modDirectory .. "scripts/RoadVehicleProfile.lua")
source(modDirectory .. "scripts/ai/RoadSide.lua")
source(modDirectory .. "scripts/ai/RoadObstacleScanner.lua")
source(modDirectory .. "scripts/ai/RoadYield.lua")
source(modDirectory .. "scripts/ai/RoadGameTraffic.lua")
source(modDirectory .. "scripts/ai/RoadJunctionLanes.lua")
source(modDirectory .. "scripts/ai/RoadJunctionYield.lua")
source(modDirectory .. "scripts/ai/RoadLights.lua")
source(modDirectory .. "scripts/ai/RoadLightStop.lua")
source(modDirectory .. "scripts/ai/RoadCrossingStop.lua")
source(modDirectory .. "scripts/ai/RoadBarrierStop.lua")
source(modDirectory .. "scripts/ai/RoadEncounter.lua")
source(modDirectory .. "scripts/ai/RoadEncounterView.lua")
source(modDirectory .. "scripts/ai/RoadEncounterGap.lua")
source(modDirectory .. "scripts/ai/RoadEncounterPlace.lua")
source(modDirectory .. "scripts/ai/RoadEncounterRetreat.lua")
source(modDirectory .. "scripts/ai/RoadEncounterColumn.lua")
source(modDirectory .. "scripts/ai/RoadEncounterTurn.lua")
source(modDirectory .. "scripts/ai/RoadEncounterAgreement.lua")
source(modDirectory .. "scripts/ai/RoadRecovery.lua")
source(modDirectory .. "scripts/ai/RoadDeadlock.lua")
source(modDirectory .. "scripts/ai/RoadCarPass.lua")
source(modDirectory .. "scripts/ai/RoadStandoff.lua")
source(modDirectory .. "scripts/ai/RoadBend.lua")
source(modDirectory .. "scripts/ai/RoadSteering.lua")
source(modDirectory .. "scripts/ai/RoadDriver.lua")
source(modDirectory .. "scripts/ai/RoadDriverDebug.lua")
source(modDirectory .. "scripts/ai/RoadStartGap.lua")
source(modDirectory .. "scripts/events/LivingRoadsDriveEvent.lua")
source(modDirectory .. "scripts/events/LivingRoadsAttachEvent.lua")
source(modDirectory .. "scripts/traffic/TrafficFiles.lua")
source(modDirectory .. "scripts/traffic/TrafficTiming.lua")
source(modDirectory .. "scripts/traffic/TrafficGuard.lua")
source(modDirectory .. "scripts/traffic/TrafficSettings.lua")
source(modDirectory .. "scripts/traffic/TrafficSettingsFiles.lua")
source(modDirectory .. "scripts/traffic/TrafficWaypoints.lua")
source(modDirectory .. "scripts/traffic/TrafficMapIcons.lua")
source(modDirectory .. "scripts/traffic/TrafficMapRigs.lua")
source(modDirectory .. "scripts/traffic/TrafficCharacters.lua")
source(modDirectory .. "scripts/traffic/TrafficDimensions.lua")
source(modDirectory .. "scripts/traffic/TrafficCatalog.lua")
source(modDirectory .. "scripts/traffic/TrafficFarm.lua")
source(modDirectory .. "scripts/traffic/TrafficEntryLock.lua")
source(modDirectory .. "scripts/traffic/TrafficCoupling.lua")
source(modDirectory .. "scripts/traffic/TrafficSpawnPlaces.lua")
source(modDirectory .. "scripts/traffic/TrafficSpawner.lua")
source(modDirectory .. "scripts/traffic/TrafficPool.lua")
source(modDirectory .. "scripts/traffic/TrafficParking.lua")
source(modDirectory .. "scripts/traffic/TrafficTargets.lua")
source(modDirectory .. "scripts/traffic/TrafficRegulars.lua")
source(modDirectory .. "scripts/traffic/TrafficMapAdvice.lua")
source(modDirectory .. "scripts/traffic/TrafficScheduler.lua")
source(modDirectory .. "scripts/traffic/TrafficInput.lua")
source(modDirectory .. "scripts/traffic/TrafficData.lua")
source(modDirectory .. "scripts/traffic/TrafficDataSync.lua")
source(modDirectory .. "scripts/gui/TrafficSettingsPage.lua")
source(modDirectory .. "scripts/gui/TrafficSettingsRows.lua")
source(modDirectory .. "scripts/gui/TrafficWaypointActions.lua")
source(modDirectory .. "scripts/traffic/TrafficConsole.lua")
source(modDirectory .. "scripts/events/LivingRoadsWaypointEvent.lua")
source(modDirectory .. "scripts/events/LivingRoadsSettingsEvent.lua")

LivingRoads = {}
LivingRoads.MOD_SETTINGS_DIRECTORY = modSettingsDirectory
LivingRoads.debug = false


-- writes only while the debug log is on, the text is put together only then
function LivingRoads.logDebug(text, ...)
    if not LivingRoads.debug then
        return
    end
    if select("#", ...) > 0 then
        text = string.format(text, ...)
    end
    print("[LivingRoads] " .. text)
end

source(modDirectory .. "scripts/LivingRoadsCommands.lua")


function LivingRoads:loadMap(filename)
    self.isServer = g_currentMission:getIsServer()
    self.drivers = {}

    if self.isServer then
        self.roadNetwork = RoadNetwork.new()
        RoadTrafficLights.install()
        RoadCrossings.reset()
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
    addConsoleCommand("lrTrafficLights", "Writes to the log what can be read from the traffic lights near the player", "consoleCommandTrafficLights", self)
    addConsoleCommand("lrTrafficMap", "Shows the neighbour combinations on the map, admins only", "consoleCommandTrafficMap", TrafficConsole)

    TrafficData.installHooks()
    TrafficData.instance = TrafficData.new(modSettingsDirectory, self.isServer)
    TrafficData.instance:load()
end


function LivingRoads:deleteMap()
    TrafficTiming.reset()
    TrafficGuard.reset()
    removeConsoleCommand("lrDriveTo")
    removeConsoleCommand("lrSetTarget")
    removeConsoleCommand("lrStop")
    removeConsoleCommand("lrMeet")
    removeConsoleCommand("lrSettings")
    removeConsoleCommand("lrTrafficMap")
    removeConsoleCommand("lrTrafficLights")
    if self.trafficLightProbe ~= nil then
        self.trafficLightProbe:stopListening()
        self.trafficLightProbe = nil
    end
    if TrafficData.instance ~= nil then
        TrafficData.instance:delete()
        TrafficData.instance = nil
    end
    if self.isServer then
        RoadTrafficLights.uninstall()
        RoadCrossings.reset()
        removeConsoleCommand("lrNetworkInfo")
        removeConsoleCommand("lrDebug")
        removeConsoleCommand("lrDumpNetwork")
        removeConsoleCommand("lrSpawn")
        removeConsoleCommand("lrTraffic")
    end

    self.roadNetwork = nil
    self.drivers = {}
    LivingRoadsAttachEvent.reset()
    TrafficCoupling.reset()
end


function LivingRoads:update(dt)
    TrafficGuard.handleAborted()

    local traffic = TrafficData.instance
    if traffic ~= nil and traffic.mapRigs ~= nil then
        TrafficGuard.runPart(TrafficGuard.PART_MAP, traffic.mapRigs.update, traffic.mapRigs, dt)
        TrafficGuard.runPart(TrafficGuard.PART_FIGURES, traffic.characters.update, traffic.characters, dt)
    end
    LivingRoadsAttachEvent.update()
    TrafficCoupling.update()
    TrafficTiming.update()
    if self.trafficLightProbe ~= nil and self.trafficLightProbe:update(dt) then
        self.trafficLightProbe = nil
    end
    if not self.isServer then
        return
    end

    TrafficGuard.runPart(TrafficGuard.PART_NETWORK, self.roadNetwork.updateBuild, self.roadNetwork)

    local startTime = TrafficTiming.start()
    local numDrives = 0
    for vehicle, driver in pairs(self.drivers) do
        local level = TrafficGuard.enter(TrafficGuard.DRIVE, vehicle)
        driver:update(dt)
        numDrives = numDrives + 1
        if driver:getIsFinished() then
            self.drivers[vehicle] = nil
        end
        TrafficGuard.leave(level)
    end
    if startTime ~= nil and numDrives > 0 and getTimeSec() - startTime >= TrafficTiming.STEP_LIMIT then
        TrafficTiming.measure(startTime, "Driving %d combinations", numDrives)
    end

    if traffic ~= nil then
        TrafficGuard.runPart(TrafficGuard.PART_TRAFFIC, traffic.update, traffic, dt)
    end
end


function LivingRoads:startDrive(vehicle, x, z, ignoreProfile, connection)
    local job, reason = self:startDriveSearch(vehicle, x, z, ignoreProfile, connection)
    if job == nil then
        return reason
    end
    self.roadNetwork:continuePathSearch(job, nil)

    return self:finishDriveSearch(job)
end


-- checks the vehicle and starts the path search, the traffic carries it on frame by frame;
-- returns nil and the reason where there is nothing to search
function LivingRoads:startDriveSearch(vehicle, x, z, ignoreProfile, connection)
    if not self.isServer then
        return nil, "Server only"
    end
    if connection ~= nil and not LivingRoads.getIsAdminConnection(connection) then
        return nil, "Admin rights required"
    end

    vehicle = vehicle.rootVehicle or vehicle
    if vehicle.setAITarget == nil or vehicle.spec_aiDrivable == nil or vehicle.startMotor == nil then
        return nil, "This vehicle cannot drive on its own"
    end
    if vehicle:getIsAIActive() then
        return nil, "A helper is driving this vehicle"
    end
    if self.drivers[vehicle] ~= nil then
        return nil, "This vehicle is already on a drive"
    end

    self.roadNetwork:ensureBuilt()

    local profile = RoadVehicleProfile.new(vehicle)
    self.lastDriveVehicle = vehicle
    local node = vehicle:getAIRootNode()
    local vx, vy, vz = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)

    local job, reason = self.roadNetwork:startPathSearch(vx, vz, dirX, dirZ, x, z, profile, ignoreProfile, vy)
    if job == nil then
        return nil, string.format("No route for %s (%s): %s", vehicle:getName(), profile:toString(), reason)
    end
    job.vehicle, job.fromX, job.fromZ, job.toX, job.toZ = vehicle, vx, vz, x, z

    return job
end


-- the search is done: the drive starts, or the text tells why not
function LivingRoads:finishDriveSearch(job)
    local vehicle, profile, path = job.vehicle, job.profile, job.path
    if path == nil then
        return string.format("No route for %s (%s): %s", vehicle:getName(), profile:toString(), tostring(job.reason))
    end
    if self.drivers[vehicle] ~= nil then
        return "This vehicle is already on a drive"
    end

    self.drivers[vehicle] = RoadDriver.new(vehicle, path, profile)

    local text = string.format("Drive started: %s (%s) from %.0f %.0f to %.0f %.0f, %.0f m over %d nodes, start node %.1f m away, %d joins, %d turns",
        vehicle:getName(), profile:toString(), job.fromX, job.fromZ, job.toX, job.toZ, path.length, path.numNodes, path.startDistance, path.numJoins,
        path.numTurns)
    LivingRoads.logDebug(text)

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


addModEventListener(LivingRoads)
