-- Waypoints on the big map. Only where somebody looks at the map, never on a dedicated server.
TrafficMapIcons = {}
local TrafficMapIcons_mt = Class(TrafficMapIcons)

TrafficMapIcons.CLIENT_FILENAME = "NachbarFelderClient.xml"
TrafficMapIcons.CLIENT_ROOT = "nachbarFelderClient"
TrafficMapIcons.ICON_SIZE = 32
TrafficMapIcons.LABEL_SIZE = 0.011

local WaypointHotspot = nil


local function getHotspotClass()
    if WaypointHotspot ~= nil or MapHotspot == nil then
        return WaypointHotspot
    end

    WaypointHotspot = {}
    local WaypointHotspot_mt = Class(WaypointHotspot, MapHotspot)

    function WaypointHotspot.new(x, z)
        local hotspot = MapHotspot.new(WaypointHotspot_mt)

        hotspot.width, hotspot.height = getNormalizedScreenValues(TrafficMapIcons.ICON_SIZE, TrafficMapIcons.ICON_SIZE)
        hotspot.icon = g_overlayManager:createOverlay("mapHotspots.other", 0, 0, hotspot.width, hotspot.height)
        hotspot:setColor(1.0, 0.55, 0.0)
        hotspot:setWorldPosition(x, z)
        hotspot:setVisible(true)

        return hotspot
    end

    function WaypointHotspot:getCategory()
        return MapHotspot.CATEGORY_OTHER
    end

    return WaypointHotspot
end


function TrafficMapIcons.new(directory)
    local self = setmetatable({}, TrafficMapIcons_mt)

    self.directory = directory
    self.hotspots = {}
    self.isVisible = true
    -- still set when the map draws the next time, the last drawing was broken off by an error
    self.isDrawing = false
    self.areLabelsOff = false
    self:loadClientFile()

    return self
end


function TrafficMapIcons:delete()
    self:removeHotspots()
end


function TrafficMapIcons:loadClientFile()
    local path = TrafficFiles.getReadPath(self.directory, TrafficMapIcons.CLIENT_FILENAME)
    local xmlFile = TrafficFiles.loadXML(path, "livingRoadsClient")
    if xmlFile == nil then
        self:saveClientFile()
        return
    end

    local isVisible = getXMLBool(xmlFile, TrafficMapIcons.CLIENT_ROOT .. ".showWpOnMap")
    if isVisible ~= nil then
        self.isVisible = isVisible
    end

    delete(xmlFile)
end


function TrafficMapIcons:saveClientFile()
    local root = TrafficMapIcons.CLIENT_ROOT
    local xmlFile = TrafficFiles.createXML(self.directory .. TrafficMapIcons.CLIENT_FILENAME, "livingRoadsClient", root)
    if xmlFile == nil then
        return
    end

    setXMLBool(xmlFile, root .. ".showWpOnMap", self.isVisible)
    saveXMLFile(xmlFile)
    delete(xmlFile)
end


function TrafficMapIcons:setVisible(isVisible, waypoints)
    self.isVisible = isVisible
    self:saveClientFile()
    self:update(waypoints)
end


function TrafficMapIcons:removeHotspots()
    for _, hotspot in ipairs(self.hotspots) do
        g_currentMission:removeMapHotspot(hotspot)
        hotspot:delete()
    end
    self.hotspots = {}
end


function TrafficMapIcons:update(waypoints)
    self:removeHotspots()

    local hotspotClass = getHotspotClass()
    if not self.isVisible or hotspotClass == nil then
        return
    end

    for index, waypoint in ipairs(waypoints.waypoints) do
        local hotspot = hotspotClass.new(waypoint.x, waypoint.z)
        -- labels are built here, the map draws them every frame
        if waypoint.category == TrafficWaypoints.CATEGORY_SPAWN then
            hotspot.livingRoadsLabel = tostring(index) .. " S"
        else
            hotspot.livingRoadsLabel = tostring(index)
        end
        g_currentMission:addMapHotspot(hotspot)
        table.insert(self.hotspots, hotspot)
    end
end


-- the number goes top right of the icon, at the position the map drew it last
function TrafficMapIcons:drawLabels()
    if self.areLabelsOff or #self.hotspots == 0 or MapHotspot.getLastScreenPosition == nil then
        return
    end
    if self.isDrawing then
        self.isDrawing = false
        self.areLabelsOff = true
        setTextBold(false)
        setTextColor(1, 1, 1, 1)
        print("[LivingRoads] The numbers of the waypoints on the map stay off because of the error above")
        return
    end

    self.isDrawing = true
    setTextBold(true)
    setTextColor(1.0, 0.9, 0.3, 1)
    for _, hotspot in ipairs(self.hotspots) do
        local x, y = hotspot:getLastScreenPosition()
        if x ~= nil and y ~= nil then
            renderText(x + hotspot.width * 0.9, y + hotspot.height * 0.6, TrafficMapIcons.LABEL_SIZE, hotspot.livingRoadsLabel)
        end
    end
    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    self.isDrawing = false
end


local function drawMapFrame(frame)
    local traffic = TrafficData.instance
    if traffic ~= nil and traffic.mapIcons ~= nil then
        traffic.mapIcons:drawLabels()
    end
end


-- the map frame is hooked once the own player is in the game
function TrafficMapIcons.installDrawHook()
    if TrafficMapIcons.isDrawHooked or InGameMenuMapFrame == nil then
        return
    end

    InGameMenuMapFrame.draw = Utils.appendedFunction(InGameMenuMapFrame.draw, drawMapFrame)
    TrafficMapIcons.isDrawHooked = true
end
