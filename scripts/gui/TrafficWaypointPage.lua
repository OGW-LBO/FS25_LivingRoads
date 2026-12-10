-- The waypoint page, a tab of its own in the ESC menu. It is loaded as a frame and hung into
-- the paging of the menu like the pages of the game (registerPage, addPageTab); its rows come
-- from the XML, so the menu gives them focus like any other page. The actions are in
-- TrafficWaypointActions.lua. Not built on a dedicated server.
TrafficWaypointPage = {}

TrafficWaypointPage.NAME = "LivingRoadsWaypointPage"
TrafficWaypointPage.XML_FILENAME = "gui/LivingRoadsWaypointPage.xml"
TrafficWaypointPage.ICON_FILENAME = "gui/menuIcon.dds"
TrafficWaypointPage.CATEGORIES = {
    TrafficWaypoints.CATEGORY_SHORT, TrafficWaypoints.CATEGORY_NORMAL, TrafficWaypoints.CATEGORY_LONG, TrafficWaypoints.CATEGORY_SPAWN,
}

TrafficWaypointPage.instance = nil

local modDirectory = g_currentModDirectory
local TrafficWaypointPage_mt = nil


-- TabbedMenuFrameElement does not exist yet while the mod scripts are loaded
local function getClass()
    if TrafficWaypointPage_mt == nil and TabbedMenuFrameElement ~= nil then
        TrafficWaypointPage_mt = Class(TrafficWaypointPage, TabbedMenuFrameElement)
    end

    return TrafficWaypointPage_mt
end


function TrafficWaypointPage.new()
    local self = TabbedMenuFrameElement.new(nil, getClass())

    self.selectedIndex = 1
    self.isOpen = false

    return self
end


local function getPagePosition(list, check)
    for index, entry in ipairs(list) do
        if check(entry) then
            return index
        end
    end

    return nil
end


local function moveBefore(list, check, anchor)
    local from = getPagePosition(list, check)
    if from == nil or getPagePosition(list, anchor) == nil then
        return
    end
    local entry = table.remove(list, from)
    table.insert(list, getPagePosition(list, anchor), entry)
end


-- The menu lives as long as the game, a page from an earlier savegame is still in it.
-- Returns the page, nil if the menu is not there.
function TrafficWaypointPage.install()
    local menu = g_inGameMenu
    if menu == nil or menu.pagingElement == nil or menu.registerPage == nil or menu.addPageTab == nil or getClass() == nil then
        print("[LivingRoads] ESC menu not found, the waypoint page is left out")
        return nil
    end

    local name = TrafficWaypointPage.NAME
    if menu[name] ~= nil then
        TrafficWaypointPage.instance = menu[name]
        return menu[name]
    end

    local page = TrafficWaypointPage.new()
    local previousGui = FocusManager.currentGui
    g_gui:loadGui(modDirectory .. TrafficWaypointPage.XML_FILENAME, name, page, true)
    if previousGui ~= nil then
        FocusManager:setGui(previousGui)
    end
    if page.waypointOption == nil then
        print("[LivingRoads] " .. TrafficWaypointPage.XML_FILENAME .. " could not be loaded, the waypoint page is left out")
        return nil
    end

    local paging = menu.pagingElement
    if type(menu.controlIDs) == "table" then
        menu.controlIDs[name] = nil
    end
    menu[name] = page
    paging:addElement(page)
    menu:exposeControlsAsFields(name)

    -- right before the settings, where a player looks for the page of a mod
    local position = nil
    local settings = menu.pageSettings
    if settings ~= nil then
        moveBefore(paging.elements, function(e) return e == page end, function(e) return e == settings end)
        moveBefore(paging.pages, function(e) return e.element == page end, function(e) return e.element == settings end)
        position = getPagePosition(menu.pageFrames, function(e) return e == settings end)
    end
    local pageIndex = getPagePosition(paging.pages, function(e) return e.element == page end)
    if pageIndex ~= nil then
        paging.pages[pageIndex].title = g_i18n:getText("NF_modTitle")
    end
    paging:updateAbsolutePosition()
    paging:updatePageMapping()

    menu:registerPage(page, position, nil)
    menu:addPageTab(page, modDirectory .. TrafficWaypointPage.ICON_FILENAME, GuiUtils.getUVs({0, 0, 256, 256}, {256, 256}))
    menu:rebuildTabList()

    TrafficWaypointPage.instance = page
    print("[LivingRoads] Waypoint page added to the ESC menu")

    return page
end


-- STRG+ALT+C
function TrafficWaypointPage.open()
    local page = TrafficWaypointPage.instance
    if page == nil or g_gui == nil then
        return
    end

    g_gui:showGui("InGameMenu")
    g_inGameMenu:goToPage(page)
