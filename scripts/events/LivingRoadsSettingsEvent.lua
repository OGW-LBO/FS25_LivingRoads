LivingRoadsSettingsEvent = {}
local LivingRoadsSettingsEvent_mt = Class(LivingRoadsSettingsEvent, Event)

InitEventClass(LivingRoadsSettingsEvent, "LivingRoadsSettingsEvent")


function LivingRoadsSettingsEvent.emptyNew()
    return Event.new(LivingRoadsSettingsEvent_mt)
end


-- a client sends one changed value to the server
function LivingRoadsSettingsEvent.new(name, value)
    local self = LivingRoadsSettingsEvent.emptyNew()

    self.name = name
    self.value = tostring(value)

    return self
end


-- the server sends all synced values to the clients
function LivingRoadsSettingsEvent.newSync(settings, farmId)
    local self = LivingRoadsSettingsEvent.emptyNew()
    self.settings = settings
    self.farmId = farmId

    return self
end


function LivingRoadsSettingsEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.settings = TrafficSettings.new()
        self.settings:readStream(streamId)
        if streamReadBool(streamId) then
            self.farmId = streamReadUInt8(streamId)
        end
    else
        self.name = streamReadString(streamId)
        self.value = streamReadString(streamId)
    end

    self:run(connection)
end


function LivingRoadsSettingsEvent:writeStream(streamId, connection)
    if connection:getIsServer() then
        streamWriteString(streamId, self.name)
        streamWriteString(streamId, self.value)
    else
        self.settings:writeStream(streamId)
        if streamWriteBool(streamId, self.farmId ~= nil) then
            streamWriteUInt8(streamId, self.farmId)
        end
    end
end


function LivingRoadsSettingsEvent:run(connection)
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    if connection:getIsServer() then
        traffic:onSettingsSynced(self.settings, self.farmId)
        return
    end

    if not LivingRoads.getIsAdminConnection(connection) then
        LivingRoads.logDebug("Setting change refused, admin rights required")
        return
    end

    traffic:applySettingEdit(self.name, self.value)
end
