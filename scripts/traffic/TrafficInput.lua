-- The four keys of the old builds. They are registered with the global player actions, the
-- game repeats that when the player enters a vehicle, so they work on foot and at the wheel.
TrafficInput = {}

TrafficInput.ACTIONS = {
    {name = "NF_ADD_WAYPOINT", callback = "onAddWaypoint"},
    {name = "NF_REMOVE_WAYPOINT", callback = "onRemoveWaypoint"},
    {name = "NF_MANAGE_WAYPOINTS", callback = "onManageWaypoints"},
    {name = "NF_DELETE_HELPER", callback = "onStopAll"},
}

TrafficInput.eventIds = {}


function TrafficInput.registerActionEvents()
    if g_inputBinding == nil or InputAction == nil then
        return
    end

    for _, action in ipairs(TrafficInput.ACTIONS) do
        -- a second registration of the same action would fire twice on one key press
        local oldId = TrafficInput.eventIds[action.name]
        if oldId ~= nil then
            g_inputBinding:removeActionEvent(oldId)
            TrafficInput.eventIds[action.name] = nil
        end

        local inputAction = InputAction[action.name]
        if inputAction ~= nil then
            local isValid, eventId = g_inputBinding:registerActionEvent(inputAction, TrafficInput, TrafficInput[action.callback], false, true, false, true)
            if isValid and eventId ~= nil then
                g_inputBinding:setActionEventTextVisibility(eventId, false)
                TrafficInput.eventIds[action.name] = eventId
            end
        end
    end
end


function TrafficInput.removeActionEvents()
    if g_inputBinding == nil then
        return
    end

    for name, eventId in pairs(TrafficInput.eventIds) do
        g_inputBinding:removeActionEvent(eventId)
        TrafficInput.eventIds[name] = nil
    end
end


function TrafficInput:onAddWaypoint()
    if TrafficData.instance ~= nil then
        TrafficInput.addWaypointAtPlayer(TrafficData.instance, TrafficWaypoints.CATEGORY_NORMAL)
    end
end


function TrafficInput:onRemoveWaypoint()
    if TrafficData.instance ~= nil then
        TrafficInput.removeLastWaypoint(TrafficData.instance)
    end
end


-- opens ESC > Settings > Living Roads; without it the points are shown one after the other
function TrafficInput:onManageWaypoints()
    if TrafficSettingsPage.instance ~= nil then
        TrafficSettingsPage.open()
    elseif TrafficData.instance ~= nil then
        TrafficInput.showNextWaypoint(TrafficData.instance)
    end
end


function TrafficInput:onStopAll()
    if TrafficData.instance ~= nil then
        TrafficInput.stopAll(TrafficData.instance)
    end
end


-- in a vehicle its position and heading, on foot the player position and the view direction
function TrafficInput.getPlayerPlace()
    local player = g_localPlayer
    if player == nil then
        return nil
    end

    local vehicle = player:getCurrentVehicle()
    if vehicle ~= nil and vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        local dirX, _, dirZ = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
        return x, z, math.atan2(dirX, dirZ), "NF_richtung_fahrzeug"
    end

    local x, z = player:getMapPositionAndLookYaw()
    if x == nil or z == nil then
        return nil
    end
    local dirX, _, dirZ = localDirectionToWorld(getCamera(), 0, 0, -1)

    return x, z, math.atan2(dirX, dirZ), "NF_richtung_blick"
end


function TrafficInput.addWaypointAtPlayer(traffic, category)
    if not traffic:getIsLocalAdmin() then
        return
    end

    local x, z, ry, direction = TrafficInput.getPlayerPlace()
    if x == nil then
        TrafficData.notify("NF_msg_nichtGesetzt")
        return
    end

    local nearestIndex, nearestDistance = traffic.waypoints:getNearest(x, z)
    if nearestDistance ~= nil and nearestDistance < TrafficWaypoints.MIN_DISTANCE then
        TrafficData.notify("NF_msg_zuNah", nearestIndex, nearestDistance)
        return
    end

    local operation = LivingRoadsWaypointEvent.OP_ADD
    if category == TrafficWaypoints.CATEGORY_SPAWN then
        operation = LivingRoadsWaypointEvent.OP_ADD_SPAWN
    end
    if not traffic.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsWaypointEvent.new(operation, x, z, ry))
        TrafficData.notify("NF_msg_anServer")
        return
    end

    local index = traffic:applyWaypointEdit(operation, x, z, ry)
    if index ~= nil then
        local waypoint = traffic.waypoints.waypoints[index]
        TrafficData.notify("NF_msg_wpGesetzt", index, waypoint.x, waypoint.z, TrafficData.getText(direction))
    end
end


function TrafficInput.removeLastWaypoint(traffic)
    if not traffic:getIsLocalAdmin() then
        return
    end

    local numWaypoints = #traffic.waypoints.waypoints
    if numWaypoints == 0 then
        TrafficData.notify("NF_msg_keineWegpunkte")
        return
    end

    if not traffic.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsWaypointEvent.new(LivingRoadsWaypointEvent.OP_REMOVE_LAST))
        TrafficData.notify("NF_msg_anServer")
        return
    end

    if traffic:applyWaypointEdit(LivingRoadsWaypointEvent.OP_REMOVE_LAST) ~= nil then
        TrafficData.notify("NF_msg_wpEntfernt", numWaypoints, numWaypoints - 1)
    end
end


function TrafficInput.showNextWaypoint(traffic)
    local numWaypoints = #traffic.waypoints.waypoints
    if numWaypoints == 0 then
        TrafficData.notify("NF_msg_keineWegpunkte")
        return
    end

    traffic.viewIndex = traffic.viewIndex % numWaypoints + 1
    local waypoint = traffic.waypoints.waypoints[traffic.viewIndex]
    local categoryText = TrafficData.getText(TrafficWaypoints.CATEGORY_TEXTS[waypoint.category])
    TrafficData.notify("NF_msg_wpAnzeige", traffic.viewIndex, numWaypoints, waypoint.x, waypoint.z, categoryText)
end


-- removes the neighbour combinations and ends every drive of the mod
function TrafficInput.stopAll(traffic)
    if not traffic:getIsLocalAdmin() then
        return
    end

    if not traffic.isServer then
        g_client:getServerConnection():sendEvent(LivingRoadsDriveEvent.new(nil, LivingRoadsDriveEvent.ACTION_REMOVE_TRAFFIC))
        TrafficData.notify("NF_msg_anServer")
        return
    end

    local numRigs, numDrives = traffic:removeAllTraffic()
    TrafficData.notify("NF_msg_verkehrEntfernt", numRigs, numDrives)
end


local function registerGlobalPlayerActionEvents(component, superFunc, ...)
    local result = superFunc(component, ...)

    if g_client ~= nil and component.player ~= nil and component.player.isOwner then
        TrafficInput.registerActionEvents()
    end

    return result
end


function TrafficInput.installHook()
    if TrafficInput.isHooked then
        return
    end

    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.overwrittenFunction(PlayerInputComponent.registerGlobalPlayerActionEvents, registerGlobalPlayerActionEvents)
    TrafficInput.isHooked = true
end
