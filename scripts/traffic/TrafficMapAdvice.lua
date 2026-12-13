-- The traffic settings that suit the map. The road network is measured once per map and kept in
-- the mod settings; the number of combinations and their size follow from it. With "automatic"
-- on they replace the values set by hand, else the settings page only shows them as a suggestion.
-- Server only, the clients get the values with the settings.
TrafficMapAdvice = {}
local TrafficMapAdvice_mt = Class(TrafficMapAdvice)

TrafficMapAdvice.FILENAME = "LivingRoadsMapProfile"
TrafficMapAdvice.XML_ROOT = "LivingRoadsMapProfile"
-- goes up when the measuring changes, older files are measured anew
TrafficMapAdvice.VERSION = 1
TrafficMapAdvice.CHECK_INTERVAL = 5000
TrafficMapAdvice.FIELDS = {
    "terrainSize", "numSplines", "laneLength", "wideLength", "narrowLength", "narrowShare", "tightPerKm", "blockedShare",
}

-- km of road per combination, single-lane roads take fewer: every encounter costs time there
TrafficMapAdvice.WIDE_KM = 2.5
TrafficMapAdvice.NARROW_KM = 4
-- bends and blocked junctions slow everybody down and cause waiting
TrafficMapAdvice.TIGHT_COST = 0.02
TrafficMapAdvice.BLOCKED_COST = 2
TrafficMapAdvice.MAX_COST = 0.2
-- the cars of the game need room as well
TrafficMapAdvice.GAME_TRAFFIC_FACTOR = 0.7
TrafficMapAdvice.MAX_PER_SQUARE_KM = 2.5
TrafficMapAdvice.MIN_LIMIT = 2
TrafficMapAdvice.MAX_LIMIT = 12

TrafficMapAdvice.NARROW_MAP_SHARE = 0.35
TrafficMapAdvice.WINDING_MAP_BENDS = 4
TrafficMapAdvice.BLOCKED_MAP_SHARE = 0.15
-- percent of the tractors that tow something, by trailer size
TrafficMapAdvice.TRAILER_CHANCE = {30, 40, 50}


function TrafficMapAdvice.new(traffic)
    local self = setmetatable({}, TrafficMapAdvice_mt)

    self.traffic = traffic
    self.profile = nil
    self.checkTime = 0
    self.hasGameTraffic = nil

    return self
end


function TrafficMapAdvice.getFilename()
    return string.format("%s_%s.xml", TrafficMapAdvice.FILENAME, TrafficFiles.getMapId() or "map")
end


-- returns the values for the map as the settings know them
function TrafficMapAdvice.getValues(profile, hasGameTraffic)
    local limit = profile.wideLength / TrafficMapAdvice.WIDE_KM + profile.narrowLength / TrafficMapAdvice.NARROW_KM
    limit = limit * (1 - math.min(TrafficMapAdvice.MAX_COST, profile.tightPerKm * TrafficMapAdvice.TIGHT_COST))
    limit = limit * (1 - math.min(TrafficMapAdvice.MAX_COST, profile.blockedShare * TrafficMapAdvice.BLOCKED_COST))

    local area = (profile.terrainSize / 1000) ^ 2
    limit = math.min(limit, area * TrafficMapAdvice.MAX_PER_SQUARE_KM)
    if hasGameTraffic then
        limit = limit * TrafficMapAdvice.GAME_TRAFFIC_FACTOR
    end

    local isNarrow = profile.narrowShare > TrafficMapAdvice.NARROW_MAP_SHARE
    local isWinding = profile.tightPerKm > TrafficMapAdvice.WINDING_MAP_BENDS
    local trailerSize = 3
    if isNarrow and (isWinding or profile.blockedShare > TrafficMapAdvice.BLOCKED_MAP_SHARE) then
        trailerSize = 1
    elseif isNarrow or isWinding then
        trailerSize = 2
    end

    return {
        trafficLimit = math.clamp(math.floor(limit + 0.5), TrafficMapAdvice.MIN_LIMIT, TrafficMapAdvice.MAX_LIMIT),
        trafficTrailerSize = trailerSize,
        engeMap = isNarrow,
        trailerChance = TrafficMapAdvice.TRAILER_CHANCE[trailerSize],
    }
end


function TrafficMapAdvice:load(path)
    local xmlFile = TrafficFiles.loadXML(path, "livingRoadsMapProfile")
    if xmlFile == nil then
        return nil
    end

    local profile = {}
    if getXMLInt(xmlFile, TrafficMapAdvice.XML_ROOT .. "#version") ~= TrafficMapAdvice.VERSION then
        profile = nil
    else
        for _, field in ipairs(TrafficMapAdvice.FIELDS) do
            local value = getXMLFloat(xmlFile, TrafficMapAdvice.XML_ROOT .. ".profile#" .. field)
            if value == nil then
                profile = nil
                break
            end
            profile[field] = value
        end
    end
    delete(xmlFile)

    return profile
end


function TrafficMapAdvice:save(path)
    local root = TrafficMapAdvice.XML_ROOT
    local xmlFile = TrafficFiles.createXML(path, "livingRoadsMapProfile", root)
    if xmlFile == nil then
        return
    end

    setXMLInt(xmlFile, root .. "#version", TrafficMapAdvice.VERSION)
    for _, field in ipairs(TrafficMapAdvice.FIELDS) do
        setXMLFloat(xmlFile, root .. ".profile#" .. field, self.profile[field])
    end
    saveXMLFile(xmlFile)
    delete(xmlFile)
end


-- the stored profile if it still fits, else the network is measured
function TrafficMapAdvice:findProfile()
    local network = LivingRoads.roadNetwork
    local terrainSize = g_currentMission.terrainSize or 2048
    local path = self.traffic.directory .. TrafficMapAdvice.getFilename()

    local profile = self:load(path)
    if profile ~= nil and RoadMapProfile.getIsFor(profile, network, terrainSize) then
        self.profile = profile
        print("[LivingRoads] Map profile loaded: " .. RoadMapProfile.getText(profile))
        return
    end

    self.profile = RoadMapProfile.measure(network, terrainSize)
    if self.profile ~= nil then
        self:save(path)
        print("[LivingRoads] Map measured: " .. RoadMapProfile.getText(self.profile))
    end
end


-- once the network is ready, and again when the traffic of the game is switched on or off
function TrafficMapAdvice:update(dt)
    self.checkTime = self.checkTime - dt
    if self.checkTime > 0 or not LivingRoads.roadNetwork:getIsReady() then
        return
    end
    self.checkTime = TrafficMapAdvice.CHECK_INTERVAL

    if self.profile == nil then
        self:findProfile()
    end
    local hasGameTraffic = RoadGameTraffic.getIsActive()
    if self.profile == nil or hasGameTraffic == self.hasGameTraffic then
        return
    end

    self.hasGameTraffic = hasGameTraffic
    local values = TrafficMapAdvice.getValues(self.profile, hasGameTraffic)
    self.traffic:applyMapValues(values)
    print(string.format("[LivingRoads] Suited to this map: %d combinations, trailer size %d, %s, traffic of the game %s (%s)", values.trafficLimit,
        values.trafficTrailerSize, values.engeMap and "narrow map" or "wide map", hasGameTraffic and "on" or "off",
        self.traffic.settings:get("automatik") and "in use" or "suggestion only"))
end
