TrafficWaypoints = {}
local TrafficWaypoints_mt = Class(TrafficWaypoints)

TrafficWaypoints.FILENAME = "NachbarFelderWaypoints"
TrafficWaypoints.XML_ROOT = "NachbarFelderWaypoints"
TrafficWaypoints.MIN_DISTANCE = 10

TrafficWaypoints.CATEGORY_NORMAL = 0
TrafficWaypoints.CATEGORY_SHORT = 1
TrafficWaypoints.CATEGORY_LONG = 2
-- 3 is used by targets taken from the road network, it is never stored
TrafficWaypoints.CATEGORY_SPAWN = 4

TrafficWaypoints.CATEGORY_TEXTS = {
    [0] = "NF_wpCat_normal", [1] = "NF_wpCat_kurz", [2] = "NF_wpCat_lang", [4] = "NF_wpCat_spawn",
}

-- order is the one of the old sync stream and of the edit event index. Up to build 239 only
-- small tractors drove whatever was set, so only they are on when a file has no category version.
TrafficWaypoints.VEHICLE_CATEGORIES = {
    {name = "TRACTORSS", attribute = "catTractorS", configKey = "tractorsSmall", default = true},
    {name = "TRACTORSM", attribute = "catTractorM", configKey = "tractorsMedium", default = false},
    {name = "TRACTORSL", attribute = "catTractorL", configKey = "tractorsLarge", default = false},
    {name = "WHEELLOADERVEHICLES", attribute = "catLoader", configKey = "wheelLoaders", default = false},
    {name = "TELELOADERVEHICLES", attribute = "catTeleLoader", configKey = "teleLoaders", default = false},
    {name = "CARS", attribute = "catCars", configKey = "cars", default = false},
}
TrafficWaypoints.CATEGORY_VERSION = 2


function TrafficWaypoints.new()
    local self = setmetatable({}, TrafficWaypoints_mt)

    self.waypoints = {}
    self.vehicleCategories = {}
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        self.vehicleCategories[index] = category.default
    end
    self.categoriesFromFile = false

    return self
end


function TrafficWaypoints.getValidCategory(category)
    category = tonumber(category) or 0
    if TrafficWaypoints.CATEGORY_TEXTS[category] == nil then
        return TrafficWaypoints.CATEGORY_NORMAL
    end

    return category
end


-- one file per map. Without a map id the shared file of the early builds is used.
function TrafficWaypoints.getFilename()
    local mapId = TrafficFiles.getMapId()
    if mapId == nil then
        return TrafficWaypoints.FILENAME .. ".xml"
    end

    return TrafficWaypoints.FILENAME .. "_" .. mapId .. ".xml"
end


