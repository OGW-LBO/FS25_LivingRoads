LivingRoadsWaypointEvent = {}
local LivingRoadsWaypointEvent_mt = Class(LivingRoadsWaypointEvent, Event)

InitEventClass(LivingRoadsWaypointEvent, "LivingRoadsWaypointEvent")

-- the numbers go over the network, they stay as they are
LivingRoadsWaypointEvent.OP_ADD = 1
LivingRoadsWaypointEvent.OP_REMOVE_LAST = 2
LivingRoadsWaypointEvent.OP_DELETE = 3
LivingRoadsWaypointEvent.OP_SET_CATEGORY = 4
LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY = 5
LivingRoadsWaypointEvent.OP_ADD_SPAWN = 6
-- a joining client asks for the state, the server answers with a sync of waypoints and settings
LivingRoadsWaypointEvent.OP_REQUEST = 7
LivingRoadsWaypointEvent.OP_SYNC = 8


function LivingRoadsWaypointEvent.emptyNew()
    return Event.new(LivingRoadsWaypointEvent_mt)
end


function LivingRoadsWaypointEvent.new(operation, a, b, c)
    local self = LivingRoadsWaypointEvent.emptyNew()

    self.operation = operation
    self.a = a or 0
    self.b = b or 0
    self.c = c or 0

    return self
end


function LivingRoadsWaypointEvent.newSync(waypoints)
    local self = LivingRoadsWaypointEvent.new(LivingRoadsWaypointEvent.OP_SYNC)
    self.waypoints = waypoints

    return self
end


function LivingRoadsWaypointEvent:readStream(streamId, connection)
    self.operation = streamReadUInt8(streamId)

    if self.operation == LivingRoadsWaypointEvent.OP_SYNC then
        self.waypoints = TrafficWaypoints.new()
        self.waypoints:readStream(streamId)
    elseif self.operation ~= LivingRoadsWaypointEvent.OP_REQUEST then
        self.a = streamReadFloat32(streamId)
        self.b = streamReadFloat32(streamId)
        self.c = streamReadFloat32(streamId)
    end

    self:run(connection)
end


function LivingRoadsWaypointEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.operation)

    if self.operation == LivingRoadsWaypointEvent.OP_SYNC then
        self.waypoints:writeStream(streamId)
    elseif self.operation ~= LivingRoadsWaypointEvent.OP_REQUEST then
        streamWriteFloat32(streamId, self.a)
        streamWriteFloat32(streamId, self.b)
        streamWriteFloat32(streamId, self.c)
    end
end


function LivingRoadsWaypointEvent:run(connection)
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    if connection:getIsServer() then
        if self.operation == LivingRoadsWaypointEvent.OP_SYNC then
            traffic:onWaypointsSynced(self.waypoints)
        end
        return
    end

    if self.operation == LivingRoadsWaypointEvent.OP_REQUEST then
        traffic:sendStateTo(connection)
        return
    end

    if not LivingRoads.getIsAdminConnection(connection) then
        LivingRoads.logDebug("Waypoint change refused, admin rights required")
        return
    end

    traffic:applyWaypointEdit(self.operation, self.a, self.b, self.c)
end
