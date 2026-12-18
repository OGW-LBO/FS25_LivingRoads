-- Sub tab "Living Roads" in ESC > Settings. Tab and page come from gui/LivingRoadsSettingsPage.xml
-- and are moved into the settings page of the game; rows in TrafficSettingsRows.lua, what they
-- do in TrafficWaypointActions.lua. Not built on a dedicated server.
TrafficSettingsPage = {}

TrafficSettingsPage.NAME = "LivingRoadsSettingsPage"
TrafficSettingsPage.XML_FILENAME = "gui/LivingRoadsSettingsPage.xml"
TrafficSettingsPage.HELP_ICONS = "help/hilfe_icons.xml"
TrafficSettingsPage.HELP_ICONS_NAME = "livingRoadsHelp"

TrafficSettingsPage.instance = nil

local modDirectory = g_currentModDirectory
local TrafficSettingsPage_mt = nil


local function getClass()
    if TrafficSettingsPage_mt == nil and FrameElement ~= nil then
        TrafficSettingsPage_mt = Class(TrafficSettingsPage, FrameElement)
    end

    return TrafficSettingsPage_mt
end


function TrafficSettingsPage.new()
    local self = FrameElement.new(nil, getClass())

    self.selectedIndex = 1

    return self
end


local function getSettingsFrame()
    local frame = g_inGameMenu ~= nil and g_inGameMenu.pageSettings or nil
    if frame == nil or frame.subCategoryPages == nil or frame.subCategoryPages[1] == nil or frame.subCategoryBox == nil
        or frame.subCategoryTabs == nil or frame.subCategoryPaging == nil or InGameMenuSettingsFrame == nil
        or InGameMenuSettingsFrame.SUB_CATEGORY == nil or InGameMenuSettingsFrame.HEADER_SLICES == nil
        or InGameMenuSettingsFrame.HEADER_TITLES == nil then
        return nil
    end

    return frame
end


-- The page list of ESC > Help takes its symbols by slice id (iconSliceId in the modDesc), so the
-- atlas has to be known to the overlay manager before the help is opened.
local function registerHelpIcons()
    local manager = g_overlayManager
    if manager == nil or manager.addTextureConfigFile == nil then
        return
    end
    if manager.textureConfigs ~= nil and manager.textureConfigs[TrafficSettingsPage.HELP_ICONS_NAME] ~= nil then
        return
    end
    manager:addTextureConfigFile(modDirectory .. TrafficSettingsPage.HELP_ICONS, TrafficSettingsPage.HELP_ICONS_NAME)
end


-- The menu can outlive a savegame, a page added before is still in it.
-- Returns the page, nil if the settings page of the game is not there.
function TrafficSettingsPage.install()
    registerHelpIcons()
    local frame = getSettingsFrame()
    if frame == nil or getClass() == nil then
        print("[LivingRoads] Settings page of the game not found, the settings stay in lrSettings")
        return nil
    end
    if frame.livingRoadsPage ~= nil then
        TrafficSettingsPage.instance = frame.livingRoadsPage
        frame.livingRoadsPage:refresh()
        return frame.livingRoadsPage
    end

    local page = TrafficSettingsPage.new()
    local previousGui = FocusManager.currentGui
    g_gui:loadGui(modDirectory .. TrafficSettingsPage.XML_FILENAME, TrafficSettingsPage.NAME, page)
    if previousGui ~= nil then
        FocusManager:setGui(previousGui)
    end
    if page.lrPage == nil or page.lrTab == nil or page.lrLayout == nil then
        print("[LivingRoads] " .. TrafficSettingsPage.XML_FILENAME .. " could not be loaded, the settings stay in lrSettings")
        return nil
    end

    page.frame = frame
    page:addToFrame(frame)
    page:setupRows()
    page:installHooks(frame)
    frame.livingRoadsPage = page
    TrafficSettingsPage.instance = page
    page:refresh()
    LivingRoads.logDebug("Sub tab added to the settings")

    return page
end


local function moveInto(element, parent, position)
    if element.parent ~= nil then
        element.parent:removeElement(element)
    end
    table.insert(parent.elements, position, element)
    element.parent = parent
end


-- appended behind the sub tabs there are, so their numbers stay as they are
function TrafficSettingsPage:addToFrame(frame)
    local position = #frame.subCategoryPages + 1
    local tab = self.lrTab

    moveInto(self.lrPage, frame.subCategoryPages[1].parent, position)
    moveInto(tab, frame.subCategoryBox, position)
    table.insert(frame.subCategoryPages, position, self.lrPage)
    table.insert(frame.subCategoryTabs, position, tab)
    InGameMenuSettingsFrame.SUB_CATEGORY.LIVING_ROADS = position

    -- the button is empty after loading, it takes the width of its text only after a new layout
    tab:setText(TrafficData.getText("NF_modTitle"))
    tab:updateSize()
    for _, child in ipairs(tab.elements) do
        if child.name == "background" then
            child:setSize(tab.size[1], tab.size[2])
        end
    end
    frame.subCategoryBox:invalidateLayout()
    tab.onClickCallback = function()
        self:selectTab()
    end

    -- Header icon and title as the first sub tab has them: icons of other atlases come out
    -- distorted in the square of the header. The frame reads the title with the l10n of the
    -- game, which knows no text of a mod; the update hook writes ours while the tab is open.
    table.insert(InGameMenuSettingsFrame.HEADER_SLICES, position, InGameMenuSettingsFrame.HEADER_SLICES[1])
    table.insert(InGameMenuSettingsFrame.HEADER_TITLES, position, InGameMenuSettingsFrame.HEADER_TITLES[1])
    frame:updateAbsolutePosition()

    -- the controls of the page become controls of the frame for keyboard and gamepad
    local currentGui = FocusManager.currentGui
    local getDescendants = frame.getDescendants
    frame.getDescendants = function()
        return self.lrPage:getDescendants()
    end
    frame:exposeControlsAsFields(frame.name)
    frame.getDescendants = getDescendants
    self.lrPage:setTarget(frame, self.lrPage.target)
    tab:setTarget(frame, tab.target)

    FocusManager:setGui(frame.name)
    FocusManager:removeElement(self.lrPage)
    FocusManager:removeElement(tab)
    FocusManager:loadElementFromCustomValues(self.lrPage)
    FocusManager:loadElementFromCustomValues(tab)
    FocusManager:setGui(currentGui)
