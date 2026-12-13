-- The room beside a vehicle that stands, measured at the vehicle itself. Where it was sent to
-- only says where it should be: on a steep verge or with a trailer it may stop short of that
-- and still leave enough room, or stand there at an angle and not leave enough.
RoadEncounter.STANDING_GAP = 0.45
-- and this much more where there is room for it
RoadEncounter.STANDING_RESERVE = 0.3
RoadEncounter.GAP_SEARCH = 12
RoadEncounter.SHIFT_TOLERANCE = 0.5
-- closer together than this it is too late to send one of them to another place
RoadEncounter.LATE_DISTANCE = 15


-- how far a point lies to the own side of the path, searched around the index
local function getLateral(path, x, z, index)
    local s = path.s[index]
    local first, last = index, index
    while first > 1 and path.s[first] > s - RoadEncounter.GAP_SEARCH do
        first = first - 1
    end
    while last < path.numPoints and path.s[last] < s + RoadEncounter.GAP_SEARCH do
        last = last + 1
    end

    local bestDistance, lateral = math.huge, 0
    for i = first, last - 1 do
        local distance, f = RoadNetwork.getDistanceToSegment(x, z, path.x[i], path.z[i], path.x[i + 1], path.z[i + 1])
        if distance < bestDistance then
            bestDistance = distance
            local dirX, dirZ = RoadNetwork.getPathHeading(path, i)
            local px, pz = path.x[i] + (path.x[i + 1] - path.x[i]) * f, path.z[i] + (path.z[i + 1] - path.z[i]) * f
            lateral = RoadSide.getLateral(x - px, z - pz, dirX, dirZ)
        end
    end

    return lateral
end


-- how far we have to be over to the side to get past the vehicle and everything it tows
-- the way it stands now
function RoadEncounter:measureShift(path, index, vehicle)
    local halfWidth = self.driver.profile.width * 0.5 + RoadEncounter.STANDING_GAP
    local shift = -math.huge

    for _, child in ipairs(vehicle.childVehicles or {vehicle}) do
        local size = child.size
        if size ~= nil and size.width ~= nil and size.length ~= nil and child.rootNode ~= nil then
            local childIndex = index
            local x, _, z = getWorldTranslation(child.rootNode)
            local distance = math.huge
            for i = index, path.numPoints do
                local d = MathUtil.vector2Length(path.x[i] - x, path.z[i] - z)
                if d < distance then
                    childIndex, distance = i, d
                elseif path.s[i] > path.s[index] + 2 * RoadEncounter.GAP_SEARCH then
                    break
                end
            end
            for side = -1, 1, 2 do
                for k = -1, 1 do
                    local lx = (size.widthOffset or 0) + side * size.width * 0.5
                    local lz = (size.lengthOffset or 0) + k * size.length * 0.5
                    local px, _, pz = localToWorld(child.rootNode, lx, 0, lz)
                    shift = math.max(shift, getLateral(path, px, pz, childIndex) + halfWidth)
                end
            end
        end
    end

    return shift > -math.huge and math.max(0, shift) or math.huge
end


-- metres until this one and everything it tows is over to the side by that much
function RoadEncounter:getWayToShift(shift)
    local profile = self.driver.profile
    local way = 0
    local missing = shift - (self.driver.deviation or 0)
    if missing > RoadEncounter.SHIFT_TOLERANCE then
        way = missing * RoadEncounter.SHIFT_SLOPE
    end
    if profile.hasTrailer then
        local trailerDeviation = self.yield:getTrailerDeviation()
        if trailerDeviation ~= nil and trailerDeviation < shift - RoadEncounter.SHIFT_TOLERANCE then
            way = way + profile.length
        end
    end

    return way
end


-- both are still moving and would meet before they are over to the side
function RoadEncounter:getIsTooLate(partner, share, other, otherShare)
    local free = partner.distance - self.driver.profile.front - self:getPartnerFront(partner)
    local way = math.max(self:getWayToShift(share), other:getWayToShift(otherShare))

    return free > RoadEncounter.LATE_DISTANCE and free * 0.5 < way
end
