-- Headlights during a drive, the way the game has them for its helpers: on after sunset and in
-- rain. Which lights come on is up to the vehicle, its automatic lights. The server hands the
-- state on to the implement and to every player by itself. Server only.
RoadLights = {}
local RoadLights_mt = Class(RoadLights)

RoadLights.INTERVAL = 3000
-- the rain the combine already warns of
RoadLights.RAIN_SCALE = 0.02


function RoadLights.new(vehicle)
    local self = setmetatable({}, RoadLights_mt)

    self.vehicle = vehicle
    self.timer = 0
    -- nil until the drive has switched the lights once
    self.isOn = nil

    return self
end


function RoadLights.getIsNeeded()
    local environment = g_currentMission.environment
    if environment == nil then
        return false
    end
    if not environment.isSunOn then
        return true
    end

    local weather = environment.weather
    return weather ~= nil and weather.getRainFallScale ~= nil and weather:getRainFallScale() >= RoadLights.RAIN_SCALE
end


function RoadLights:update(dt)
    self.timer = self.timer - dt
    if self.timer > 0 then
        return
    end
    self.timer = RoadLights.INTERVAL

    local vehicle = self.vehicle
    if vehicle.updateAutomaticLights == nil then
        return
    end

    local isNeeded = RoadLights.getIsNeeded()
    if isNeeded ~= self.isOn then
        self.isOn = isNeeded
        vehicle:updateAutomaticLights(isNeeded, false)
    end
end


-- as the game does when its helper is done: off, unless someone sits in the vehicle
function RoadLights:switchOff()
    local vehicle = self.vehicle
    if self.isOn == nil or vehicle.isDeleted or vehicle.setLightsTypesMask == nil then
        return
    end
    self.isOn = nil
    if vehicle.getIsControlled ~= nil and vehicle:getIsControlled() then
        return
    end

    vehicle:setLightsTypesMask(0)
end
