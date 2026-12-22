-- Couples a neighbour implement on the clients. The server loads tractor and implement one after
-- the other and couples them at once; the attach event of the game can reach a client before
-- the implement exists there and is then lost. This one waits on the client until both vehicles
-- are there. Players who join later get the coupling from the tractor itself.
LivingRoadsAttachEvent = {}
local LivingRoadsAttachEvent_mt = Class(LivingRoadsAttachEvent, Event)

InitEventClass(LivingRoadsAttachEvent, "LivingRoadsAttachEvent")

LivingRoadsAttachEvent.WAIT_TIME = 30000
LivingRoadsAttachEvent.pending = {}
-- the coupling being worked on; still set in the next frame it was broken off by an error
LivingRoadsAttachEvent.current = nil


function LivingRoadsAttachEvent.reset()
    LivingRoadsAttachEvent.pending = {}
    LivingRoadsAttachEvent.current = nil
end


function LivingRoadsAttachEvent.emptyNew()
    return Event.new(LivingRoadsAttachEvent_mt)
end


function LivingRoadsAttachEvent.new(tractor, implement, inputIndex, jointIndex)
    local self = LivingRoadsAttachEvent.emptyNew()

    self.tractor = tractor
    self.implement = implement
    self.inputIndex = inputIndex
    self.jointIndex = jointIndex

    return self
end


function LivingRoadsAttachEvent:readStream(streamId, connection)
    self.tractorId = NetworkUtil.readNodeObjectId(streamId)
    self.implementId = NetworkUtil.readNodeObjectId(streamId)
    self.inputIndex = streamReadUInt8(streamId)
    self.jointIndex = streamReadUInt8(streamId)

    self:run(connection)
end


function LivingRoadsAttachEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.tractor)
    NetworkUtil.writeNodeObject(streamId, self.implement)
    streamWriteUInt8(streamId, self.inputIndex)
    streamWriteUInt8(streamId, self.jointIndex)
end


function LivingRoadsAttachEvent:run(connection)
    if not connection:getIsServer() then
        return
    end

    table.insert(LivingRoadsAttachEvent.pending, {
        tractorId = self.tractorId,
        implementId = self.implementId,
        inputIndex = self.inputIndex,
        jointIndex = self.jointIndex,
        time = g_time
    })
end


-- server side: couple without the event of the game and tell the clients
function LivingRoadsAttachEvent.attach(tractor, implement, inputIndex, jointIndex)
    tractor:attachImplement(implement, inputIndex, jointIndex, true)
    TrafficCoupling.add(tractor, implement)
    if g_server ~= nil then
        g_server:broadcastEvent(LivingRoadsAttachEvent.new(tractor, implement, inputIndex, jointIndex))
    end
end


local function getSyncedVehicle(id)
    local vehicle = NetworkUtil.getObject(id)
    if vehicle == nil or vehicle.isDeleted or vehicle.getIsSynchronized == nil or not vehicle:getIsSynchronized() then
        return nil
    end

    return vehicle
end


-- client side, called every frame
function LivingRoadsAttachEvent.update()
    local pending = LivingRoadsAttachEvent.pending
    if LivingRoadsAttachEvent.current ~= nil then
        table.removeElement(pending, LivingRoadsAttachEvent.current)
        LivingRoadsAttachEvent.current = nil
        print("[LivingRoads] A neighbour implement stays uncoupled here because of the error above")
    end

    for i = #pending, 1, -1 do
        local entry = pending[i]
        LivingRoadsAttachEvent.current = entry
        local tractor = getSyncedVehicle(entry.tractorId)
        local implement = getSyncedVehicle(entry.implementId)

        if tractor ~= nil and implement ~= nil then
            table.remove(pending, i)
            if implement.getAttacherVehicle == nil or implement:getAttacherVehicle() == nil then
                tractor:attachImplement(implement, entry.inputIndex, entry.jointIndex, true)
                TrafficCoupling.add(tractor, implement)
            end
        elseif g_time - entry.time > LivingRoadsAttachEvent.WAIT_TIME then
            table.remove(pending, i)
            LivingRoads.logDebug("A neighbour implement could not be coupled, the vehicles did not arrive in time")
        end
        LivingRoadsAttachEvent.current = nil
    end
end
