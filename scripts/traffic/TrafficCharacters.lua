-- A driver figure in the cab of every neighbour tractor. The game only seats one for a helper
-- with an AI job, the neighbours drive without one. Each machine seats the figure itself, the
-- helper follows from the network id of the tractor, so every player sees the same driver.
-- Not on a dedicated server, nobody looks there.
TrafficCharacters = {}
local TrafficCharacters_mt = Class(TrafficCharacters)

TrafficCharacters.UPDATE_INTERVAL = 1000


function TrafficCharacters.new(traffic)
    local self = setmetatable({}, TrafficCharacters_mt)

    self.traffic = traffic
    -- tractors that got their driver; a player who leaves one takes the figure along for good
    self.seated = {}
    self.updateTime = 0

    return self
end


function TrafficCharacters.getHelper(vehicle)
    local numHelpers = g_helperManager:getNumOfHelpers()
    local id = NetworkUtil.getObjectId(vehicle)
    if numHelpers == nil or numHelpers < 1 or id == nil then
        return nil
    end

    return g_helperManager:getHelperByIndex(id % numHelpers + 1)
end


local function getCanSeat(vehicle)
    local spec = vehicle.spec_enterable
    if spec == nil or spec.vehicleCharacter == nil or vehicle.setVehicleCharacter == nil then
        return false
    end
    if vehicle.getIsSynchronized ~= nil and not vehicle:getIsSynchronized() then
        return false
    end

    return not vehicle:getIsControlled()
end


function TrafficCharacters:seat(vehicle)
    self.seated[vehicle] = true

    local helper = TrafficCharacters.getHelper(vehicle)
    if helper ~= nil and helper.playerStyle ~= nil then
        vehicle:setVehicleCharacter(helper.playerStyle)
    end
end


function TrafficCharacters:update(dt)
    self.updateTime = self.updateTime - dt
    if self.updateTime > 0 then
        return
    end
    self.updateTime = TrafficCharacters.UPDATE_INTERVAL

    for vehicle in pairs(self.seated) do
        if vehicle.isDeleted then
            self.seated[vehicle] = nil
        end
    end

    local farmId = self.traffic.farmId
    if farmId == nil or g_helperManager == nil then
        return
    end

    for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
        if not self.seated[vehicle] and TrafficFarm.getIsNeighbourTractor(vehicle, farmId) and getCanSeat(vehicle) then
            self:seat(vehicle)
        end
    end
end
