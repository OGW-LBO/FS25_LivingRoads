-- What the rows and the buttons of the sub tab do. Every change takes the same way as the keys
-- and lrSettings: the server applies it and syncs everybody, a client sends it as event. The page
-- shows the new state once the sync is there.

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


function TrafficSettingsPage:onSettingChanged(entry)
    local traffic = getAdminTraffic()
    if traffic == nil then
        self:refresh()
        return
    end

    local value = nil
    if entry.isSwitch then
        value = entry.option:getIsChecked()
    else
        value = entry.definition.min + entry.option:getState() - 1
    end
    if traffic.settings:get(entry.name) == value then
        return
    end

    if traffic.isServer then
        traffic:applySettingEdit(entry.name, value)
    else
        g_client:getServerConnection():sendEvent(LivingRoadsSettingsEvent.new(entry.name, value))
    end
end


function TrafficSettingsPage:onWaypointChanged(state)
    self.selectedIndex = state
    self:refresh()
end


function TrafficSettingsPage:onCategoryChanged(state)
    local traffic = getAdminTraffic()
    local category = TrafficSettingsPage.CATEGORIES[state]
    if traffic == nil or category == nil or traffic.waypoints.waypoints[self.selectedIndex] == nil then
        self:refresh()
        return
    end

    sendEdit(traffic, LivingRoadsWaypointEvent.OP_SET_CATEGORY, self.selectedIndex, category)
end


-- a choice of each player on their own machine, nothing goes to the server
function TrafficSettingsPage:onMapChanged()
    local traffic = TrafficData.instance
    if traffic == nil or traffic.mapIcons == nil then
        return
    end

    traffic.mapIcons:setVisible(self.lrMap:getIsChecked(), traffic.waypoints)
end


function TrafficSettingsPage:onVehicleClassChanged(index, option)
    local traffic = getAdminTraffic()
    if traffic == nil then
        self:refresh()
        return
    end

    sendEdit(traffic, LivingRoadsWaypointEvent.OP_VEHICLE_CATEGORY, index, option:getIsChecked() and 1 or 0)
end


-- on foot only, the vehicle of the player stays where it is
function TrafficSettingsPage:onClickTeleport()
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


function TrafficSettingsPage:onClickDelete()
    local traffic = getAdminTraffic()
    if traffic == nil or traffic.waypoints.waypoints[self.selectedIndex] == nil then
        return
    end

    self.deleteIndex = self.selectedIndex
    YesNoDialog.show(self.onDeleteAnswered, self, TrafficData.getText("NF_wpDelete_question", self.deleteIndex))
end


function TrafficSettingsPage:onDeleteAnswered(isYes)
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
function TrafficSettingsPage:onClickAdd(category)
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


-- STRG+ALT+C: ESC > Settings > Living Roads. The page is looked up after the menu is open, among
-- the pages it shows (pageMapping): a page switched off keeps a stale number, mostly 1.
function TrafficSettingsPage.open()
    local page = TrafficSettingsPage.instance
    local menu = g_inGameMenu
    if page == nil or g_gui == nil or menu == nil then
        return
    end

    g_gui:showGui("InGameMenu")
    local paging = menu.pagingElement
    local state = nil
    local names = {}
    for mappingIndex, pageIndex in ipairs(paging.pageMapping or {}) do
        local element = paging.pages[pageIndex] ~= nil and paging.pages[pageIndex].element or nil
        table.insert(names, element ~= nil and tostring(element.name) or "?")
        if state == nil and element == page.frame then
            state = mappingIndex
        end
    end
    if state ~= nil and menu.currentPage ~= page.frame then
        menu.pageSelector:setState(state, true)
    end
    if menu.currentPage == page.frame then
        page:selectTab()
    end

    local current = menu.currentPage ~= nil and menu.currentPage.name or "none"
    print(string.format("[LivingRoads] Key for the settings: page %s, menu now on %s; pages %s", tostring(state), current,
        table.concat(names, ", ")))
end