end


-- The paging counts the visible sub tabs only, its state is not the number of the sub tab. The
-- number is read anew: a mod inserting a sub tab in front of ours shifts SUB_CATEGORY.
function TrafficSettingsPage:getPagingState(frame)
    for state, text in ipairs(frame.subCategoryPaging.texts or {}) do
        if tonumber(text) == InGameMenuSettingsFrame.SUB_CATEGORY.LIVING_ROADS then
            return state
        end
    end

    return nil
end


function TrafficSettingsPage:getIsTabOpen(frame)
    local paging = frame.subCategoryPaging
    local text = paging.texts ~= nil and paging.texts[paging:getState()] or nil

    return text ~= nil and tonumber(text) == InGameMenuSettingsFrame.SUB_CATEGORY.LIVING_ROADS
end


function TrafficSettingsPage:selectTab()
    local frame = self.frame
    local state = self:getPagingState(frame)
    if state ~= nil then
        frame.subCategoryPaging:setState(state, true)
    end
end


function TrafficSettingsPage:onTabOpen(frame)
    frame:updateAbsolutePosition()
    frame.categoryHeaderText:setText(TrafficData.getText("NF_modTitle"))
    self:refresh()
    if frame.settingsSlider ~= nil then
        frame.settingsSlider:setDataElement(self.lrLayout)
    end

    -- from the tab row down to the first row that takes focus, up from it to the last one
    local first = self:getFirstFocusable()
    if first ~= nil then
        FocusManager:linkElements(frame.subCategoryPaging, FocusManager.BOTTOM, first)
        FocusManager:linkElements(frame.subCategoryPaging, FocusManager.TOP, self["lrVehicle" .. #TrafficWaypoints.VEHICLE_CATEGORIES])
    end
end


-- after a sync or an edit, the page shows the new state the next time it is drawn
function TrafficSettingsPage.onDataChanged()
    local page = TrafficSettingsPage.instance
    if page ~= nil then
        page:refresh()
    end
end


-- The button bar of the frame for our tab: its own back button, so leaving the menu stays as
-- the game has it, and the actions of the waypoints behind it.
local function getButtonInfo(frame, superFunc)
    local page = frame.livingRoadsPage
    local info = superFunc(frame)
    if page == nil or not page:getIsTabOpen(frame) then
        return info
    end

    local back = {inputAction = InputAction.MENU_BACK}
    for _, button in ipairs(info or {}) do
        if button.inputAction == InputAction.MENU_BACK then
            back = button
        end
    end

    return page:getButtons(back)
end


local function getHasCustomButtons(frame, superFunc)
    local page = frame.livingRoadsPage
    if page ~= nil and page:getIsTabOpen(frame) then
        return true
    end

    return superFunc(frame)
end


-- BetterContracts takes the last sub tab as its own when the settings open, it gets its own back
local function keepBetterContractsTab(frame)
    local subCategory = InGameMenuSettingsFrame.SUB_CATEGORY.BCONTRACTS
    local modEnvironment = _G["FS25_BetterContracts"]
    local betterContracts = modEnvironment ~= nil and modEnvironment.BetterContracts or nil
    if subCategory == nil or betterContracts == nil or betterContracts.settingsMgr == nil then
        return
    end

    for state, text in ipairs(frame.subCategoryPaging.texts or {}) do
        if tonumber(text) == subCategory then
            betterContracts.settingsMgr.modState = state
        end
    end
end


-- instance hooks, the frame of a new menu gets them anew
function TrafficSettingsPage:installHooks(frame)
    frame.getMenuButtonInfo = Utils.overwrittenFunction(frame.getMenuButtonInfo, getButtonInfo)
    frame.getHasCustomMenuButtons = Utils.overwrittenFunction(frame.getHasCustomMenuButtons, getHasCustomButtons)

    frame.onFrameOpen = Utils.appendedFunction(frame.onFrameOpen, function(openedFrame)
        local page = openedFrame.livingRoadsPage
        keepBetterContractsTab(openedFrame)
        page:refresh()
        if page:getIsTabOpen(openedFrame) then
            page:onTabOpen(openedFrame)
        end
    end)

    -- the frame writes the header title from HEADER_TITLES in every frame
    frame.update = Utils.appendedFunction(frame.update, function(updatedFrame)
        if updatedFrame.livingRoadsPage:getIsTabOpen(updatedFrame) then
            updatedFrame.categoryHeaderText:setText(TrafficData.getText("NF_modTitle"))
        end
    end)

    local paging = frame.subCategoryPaging
    paging.onClickCallback = Utils.overwrittenFunction(paging.onClickCallback, function(target, superFunc, ...)
        local result = superFunc(target, ...)
        local page = frame.livingRoadsPage
        if page:getIsTabOpen(frame) then
            page:onTabOpen(frame)
        end
        frame:setMenuButtonInfoDirty()

        return result
    end)
end
