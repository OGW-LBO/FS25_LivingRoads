-- The rows of the sub tab "Living Roads": texts, callbacks and the shown state. The settings
-- are the synced lrSettings; waypoints and vehicle classes come from TrafficWaypoints.

TrafficSettingsPage.TRAILER_SIZE_TEXTS = {"NF_trailerSize_aus", "NF_trailerSize_klein", "NF_trailerSize_mittel", "NF_trailerSize_alles"}
-- bool settings get an on/off switch, ints with texts a choice, other ints a number range
TrafficSettingsPage.SETTING_ROWS = {
    {name = "active"},
    {name = "automatik"},
    {name = "trafficLimit"},
    {name = "trafficTrailerSize", texts = TrafficSettingsPage.TRAILER_SIZE_TEXTS},
    {name = "engeMap"},
    {name = "parkenAktiv"},
    {name = "debugLog"},
}
TrafficSettingsPage.SECTIONS = {"NF_section_traffic", "NF_wpSection_points", "NF_wpSection_map", "NF_wpSection_vehicles"}
TrafficSettingsPage.VEHICLE_TEXTS = {"NF_wpCatTractorS", "NF_wpCatTractorM", "NF_wpCatTractorL", "NF_wpCatLoader", "NF_wpCatTeleLoader", "NF_wpCatCars"}
TrafficSettingsPage.CATEGORIES = {
    TrafficWaypoints.CATEGORY_SHORT, TrafficWaypoints.CATEGORY_NORMAL, TrafficWaypoints.CATEGORY_LONG, TrafficWaypoints.CATEGORY_SPAWN,
}


local function getChild(element, profile)
    for _, child in ipairs(element.elements) do
        if child.profile == profile then
            return child
        end
    end

    return nil
end


-- title left in the row, the tooltip right of the separator while the row has focus
local function setRowTexts(option, key)
    getChild(option, "fs25_multiTextOptionTooltip"):setText(TrafficData.getText(key .. "_long"))
    getChild(option.parent, "fs25_settingsMultiTextOptionTitle"):setText(TrafficData.getText(key .. "_short"))
end


local function getRangeTexts(definition)
    local texts = {}
    for value = definition.min, definition.max do
        table.insert(texts, tostring(value))
    end

    return texts
end


function TrafficSettingsPage:setupRows()
    local traffic = TrafficData.instance

    for index, key in ipairs(TrafficSettingsPage.SECTIONS) do
        self["lrHeader" .. index]:setText(TrafficData.getText(key))
    end

    self.settingRows = {}
    for _, row in ipairs(TrafficSettingsPage.SETTING_ROWS) do
        local option = self["lr_" .. row.name]
        local definition = traffic.settings.definitions[row.name]
        local entry = {name = row.name, definition = definition, option = option, isSwitch = definition.kind == "bool"}
        setRowTexts(option, "NF_" .. row.name)
        if not entry.isSwitch then
            local texts = getRangeTexts(definition)
            if row.texts ~= nil then
                texts = {}
                for _, key in ipairs(row.texts) do
                    table.insert(texts, TrafficData.getText(key))
                end
            end
            option:setTexts(texts)
        end
        -- set here and not in the XML: the target of the rows is the settings frame of the game
        option.onClickCallback = function()
            self:onSettingChanged(entry)
        end
        table.insert(self.settingRows, entry)
    end

    setRowTexts(self.lrWaypoint, "NF_wpSelect")
    self.lrWaypoint.onClickCallback = function(_, state)
        self:onWaypointChanged(state)
    end
    setRowTexts(self.lrCategory, "NF_wpCategory")
    self.lrCategory.onClickCallback = function(_, state)
        self:onCategoryChanged(state)
    end
    setRowTexts(self.lrMap, "NF_wpMap")
    self.lrMap.onClickCallback = function()
        self:onMapChanged()
    end
    for index, key in ipairs(TrafficSettingsPage.VEHICLE_TEXTS) do
        local option = self["lrVehicle" .. index]
        setRowTexts(option, key)
        option.onClickCallback = function()
            self:onVehicleClassChanged(index, option)
        end
    end

    self:updateAlternating()
end


-- the tooltip of "automatic" ends with what suits this map, also while it is off
function TrafficSettingsPage:updateMapText(settings)
    local text = TrafficData.getText("NF_automatik_long")
    local mapValues = settings.mapValues
    if mapValues ~= nil then
        local sizeText = TrafficData.getText(TrafficSettingsPage.TRAILER_SIZE_TEXTS[mapValues.trafficTrailerSize + 1])
        text = text .. " " .. TrafficData.getText("NF_automatik_map", mapValues.trafficLimit, sizeText)
    end
    getChild(self.lr_automatik, "fs25_multiTextOptionTooltip"):setText(text)
end


-- The tooltip of a locked row is invisible. While the server config keeps the debug log on it says
-- why, and stays readable for that. It moves down two lines, the tooltip of the row above ends there.
function TrafficSettingsPage:updateDebugText(settings)
    local isForced = settings:getIsFromConfig("debugLog")
    local tooltip = getChild(self.lr_debugLog, "fs25_multiTextOptionTooltip")
    if isForced then
        tooltip:setText(TrafficData.getText("NF_debugLog_forced", TrafficSettings.CONFIG_FILENAME))
        tooltip.textDisabledColor = tooltip.textFocusedColor
        tooltip:setPosition(nil, -2 * tooltip.textSize)
    else
        tooltip:setText(TrafficData.getText("NF_debugLog_long"))
        tooltip.textDisabledColor = tooltip.textColor
        tooltip:setPosition(nil, 0)
    end
end


