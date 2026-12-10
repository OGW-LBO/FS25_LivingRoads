local modDirectory = g_currentModDirectory
local modName = g_currentModName

source(modDirectory .. "scripts/RoadNetwork.lua")
source(modDirectory .. "scripts/RoadVehicleProfile.lua")
source(modDirectory .. "scripts/ai/RoadObstacleScanner.lua")
source(modDirectory .. "scripts/ai/AITaskFollowRoad.lua")
source(modDirectory .. "scripts/ai/AIJobLivingRoads.lua")
source(modDirectory .. "scripts/events/LivingRoadsDriveEvent.lua")

LivingRoads = {}
LivingRoads.MOD_NAME = modName
LivingRoads.JOB_TYPE_NAME = "LIVINGROADS"
LivingRoads.debug = false


function LivingRoads:loadMap(filename)
    self.isServer = g_currentMission:getIsServer()
    self:registerJobType()

    if self.isServer then
        self.roadNetwork = RoadNetwork.new()
        addConsoleCommand("lrNetworkInfo", "Shows the Living Roads road network", "consoleCommandNetworkInfo", self)
        addConsoleCommand("lrDebug", "Toggles path drawing and drive trace of Living Roads", "consoleCommandDebug", self)
    end

    addConsoleCommand("lrDriveTo", "Drives the current vehicle over the road network to <x> <z> or the marked target [any]", "consoleCommandDriveTo", self)
    addConsoleCommand("lrSetTarget", "Marks the current position as target for lrDriveTo", "consoleCommandSetTarget", self)
    addConsoleCommand("lrStop", "Stops the Living Roads drive of the current vehicle", "consoleCommandStop", self)
end


function LivingRoads:deleteMap()
    removeConsoleCommand("lrDriveTo")
    removeConsoleCommand("lrSetTarget")
    removeConsoleCommand("lrStop")
    if self.isServer then
        removeConsoleCommand("lrNetworkInfo")
        removeConsoleCommand("lrDebug")
    end

    self.roadNetwork = nil
end


-- The job type list is rebuilt with every map, so the registration is checked again
-- once the mission runs. Server and clients register in the same order and get the
-- same index, which AIJobStartEvent relies on.
function LivingRoads:registerJobType()
    local manager = g_currentMission.aiJobTypeManager
    if manager == nil then
        return
    end

    if manager:getJobTypeIndexByName(LivingRoads.JOB_TYPE_NAME) == nil then
        manager:registerJobType(LivingRoads.JOB_TYPE_NAME, g_i18n:getText("lr_jobTitle"), AIJobLivingRoads)
    end

    self.jobTypeIndex = manager:getJobTypeIndexByName(LivingRoads.JOB_TYPE_NAME)
end


function LivingRoads:update(dt)
    if self.jobTypeIndex == nil or g_currentMission.aiJobTypeManager:getJobTypeByIndex(self.jobTypeIndex) == nil then
        self:registerJobType()
    end

    if self.isServer and not self.roadNetwork.isBuilt then
        self.roadNetwork:build()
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
    if vehicle.setAITarget == nil or vehicle.aiJobStarted == nil then
        return "This vehicle cannot be driven by a helper"
    end
    if vehicle:getIsAIActive() then
        return "A helper is already driving this vehicle"
    end
    if g_currentMission.aiSystem:getAILimitedReached() then
        return "Helper limit reached"
    end
    if self.jobTypeIndex == nil then
        return "Job type not registered"
    end

    if not self.roadNetwork.isBuilt then
        self.roadNetwork:build()
    end

    local profile = RoadVehicleProfile.new(vehicle)
    local node = vehicle:getAIRootNode()
    local vx, _, vz = getWorldTranslation(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)

    local path, reason = self.roadNetwork:findPath(vx, vz, dirX, dirZ, x, z, profile, ignoreProfile)
    if path == nil then
        return string.format("No route for %s (%s): %s", vehicle:getName(), profile:toString(), reason)
    end

    local job = g_currentMission.aiJobTypeManager:createJob(self.jobTypeIndex)
    job.vehicleParameter:setVehicle(vehicle)
    job:setRoute(path, profile)
    job:setValues()

    local farmId = vehicle:getOwnerFarmId()
    local isValid, errorMessage = job:validate(farmId)
    if not isValid then
        return tostring(errorMessage)
    end

    g_currentMission.aiSystem:startJob(job, farmId)

    -- AISystem:startJob assigns the id first, another mod hooking startJob may skip it entirely
    if job.jobId == nil then
        local text = string.format("Job start for %s was refused by another mod", vehicle:getName())
        print("[LivingRoads] " .. text)
        return text
    end

    local text = string.format("Drive started: %s (%s) from %.0f %.0f to %.0f %.0f, %.0f m over %d nodes, start node %.1f m away, %d joins, %d u-turns",
        vehicle:getName(), profile:toString(), vx, vz, x, z, path.length, path.numNodes, path.startDistance, path.numJoins, path.numUTurns)
    print("[LivingRoads] " .. text)

    return text
end


function LivingRoads:stopDrive(vehicle, connection)
    if connection ~= nil and not LivingRoads.getIsAdminConnection(connection) then
        return "Admin rights required"
    end

    vehicle = vehicle.rootVehicle or vehicle
    local job = vehicle.getJob ~= nil and vehicle:getJob() or nil
    if job == nil or job.followRoadTask == nil then
        return "No Living Roads drive on this vehicle"
    end

    vehicle:stopCurrentAIJob(AIMessageSuccessStoppedByUser.new())

    return "Drive stopped"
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
        return self:startDrive(vehicle, x, z, ignoreProfile, nil)
    end

    g_client:getServerConnection():sendEvent(LivingRoadsDriveEvent.new(vehicle, LivingRoadsDriveEvent.ACTION_START, x, z, ignoreProfile))

    return "Sent to server, see the server log"
end


function LivingRoads:consoleCommandStop()
    local vehicle = LivingRoads.getControlledVehicle()
    if vehicle == nil then
        return "Enter a vehicle first"
    end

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


function LivingRoads:consoleCommandNetworkInfo()
    if not self.roadNetwork.isBuilt then
        self.roadNetwork:build()
    end

    return self.roadNetwork:getInfoText()
end


addModEventListener(LivingRoads)
