-- Which vehicles and implements of the shop may go on the road as neighbour traffic
TrafficCatalog = {}
local TrafficCatalog_mt = Class(TrafficCatalog)

TrafficCatalog.MIN_SPEED = 30
TrafficCatalog.TRAILER_CAPACITY = {[0] = 0, 4000, 8000, 15000}
TrafficCatalog.TRAILER_WEIGHT = {[0] = 0, 2000, 4000, 6000}
-- on a tight map the largest trailers stay at home
TrafficCatalog.TIGHT_MAP_TRAILER_SIZE = 2
TrafficCatalog.TRAILER_WEIGHT_FACTOR = 1.5
TrafficCatalog.IMPLEMENT_MAX_WEIGHT = 3000
TrafficCatalog.IMPLEMENT_WEIGHT_FACTOR = 0.5
TrafficCatalog.IMPLEMENT_NO_WIDTH_WEIGHT = 1000
TrafficCatalog.IMPLEMENT_WIDTH_PER_TON = 1.2
TrafficCatalog.IMPLEMENT_MIN_WIDTH = 3
TrafficCatalog.IMPLEMENT_MAX_WIDTH = 6
-- nothing behind the tractor may be wider than this, measured in widths of the tractor
TrafficCatalog.WIDTH_FACTOR = 1.5
-- a hopper on the three-point linkage, filled up with about a kilogram per litre
TrafficCatalog.MOUNTED_WEIGHT_FACTOR = 0.6

TrafficCatalog.IMPLEMENT_CATEGORIES = {
    TEDDERS = true, WINDROWERS = true, MOWERS = true, PLOWS = true, POWERHARROWS = true,
    ROLLERS = true, MULCHERS = true, SUBSOILERS = true, GRASSLANDCARE = true,
}
TrafficCatalog.TRAILER_CATEGORIES = {
    TRAILERS = true, TRAILERSFLATBED = true, SLURRYTANKS = true, BARRELS = true,
    MANURESPREADERS = true, FERTILIZERSPREADERS = true, ANIMALTRANSPORT = true,
}
TrafficCatalog.BLOCKED_CATEGORIES = {
    TRAILERSSEMI = true, LOWLOADERS = true, TRAILERSCHANGINGSYSTEM = true, AUGERWAGONS = true,
    LOADERWAGONS = true, FORAGEMIXERS = true, WOODTRANSPORT = true, SUGARCANETRANSPORT = true,
    COTTONTRANSPORT = true, BEETLOADING = true, SILOCOMPACTION = true,
}
TrafficCatalog.WATER_WORDS = {"boat", "ship", "ferry", "barge", "vessel", "aquaculture", "maritime", "fishing"}
-- reading the shop data of all items at once stops the game for seconds, it is read ahead
-- this long per frame right after the road network is built
TrafficCatalog.WARM_UP_SLICE = 0.008


function TrafficCatalog.new()
    local self = setmetatable({}, TrafficCatalog_mt)

    self.vehicles = {}
    self.trailers = {}
    self.implements = {}
    -- files that turned out unable to drive on their own, for this session
    self.blockedFiles = {}
    self.isBuilt = false
    self.isWarm = false
    self.warmIndex = 1

    return self
end


local function getSpecs(item)
    if item.specs == nil then
        -- the shop fills the specs only when it is opened, on a dedicated server never
        StoreItemUtil.loadSpecsFromXML(item)
    end

    return item.specs or {}
end


local function getPositive(value)
    value = tonumber(value)
    if value ~= nil and value > 0 then
        return value
    end

    return nil
end


local function getWeight(item)
    if getSpecs(item).weight == nil then
        return nil
    end

    local tons = getPositive(Vehicle.getSpecValueWeight(item, nil, nil, nil, true, false))
    return tons ~= nil and tons * 1000 or nil
end


local function getCapacity(item)
    if getSpecs(item).capacity == nil then
        return nil
    end

    local a, b = FillUnit.getSpecValueCapacity(item, nil, nil, nil, true, true)
    return getPositive(math.max(tonumber(a) or 0, tonumber(b) or 0))
end


local function getNeededPower(item)
    local neededPower = getSpecs(item).neededPower
    if type(neededPower) == "table" then
        return getPositive(neededPower.base)
    end

    return getPositive(neededPower)
