LivingRoadsDriveEvent = {}
local LivingRoadsDriveEvent_mt = Class(LivingRoadsDriveEvent, Event)

InitEventClass(LivingRoadsDriveEvent, "LivingRoadsDriveEvent")

LivingRoadsDriveEvent.ACTION_START = 0
LivingRoadsDriveEvent.ACTION_STOP = 1
LivingRoadsDriveEvent.ACTION_REMOVE_TRAFFIC = 2
LivingRoadsDriveEvent.SEND_NUM_BITS = 2


function LivingRoadsDriveEvent.emptyNew()
    return Event.new(LivingRoadsDriveEvent_mt)
end


function LivingRoadsDriveEvent.new(vehicle, action, x, z, ignoreProfile)
    local self = LivingRoadsDriveEvent.emptyNew()

    self.vehicle = vehicle
    self.action = action
    self.x = x or 0
    self.z = z or 0
    self.ignoreProfile = ignoreProfile == true

    return self
end


function LivingRoadsDriveEvent:readStream(streamId, connection)
    if streamReadBool(streamId) then
        self.vehicle = NetworkUtil.readNodeObject(streamId)
    end
    self.action = streamReadUIntN(streamId, LivingRoadsDriveEvent.SEND_NUM_BITS)
    self.x = streamReadFloat32(streamId)
    self.z = streamReadFloat32(streamId)
    self.ignoreProfile = streamReadBool(streamId)

    self:run(connection)
end


function LivingRoadsDriveEvent:writeStream(streamId, connection)
    if streamWriteBool(streamId, self.vehicle ~= nil) then
        NetworkUtil.writeNodeObject(streamId, self.vehicle)
    end
    streamWriteUIntN(streamId, self.action, LivingRoadsDriveEvent.SEND_NUM_BITS)
    streamWriteFloat32(streamId, self.x)
    streamWriteFloat32(streamId, self.z)
    streamWriteBool(streamId, self.ignoreProfile)
end


function LivingRoadsDriveEvent:run(connection)
    if connection:getIsServer() then
        return
    end

    local text
    if self.action == LivingRoadsDriveEvent.ACTION_REMOVE_TRAFFIC then
        text = LivingRoads:removeTraffic(connection)
    elseif self.action == LivingRoadsDriveEvent.ACTION_START then
        if self.vehicle == nil then
            return
        end
        text = LivingRoads:startDrive(self.vehicle, self.x, self.z, self.ignoreProfile, connection)
    else
        text = LivingRoads:stopDrive(self.vehicle, connection)
    end

    print("[LivingRoads] " .. tostring(text))
end
