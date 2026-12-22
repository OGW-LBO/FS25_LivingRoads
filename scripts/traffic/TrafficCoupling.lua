-- Mods for coupling by hand leave hoses, power take off, wheel chocks and handbrake to the player.
-- Nobody does that for a neighbour, its implement would be dragged along with locked wheels. So
-- this finishes the coupling of a neighbour combination, on the server and on every client.
-- Without such a mod there is nothing to do.
TrafficCoupling = {}

-- an implement that is not coupled by then is left alone
TrafficCoupling.WAIT_TIME = 30000
-- the mods notice the connected air hose a few ticks later and brake until then
TrafficCoupling.BRAKE_DELAY = 500

TrafficCoupling.pending = {}


function TrafficCoupling.reset()
    TrafficCoupling.pending = {}
end


local function getIsLeftOpen(tractor, implement)
    return tractor.setConnectionHoseAttachState ~= nil or tractor.setPTOAttachState ~= nil
        or implement.setWheelChockState ~= nil or implement.setHandbrakeState ~= nil
        or implement.spec_manualAttachConnectionHoses ~= nil or implement.spec_manualAttachPowerTakeOff ~= nil
end


-- right after the coupling, the server still pulls the implement to the hitch for a moment
function TrafficCoupling.add(tractor, implement)
    if getIsLeftOpen(tractor, implement) then
        table.insert(TrafficCoupling.pending, {tractor = tractor, implement = implement, endTime = g_time + TrafficCoupling.WAIT_TIME})
    end
end


local function connectHoses(tractor, implement, inputIndex, jointIndex)
    if implement.connectHosesToAttacherVehicle == nil then
        return
    end

    if tractor.setConnectionHoseAttachState ~= nil then
        tractor:setConnectionHoseAttachState(implement, jointIndex, inputIndex, true)
    elseif implement.spec_manualAttachConnectionHoses ~= nil then
        implement:connectHosesToAttacherVehicle(tractor, inputIndex, jointIndex)
        implement:connectCustomHosesToAttacherVehicle(tractor, inputIndex, jointIndex)
    end
end


local function connectPowerTakeOff(tractor, implement, inputIndex, jointIndex)
    if tractor.attachPowerTakeOff == nil then
        return
    end

    if tractor.setPTOAttachState ~= nil then
        tractor:setPTOAttachState(implement, jointIndex, inputIndex, true)
    elseif implement.spec_manualAttachPowerTakeOff ~= nil and not implement:isPtoAttached() then
        tractor:attachPowerTakeOff(implement, inputIndex, jointIndex)
        PowerTakeOffs.onPostAttachImplement(tractor, implement, inputIndex, jointIndex)
    end
end


-- The spring brake closes by itself on the server while the air is missing and tells the clients,
-- so its release has to follow the same way. Each side takes away the wheel chocks on its own.
local function releaseBrakes(implement)
    if implement.setHandbrakeState ~= nil then
        implement:setHandbrakeState(false, g_server == nil)
    end
    if implement.setWheelChockState ~= nil then
        implement:setWheelChockState(false, true)
    end
end


-- the implement only hears of the brake when the pedal of the tractor moves
local function followPedal(tractor, implement)
    if implement.brake ~= nil and implement:getAttacherVehicle() == tractor then
        local wheels = tractor.spec_wheels
        implement:brake(wheels ~= nil and wheels.brakePedal or 0)
    end
end


-- An entry leaves the list before the work on it starts, an error in the other mod comes only once.
function TrafficCoupling.update()
    local pending = TrafficCoupling.pending
    for i = #pending, 1, -1 do
        local entry = pending[i]
        local tractor, implement = entry.tractor, entry.implement

        if tractor.isDeleted or implement.isDeleted then
            table.remove(pending, i)
        elseif entry.brakeTime ~= nil then
            if g_time >= entry.brakeTime then
                table.remove(pending, i)
                followPedal(tractor, implement)
            end
        else
            local attached = tractor:getImplementByObject(implement)
            if attached ~= nil and not attached.attachingIsInProgress then
                table.remove(pending, i)
                connectHoses(tractor, implement, attached.inputJointDescIndex, attached.jointDescIndex)
                connectPowerTakeOff(tractor, implement, attached.inputJointDescIndex, attached.jointDescIndex)
                releaseBrakes(implement)
                LivingRoads.logDebug("Hoses, shaft and brakes of %s done for the neighbour", implement:getName())
                if g_server ~= nil then
                    entry.brakeTime = g_time + TrafficCoupling.BRAKE_DELAY
                    table.insert(pending, entry)
                end
            elseif g_time >= entry.endTime then
                table.remove(pending, i)
            end
        end
    end
end
