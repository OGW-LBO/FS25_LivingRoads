-- The neighbour farm's own vehicles: a few tractors, each with its implement, that come back
-- again and again. The first ones sent out become the regulars, the savegame keeps them.
-- Server only.
TrafficRegulars = {}
local TrafficRegulars_mt = Class(TrafficRegulars)

TrafficRegulars.FILENAME = "NachbarFelderRegulars.xml"
TrafficRegulars.XML_ROOT = "NachbarFelderRegulars"
TrafficRegulars.COUNT = 3


function TrafficRegulars.new()
    local self = setmetatable({}, TrafficRegulars_mt)

    -- {vehicle = filename, implement = filename or nil}
    self.entries = {}

    return self
end


function TrafficRegulars:load(savegameDirectory)
    if savegameDirectory == nil then
        return
    end

    local xmlFile = TrafficFiles.loadXML(savegameDirectory .. "/" .. TrafficRegulars.FILENAME, "livingRoadsRegulars")
    if xmlFile == nil then
        return
    end

    local i = 0
    while i < TrafficRegulars.COUNT do
        local key = string.format("%s.regular(%d)", TrafficRegulars.XML_ROOT, i)
        local vehicle = getXMLString(xmlFile, key .. "#vehicle")
        if vehicle == nil then
            break
        end
        table.insert(self.entries, {vehicle = vehicle, implement = getXMLString(xmlFile, key .. "#implement")})
        i = i + 1
    end
    delete(xmlFile)

    print(string.format("[LivingRoads] %d regular vehicles of the neighbour farm loaded", #self.entries))
end


function TrafficRegulars:save(savegameDirectory)
    local root = TrafficRegulars.XML_ROOT
    local xmlFile = TrafficFiles.createXML(savegameDirectory .. "/" .. TrafficRegulars.FILENAME, "livingRoadsRegulars", root)
    if xmlFile == nil then
        return
    end

    for i, entry in ipairs(self.entries) do
        local key = string.format("%s.regular(%d)", root, i - 1)
        setXMLString(xmlFile, key .. "#vehicle", entry.vehicle)
        if entry.implement ~= nil then
            setXMLString(xmlFile, key .. "#implement", entry.implement)
        end
    end
    saveXMLFile(xmlFile)
    delete(xmlFile)
end


local function findEntry(lists, filename)
    if filename == nil then
        return nil
    end
    for _, list in ipairs(lists) do
        for _, entry in ipairs(list) do
            if entry.filename == filename then
                return entry
            end
        end
    end

    return nil
end


-- a regular that is not on the road or parked right now, as catalog entries. A regular whose
-- vehicle left the catalog gives its place to the next new one, one whose implement went
-- drives alone.
function TrafficRegulars:pick(catalog, rigs)
    local busy = {}
    for _, rig in ipairs(rigs) do
        if rig.regular ~= nil then
            busy[rig.regular] = true
        end
    end

    local free = {}
    for i = #self.entries, 1, -1 do
        local entry = self.entries[i]
        local vehicleEntry = findEntry({catalog.vehicles}, entry.vehicle)
        if vehicleEntry == nil then
            print(string.format("[LivingRoads] Regular vehicle %s is no longer in the catalog, a new one takes its place", entry.vehicle))
            table.remove(self.entries, i)
        elseif not busy[entry] then
            table.insert(free, {regular = entry, vehicleEntry = vehicleEntry})
        end
    end
    if #free == 0 then
        return nil
    end

    local choice = free[math.random(#free)]
    local implementEntry = findEntry({catalog.trailers, catalog.implements}, choice.regular.implement)
    if implementEntry ~= nil and (catalog.blockedFiles[implementEntry.filename] or not TrafficCatalog.getFits(choice.vehicleEntry, implementEntry)) then
        implementEntry = nil
    end

    return choice.regular, choice.vehicleEntry, implementEntry
end


-- while there is room the new combination becomes a regular
function TrafficRegulars:add(vehicleEntry, implementEntry)
    if #self.entries >= TrafficRegulars.COUNT then
        return nil
    end

    local entry = {vehicle = vehicleEntry.filename, implement = implementEntry ~= nil and implementEntry.filename or nil}
    table.insert(self.entries, entry)

    return entry
end


function TrafficRegulars:getText()
    local names = {}
    for _, entry in ipairs(self.entries) do
        local name = string.match(entry.vehicle, "([^/]+)%.xml$") or entry.vehicle
        if entry.implement ~= nil then
            name = name .. " + " .. (string.match(entry.implement, "([^/]+)%.xml$") or entry.implement)
        end
        table.insert(names, name)
    end

    return string.format("Regulars (%d of %d): %s", #self.entries, TrafficRegulars.COUNT, #names > 0 and table.concat(names, ", ") or "none yet")
end