end


local function getWorkingWidth(item)
    local specs = getSpecs(item)
    local width
    if type(specs.workingWidth) == "table" then
        width = getPositive(specs.workingWidth.width)
    else
        width = getPositive(specs.workingWidth)
    end

    if width == nil and type(specs.workingWidthConfig) == "table" then
        for _, list in pairs(specs.workingWidthConfig) do
            for _, entry in pairs(list) do
                local entryWidth = type(entry) == "table" and getPositive(entry.width) or nil
                if entryWidth ~= nil and (width == nil or entryWidth > width) then
                    width = entryWidth
                end
            end
        end
    end

    return width
end


local function getIsInCategories(item, categories)
    if categories[item.categoryName] then
        return true
    end
    for _, name in ipairs(item.categoryNames or {}) do
        if categories[name] then
            return true
        end
    end

    return false
end


local function getIsWaterVehicle(filename)
    filename = string.lower(filename)
    for _, word in ipairs(TrafficCatalog.WATER_WORDS) do
        if string.find(filename, word, 1, true) ~= nil then
            return true
        end
    end

    return false
end


-- an item whose shop data the catalog reads, whatever vehicle classes are switched on
local function getIsCandidate(item)
    local filename = item.xmlFilename
    if filename == nil or item.bundleInfo ~= nil or getIsWaterVehicle(filename) or getIsInCategories(item, TrafficCatalog.BLOCKED_CATEGORIES) then
        return false
    end
    for _, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        if item.categoryName == category.name then
            return true
        end
    end

    return getIsInCategories(item, TrafficCatalog.IMPLEMENT_CATEGORIES) or getIsInCategories(item, TrafficCatalog.TRAILER_CATEGORIES)
end


