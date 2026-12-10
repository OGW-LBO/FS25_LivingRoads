-- What the rows and the buttons of the waypoint page do. Waypoints and vehicle classes take the
-- same way as the keys and lrSettings: the server applies a change and syncs everybody, a client
-- sends it as event. The page shows the new state once the sync is there.

-- returns what the server returned, nil on a client
local function sendEdit(traffic, operation, a, b, c)
    if traffic.isServer then
        return traffic:applyWaypointEdit(operation, a, b, c)
    end

    g_client:getServerConnection():sendEvent(LivingRoadsWaypointEvent.new(operation, a, b, c))
    TrafficData.notify("NF_msg_anServer")

    return nil
end


-- a locked row can still be clicked by a mod or a stale state, the server checks again anyway
local function getAdminTraffic()
    local traffic = TrafficData.instance
    if traffic == nil or not traffic:getIsLocalAdmin() then
        return nil
    end

    return traffic
end


function TrafficWaypointPage:onWaypointChanged(state)
    self.selectedIndex = state
    self:refresh()
end


function TrafficWaypointPage:onCategoryChanged(state)
    local traffic = getAdminTraffic()
    local category = TrafficWaypointPage.CATEGORIES[state]
    if traffic == nil or category == nil or traffic.waypoints.waypoints[self.selectedIndex] == nil then
        self:refresh()
        return
    end

    sendEdit(traffic, LivingRoadsWaypointEvent.OP_SET_CATEGORY, self.selectedIndex, category)
end


-- a choice of each player on their own machine, nothing goes to the server
function TrafficWaypointPage:onMapChanged()
    local traffic = TrafficData.instance
    if traffic == nil or traffic.mapIcons == nil then
        return
    end

    traffic.mapIcons:setVisible(self.mapOption:getIsChecked(), traffic.waypoints)
end


function TrafficWaypointPage:onVehicleClassChanged(_, option)
    local index = nil
    for i = 1, #TrafficWaypoints.VEHICLE_CATEGORIES do
        if self["vehicleOption" .. i] == option then
            index = i
        end
    end
    local traffic = getAdminTraffic()
    if traffic == nil or index == nil then
        self:refresh()
        return
    end

    sendEdit(traffic, LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY, index, option:getIsChecked() and 1 or 0)
end


-- on foot only, the vehicle of the player stays where it is
function TrafficWaypointPage:onClickTeleport()
    local traffic = getAdminTraffic()
    local waypoint = traffic ~= nil and traffic.waypoints.waypoints[self.selectedIndex] or nil
    if waypoint == nil or g_localPlayer == nil then
        return
    end
    if g_localPlayer:getCurrentVehicle() ~= nil then
        TrafficData.notify("NF_msg_wpTeleportVehicle")
        return
    end

    local y = getTerrainHeightAtWorldPos(g_terrainNode, waypoint.x, 0, waypoint.z)
    g_gui:changeScreen(nil)
    g_localPlayer:teleportTo(waypoint.x, y + 0.2, waypoint.z)
end


function TrafficWaypointPage:onClickDelete()
    local traffic = getAdminTraffic()
    if traffic == nil or traffic.waypoints.waypoints[self.selectedIndex] == nil then
        return
    end

    self.deleteIndex = self.selectedIndex
    YesNoDialog.show(self.onDeleteAnswered, self, TrafficData.getText("NF_wpDelete_question", self.deleteIndex))
end


function TrafficWaypointPage:onDeleteAnswered(isYes)
    local traffic = getAdminTraffic()
    local index = self.deleteIndex
    self.deleteIndex = nil
    if not isYes or traffic == nil or traffic.waypoints.waypoints[index] == nil then
        return
    end

    local numLeft = sendEdit(traffic, LivingRoadsWaypointEvent.OP_DELETE, index)
    if numLeft ~= nil then
        TrafficData.notify("NF_msg_wpEntfernt", index, numLeft)
    end
end


-- a new point lands where the player stands; on the server it is selected right away
function TrafficWaypointPage:onClickAdd(category)
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    TrafficInput.addWaypointAtPlayer(traffic, category)
    if traffic.isServer then
        self.selectedIndex = #traffic.waypoints.waypoints
        self:refresh()
    end
end
