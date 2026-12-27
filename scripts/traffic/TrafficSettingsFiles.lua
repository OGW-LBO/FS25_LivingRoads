-- Where the settings are kept: server config, savegame and the fallback file of a host


-- entries older versions wrote and nothing reads any more
TrafficSettings.DEAD_CONFIG_KEYS = {
    "maxWorkers", "spawnBereichRadius", "rueckwaertsPlanen", "spielverkehrAnmelden", "zielQuelle", "fahrerfigurenAufServer",
    "parkenAktiv", "parkTimeFactor", "poolSize", "aufraeumenMinTage",
}
-- a config of an older version gets the defaults that have changed since, once
TrafficSettings.CONFIG_VERSION = 1
-- the length of a round up to 2.0.0.79
TrafficSettings.OLD_HOPS_MIN = 10
TrafficSettings.OLD_HOPS_MAX = 20


local function getConfigVersion(xmlFile, root)
    return getXMLInt(xmlFile, root .. "#version") or 0
end


-- a config with dead entries or without some of the current ones is from an older version
local function getIsOutdated(xmlFile, root)
    if getConfigVersion(xmlFile, root) < TrafficSettings.CONFIG_VERSION then
        return true
    end
    for _, name in ipairs(TrafficSettings.DEAD_CONFIG_KEYS) do
        if hasXMLProperty(xmlFile, root .. "." .. name) then
            return true
        end
    end
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.inConfig and not hasXMLProperty(xmlFile, root .. "." .. definition.name) then
            return true
        end
    end

    return false
end


-- shorter rounds bring more variety; a length somebody chose by hand stays
local function updateRoundLength(settings, configValues)
    if configValues.patrolHopsMin ~= TrafficSettings.OLD_HOPS_MIN or configValues.patrolHopsMax ~= TrafficSettings.OLD_HOPS_MAX then
        return
    end

    for _, name in ipairs({"patrolHopsMin", "patrolHopsMax"}) do
        configValues[name] = settings:set(name, settings.definitions[name].default)
    end
    LivingRoads.logDebug("Server config: rounds of %d to %d targets instead of %d to %d", configValues.patrolHopsMin, configValues.patrolHopsMax,
        TrafficSettings.OLD_HOPS_MIN, TrafficSettings.OLD_HOPS_MAX)
end


-- A missing config is written as template and read on the next start. An outdated one is
-- written anew into the folder of this mod, with the values it had.
function TrafficSettings:loadServerConfig(directory, waypoints)
    local root = TrafficSettings.CONFIG_ROOT
    local path = TrafficFiles.getReadPath(directory, TrafficSettings.CONFIG_FILENAME)
    local xmlFile = TrafficFiles.loadXML(path, "livingRoadsConfig")
    if xmlFile == nil then
        self:writeConfigTemplate(directory .. TrafficSettings.CONFIG_FILENAME, waypoints)
        return
    end

    local configValues = {}
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.inConfig then
            local key = root .. "." .. definition.name
            local value
            if definition.kind == "bool" then
                value = getXMLBool(xmlFile, key)
            else
                value = getXMLInt(xmlFile, key)
            end
            if value == nil then
                value = definition.missing
            end
            configValues[definition.name] = self:set(definition.name, value)
        end
    end
    local isOutdated = getIsOutdated(xmlFile, root)
    if getConfigVersion(xmlFile, root) < 1 then
        updateRoundLength(self, configValues)
    end

    local values = self.values
    values.patrolHopsMax = math.max(values.patrolHopsMax, values.patrolHopsMin)
    values.spawnIntervalMaxMinutes = math.max(values.spawnIntervalMaxMinutes, values.spawnIntervalMinMinutes)
    self.isDebugForced = values.logLevel >= 2

    -- categories set in game are kept in the waypoint file and win over the config
    configValues.vehicles = {}
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        local isEnabled = getXMLBool(xmlFile, root .. ".vehicles." .. category.configKey)
        configValues.vehicles[index] = isEnabled
        if isEnabled ~= nil and not waypoints.categoriesFromFile then
            waypoints.vehicleCategories[index] = isEnabled
        end
    end

    delete(xmlFile)
    LivingRoads.logDebug("Server config loaded: " .. path)

    if isOutdated then
        self:writeConfigTemplate(directory .. TrafficSettings.CONFIG_FILENAME, waypoints, configValues)
    end
end