-- reads the shop data a little per frame, the catalog is then built without a stop
function TrafficCatalog:updateWarmUp()
    local items = g_storeManager:getItems()
    local deadline = getTimeSec() + TrafficCatalog.WARM_UP_SLICE
    local index = self.warmIndex
    while index <= #items do
        local item = items[index]
        index = index + 1
        if getIsCandidate(item) and item.specs == nil then
            getSpecs(item)
            TrafficDimensions.get(item.xmlFilename)
            if getTimeSec() >= deadline then
                break
            end
        end
    end
    self.warmIndex = index

    if index > #items then
        self.isWarm = true
        print(string.format("[LivingRoads] Shop data of %d items read for the traffic catalog", #items))
    end
end


function TrafficCatalog:build(settings, waypoints)
    self.vehicles = {}
    self.trailers = {}
    self.implements = {}

    local isTightMap = settings:get("engeMap")
    local enabledCategories = {}
    for index, category in ipairs(TrafficWaypoints.VEHICLE_CATEGORIES) do
        enabledCategories[category.name] = waypoints.vehicleCategories[index]
    end
    if isTightMap then
        enabledCategories.TRACTORSL = false
    end

    local trailerSize = settings:get("trafficTrailerSize")
    if isTightMap then
        trailerSize = math.min(trailerSize, TrafficCatalog.TIGHT_MAP_TRAILER_SIZE)
    end
    local maxCapacity = TrafficCatalog.TRAILER_CAPACITY[trailerSize]
    local maxTrailerWeight = TrafficCatalog.TRAILER_WEIGHT[trailerSize]

    for _, item in ipairs(g_storeManager:getItems()) do
        local filename = item.xmlFilename
        if filename ~= nil and item.bundleInfo == nil and not self.blockedFiles[filename] and not getIsWaterVehicle(filename)
            and not getIsInCategories(item, TrafficCatalog.BLOCKED_CATEGORIES) then

            if enabledCategories[item.categoryName] then
                local maxSpeed = getPositive(getSpecs(item).maxSpeed)
                local dimensions = TrafficDimensions.get(filename)
                -- a motorbike turns far less than its steering angle says and leaves the road
                if (maxSpeed == nil or maxSpeed >= TrafficCatalog.MIN_SPEED) and not dimensions.isMotorbike then
                    table.insert(self.vehicles, {
                        filename = filename,
                        category = item.categoryName,
                        weight = getWeight(item),
                        power = getPositive(getSpecs(item).power),
                        bodyWidth = dimensions.width,
                    })
                end
            elseif trailerSize > 0 then
                self:addImplement(item, maxCapacity, maxTrailerWeight)
            end
        end
    end

    self.isBuilt = true
    print(string.format("[LivingRoads] Traffic catalog: %d vehicles, %d trailers, %d implements (trailer size %d%s)",
        #self.vehicles, #self.trailers, #self.implements, trailerSize, isTightMap and ", tight map" or ""))
end


function TrafficCatalog:addImplement(item, maxCapacity, maxTrailerWeight)
    -- the shop data of anything else is never needed
    if not getIsInCategories(item, TrafficCatalog.IMPLEMENT_CATEGORIES) and not getIsInCategories(item, TrafficCatalog.TRAILER_CATEGORIES) then
        return
    end

    local weight = getWeight(item)
    local capacity = getCapacity(item)
    local dimensions = TrafficDimensions.get(item.xmlFilename)
    local entry = {filename = item.xmlFilename, weight = weight, neededPower = getNeededPower(item), bodyWidth = dimensions.width}

    if getIsInCategories(item, TrafficCatalog.IMPLEMENT_CATEGORIES) then
        local width = getWorkingWidth(item)
        if capacity == nil and weight ~= nil and weight <= TrafficCatalog.IMPLEMENT_MAX_WEIGHT
            and (width ~= nil or weight <= TrafficCatalog.IMPLEMENT_NO_WIDTH_WEIGHT) then
            entry.width = width
            table.insert(self.implements, entry)
        end
    elseif getIsInCategories(item, TrafficCatalog.TRAILER_CATEGORIES) then
        if (capacity == nil or capacity <= maxCapacity) and weight ~= nil and weight <= maxTrailerWeight then
            entry.isTrailer = true
            if dimensions.isMounted then
                entry.mountedWeight = weight + (capacity or 0)
            end
            table.insert(self.trailers, entry)
        end
    end
end


-- the tractor needs the power, must not be pushed around by the weight behind it and must not
-- disappear in front of something far wider than itself
function TrafficCatalog.getFits(vehicle, entry)
    if entry.neededPower ~= nil and vehicle.power ~= nil and entry.neededPower > vehicle.power then
        return false
    end
    if entry.bodyWidth ~= nil and vehicle.bodyWidth ~= nil and entry.bodyWidth > vehicle.bodyWidth * TrafficCatalog.WIDTH_FACTOR then
        return false
    end
    -- trailers and implements in the lists always have a weight
    if vehicle.weight == nil then
        return true
    end

    if entry.mountedWeight ~= nil then
        return entry.mountedWeight <= vehicle.weight * TrafficCatalog.MOUNTED_WEIGHT_FACTOR
    end
    if entry.isTrailer then
        return entry.weight <= vehicle.weight * TrafficCatalog.TRAILER_WEIGHT_FACTOR
    end

    if entry.weight > vehicle.weight * TrafficCatalog.IMPLEMENT_WEIGHT_FACTOR then
        return false
    end
    local maxWidth = math.clamp(vehicle.weight / 1000 * TrafficCatalog.IMPLEMENT_WIDTH_PER_TON, TrafficCatalog.IMPLEMENT_MIN_WIDTH, TrafficCatalog.IMPLEMENT_MAX_WIDTH)

    return entry.width == nil or entry.width <= maxWidth
end


function TrafficCatalog:pickVehicle()
    if #self.vehicles == 0 then
        return nil
    end

    return self.vehicles[math.random(#self.vehicles)]
end


-- only implements and trailers pulled behind, the front stays free
function TrafficCatalog:pickImplement(vehicle)
    if not string.find(vehicle.category, "TRACTORS", 1, true) then
        return nil
    end

    local candidates = {}
    for _, list in ipairs({self.trailers, self.implements}) do
        for _, entry in ipairs(list) do
            if not self.blockedFiles[entry.filename] and TrafficCatalog.getFits(vehicle, entry) then
                table.insert(candidates, entry)
            end
        end
    end
    if #candidates == 0 then
        return nil
    end

    return candidates[math.random(#candidates)]
end


function TrafficCatalog:blockFile(filename, reason)
    if not self.blockedFiles[filename] then
        self.blockedFiles[filename] = true
        print(string.format("[LivingRoads] %s left out of the traffic: %s", filename, reason))
    end
    self.isBuilt = false
end
