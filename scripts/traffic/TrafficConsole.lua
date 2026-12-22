-- lrSettings shows and changes the traffic settings from the console
TrafficConsole = {}


function TrafficConsole.getStateText(traffic)
    local lines = {traffic.settings:getText(not traffic.isServer)}

    local environment = g_currentMission.environment
    if environment ~= nil then
        table.insert(lines, string.format("traffic limit now (%d h) = %d", environment.currentHour,
            traffic.settings:getEffectiveTrafficLimit(environment.currentHour)))
    end

    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        table.insert(lines, string.format("vehicles.%s = %s", category.configKey, tostring(traffic.waypoints.vehicleCategories[index])))
    end
    if traffic.mapIcons ~= nil then
        table.insert(lines, "showWpOnMap = " .. tostring(traffic.mapIcons.isVisible))
    end
    table.insert(lines, string.format("%d waypoints in %s", #traffic.waypoints.waypoints, TrafficWaypoints.getFilename()))

    return table.concat(lines, "\n")
end


function TrafficConsole.getVehicleCategoryIndex(name)
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        if name == category.configKey or name == "vehicles." .. category.configKey then
            return index
        end
    end

    return nil
end


function TrafficConsole:consoleCommandSettings(name, value)
    local traffic = TrafficData.instance
    if traffic == nil then
        return "Living Roads traffic data is not loaded"
    end
    if name == nil then
        return TrafficConsole.getStateText(traffic) .. "\nUsage: lrSettings <name> <value>"
    end
    if value == nil then
        return "Usage: lrSettings <name> <value>"
    end

    if name == "showWpOnMap" then
        local isVisible = TrafficFiles.parseBool(value)
        if isVisible == nil or traffic.mapIcons == nil then
            return "showWpOnMap takes true or false, and only where the map is shown"
        end
        traffic.mapIcons:setVisible(isVisible, traffic.waypoints)
        return "showWpOnMap = " .. tostring(isVisible)
    end

    if not traffic.isServer and not g_currentMission.isMasterUser then
        return "Admin rights required"
    end

    local categoryIndex = TrafficConsole.getVehicleCategoryIndex(name)
    if categoryIndex ~= nil then
        local isEnabled = TrafficFiles.parseBool(value)
        if isEnabled == nil then
            return name .. " takes true or false"
        end
        local enabledValue = isEnabled and 1 or 0
        if not traffic.isServer then
            g_client:getServerConnection():sendEvent(LivingRoadsWaypointEvent.new(LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY, categoryIndex, enabledValue))
            return "Sent to server"
        end
        traffic:applyWaypointEdit(LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY, categoryIndex, enabledValue)
        return string.format("vehicles.%s = %s", TrafficWaypoints.VEHICLE_CATEGORIES[categoryIndex].configKey, tostring(isEnabled))
    end

    local definition = traffic.settings.definitions[name]
    if definition == nil then
        return "Unknown setting " .. name
    end
    if not definition.isSynced then
        return name .. " is only read from " .. TrafficSettings.CONFIG_FILENAME .. " when the game starts"
    end
    if traffic.settings:getIsFromConfig(name) then
        return name .. " is given by logLevel 2 in " .. TrafficSettings.CONFIG_FILENAME .. ", set it to 1 and start the game again"
    end
    if TrafficSettings.normalize(definition, value) == nil then
        return string.format("%s does not take %s", name, value)
    end

    if not traffic.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsSettingsEvent.new(name, value))
        return "Sent to server"
    end

    return string.format("%s = %s", name, tostring(traffic:applySettingEdit(name, value)))
end


TrafficConsole.MAX_SPAWN = 10
TrafficConsole.SPAWN_MIN_DISTANCE = 60
TrafficConsole.SPAWN_MAX_DISTANCE = 400


-- on the road near the player if there is one, else at the spawn points or anywhere on the network
function TrafficConsole:consoleCommandSpawn(countText)
    local traffic = TrafficData.instance
    if traffic == nil or traffic.pool == nil then
        return "Server only"
    end
    LivingRoads.roadNetwork:ensureBuilt()

    if countText == "wake" then
        local _, text = traffic.pool:wakeParked(true)
        return text
    end

    local centerX, centerZ
    if g_localPlayer ~= nil then
        centerX, centerZ = TrafficInput.getPlayerPlace()
    end

    local count = math.clamp(math.floor(tonumber(countText) or 1), 1, TrafficConsole.MAX_SPAWN)
    local lines = {}
    for _ = 1, count do
        local isStarted, text = traffic.pool:spawn(centerX, centerZ, TrafficConsole.SPAWN_MIN_DISTANCE, TrafficConsole.SPAWN_MAX_DISTANCE, centerX == nil)
        table.insert(lines, text)
        if not isStarted then
            break
        end
    end

    return table.concat(lines, "\n")
end


function TrafficConsole:consoleCommandTraffic()
    local traffic = TrafficData.instance
    if traffic == nil or traffic.pool == nil then
        return "Server only"
    end

    local catalog = traffic.catalog
    local text = TrafficConsole.getPoolText(traffic.pool) .. "\n" .. traffic.scheduler:getText() .. "\n" .. traffic.regulars:getText()
    if catalog.isBuilt then
        text = text .. string.format("\nCatalog: %d vehicles, %d trailers, %d implements", #catalog.vehicles, #catalog.trailers, #catalog.implements)
    end

    return text .. "\nNeighbour farm: " .. tostring(traffic.farmId)
end


-- on every machine where a player looks at the map, for admins only
function TrafficConsole:consoleCommandTrafficMap()
    local traffic = TrafficData.instance
    if traffic == nil or traffic.mapRigs == nil then
        return "No map on this machine"
    end
    if not traffic.isServer and not g_currentMission.isMasterUser then
        return "Admin rights required"
    end

    return traffic.mapRigs:toggle()
end


-- one line per combination for lrTraffic
function TrafficConsole.getPoolText(pool)
    local names = {
        [TrafficSpawner.STATE_LOADING] = "loading", [TrafficSpawner.STATE_ATTACH] = "coupling",
        [TrafficSpawner.STATE_READY] = "ready", [TrafficSpawner.STATE_FAILED] = "failed",
        [TrafficSpawner.STATE_IMPLEMENT_WAIT] = "loading",
        [TrafficPool.STATE_DRIVING] = "driving", [TrafficPool.STATE_PARKED] = "parked", [TrafficPool.STATE_WAITING] = "waiting for a route",
        [TrafficPool.STATE_ROUTING] = "looking for a route",
    }

    local lines = {string.format("%d combinations, %d parked, %d with and %d without implement sent so far",
        #pool.rigs, pool:getNumParked(), pool.numWithImplement, pool.numSolo)}
    for _, rig in ipairs(pool.rigs) do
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
        local state = names[rig.state] or "?"
        if rig.state == TrafficPool.STATE_PARKED then
            state = string.format("parked, %.0f game minutes left", math.max(0, (rig.parkedUntil - TrafficPool.getGameTime()) / 60000))
        end
        table.insert(lines, string.format("%d%s: %s%s, %s%s", rig.id, rig.regular ~= nil and " (regular)" or "", tractorName, implementName, state, position))
    end

    return table.concat(lines, "\n")
end
