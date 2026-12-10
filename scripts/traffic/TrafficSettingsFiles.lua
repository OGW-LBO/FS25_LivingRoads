-- Where the settings are kept: server config, savegame and the fallback file of a host


-- a missing config is written as template and read on the next start
function TrafficSettings:loadServerConfig(directory, waypoints)
    local root = TrafficSettings.CONFIG_ROOT
    local path = TrafficFiles.getReadPath(directory, TrafficSettings.CONFIG_FILENAME)
    local xmlFile = TrafficFiles.loadXML(path, "livingRoadsConfig")
    if xmlFile == nil then
        self:writeConfigTemplate(directory .. TrafficSettings.CONFIG_FILENAME, waypoints)
        return
    end

    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.inConfig then
            local key = root .. "." .. definition.name
            local value
            if definition.kind == "bool" then
                value = getXMLBool(xmlFile, key)
            elseif definition.kind == "string" then
                value = getXMLString(xmlFile, key)
            elseif definition.kind == "float" then
                value = getXMLFloat(xmlFile, key)
            else
                value = getXMLInt(xmlFile, key)
            end
            self:set(definition.name, value)
        end
    end

    local values = self.values
    values.patrolHopsMax = math.max(values.patrolHopsMax, values.patrolHopsMin)
    values.spawnIntervalMaxMinutes = math.max(values.spawnIntervalMaxMinutes, values.spawnIntervalMinMinutes)
    if values.logLevel >= 2 then
        values.debugLog = true
    end

    -- categories set in game are kept in the waypoint file and win over the config
    if not waypoints.categoriesFromFile then
        for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
            local isEnabled = getXMLBool(xmlFile, root .. ".vehicles." .. category.configKey)
            if isEnabled ~= nil then
                waypoints.vehicleCategories[index] = isEnabled
            end
        end
    end

    delete(xmlFile)
    print("[LivingRoads] Server config loaded: " .. path)
end


function TrafficSettings:writeConfigTemplate(path, waypoints)
    local root = TrafficSettings.CONFIG_ROOT
    local xmlFile = TrafficFiles.createXML(path, "livingRoadsConfig", root)
    if xmlFile == nil then
        return
    end

    setXMLString(xmlFile, root .. ".hinweis", "Serverseitige Einstellungen fuer FS25_LivingRoads - wirken nach einem Server-Neustart")
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.inConfig then
            local key = root .. "." .. definition.name
            local value = definition.default
            if definition.kind == "bool" then
                setXMLBool(xmlFile, key, value)
            elseif definition.kind == "string" then
                setXMLString(xmlFile, key, value)
            elseif definition.kind == "float" then
                setXMLFloat(xmlFile, key, value)
            else
                setXMLInt(xmlFile, key, value)
            end
        end
    end
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        setXMLBool(xmlFile, root .. ".vehicles." .. category.configKey, waypoints.vehicleCategories[index])
    end

    saveXMLFile(xmlFile)
    delete(xmlFile)
    print("[LivingRoads] Server config template written: " .. path)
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
            end
        end
    end

    delete(xmlFile)

    return saved
end


function TrafficSettings:applySaved(saved)
    local isDebugForced = self.values.logLevel >= 2
    for name, value in pairs(saved) do
        self:set(name, value)
    end
    -- logLevel 2 in the server config keeps the debug log on
    if isDebugForced then
        self.values.debugLog = true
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
            if definition.kind == "bool" then
                self:set(definition.name, getXMLBool(xmlFile, key))
            else
                self:set(definition.name, getXMLInt(xmlFile, key))
            end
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
