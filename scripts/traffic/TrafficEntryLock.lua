-- What belongs to the spectator farm is open to every player. Neighbour vehicles that ended up
-- there are locked in multiplayer, as those of any other farm. The client does not offer to get
-- in, the server turns down what still arrives, like the change over from a passenger seat.
TrafficEntryLock = {}


function TrafficEntryLock.getIsLocked(vehicle)
    local traffic = TrafficData.instance

    return traffic ~= nil and traffic.farmId == FarmManager.SPECTATOR_FARM_ID
        and g_currentMission.missionDynamicInfo.isMultiplayer
        and TrafficFarm.getIsNeighbourVehicle(vehicle, traffic.farmId)
end


local function getIsEnterable(vehicle, superFunc, ...)
    if TrafficEntryLock.getIsLocked(vehicle) then
        return false
    end

    return superFunc(vehicle, ...)
end


-- out of reach of the player, so the key for getting in is not shown
local function getDistanceToNode(vehicle, superFunc, baseFunc, node, ...)
    if TrafficEntryLock.getIsLocked(vehicle) then
        return baseFunc(vehicle, node, ...)
    end

    return superFunc(vehicle, baseFunc, node, ...)
end


local function runEnterRequest(event, superFunc, connection, ...)
    local vehicle = event.object
    if vehicle ~= nil and TrafficEntryLock.getIsLocked(vehicle) then
        print(string.format("[LivingRoads] A player may not drive %s, it belongs to the neighbours", vehicle:getName()))
        return
    end

    return superFunc(event, connection, ...)
end


-- the vehicle types copy the functions of the specializations right after the validation
function TrafficEntryLock.install()
    if TrafficEntryLock.isInstalled then
        return
    end
    TrafficEntryLock.isInstalled = true

    Enterable.getIsEnterable = Utils.overwrittenFunction(Enterable.getIsEnterable, getIsEnterable)
    Enterable.getDistanceToNode = Utils.overwrittenFunction(Enterable.getDistanceToNode, getDistanceToNode)
    VehicleEnterRequestEvent.run = Utils.overwrittenFunction(VehicleEnterRequestEvent.run, runEnterRequest)
end


TypeManager.validateTypes = Utils.prependedFunction(TypeManager.validateTypes, TrafficEntryLock.install)
