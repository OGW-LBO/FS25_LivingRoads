-- Settings and waypoints of the traffic. The server owns both: it loads and saves them,
-- clients send their changes as events and get the state back as sync.
TrafficData = {}
local TrafficData_mt = Class(TrafficData)

TrafficData.instance = nil


-- a dedicated server without players clears its combinations after this long, real ms
TrafficData.EMPTY_SERVER_TIME = 60000
TrafficData.FARM_CHECK_INTERVAL = 1000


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
    self.farmCheckTime = 0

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
        self.mapAdvice = TrafficMapAdvice.new(self)
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
        g_messageCenter:subscribe(MessageType.PLAYER_FARM_CHANGED, self.onPlayerFarmChanged, self)
    end

    if not self.isDedicated then
        g_messageCenter:subscribe(MessageType.OWN_PLAYER_ENTERED, self.onOwnPlayerEntered, self)
    end
end


function TrafficData:delete()
    g_messageCenter:unsubscribe(MessageType.OWN_PLAYER_ENTERED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.PLAYER_FARM_CHANGED, self)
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
    -- the sub tab stays in the menu for the next savegame
    TrafficSettingsPage.instance = nil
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

    TrafficSettingsPage.install()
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


function TrafficData:getCatalog()
    if not self.catalog.isBuilt then
        self.catalog:build(self.settings, self.waypoints)
    end

    return self.catalog
end


-- chosen on first use and kept as long as the farm stays empty
function TrafficData:getFarmId()
    if not self.isFarmResolved then
        self.isFarmResolved = true
        self.farmId = TrafficFarm.resolve(self.settings:get("farmId"))
        g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    end

    return self.farmId
end


function TrafficData:onPlayerFarmChanged()
    self.farmCheckTime = 0
end


-- somebody joined the neighbour farm, or it got land or buildings: its vehicles must not become
-- theirs
function TrafficData:updateFarm(dt)
    if self.farmId == nil or self.farmId == FarmManager.SPECTATOR_FARM_ID then
        return
    end
    self.farmCheckTime = self.farmCheckTime - dt
    if self.farmCheckTime > 0 then
        return
    end
    self.farmCheckTime = TrafficData.FARM_CHECK_INTERVAL

    local reason = TrafficFarm.getReasonAgainst(self.farmId)
    if reason == nil then
        return
    end

    local oldFarmId = self.farmId
    print(string.format("[LivingRoads] Neighbour farm %d is no longer empty, it %s", oldFarmId, reason))
    self.farmId = TrafficFarm.resolve(self.settings:get("farmId"))
    for _, rig in ipairs(self.pool.rigs) do
        rig.farmId = self.farmId
    end
    local count = TrafficFarm.moveVehicles(oldFarmId, self.farmId)
    g_server:broadcastEvent(LivingRoadsSettingsEvent.newSync(self.settings, self.farmId))
    print(string.format("[LivingRoads] %d neighbour vehicles moved from farm %d to farm %d", count, oldFarmId, self.farmId))
end


function TrafficData:update(dt)
    if self.mapAdvice ~= nil then
        self.mapAdvice:update(dt)
    end
    -- also on an empty server, the first player should not wait for it
    local catalog = self.catalog
    if catalog ~= nil and not catalog.isWarm and LivingRoads.roadNetwork:getIsReady() then
        local startTime = TrafficTiming.start()
        catalog:updateWarmUp()
        TrafficTiming.measure(startTime, "Catalog warm-up")
    end

    if self.isDedicated and self:updateEmptyServer(dt) then
        return
    end
    if self.pool ~= nil then
        self:updateFarm(dt)
        self.pool:update(dt)
    end
    if self.scheduler ~= nil then
        TrafficGuard.runPart(TrafficGuard.PART_SCHEDULER, self.scheduler.update, self.scheduler, dt)
    end
end


function TrafficData:onPeriodChanged()
    self.pool:onPeriodChanged()
end


-- Players who joined from outside and are on a farm. The dedicated server keeps an entry of
-- its own in the list, and a player still loading has no farm yet.
function TrafficData.countConnectedPlayers()
    local count, total = 0, 0
    local playerSystem = g_currentMission.playerSystem
    for _, player in pairs(playerSystem ~= nil and playerSystem.players or {}) do
        total = total + 1
        if not player.isOwner and (player.farmId or 0) > 0 then
            count = count + 1
        end
    end

    return count, total
end


-- A server that keeps running without players has nobody to show the neighbours to. After a
-- minute the combinations are cleared; with the next player the traffic starts as after loading.
function TrafficData:updateEmptyServer(dt)
    local count, total = TrafficData.countConnectedPlayers()
    if count ~= self.numPlayers then
        self.numPlayers = count
        print(string.format("[LivingRoads] Players on the server: %d (player list %d)", count, total))
    end

    if count > 0 then
        self.emptyTime = 0
        if self.isEmptyServer then
            self.isEmptyServer = false
            if self.scheduler ~= nil then
                self.scheduler.waitTime = nil
            end
            print("[LivingRoads] A player is on the server again, the neighbour traffic starts anew")
        end
        return false
    end

    if self.isEmptyServer then
        return true
    end
    self.emptyTime = (self.emptyTime or 0) + dt
    if self.emptyTime < TrafficData.EMPTY_SERVER_TIME or self.pool == nil then
        return false
    end

    self.isEmptyServer = true
    local numRigs, numDrives = self:removeAllTraffic("nobody on the server")
    print(string.format("[LivingRoads] Nobody on the server for %d s: %d combinations and %d drives ended, the traffic waits for the next player",
        TrafficData.EMPTY_SERVER_TIME / 1000, numRigs, numDrives))

    return true
end


-- returns the number of combinations and drives that were ended
function TrafficData:removeAllTraffic(reason)
    -- counted first, removing a combination ends its drive as well
    local numDrives = 0
    for _ in pairs(LivingRoads.drivers) do
        numDrives = numDrives + 1
    end
    local numRigs = self.pool:removeAll(reason)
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
