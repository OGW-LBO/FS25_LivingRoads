RoadVehicleProfile = {}
local RoadVehicleProfile_mt = Class(RoadVehicleProfile)

RoadVehicleProfile.CLASSES = {
    {name = "small",    maxWidth = 2.6,       maxLength = 8,         maxSpeed = 50, lateralAcceleration = 2.0},
    {name = "medium",   maxWidth = 3.0,       maxLength = 14,        maxSpeed = 40, lateralAcceleration = 1.6},
    {name = "large",    maxWidth = 3.5,       maxLength = 20,        maxSpeed = 35, lateralAcceleration = 1.3},
    {name = "oversize", maxWidth = math.huge, maxLength = math.huge, maxSpeed = 25, lateralAcceleration = 1.0}
}
RoadVehicleProfile.TRAILER_RADIUS_FACTOR = 0.6
RoadVehicleProfile.DEFAULT_TURN_RADIUS = 6


function RoadVehicleProfile.new(vehicle)
    local self = setmetatable({}, RoadVehicleProfile_mt)

    local rootVehicle = vehicle.rootVehicle or vehicle
    local refNode = rootVehicle:getAIRootNode()

    -- bounding box of the whole combination in the frame of the tractor
    local width, front, back = 0, -math.huge, math.huge
    for _, child in ipairs(rootVehicle.childVehicles or {rootVehicle}) do
        local size = child.size
        if size ~= nil and size.width ~= nil and size.length ~= nil and child.rootNode ~= nil then
            width = math.max(width, size.width)
            for sx = -1, 1, 2 do
                for sz = -1, 1, 2 do
                    local lx = (size.widthOffset or 0) + sx * size.width * 0.5
                    local lz = (size.lengthOffset or 0) + sz * size.length * 0.5
                    local wx, wy, wz = localToWorld(child.rootNode, lx, 0, lz)
                    local _, _, z = worldToLocal(refNode, wx, wy, wz)
                    front = math.max(front, z)
                    back = math.min(back, z)
                end
            end
        end
    end

    if front < back then
        width, front, back = 2.5, 2, -2
    end

    self.width = width
    self.front = front
    self.back = back
    self.length = front - back

    -- anything with own wheels behind the tractor rules out reversing
    self.hasTrailer = false
    for _, child in ipairs(rootVehicle.childVehicles or {}) do
        if child ~= rootVehicle and child.spec_wheels ~= nil and #child.spec_wheels.wheels > 0 then
            self.hasTrailer = true
        end
    end

    local tractorLength = rootVehicle.size ~= nil and rootVehicle.size.length or self.length
    self.trailerLength = math.max(0, self.length - tractorLength)
    self.turnRadius = rootVehicle.maxTurningRadius or RoadVehicleProfile.DEFAULT_TURN_RADIUS
    self.minRadius = math.max(self.turnRadius, self.trailerLength * RoadVehicleProfile.TRAILER_RADIUS_FACTOR)

    for _, class in ipairs(RoadVehicleProfile.CLASSES) do
        if width <= class.maxWidth and self.length <= class.maxLength then
            self.className = class.name
            self.maxSpeed = class.maxSpeed
            self.lateralAcceleration = class.lateralAcceleration
            break
        end
    end

    return self
end


function RoadVehicleProfile:getMaxSpeed(vehicle)
    local speed = self.maxSpeed
    local limit = vehicle:getSpeedLimit(true)
    if limit ~= nil then
        speed = math.min(speed, limit)
    end

    return speed
end


function RoadVehicleProfile:toString()
    return string.format("%s %.1f x %.1f m, trailer %.1f m%s, radius %.1f m", self.className, self.width, self.length,
        self.trailerLength, self.hasTrailer and " (no reversing)" or "", self.minRadius)
end
