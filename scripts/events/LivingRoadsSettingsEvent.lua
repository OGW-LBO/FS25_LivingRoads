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
function LivingRoadsSettingsEvent.newSync(settings)
    local self = LivingRoadsSettingsEvent.emptyNew()
    self.settings = settings

    return self
end


function LivingRoadsSettingsEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.settings = TrafficSettings.new()
        self.settings:readStream(streamId)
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
    end
end


function LivingRoadsSettingsEvent:run(connection)
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    if connection:getIsServer() then
        traffic:onSettingsSynced(self.settings)
        return
    end

    if not LivingRoads.getIsAdminConnection(connection) then
        print("[LivingRoads] Setting change refused, admin rights required")
        return
    end

    traffic:applySettingEdit(self.name, self.value)
end
