-- Section "Living Roads" in ESC > Settings > General. The rows are clones of rows the game
-- already has there, so they look and behave like the base settings. Not built on a dedicated
-- server. Changes go the same way as lrSettings: the server applies them and syncs everybody.
TrafficSettingsPage = {}
local TrafficSettingsPage_mt = Class(TrafficSettingsPage)

TrafficSettingsPage.TITLE = "NF_setting_title"
-- bool settings get an on/off switch, ints with texts a choice, other ints a number range
TrafficSettingsPage.ROWS = {
    {name = "active"},
    {name = "trafficLimit"},
    {name = "trafficTrailerSize", texts = {"NF_trailerSize_aus", "NF_trailerSize_klein", "NF_trailerSize_mittel", "NF_trailerSize_alles"}},
    {name = "engeMap"},
    {name = "parkenAktiv"},
    {name = "debugLog"},
}

TrafficSettingsPage.instance = nil


function TrafficSettingsPage.new(traffic)
    local self = setmetatable({}, TrafficSettingsPage_mt)

    self.traffic = traffic
    self.rows = {}
    self.elements = {}

    return self
end


local function getSettingsFrame()
    local menu = g_gui ~= nil and g_gui.screenControllers[InGameMenu] or nil
    local frame = menu ~= nil and menu.pageSettings or nil
    if frame == nil or frame.generalSettingsLayout == nil then
        return nil
    end

    return frame
end


local function getSectionHeader(layout)
    for _, element in ipairs(layout.elements) do
        if element.name == "sectionHeader" then
            return element
        end
    end

    return nil
end


-- a clone carries the focus ids of its template, they have to be unique
local function renewFocusIds(element)
    element.focusId = FocusManager.serveAutoFocusId()
    for _, child in ipairs(element.elements) do
        renewFocusIds(child)
    end
end


local function getRangeTexts(definition)
    local texts = {}
    for value = definition.min, definition.max do
        table.insert(texts, tostring(value))
    end

    return texts
end


function TrafficSettingsPage:build()
    local frame = getSettingsFrame()
    local header = frame ~= nil and getSectionHeader(frame.generalSettingsLayout) or nil
    if header == nil or frame.checkWoodHarvesterAutoCutBox == nil or frame.multiVolumeVoiceBox == nil then
        print("[LivingRoads] Settings page of the game not found, the settings stay in lrSettings")
        return false
    end

    self.frame = frame
    local layout = frame.generalSettingsLayout

    local title = header:clone(layout)
    title.focusId = FocusManager.serveAutoFocusId()
    title:setText(g_i18n:getText(TrafficSettingsPage.TITLE))
    self:addElement(title)

    for _, row in ipairs(TrafficSettingsPage.ROWS) do
        local definition = self.traffic.settings.definitions[row.name]
        local isSwitch = definition.kind == "bool"
        local box = (isSwitch and frame.checkWoodHarvesterAutoCutBox or frame.multiVolumeVoiceBox):clone(layout)
        renewFocusIds(box)
        box.id = "livingRoads_" .. row.name .. "Box"

        local option = box.elements[1]
        option.id = "livingRoads_" .. row.name
        option:setDisabled(false)
        option.elements[1]:setText(g_i18n:getText("NF_" .. row.name .. "_long"))
        box.elements[2]:setText(g_i18n:getText("NF_" .. row.name .. "_short"))

        local entry = {name = row.name, definition = definition, option = option, isSwitch = isSwitch, page = self}
        if not isSwitch then
            local texts = {}
            if row.texts ~= nil then
                for _, key in ipairs(row.texts) do
                    table.insert(texts, g_i18n:getText(key))
                end
            else
                texts = getRangeTexts(definition)
            end
            option:setTexts(texts)
        end

        -- the focus manager skips elements whose target has another name than the open page
        entry.target = {name = frame.name, entry = entry}
        option.target = entry.target
        option.onClickCallback = TrafficSettingsPage.onOptionClicked

        table.insert(self.rows, entry)
        self:addElement(box)
    end

    TrafficSettingsPage.installHooks()
    self:refresh()

    return true
end


function TrafficSettingsPage:addElement(element)
    table.insert(self.elements, element)
    if self.frame.controlsList ~= nil then
        table.insert(self.frame.controlsList, element)
    end
end


function TrafficSettingsPage:delete()
    for _, element in ipairs(self.elements) do
        if self.frame.controlsList ~= nil then
            table.removeElement(self.frame.controlsList, element)
        end
        element:delete()
    end
    self.elements = {}
    self.rows = {}

    if self.frame ~= nil then
        self.frame.generalSettingsLayout:invalidateLayout()
    end
end


-- the option index of a value, 1 based
local function getState(entry, value)
    local definition = entry.definition
    return math.max(1, math.min(definition.max - definition.min + 1, value - definition.min + 1))
end


-- shows the current values; setting a state here raises no callback, so nothing is sent back
function TrafficSettingsPage:refresh()
    if self.frame == nil then
        return
    end

    local settings = self.traffic.settings
    local isAdmin = self.traffic.isServer or g_currentMission.isMasterUser
    for _, entry in ipairs(self.rows) do
        local value = settings:get(entry.name)
        if entry.isSwitch then
            -- without the animation the slider of a fresh clone starts at the right end
            entry.option:setIsChecked(value == true, true)
        else
            entry.option:setState(getState(entry, value))
        end
    end
    for _, element in ipairs(self.elements) do
        element:setDisabled(not isAdmin)
    end

    self.frame.generalSettingsLayout:invalidateLayout()
end


function TrafficSettingsPage:getOptionValue(entry)
    if entry.isSwitch then
        return entry.option:getIsChecked()
    end

    return entry.definition.min + entry.option:getState() - 1
end


-- called with the target of the option, which knows its row
function TrafficSettingsPage.onOptionClicked(target)
    local entry = target.entry
    entry.page:onOptionChanged(entry)
end


function TrafficSettingsPage:onOptionChanged(entry)
    local traffic = self.traffic
    if not traffic:getIsLocalAdmin() then
        self:refresh()
        return
    end

    local value = self:getOptionValue(entry)
    if traffic.settings:get(entry.name) == value then
        return
    end

    if traffic.isServer then
        traffic:applySettingEdit(entry.name, value)
    else
        g_client:getServerConnection():sendEvent(LivingRoadsSettingsEvent.new(entry.name, value))
    end
end


local function onFrameOpen()
    if TrafficSettingsPage.instance ~= nil then
        TrafficSettingsPage.instance:refresh()
    end
end


-- the cloned rows are not in the focus data the game loaded for the page, without them
-- keyboard and controller skip the section
local function onSetGui()
    local page = TrafficSettingsPage.instance
    if page == nil or page.frame == nil then
        return
    end

    local mapping = FocusManager.currentFocusData.idToElementMapping
    for _, element in ipairs(page.elements) do
        if element.focusId == nil or mapping[element.focusId] == nil then
            FocusManager:loadElementFromCustomValues(element, nil, nil, false, false)
        end
    end
    page.frame.generalSettingsLayout:invalidateLayout()
end


function TrafficSettingsPage.installHooks()
    if TrafficSettingsPage.isHooked then
        return
    end

    if InGameMenuSettingsFrame ~= nil and InGameMenuSettingsFrame.onFrameOpen ~= nil then
        InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, onFrameOpen)
    end
    FocusManager.setGui = Utils.appendedFunction(FocusManager.setGui, onSetGui)
    TrafficSettingsPage.isHooked = true
end