-- dark and darker rows like the settings of the game, starting anew below each section title
function TrafficSettingsPage:updateAlternating()
    local colors = InGameMenuSettingsFrame.COLOR_ALTERNATING
    if colors == nil then
        return
    end

    local isAlternate = true
    for _, element in ipairs(self.lrLayout.elements) do
        if element.name == "sectionHeader" then
            isAlternate = true
        else
            element:setImageColor(nil, unpack(colors[isAlternate]))
            isAlternate = not isAlternate
        end
    end
end


-- setDisabled only greys an option out, the click is stopped by setCanChangeState
local function setLocked(option, isLocked)
    option:setDisabled(isLocked)
    option:setCanChangeState(not isLocked)
end


-- The slider step of a switch is taken from its width when it is loaded. The page is scaled only
-- in the settings frame, without this the slider of "on" runs past the end.
local function setSwitch(option, isChecked)
    if option.sliderElement ~= nil then
        option.sliderDelta = (option.absSize[1] - option.sliderElement.absSize[1]) / BinaryOptionElement.NUM_SLIDER_STATES
    end
    option:setIsChecked(isChecked == true, true)
end


function TrafficSettingsPage:getWaypointTexts(waypoints)
    local texts = {}
    local px, pz = TrafficInput.getPlayerPlace()
    for index, waypoint in ipairs(waypoints) do
        local category = TrafficData.getText(TrafficWaypoints.CATEGORY_TEXTS[waypoint.category])
        if px ~= nil then
            local distance = MathUtil.vector2Length(waypoint.x - px, waypoint.z - pz)
            table.insert(texts, TrafficData.getText("NF_wpEntry", index, category, distance))
        else
            table.insert(texts, TrafficData.getText("NF_wpEntryNoDistance", index, category))
        end
    end

    return texts
end


-- the option index of a setting value, 1 based
local function getSettingState(entry, value)
    local definition = entry.definition
    return math.max(1, math.min(definition.max - definition.min + 1, value - definition.min + 1))
end


-- setting a state here raises no callback, so nothing is sent back
function TrafficSettingsPage:refresh()
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    local isAdmin = traffic.isServer or g_currentMission.isMasterUser
    for _, entry in ipairs(self.settingRows) do
        local value = traffic.settings:get(entry.name)
        if entry.isSwitch then
            setSwitch(entry.option, value)
        else
            entry.option:setState(getSettingState(entry, value))
        end
        setLocked(entry.option, not isAdmin or traffic.settings:getIsFromMap(entry.name) or traffic.settings:getIsFromConfig(entry.name))
    end
    self:updateMapText(traffic.settings)
    self:updateDebugText(traffic.settings)

    local waypoints = traffic.waypoints.waypoints
    self.selectedIndex = math.max(1, math.min(self.selectedIndex, #waypoints))
    if #waypoints > 0 then
        self.lrWaypoint:setTexts(self:getWaypointTexts(waypoints))
    else
        self.lrWaypoint:setTexts({TrafficData.getText("NF_wpNone")})
    end
    self.lrWaypoint:setState(self.selectedIndex)
    setLocked(self.lrWaypoint, #waypoints == 0)

    local selected = waypoints[self.selectedIndex]
    local categoryTexts = {}
    local categoryState = 1
    for state, category in ipairs(TrafficSettingsPage.CATEGORIES) do
        table.insert(categoryTexts, TrafficData.getText(TrafficWaypoints.CATEGORY_TEXTS[category]))
        if selected ~= nil and selected.category == category then
            categoryState = state
        end
    end
    self.lrCategory:setTexts(categoryTexts)
    self.lrCategory:setState(categoryState)
    setLocked(self.lrCategory, not isAdmin or selected == nil)

    setSwitch(self.lrMap, traffic.mapIcons ~= nil and traffic.mapIcons.isVisible)
    setLocked(self.lrMap, traffic.mapIcons == nil)

    for index = 1, #TrafficWaypoints.VEHICLE_CATEGORIES do
        local option = self["lrVehicle" .. index]
        setSwitch(option, traffic.waypoints.vehicleCategories[index])
        setLocked(option, not isAdmin)
    end

    self.lrLayout:invalidateLayout()
    self.frame:setMenuButtonInfoDirty()
end


function TrafficSettingsPage:getFirstFocusable()
    for _, entry in ipairs(self.settingRows) do
        if entry.option:canReceiveFocus() then
            return entry.option
        end
    end
    for _, option in ipairs({self.lrWaypoint, self.lrCategory, self.lrMap}) do
        if option:canReceiveFocus() then
            return option
        end
    end

    return nil
end


-- the button bar while the tab is open: back as the frame has it, the actions for admins only
function TrafficSettingsPage:getButtons(back)
    local buttons = {back}
    local traffic = TrafficData.instance
    if traffic == nil or not (traffic.isServer or g_currentMission.isMasterUser) then
        return buttons
    end

    if traffic.waypoints.waypoints[self.selectedIndex] ~= nil then
        table.insert(buttons, {inputAction = InputAction.MENU_ACCEPT, text = TrafficData.getText("NF_wpBtn_teleport"),
            callback = function() self:onClickTeleport() end})
        table.insert(buttons, {inputAction = InputAction.MENU_CANCEL, text = TrafficData.getText("NF_wpBtn_delete"),
            callback = function() self:onClickDelete() end})
    end
    table.insert(buttons, {inputAction = InputAction.MENU_ACTIVATE, text = TrafficData.getText("NF_wpBtn_add"),
        callback = function() self:onClickAdd(TrafficWaypoints.CATEGORY_NORMAL) end})
    table.insert(buttons, {inputAction = InputAction.MENU_EXTRA_1, text = TrafficData.getText("NF_wpBtn_addSpawn"),
        callback = function() self:onClickAdd(TrafficWaypoints.CATEGORY_SPAWN) end})

    return buttons
end