end


function TrafficWaypointPage:onFrameOpen()
    TrafficWaypointPage:superClass().onFrameOpen(self)

    if not self.hasIcon then
        self.headerIcon:setImageFilename(modDirectory .. TrafficWaypointPage.ICON_FILENAME)
        self.hasIcon = true
    end
    self.isOpen = true
    self:refresh()

    -- the first row that takes focus, a locked row would leave the gamepad without one
    for _, option in ipairs({self.waypointOption, self.categoryOption, self.mapOption, self.vehicleOption1}) do
        if option:canReceiveFocus() then
            FocusManager:setFocus(option)
            break
        end
    end
end


function TrafficWaypointPage:onFrameClose()
    self.isOpen = false
    TrafficWaypointPage:superClass().onFrameClose(self)
end


-- after a sync or an edit, only while the page is open
function TrafficWaypointPage.onDataChanged()
    local page = TrafficWaypointPage.instance
    if page ~= nil and page.isOpen then
        page:refresh()
    end
end


function TrafficWaypointPage.getIsAdmin(traffic)
    return traffic.isServer or g_currentMission.isMasterUser
end


-- the player position for the distances, nil while it is not known
local function getPlayerPosition()
    local x, z = TrafficInput.getPlayerPlace()
    return x, z
end


function TrafficWaypointPage:getWaypointTexts(waypoints)
    local texts = {}
    local px, pz = getPlayerPosition()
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


-- setDisabled only greys an option out, the click is stopped by setCanChangeState
local function setOption(option, isLocked)
    option:setDisabled(isLocked)
    option:setCanChangeState(not isLocked)
end


function TrafficWaypointPage:refresh()
    local traffic = TrafficData.instance
    if traffic == nil then
        return
    end

    local waypoints = traffic.waypoints.waypoints
    local numWaypoints = #waypoints
    local isAdmin = TrafficWaypointPage.getIsAdmin(traffic)
    self.selectedIndex = math.max(1, math.min(self.selectedIndex, numWaypoints))

    if numWaypoints > 0 then
        self.waypointOption:setTexts(self:getWaypointTexts(waypoints))
    else
        self.waypointOption:setTexts({TrafficData.getText("NF_wpNone")})
    end
    self.waypointOption:setState(self.selectedIndex)
    setOption(self.waypointOption, numWaypoints == 0)

    local categoryTexts = {}
    local categoryState = 1
    local selected = waypoints[self.selectedIndex]
    for state, category in ipairs(TrafficWaypointPage.CATEGORIES) do
        table.insert(categoryTexts, TrafficData.getText(TrafficWaypoints.CATEGORY_TEXTS[category]))
        if selected ~= nil and selected.category == category then
            categoryState = state
        end
    end
    self.categoryOption:setTexts(categoryTexts)
    self.categoryOption:setState(categoryState)
    setOption(self.categoryOption, not isAdmin or selected == nil)

    -- switches are set without their slider animation, a fresh page would slide them in
    local isMapShown = traffic.mapIcons ~= nil and traffic.mapIcons.isVisible
    self.mapOption:setIsChecked(isMapShown == true, true)
    setOption(self.mapOption, traffic.mapIcons == nil)

    for index = 1, #TrafficWaypoints.VEHICLE_CATEGORIES do
        local option = self["vehicleOption" .. index]
        option:setIsChecked(traffic.waypoints.vehicleCategories[index] == true, true)
        setOption(option, not isAdmin)
    end

    self.pageLayout:invalidateLayout()
    self:updateButtons(isAdmin, selected ~= nil)
end


function TrafficWaypointPage:updateButtons(isAdmin, hasSelection)
    local buttons = {{inputAction = InputAction.MENU_BACK}}

    if isAdmin then
        if hasSelection then
            table.insert(buttons, {inputAction = InputAction.MENU_ACCEPT, text = TrafficData.getText("NF_wpBtn_teleport"),
                callback = function() self:onClickTeleport() end})
            table.insert(buttons, {inputAction = InputAction.MENU_CANCEL, text = TrafficData.getText("NF_wpBtn_delete"),
                callback = function() self:onClickDelete() end})
        end
        table.insert(buttons, {inputAction = InputAction.MENU_ACTIVATE, text = TrafficData.getText("NF_wpBtn_add"),
            callback = function() self:onClickAdd(TrafficWaypoints.CATEGORY_NORMAL) end})
        table.insert(buttons, {inputAction = InputAction.MENU_EXTRA_1, text = TrafficData.getText("NF_wpBtn_addSpawn"),
            callback = function() self:onClickAdd(TrafficWaypoints.CATEGORY_SPAWN) end})
    end

    self:setMenuButtonInfo(buttons)
    self:setMenuButtonInfoDirty()
end
