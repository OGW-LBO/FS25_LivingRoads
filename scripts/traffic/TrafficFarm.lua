-- The neighbour vehicles belong to an empty farm, one without players, land and buildings, or to
-- the spectator farm. The server chooses it and moves them away as soon as the farm is no longer
-- empty. The clients learn it with the settings sync and hide those vehicles on the map.
TrafficFarm = {}

TrafficFarm.MAX_FARM_ID = 16


-- a farm that does not tell its players counts as used
local function getHasPlayers(farmId, farm)
    local isKnown = false
    for _, listName in ipairs({"players", "userIds", "activeUsers"}) do
        local list = farm[listName]
        if type(list) == "table" then
            isKnown = true
            if next(list) ~= nil then
                return true
            end
        end
    end

    local playerSystem = g_currentMission.playerSystem
    for _, player in pairs(playerSystem ~= nil and playerSystem.players or {}) do
        if player.farmId == farmId then
            return true
        end
    end

    return not isKnown
end


-- why the neighbours cannot use a farm, nil for an empty one
function TrafficFarm.getReasonAgainst(farmId)
    local farm = g_farmManager:getFarmById(farmId)
    if type(farm) ~= "table" then
        return "does not exist"
    end
    if getHasPlayers(farmId, farm) or g_currentMission.getFarmId ~= nil and g_currentMission:getFarmId() == farmId then
        return "has players"
    end

    local farmlands = g_farmlandManager:getOwnedFarmlandIdsByFarmId(farmId)
    if type(farmlands) == "table" and #farmlands > 0 then
        return "owns land"
    end
    for _, placeable in ipairs(g_currentMission.placeableSystem.placeables) do
        if placeable:getOwnerFarmId() == farmId then
            return "owns buildings"
        end
    end

    return nil
end


-- the farm from the server config if it is empty, else any empty farm, else the spectator farm:
-- the drives need no helper job and so no farm that pays for one
function TrafficFarm.resolve(configFarmId)
    if configFarmId > 0 then
        local reason = TrafficFarm.getReasonAgainst(configFarmId)
        if reason == nil then
            print(string.format("[LivingRoads] Neighbour farm %d (server config)", configFarmId))
            return configFarmId
        end
        print(string.format("[LivingRoads] Warning: farm %d from the server config is not used, it %s", configFarmId, reason))
    end

    for farmId = TrafficFarm.MAX_FARM_ID, 1, -1 do
        if farmId ~= FarmManager.SPECTATOR_FARM_ID and TrafficFarm.getReasonAgainst(farmId) == nil then
            print(string.format("[LivingRoads] Neighbour farm %d (empty farm)", farmId))
            return farmId
        end
    end

    print("[LivingRoads] No empty farm, the neighbour vehicles belong to the spectator farm")
    return FarmManager.SPECTATOR_FARM_ID
end


-- hands all neighbour vehicles to another farm, also those a player took over; returns how many
function TrafficFarm.moveVehicles(fromFarmId, toFarmId)
    local count = 0
    for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle.isLivingRoadsVehicle and not vehicle.isDeleted and vehicle:getOwnerFarmId() == fromFarmId then
            vehicle:setOwnerFarmId(toFarmId)
            count = count + 1
        end
    end

    return count
end


-- trains and other things of nobody belong to the spectator farm as well, the neighbours drive
-- borrowed vehicles
function TrafficFarm.getIsNeighbourVehicle(vehicle, farmId)
    return vehicle.propertyState == VehiclePropertyState.MISSION and vehicle:getOwnerFarmId() == farmId
end


-- the tractors of the neighbour farm, implements ride along with them
function TrafficFarm.getIsNeighbourTractor(vehicle, farmId)
    return not vehicle.isDeleted and (vehicle.rootVehicle == nil or vehicle.rootVehicle == vehicle)
        and vehicle.spec_motorized ~= nil and TrafficFarm.getIsNeighbourVehicle(vehicle, farmId)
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

    return TrafficFarm.getIsNeighbourVehicle(vehicle, traffic.farmId)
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
