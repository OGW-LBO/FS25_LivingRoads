-- The neighbour farm's own vehicles: a few tractors that come back again and again, each time
-- with whatever implement fits or alone, like on a farm. The first ones sent out become the
-- regulars, the savegame keeps them. At most half of the traffic are regulars, the rest are
-- strangers.
-- Server only.
TrafficRegulars = {}
local TrafficRegulars_mt = Class(TrafficRegulars)

TrafficRegulars.FILENAME = "NachbarFelderRegulars.xml"
TrafficRegulars.XML_ROOT = "NachbarFelderRegulars"
TrafficRegulars.COUNT = 3


function TrafficRegulars.new()
    local self = setmetatable({}, TrafficRegulars_mt)

    -- {vehicle = filename}
    self.entries = {}
    self.wasLastRegular = false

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
        table.insert(self.entries, {vehicle = vehicle})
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


-- whether the next combination may be a regular: half of the target count, rounded down. With
-- room for one combination only, regulars and strangers take turns.
function TrafficRegulars:getHasRoom(rigs, targetCount)
    if targetCount <= 1 and self.wasLastRegular then
        return false
    end

    local count = 0
    for _, rig in ipairs(rigs) do
        if rig.regular ~= nil then
            count = count + 1
        end
    end

    return count < math.max(1, math.floor(targetCount * 0.5))
end


-- a regular that is not on the road or parked right now, with its catalog entry. A regular whose
-- vehicle left the catalog gives its place to the next new one, as long as one is missing a new
-- one comes first.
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
    if #free == 0 or #self.entries < TrafficRegulars.COUNT then
        return nil
    end

    local choice = free[math.random(#free)]

    return choice.regular, choice.vehicleEntry
end


-- while there is room the new combination becomes a regular
function TrafficRegulars:add(vehicleEntry)
    if #self.entries >= TrafficRegulars.COUNT then
        return nil
    end

    local entry = {vehicle = vehicleEntry.filename}
    table.insert(self.entries, entry)

    return entry
end


function TrafficRegulars:getText()
    local names = {}
    for _, entry in ipairs(self.entries) do
        table.insert(names, string.match(entry.vehicle, "([^/]+)%.xml$") or entry.vehicle)
    end

    return string.format("Regulars (%d of %d): %s", #self.entries, TrafficRegulars.COUNT, #names > 0 and table.concat(names, ", ") or "none yet")
end
