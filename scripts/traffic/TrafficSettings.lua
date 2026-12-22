TrafficSettings = {}
local TrafficSettings_mt = Class(TrafficSettings)

TrafficSettings.SAVEGAME_FILENAME = "NachbarFelder.xml"
TrafficSettings.SAVEGAME_ROOT = "NachbarFelder"
TrafficSettings.CONFIG_FILENAME = "NachbarFelderServerConfig.xml"
TrafficSettings.CONFIG_ROOT = "nachbarFelder"
TrafficSettings.FALLBACK_FILENAME = "NachbarFelderSetting.xml"
TrafficSettings.FALLBACK_ROOT = "NachbarFelderSetting"

-- isSaved: savegame and NachbarFelderSetting.xml, isSynced: sent to the clients and editable
-- in game, inConfig: read from the server config, missing: the value where a file from an older
-- version does not have the entry yet
TrafficSettings.DEFINITIONS = {
    {name = "active", kind = "bool", default = true, isSaved = true, isSynced = true, fallbackKey = ".mod#active"},
    -- older files hold values somebody chose by hand, these stay in use
    {name = "automatik", kind = "bool", default = true, missing = false, isSaved = true, isSynced = true, inConfig = true},
    {name = "trafficLimit", kind = "int", default = 4, min = 0, max = 12, isSaved = true, isSynced = true, inConfig = true},
    {name = "trafficTrailerSize", kind = "int", default = 2, min = 0, max = 3, isSaved = true, isSynced = true, inConfig = true},
    {name = "engeMap", kind = "bool", default = true, isSaved = true, isSynced = true, inConfig = true},
    {name = "parkenAktiv", kind = "bool", default = true, isSaved = true, isSynced = true, inConfig = true},
    {name = "debugLog", kind = "bool", default = false, isSaved = true, isSynced = true},

    {name = "farmId", kind = "int", default = 0, min = 0, max = 16, inConfig = true},
    {name = "firstSpawnDelaySecs", kind = "int", default = 180, min = 0, max = 3600, inConfig = true},
    {name = "patrolHopsMin", kind = "int", default = 10, min = 1, max = 99, inConfig = true},
    {name = "patrolHopsMax", kind = "int", default = 20, min = 1, max = 99, inConfig = true},
    {name = "logLevel", kind = "int", default = 1, min = 1, max = 2, inConfig = true},
    {name = "spawnPerTick", kind = "int", default = 1, min = 1, max = 3, inConfig = true},
    {name = "spawnIntervalMinMinutes", kind = "int", default = 2, min = 0, max = 60, inConfig = true},
    {name = "spawnIntervalMaxMinutes", kind = "int", default = 5, min = 1, max = 120, inConfig = true},
    {name = "parkTimeFactor", kind = "float", default = 1.0, min = 0.2, max = 10, inConfig = true},
    {name = "poolSize", kind = "int", default = 6, min = 0, max = 12, inConfig = true},
    {name = "aufraeumenMinTage", kind = "int", default = 7, min = 0, max = 365, inConfig = true},
    {name = "dayRhythm", kind = "bool", default = true, inConfig = true},
    {name = "trailerChance", kind = "int", default = 40, min = 0, max = 100, inConfig = true},
}

-- share of the traffic limit by hour of day: {from hour, factor}
TrafficSettings.DAY_RHYTHM = {
    {0, 0}, {5, 0.5}, {7, 1.0}, {11, 0.6}, {13, 1.0}, {18, 0.5}, {22, 0},
}


function TrafficSettings.new()
    local self = setmetatable({}, TrafficSettings_mt)

    self.definitions = {}
    self.values = {}
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        self.definitions[definition.name] = definition
        self.values[definition.name] = definition.default
    end
    -- what suits the map, see TrafficMapAdvice, nil until it is known
    self.mapValues = nil
    -- logLevel 2 in the server config keeps the debug log on
    self.isDebugForced = false

    return self
end


-- the value in use: with "automatic" on the one for the map, the own one stays stored
function TrafficSettings:get(name)
    if self:getIsFromConfig(name) then
        return true
    end
    if self:getIsFromMap(name) then
        return self.mapValues[name]
    end

    return self.values[name]
end


function TrafficSettings:getIsFromMap(name)
    return self.values.automatik and self.mapValues ~= nil and self.mapValues[name] ~= nil
end


-- only the debug log can be given by the server config, nobody changes it in game then
function TrafficSettings:getIsFromConfig(name)
    return name == "debugLog" and self.isDebugForced
end


-- returns the stored value, nil if the name is unknown or the value does not fit
function TrafficSettings:set(name, value)
    local definition = self.definitions[name]
    if definition == nil then
        return nil
    end

    value = TrafficSettings.normalize(definition, value)
    if value ~= nil then
        self.values[name] = value
    end

    return value
end


function TrafficSettings.normalize(definition, value)
    if value == nil then
        return nil
    end

    if definition.kind == "bool" then
        return TrafficFiles.parseBool(value)
    end

    value = tonumber(value)
    if value == nil then
        return nil
    end
    if definition.kind == "float" then
        -- a factor out of range is ignored instead of clamped
        if value < definition.min or value > definition.max then
            return nil
        end
        return value
    end

    return math.max(definition.min, math.min(definition.max, math.floor(value + 0.5)))
end


function TrafficSettings:getEffectiveTrafficLimit(hour)
    local limit = self:get("trafficLimit")
    if not self.values.dayRhythm or hour == nil then
        return limit
    end

    local factor = 1
    for _, entry in ipairs(TrafficSettings.DAY_RHYTHM) do
        if hour >= entry[1] then
            factor = entry[2]
        end
    end

    return math.floor(limit * factor + 0.5)
end


function TrafficSettings:writeStream(streamId)
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSynced then
            if definition.kind == "bool" then
                streamWriteBool(streamId, self.values[definition.name])
            else
                streamWriteUInt8(streamId, self.values[definition.name])
            end
        end
    end

    local mapValues = self.mapValues
    if streamWriteBool(streamId, mapValues ~= nil) then
        streamWriteUInt8(streamId, mapValues.trafficLimit)
        streamWriteUInt8(streamId, mapValues.trafficTrailerSize)
        streamWriteBool(streamId, mapValues.engeMap)
    end
    streamWriteBool(streamId, self.isDebugForced)
end


function TrafficSettings:readStream(streamId)
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSynced then
            if definition.kind == "bool" then
                self.values[definition.name] = streamReadBool(streamId)
            else
                self.values[definition.name] = streamReadUInt8(streamId)
            end
        end
    end

    self.mapValues = nil
    if streamReadBool(streamId) then
        self.mapValues = {
            trafficLimit = streamReadUInt8(streamId),
            trafficTrailerSize = streamReadUInt8(streamId),
            engeMap = streamReadBool(streamId),
        }
    end
    self.isDebugForced = streamReadBool(streamId)
end


function TrafficSettings:getText(onlySynced)
    local lines = {}
    for _, definition in ipairs(TrafficSettings.DEFINITIONS) do
        if definition.isSynced or not onlySynced then
            local source = ""
            if self:getIsFromMap(definition.name) then
                source = " (for this map)"
            elseif self:getIsFromConfig(definition.name) then
                source = " (logLevel 2 in the server config)"
            end
            table.insert(lines, string.format("%s = %s%s", definition.name, tostring(self:get(definition.name)), source))
        end
    end

    return table.concat(lines, "\n")
end