-- values: the ones to keep, everything else gets its default
function TrafficSettings:writeConfigTemplate(path, waypoints, values)
    local root = TrafficSettings.CONFIG_ROOT
    local xmlFile = TrafficFiles.createXML(path, "livingRoadsConfig", root)
    if xmlFile == nil then
        return
    end

    setXMLInt(xmlFile, root .. "#version", TrafficSettings.CONFIG_VERSION)
    setXMLString(xmlFile, root .. ".hinweis", "Server settings of FS25_LivingRoads, they take effect after a restart of the server. With automatik = true the number and size of the combinations follow the map.")
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.inConfig then
            local key = root .. "." .. definition.name
            local value = definition.default
            if values ~= nil and values[definition.name] ~= nil then
                value = values[definition.name]
            end
            if definition.kind == "bool" then
                setXMLBool(xmlFile, key, value)
            else
                setXMLInt(xmlFile, key, value)
            end
        end
    end
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        local isEnabled = waypoints.vehicleCategories[index]
        if values ~= nil and values.vehicles[index] ~= nil then
            isEnabled = values.vehicles[index]
        end
        setXMLBool(xmlFile, root .. ".vehicles." .. category.configKey, isEnabled)
    end

    saveXMLFile(xmlFile)
    delete(xmlFile)
    if values ~= nil then
        LivingRoads.logDebug("Server config cleaned up, dead entries dropped and the values kept: " .. path)
    else
        LivingRoads.logDebug("Server config template written: " .. path)
    end
end


-- returns the saved values or nil, they are applied after the server config
function TrafficSettings.readSavegame(savegameDirectory)
    if savegameDirectory == nil then
        return nil
    end

    local xmlFile = TrafficFiles.loadXML(savegameDirectory .. "/" .. TrafficSettings.SAVEGAME_FILENAME, "livingRoadsSavegame")
    if xmlFile == nil then
        return nil
    end

    local key = TrafficSettings.SAVEGAME_ROOT .. ".settings"
    local saved
    if getXMLBool(xmlFile, key .. "#active") ~= nil then
        saved = {}
        for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
            if definition.isSaved then
                if definition.kind == "bool" then
                    saved[definition.name] = getXMLBool(xmlFile, key .. "#" .. definition.name)
                else
                    saved[definition.name] = getXMLInt(xmlFile, key .. "#" .. definition.name)
                end
                if saved[definition.name] == nil then
                    saved[definition.name] = definition.missing
                end
            end
        end
    end

    delete(xmlFile)

    return saved
end


function TrafficSettings:applySaved(saved)
    for name, value in pairs(saved) do
        self:set(name, value)
    end
end


function TrafficSettings:saveToSavegame(savegameDirectory)
    local root = TrafficSettings.SAVEGAME_ROOT
    local xmlFile = TrafficFiles.createXML(savegameDirectory .. "/" .. TrafficSettings.SAVEGAME_FILENAME, "livingRoadsSavegame", root)
    if xmlFile == nil then
        return
    end

    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSaved then
            local key = root .. ".settings#" .. definition.name
            if definition.kind == "bool" then
                setXMLBool(xmlFile, key, self.values[definition.name])
            else
                setXMLInt(xmlFile, key, self.values[definition.name])
            end
        end
    end

    saveXMLFile(xmlFile)
    delete(xmlFile)
end


-- NachbarFelderSetting.xml keeps the game settings of a host for new savegames
function TrafficSettings:loadFallbackFile(directory)
    local xmlFile = TrafficFiles.loadXML(TrafficFiles.getReadPath(directory, TrafficSettings.FALLBACK_FILENAME), "livingRoadsFallback")
    if xmlFile == nil then
        return
    end

    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSaved and definition.name ~= "debugLog" then
            local key = TrafficSettings.FALLBACK_ROOT .. (definition.fallbackKey or ("." .. definition.name .. "#value"))
            local value
            if definition.kind == "bool" then
                value = getXMLBool(xmlFile, key)
            else
                value = getXMLInt(xmlFile, key)
            end
            if value == nil then
                value = definition.missing
            end
            self:set(definition.name, value)
        end
    end

    delete(xmlFile)
end


function TrafficSettings:saveFallbackFile(directory)
    local xmlFile = TrafficFiles.createXML(directory .. TrafficSettings.FALLBACK_FILENAME, "livingRoadsFallback", TrafficSettings.FALLBACK_ROOT)
    if xmlFile == nil then
        return
    end

    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSaved and definition.name ~= "debugLog" then
            local key = TrafficSettings.FALLBACK_ROOT .. (definition.fallbackKey or ("." .. definition.name .. "#value"))
            if definition.kind == "bool" then
                setXMLBool(xmlFile, key, self.values[definition.name])
            else
                setXMLInt(xmlFile, key, self.values[definition.name])
            end
        end
    end

    saveXMLFile(xmlFile)
    delete(xmlFile)
end
