-- The neighbour combinations on the map, for admins who want to find and watch them. Shown with
-- lrDebug on the host or with lrTrafficMap on any machine, never to other players. The clients
-- know the neighbour farm from the settings sync, so this works without the server's pool.
TrafficMapRigs = {}
local TrafficMapRigs_mt = Class(TrafficMapRigs)

TrafficMapRigs.UPDATE_INTERVAL = 500
TrafficMapRigs.ICON_SIZE = 26

local RigHotspot = nil


local function getHotspotClass()
    if RigHotspot ~= nil or MapHotspot == nil then
        return RigHotspot
    end

    RigHotspot = {}
    local RigHotspot_mt = Class(RigHotspot, MapHotspot)

    function RigHotspot.new()
        local hotspot = MapHotspot.new(RigHotspot_mt)

        hotspot.width, hotspot.height = getNormalizedScreenValues(TrafficMapRigs.ICON_SIZE, TrafficMapRigs.ICON_SIZE)
        hotspot.icon = g_overlayManager:createOverlay("mapHotspots.other", 0, 0, hotspot.width, hotspot.height)
        hotspot:setColor(0.1, 0.8, 1.0)
        hotspot:setVisible(true)

        return hotspot
    end

    function RigHotspot:getCategory()
        return MapHotspot.CATEGORY_OTHER
    end

    return RigHotspot
end


function TrafficMapRigs.new(traffic)
    local self = setmetatable({}, TrafficMapRigs_mt)

    self.traffic = traffic
    self.isSwitchedOn = false
    -- vehicle -> hotspot
    self.hotspots = {}
    self.updateTime = 0

    return self
end


function TrafficMapRigs:delete()
    for vehicle in pairs(self.hotspots) do
        self:removeHotspot(vehicle)
    end
end


function TrafficMapRigs:toggle()
    self.isSwitchedOn = not self.isSwitchedOn

    return "Neighbour combinations on the map " .. (self.isSwitchedOn and "on" or "off")
end


function TrafficMapRigs:getIsShown()
    local traffic = self.traffic
    if traffic.farmId == nil or not (traffic.isServer or g_currentMission.isMasterUser) then
        return false
    end

    return self.isSwitchedOn or (traffic.isServer and LivingRoads.debug)
end


function TrafficMapRigs:removeHotspot(vehicle)
    local hotspot = self.hotspots[vehicle]
    g_currentMission:removeMapHotspot(hotspot)
    hotspot:delete()
    self.hotspots[vehicle] = nil
end


-- the tractors of the neighbour farm, implements ride along with them
local function getIsNeighbourTractor(vehicle, farmId)
    return not vehicle.isDeleted and (vehicle.rootVehicle == nil or vehicle.rootVehicle == vehicle)
        and vehicle.spec_motorized ~= nil and vehicle:getOwnerFarmId() == farmId
end


function TrafficMapRigs:update(dt)
    self.updateTime = self.updateTime - dt
    if self.updateTime > 0 then
        return
    end
    self.updateTime = TrafficMapRigs.UPDATE_INTERVAL

    local hotspotClass = getHotspotClass()
    local isShown = hotspotClass ~= nil and self:getIsShown()

    local seen = {}
    if isShown then
        for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
            if getIsNeighbourTractor(vehicle, self.traffic.farmId) then
                seen[vehicle] = true
                local hotspot = self.hotspots[vehicle]
                if hotspot == nil then
                    hotspot = hotspotClass.new()
                    g_currentMission:addMapHotspot(hotspot)
                    self.hotspots[vehicle] = hotspot
                end
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                hotspot:setWorldPosition(x, z)
            end
        end
    end

    for vehicle in pairs(self.hotspots) do
        if not seen[vehicle] then
            self:removeHotspot(vehicle)
        end
    end
end
