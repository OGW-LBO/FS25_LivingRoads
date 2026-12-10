-- The neighbour vehicles belong to a farm without players. It is chosen once per session on
-- the server, the clients learn it with the settings sync and hide those vehicles on the map.
TrafficFarm = {}

TrafficFarm.MAX_FARM_ID = 16


local function getFarmInfo(farmId)
    local farm = g_farmManager:getFarmById(farmId)
    if type(farm) ~= "table" then
        return nil
    end

    local info = {farmId = farmId, name = tostring(farm.name), hasPlayers = false, isKnown = false, numFarmlands = 0, numPlaceables = 0}
    for _, listName in ipairs({"players", "userIds", "activeUsers"}) do
        local list = farm[listName]
        if type(list) == "table" then
            info.isKnown = true
            if next(list) ~= nil then
                info.hasPlayers = true
            end
        end
    end

    local farmlands = g_farmlandManager:getOwnedFarmlandIdsByFarmId(farmId)
    if type(farmlands) == "table" then
        info.numFarmlands = #farmlands
    end
    for _, placeable in ipairs(g_currentMission.placeableSystem.placeables) do
        if placeable:getOwnerFarmId() == farmId then
            info.numPlaceables = info.numPlaceables + 1
        end
    end

    return info
end


-- the farm from the server config, else an empty farm, else any farm without players. A single
-- player game often has no second farm, then the spectator farm owns the vehicles: the drives
-- need no helper job and so no farm that pays for one.
function TrafficFarm.resolve(configFarmId)
    local ownFarmId
    if g_currentMission.getFarmId ~= nil then
        ownFarmId = g_currentMission:getFarmId()
    end

    local candidates = {}
    for farmId = 1, TrafficFarm.MAX_FARM_ID do
        if farmId ~= FarmManager.SPECTATOR_FARM_ID and farmId ~= ownFarmId then
            local info = getFarmInfo(farmId)
            if info ~= nil and info.isKnown and not info.hasPlayers then
                table.insert(candidates, info)
            end
        end
    end

    local chosen, reason
    for _, info in ipairs(candidates) do
        if info.farmId == configFarmId then
            chosen, reason = info, "server config"
        end
    end
    if chosen == nil and configFarmId > 0 then
        print(string.format("[LivingRoads] Warning: farm %d from the server config is missing or has players", configFarmId))
    end
    if chosen == nil then
        for _, info in ipairs(candidates) do
            if info.numFarmlands == 0 and info.numPlaceables == 0 then
                chosen, reason = info, "empty farm"
            end
        end
    end
    if chosen == nil and #candidates > 0 then
        chosen, reason = candidates[#candidates], "farm without players"
    end

    if chosen == nil then
        print("[LivingRoads] No farm without players, the neighbour vehicles belong to the spectator farm")
        return FarmManager.SPECTATOR_FARM_ID
    end

    print(string.format("[LivingRoads] Neighbour farm %d '%s' (%s, %d farmlands, %d buildings)",
        chosen.farmId, chosen.name, reason, chosen.numFarmlands, chosen.numPlaceables))

    return chosen.farmId
end


-- the tractors of the neighbour farm, implements ride along with them
function TrafficFarm.getIsNeighbourTractor(vehicle, farmId)
    return not vehicle.isDeleted and (vehicle.rootVehicle == nil or vehicle.rootVehicle == vehicle)
        and vehicle.spec_motorized ~= nil and vehicle:getOwnerFarmId() == farmId
end


function TrafficFarm.getIsNeighbourHotspot(hotspot)
    local traffic = TrafficData.instance
    if traffic == nil or traffic.farmId == nil then
        return false
    end

    local vehicle = hotspot.vehicle
    if hotspot.getVehicle ~= nil then
        vehicle = hotspot:getVehicle()
    end
    if type(vehicle) ~= "table" or vehicle.getOwnerFarmId == nil then
        return false
    end
    vehicle = vehicle.rootVehicle or vehicle

    return vehicle:getOwnerFarmId() == traffic.farmId
end


local function drawHotspot(map, superFunc, hotspot, ...)
    if hotspot ~= nil and TrafficFarm.getIsNeighbourHotspot(hotspot) then
        return
    end

    return superFunc(map, hotspot, ...)
end


-- minimap and big map both draw through IngameMap.drawHotspot
function TrafficFarm.installMapHook()
    if TrafficFarm.isMapHooked or IngameMap == nil or IngameMap.drawHotspot == nil then
        return
    end

    IngameMap.drawHotspot = Utils.overwrittenFunction(IngameMap.drawHotspot, drawHotspot)
    TrafficFarm.isMapHooked = true
end
