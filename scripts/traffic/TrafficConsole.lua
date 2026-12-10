-- lrSettings shows and changes the traffic settings until they get their page in the menu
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
    if TrafficSettings.normalize(definition, value) == nil then
        return string.format("%s does not take %s", name, value)
    end

    if not traffic.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsSettingsEvent.new(name, value))
        return "Sent to server"
    end

    return string.format("%s = %s", name, tostring(traffic:applySettingEdit(name, value)))
end
