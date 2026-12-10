-- Settings and waypoints of the traffic. The server owns both: it loads and saves them,
-- clients send their changes as events and get the state back as sync.
TrafficData = {}
local TrafficData_mt = Class(TrafficData)

TrafficData.instance = nil


function TrafficData.new(directory, isServer)
    local self = setmetatable({}, TrafficData_mt)

    self.directory = directory
    self.isServer = isServer
    self.isDedicated = g_dedicatedServer ~= nil or g_dedicatedServerInfo ~= nil
    self.settings = TrafficSettings.new()
    self.waypoints = TrafficWaypoints.new()
    self.viewIndex = 0
    -- the neighbour farm, on clients as far as the server told it
    self.farmId = nil

    return self
end


function TrafficData:load()
    createFolder(self.directory)

    if self.isServer then
        self.waypoints:load(self.directory, true)

        local missionInfo = g_currentMission.missionInfo
        local saved = TrafficSettings.readSavegame(missionInfo ~= nil and missionInfo.savegameDirectory or nil)
        if saved == nil and not self.isDedicated then
            self.settings:loadFallbackFile(self.directory)
        end
        self.settings:loadServerConfig(self.directory, self.waypoints)
        if saved ~= nil then
            self.settings:applySaved(saved)
        end

        if self.settings:get("debugLog") then
            LivingRoads.debug = true
        end

        self.regulars = TrafficRegulars.new()
        self.regulars:load(missionInfo ~= nil and missionInfo.savegameDirectory or nil)
        self.catalog = TrafficCatalog.new()
        self.spawner = TrafficSpawner.new(self.catalog)
        self.pool = TrafficPool.new(self)
        self.scheduler = TrafficScheduler.new(self)
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
    end

    if not self.isDedicated then
        g_messageCenter:subscribe(MessageType.OWN_PLAYER_ENTERED, self.onOwnPlayerEntered, self)
    end
end


function TrafficData:delete()
    g_messageCenter:unsubscribe(MessageType.OWN_PLAYER_ENTERED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
    if self.pool ~= nil then
        self.pool:delete()
    end
    if self.mapIcons ~= nil then
        self.mapIcons:delete()
        self.mapIcons = nil
    end
    if self.mapRigs ~= nil then
        self.mapRigs:delete()
        self.mapRigs = nil
    end
    self.characters = nil
    TrafficWaypointPage.instance = nil
    if self.settingsPage ~= nil then
        self.settingsPage:delete()
        self.settingsPage = nil
        TrafficSettingsPage.instance = nil
    end
    -- the input contexts are gone with the mission
    TrafficInput.eventIds = {}
end


function TrafficData:onOwnPlayerEntered()
    g_messageCenter:unsubscribe(MessageType.OWN_PLAYER_ENTERED, self)

    if not self.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsWaypointEvent.new(LivingRoadsWaypointEvent.OP_REQUEST))
    end

    self.mapIcons = TrafficMapIcons.new(self.directory)
    self.mapRigs = TrafficMapRigs.new(self)
    self.characters = TrafficCharacters.new(self)
    TrafficMapIcons.installDrawHook()
    TrafficFarm.installMapHook()
    self.mapIcons:update(self.waypoints)

    local settingsPage = TrafficSettingsPage.new(self)
    if settingsPage:build() then
        self.settingsPage = settingsPage
        TrafficSettingsPage.instance = settingsPage
    end
    TrafficWaypointPage.install()
end


function TrafficData:refreshSettingsPage()
    if self.settingsPage ~= nil then
        self.settingsPage:refresh()
    end
end


function TrafficData:saveToSavegame(savegameDirectory)
    self.settings:saveToSavegame(savegameDirectory)
    self.regulars:save(savegameDirectory)
    if not self.isDedicated then
        self.settings:saveFallbackFile(self.directory)
    end
end


function TrafficData.getText(key, ...)
    local text = key
    if g_i18n:hasText(key) then
        text = g_i18n:getText(key)
    end
    if select("#", ...) > 0 then
        text = string.format(text, ...)
    end

    return text
end


function TrafficData.notify(key, ...)
    local text = TrafficData.getText("NF_modTitle") .. ": " .. TrafficData.getText(key, ...)
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK, text)
end


function TrafficData:getIsLocalAdmin()
    if self.isServer or g_currentMission.isMasterUser then
        return true
    end

    TrafficData.notify("NF_msg_nurAdmin")

    return false
end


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
            print(string.format("[LivingRoads] Waypoint not placed, %d is only %.0f m away", nearestIndex, nearestDistance))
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
    TrafficWaypointPage.onDataChanged()

    return result
end


function TrafficData:onWaypointsSynced(waypoints)
    self.waypoints.waypoints = waypoints.waypoints
    self.waypoints.vehicleCategories = waypoints.vehicleCategories
    if self.mapIcons ~= nil then
        self.mapIcons:update(self.waypoints)
    end
    TrafficWaypointPage.onDataChanged()
end


-- server only, returns the stored value or nil
function TrafficData:applySettingEdit(name, value)
    local definition = self.settings.definitions[name]
    if definition == nil or not definition.isSynced then
        return nil
    end

    value = self.settings:set(name, value)
    if value == nil then
        return nil
    end

    if name == "debugLog" then
        LivingRoads.debug = value
    elseif name == "trafficTrailerSize" or name == "engeMap" then
        self.catalog.isBuilt = false
    end
    if not self.isDedicated then
        self.settings:saveFallbackFile(self.directory)
    end
    g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    self:refreshSettingsPage()
    print(string.format("[LivingRoads] Setting %s = %s", name, tostring(value)))

    return value
end


function TrafficData:onSettingsSynced(settings, farmId)
    self.farmId = farmId
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSynced then
            self.settings.values[definition.name] = settings.values[definition.name]
        end
    end
    self:refreshSettingsPage()
end


function TrafficData:sendStateTo(connection)
    connection:sendEvent(LivingRoadsWaypointEvent.newSync(self.waypoints))
    connection:sendEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
end


function TrafficData:getCatalog()
    if not self.catalog.isBuilt then
        self.catalog:build(self.settings, self.waypoints)
    end

    return self.catalog
end


-- chosen on first use and then kept for the session
function TrafficData:getFarmId()
    if not self.isFarmResolved then
        self.isFarmResolved = true
        self.farmId = TrafficFarm.resolve(self.settings:get("farmId"))
        g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    end

    return self.farmId
end


function TrafficData:update(dt)
    if self.pool ~= nil then
        self.pool:update(dt)
    end
    if self.scheduler ~= nil then
        self.scheduler:update(dt)
    end
end


function TrafficData:onPeriodChanged()
    self.pool:onPeriodChanged()
end


-- returns the number of combinations and drives that were ended
function TrafficData:removeAllTraffic()
    local numRigs = self.pool:removeAll()
    local numDrives = 0
    for _ in pairs(LivingRoads.drivers) do
        numDrives = numDrives + 1
    end
    LivingRoads:stopDrive(nil, nil)

    return numRigs, numDrives
end


local function saveItems(itemSystem, ...)
    local traffic = TrafficData.instance
    local missionInfo = g_currentMission.missionInfo
    if traffic ~= nil and traffic.isServer and missionInfo ~= nil and missionInfo.savegameDirectory ~= nil then
        traffic:saveToSavegame(missionInfo.savegameDirectory)
    end
end


-- the settings are written together with the items of the savegame
function TrafficData.installHooks()
    if TrafficData.isHooked then
        return
    end

    ItemSystem.save = Utils.prependedFunction(ItemSystem.save, saveItems)
    TrafficInput.installHook()
    TrafficData.isHooked = true
end
