RoadVehicleProfile = {}
local RoadVehicleProfile_mt = Class(RoadVehicleProfile)

RoadVehicleProfile.CLASSES = {
    {name = "small",    maxWidth = 2.6,       maxLength = 8,         maxSpeed = 50, lateralAcceleration = 2.0},
    {name = "medium",   maxWidth = 3.0,       maxLength = 14,        maxSpeed = 40, lateralAcceleration = 1.6},
    {name = "large",    maxWidth = 3.5,       maxLength = 20,        maxSpeed = 35, lateralAcceleration = 1.3},
    {name = "oversize", maxWidth = math.huge, maxLength = math.huge, maxSpeed = 25, lateralAcceleration = 1.0}
}
RoadVehicleProfile.DEFAULT_TURN_RADIUS = 6
-- the radius worked out from the steering angle is not what a tractor gets round with a load
-- behind it: tyres push on and it cannot back up to try again
RoadVehicleProfile.TRAILER_RADIUS_FACTOR = 1.6


function RoadVehicleProfile.new(vehicle)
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

    local units, steerNode, steerOffset = RoadVehicleChain.read(rootVehicle)
    local turnRadius, steerFactor, joint = RoadArticulation.read(rootVehicle)
    local self = RoadVehicleProfile.newFromUnits(units, turnRadius, width, front - back)
    self.steerFactor = steerFactor
    self.joint = joint
    self.front = front
    self.back = back
    self.steerNode = steerNode
    self.steerOffset = steerOffset

    return self
end


-- everything that follows from the links of the combination, also used by the tools on the PC
function RoadVehicleProfile.newFromUnits(units, turnRadius, width, length)
    local self = setmetatable({}, RoadVehicleProfile_mt)

    self.units = units
    self.width = width
    self.length = length
    self.front = length * 0.5
    self.back = -length * 0.5
    self.steerOffset = 0
    self.steerFactor = 1
    self.turnRadius = turnRadius

    -- anything rolling behind the tractor rules out reversing
    self.hasTrailer = #units > 1
    if self.hasTrailer then
        turnRadius = turnRadius * RoadVehicleProfile.TRAILER_RADIUS_FACTOR
        self.turnRadius = turnRadius
    end

    -- on the tightest circle the tractor may drive, the last axle turns on the spot: going
    -- back link by link, the hitch lies one drawbar out and the axle before it inside that
    local radius = 0
    for j = #units, 2, -1 do
        local unit = units[j]
        local hitchRadius = math.sqrt(radius * radius + unit.length * unit.length)
        radius = math.sqrt(math.max(0, hitchRadius * hitchRadius - unit.hitch * unit.hitch))
    end
    self.minRadius = math.max(turnRadius, radius)

    for _, class in ipairs(RoadVehicleProfile.CLASSES) do
        if width <= class.maxWidth and length <= class.maxLength then
            self.className = class.name
            self.maxSpeed = class.maxSpeed
            self.lateralAcceleration = class.lateralAcceleration
            break
        end
    end

    -- combinations of the same build share what was worked out for them
    local parts = {self.className, string.format("%.1f", turnRadius)}
    for _, unit in ipairs(units) do
        table.insert(parts, string.format("%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f", unit.hitch, unit.length, unit.width, unit.front, unit.back,
            unit.track or unit.width, unit.wheelFront or 0, unit.wheelBack or 0))
    end
    self.key = table.concat(parts, ";")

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
    local links = {}
    for j = 2, #self.units do
        local unit = self.units[j]
        table.insert(links, string.format("%.1f+%.1f m", unit.hitch, unit.length))
    end
    local trailers = "no trailer"
    if #links > 0 then
        trailers = "hitch+drawbar " .. table.concat(links, ", ") .. " (no reversing)"
    end

    return string.format("%s %.1f x %.1f m, %s, turning radius %.1f m, tightest curve %.1f m", self.className, self.width, self.length,
        trailers, self.turnRadius, self.minRadius)
end