function TrafficWaypoints:load(directory, isServer)
    local filename = TrafficWaypoints.getFilename()
    local xmlFile = TrafficFiles.loadXML(TrafficFiles.getReadPath(directory, filename), "livingRoadsWaypoints")

    -- the shared file is taken over once by the first map that has no file of its own
    local sharedFilename = TrafficWaypoints.FILENAME .. ".xml"
    local sharedPath
    if xmlFile == nil and isServer and filename ~= sharedFilename then
        sharedPath = TrafficFiles.getReadPath(directory, sharedFilename)
        xmlFile = TrafficFiles.loadXML(sharedPath, "livingRoadsWaypoints")
        if xmlFile ~= nil and (getXMLString(xmlFile, TrafficWaypoints.XML_ROOT .. "#uebernommenFuer") or "") ~= "" then
            delete(xmlFile)
            xmlFile = nil
        end
        if xmlFile == nil then
            sharedPath = nil
        end
    end

    if xmlFile == nil then
        print("[LivingRoads] No waypoint file for this map: " .. filename)
        if isServer then
            self:setCategoryDefaults(directory)
        end
        return
    end

    local hasCategoryVersion = self:readXML(xmlFile)
    if not hasCategoryVersion and isServer and sharedPath == nil then
        delete(xmlFile)
        self:setCategoryDefaults(directory)
        return
    end

    if sharedPath ~= nil then
        self.categoriesFromFile = true
        setXMLString(xmlFile, TrafficWaypoints.XML_ROOT .. "#uebernommenFuer", TrafficFiles.getMapId() or "?")
        saveXMLFile(xmlFile)
        delete(xmlFile)
        print(string.format("[LivingRoads] %d waypoints taken over from %s", #self.waypoints, sharedPath))
        self:save(directory)
        return
    end

    delete(xmlFile)
    print(string.format("[LivingRoads] %d waypoints loaded from %s", #self.waypoints, filename))
end


-- once per file the vehicle categories go back to the defaults and are kept in the file from then on
function TrafficWaypoints:setCategoryDefaults(directory)
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        self.vehicleCategories[index] = category.default
    end
    self.categoriesFromFile = true
    print("[LivingRoads] Vehicle categories set to small tractors only, change them with lrSettings")
    self:save(directory)
end


-- returns whether the file already has the current category version
function TrafficWaypoints:readXML(xmlFile)
    local root = TrafficWaypoints.XML_ROOT
    local hasCategoryVersion = getXMLInt(xmlFile, root .. "#categoryVersion") == TrafficWaypoints.CATEGORY_VERSION

    if hasCategoryVersion and getXMLInt(xmlFile, root .. "#catTractorS") ~= nil then
        for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
            -- a class added later is not in older files yet, it starts as it does by default
            local value = getXMLInt(xmlFile, root .. "#" .. category.attribute) or (category.default and 1 or 0)
            self.vehicleCategories[index] = value ~= 0
        end
        self.categoriesFromFile = true
    end

    self.waypoints = {}
    local index = 0
    while true do
        local key = string.format("%s.wp(%d)", root, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end

        local x = getXMLFloat(xmlFile, key .. "#x")
        local z = getXMLFloat(xmlFile, key .. "#z")
        if x ~= nil and z ~= nil then
            table.insert(self.waypoints, {
                x = x,
                z = z,
                ry = getXMLFloat(xmlFile, key .. "#ry") or 0,
                category = TrafficWaypoints.getValidCategory(getXMLInt(xmlFile, key .. "#cat")),
                label = getXMLString(xmlFile, key .. "#label") or "",
            })
        end
        index = index + 1
    end

    return hasCategoryVersion
end


function TrafficWaypoints:save(directory)
    local root = TrafficWaypoints.XML_ROOT
    local path = directory .. TrafficWaypoints.getFilename()
    local xmlFile = TrafficFiles.createXML(path, "livingRoadsWaypoints", root)
    if xmlFile == nil then
        return
    end

    setXMLInt(xmlFile, root .. "#categoryVersion", TrafficWaypoints.CATEGORY_VERSION)
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        setXMLInt(xmlFile, root .. "#" .. category.attribute, self.vehicleCategories[index] and 1 or 0)
    end
    for index, waypoint in ipairs(self.waypoints) do
        local key = string.format("%s.wp(%d)", root, index - 1)
        setXMLFloat(xmlFile, key .. "#x", waypoint.x)
        setXMLFloat(xmlFile, key .. "#z", waypoint.z)
        setXMLString(xmlFile, key .. "#label", waypoint.label)
        setXMLFloat(xmlFile, key .. "#ry", waypoint.ry)
        setXMLInt(xmlFile, key .. "#cat", waypoint.category)
    end

    saveXMLFile(xmlFile)
    delete(xmlFile)
    print(string.format("[LivingRoads] %d waypoints saved to %s", #self.waypoints, path))
end


function TrafficWaypoints:getNearest(x, z)
    local nearestIndex, nearestDistance
    for index, waypoint in ipairs(self.waypoints) do
        local distance = MathUtil.vector2Length(waypoint.x - x, waypoint.z - z)
        if nearestDistance == nil or distance < nearestDistance then
            nearestIndex, nearestDistance = index, distance
        end
    end

    return nearestIndex, nearestDistance
end


-- returns the new index, or nil with the index and distance of the waypoint too close by
function TrafficWaypoints:add(x, z, ry, category)
    x = math.floor(x + 0.5)
    z = math.floor(z + 0.5)

    local nearestIndex, nearestDistance = self:getNearest(x, z)
    if nearestDistance ~= nil and nearestDistance < TrafficWaypoints.MIN_DISTANCE then
        return nil, nearestIndex, nearestDistance
    end

    table.insert(self.waypoints, {
        x = x,
        z = z,
        ry = ry or 0,
        category = TrafficWaypoints.getValidCategory(category),
        label = "",
    })

    return #self.waypoints
end


function TrafficWaypoints:delete(index)
    if self.waypoints[index] == nil then
        return false
    end

    table.remove(self.waypoints, index)

    return true
end


function TrafficWaypoints:setCategory(index, category)
    local waypoint = self.waypoints[index]
    if waypoint == nil then
        return false
    end

    waypoint.category = TrafficWaypoints.getValidCategory(category)

    return true
end


function TrafficWaypoints:setVehicleCategory(index, isEnabled)
    if TrafficWaypoints.VEHICLE_CATEGORIES[index] == nil then
        return false
    end

    self.vehicleCategories[index] = isEnabled
    self.categoriesFromFile = true

    return true
end


function TrafficWaypoints:getIsVehicleCategoryEnabled(name)
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        if category.name == name then
            return self.vehicleCategories[index]
        end
    end

    return false
end


function TrafficWaypoints:writeStream(streamId)
    streamWriteUInt16(streamId, #self.waypoints)
    for _, waypoint in ipairs(self.waypoints) do
        streamWriteFloat32(streamId, waypoint.x)
        streamWriteFloat32(streamId, waypoint.z)
        streamWriteFloat32(streamId, waypoint.ry)
        streamWriteUInt8(streamId, waypoint.category)
        streamWriteString(streamId, waypoint.label)
    end
    for index = 1, #TrafficWaypoints.VEHICLE_CATEGORIES do
        streamWriteBool(streamId, self.vehicleCategories[index])
    end
end


function TrafficWaypoints:readStream(streamId)
    self.waypoints = {}
    local numWaypoints = streamReadUInt16(streamId)
    for _ = 1, numWaypoints do
        local x = streamReadFloat32(streamId)
        local z = streamReadFloat32(streamId)
        local ry = streamReadFloat32(streamId)
        local category = streamReadUInt8(streamId)
        local label = streamReadString(streamId)
        table.insert(self.waypoints, {x = x, z = z, ry = ry, category = category, label = label})
    end
    for index = 1, #TrafficWaypoints.VEHICLE_CATEGORIES do
        self.vehicleCategories[index] = streamReadBool(streamId)
    end
end
