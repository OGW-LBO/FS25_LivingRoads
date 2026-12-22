-- Changes to the waypoints and settings and their sync. Part of TrafficData: the server applies
-- the edits sent by the clients and hands the new state to everybody.

-- server only. Returns the new index for an added point, the number of points left
-- after a deletion, true for other changes and nil if nothing changed.
function TrafficData:applyWaypointEdit(operation, a, b, c)
    local waypoints = self.waypoints
    local result = true

    if operation == LivingRoadsWaypointEvent.OP_ADD or operation == LivingRoadsWaypointEvent.OP_ADD_SPAWN then
        local category = TrafficWaypoints.CATEGORY_NORMAL
        if operation == LivingRoadsWaypointEvent.OP_ADD_SPAWN then
            category = TrafficWaypoints.CATEGORY_SPAWN
        end
        local nearestIndex, nearestDistance
        result, nearestIndex, nearestDistance = waypoints:add(a, b, c, category)
        if result == nil then
            LivingRoads.logDebug("Waypoint not placed, %d is only %.0f m away", nearestIndex, nearestDistance)
            return nil
        end
    elseif operation == LivingRoadsWaypointEvent.OP_REMOVE_LAST then
        if not waypoints:delete(#waypoints.waypoints) then
            return nil
        end
        result = #waypoints.waypoints
    elseif operation == LivingRoadsWaypointEvent.OP_DELETE then
        if not waypoints:delete(math.floor(a + 0.5)) then
            return nil
        end
        result = #waypoints.waypoints
    elseif operation == LivingRoadsWaypointEvent.OP_SET_CATEGORY then
        if not waypoints:setCategory(math.floor(a + 0.5), math.floor(b + 0.5)) then
            return nil
        end
    elseif operation == LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY then
        if not waypoints:setVehicleCategory(math.floor(a + 0.5), b >= 0.5) then
            return nil
        end
        self.catalog.isBuilt = false
    else
        return nil
    end

    waypoints:save(self.directory)
    g_server:broadcastEvent(LivingRoadsWaypointEvent.newSync(waypoints))
    if self.mapIcons ~= nil then
        self.mapIcons:update(waypoints)
    end
    TrafficSettingsPage.onDataChanged()

    return result
end


function TrafficData:onWaypointsSynced(waypoints)
    self.waypoints.waypoints = waypoints.waypoints
    self.waypoints.vehicleCategories = waypoints.vehicleCategories
    if self.mapIcons ~= nil then
        self.mapIcons:update(self.waypoints)
    end
    TrafficSettingsPage.onDataChanged()
end


-- server only, returns the stored value or nil
function TrafficData:applySettingEdit(name, value)
    local definition = self.settings.definitions[name]
    if definition == nil or not definition.isSynced or self.settings:getIsFromConfig(name) then
        return nil
    end

    value = self.settings:set(name, value)
    if value == nil then
        return nil
    end

    if name == "debugLog" then
        LivingRoads.debug = value
    elseif name == "trafficTrailerSize" or name == "engeMap" or name == "automatik" then
        self.catalog.isBuilt = false
    end
    if not self.isDedicated then
        self.settings:saveFallbackFile(self.directory)
    end
    g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    TrafficSettingsPage.onDataChanged()
    LivingRoads.logDebug("Setting %s = %s%s", name, tostring(value),
        self.settings:getIsFromMap(name) and ", in use once automatik is off" or "")

    return value
end


-- server only, what suits the map was found or has changed
function TrafficData:applyMapValues(values)
    local settings = self.settings
    local trailerSize, isNarrow = settings:get("trafficTrailerSize"), settings:get("engeMap")
    settings.mapValues = values
    if settings:get("trafficTrailerSize") ~= trailerSize or settings:get("engeMap") ~= isNarrow then
        self.catalog.isBuilt = false
    end
    g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    TrafficSettingsPage.onDataChanged()
end


function TrafficData:onSettingsSynced(settings, farmId)
    self.farmId = farmId
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSynced then
            self.settings.values[definition.name] = settings.values[definition.name]
        end
    end
    self.settings.mapValues = settings.mapValues
    self.settings.isDebugForced = settings.isDebugForced
    TrafficSettingsPage.onDataChanged()

    -- the settings come right after the waypoints, the first ones answer the request on joining
    if not self.hasReceivedState then
        self.hasReceivedState = true
        LivingRoads.logDebug("State received from the server: %d waypoints, neighbour farm %s",
            #self.waypoints.waypoints, tostring(farmId))
    end
end


function TrafficData:sendStateTo(connection)
    connection:sendEvent(LivingRoadsWaypointEvent.newSync(self.waypoints))
    connection:sendEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    LivingRoads.logDebug("State sent to a joining player: %d waypoints, neighbour farm %s",
        #self.waypoints.waypoints, tostring(self.farmId))
end
