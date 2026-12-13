-- Vehicles that steer by bending in the middle. The game works out a turning radius for them
-- that is smaller than the circle they really drive, so they get less steering than was asked
-- for and swing wide in every bend.

RoadArticulation = {}
RoadArticulation.MAX_FACTOR = 3


-- mean distance of the axles ahead of the joint and behind it, nil if wheels are steered as well
local function getAxleDistances(vehicle, jointNode)
    local jointX, _, jointZ = getWorldTranslation(jointNode)
    local dirX, _, dirZ = localDirectionToWorld(vehicle:getAIRootNode(), 0, 0, 1)
    local ahead, numAhead, behind, numBehind = 0, 0, 0, 0
    for _, wheel in ipairs(vehicle:getWheels()) do
        local physics = wheel.physics
        if wheel.node ~= nil and wheel.node ~= 0 and physics ~= nil and physics.positionX ~= nil then
            if physics.rotSpeed ~= nil and physics.rotSpeed ~= 0 then
                return nil
            end
            local x, _, z = localToWorld(wheel.node, physics.positionX, physics.positionY, physics.positionZ)
            local along = (x - jointX) * dirX + (z - jointZ) * dirZ
            if along > 0 then
                ahead, numAhead = ahead + along, numAhead + 1
            else
                behind, numBehind = behind - along, numBehind + 1
            end
        end
    end
    if numAhead == 0 or numBehind == 0 then
        return nil
    end

    return ahead / numAhead, behind / numBehind
end


function RoadArticulation.getRadius(ahead, behind, angle)
    local longer, shorter = math.max(ahead, behind), math.min(ahead, behind)

    return (longer + shorter * math.cos(angle)) / math.sin(angle)
end


-- the radius the vehicle really turns on and by how much more it has to be steered than the
-- game reckons
function RoadArticulation.read(vehicle)
    local radius = vehicle.maxTurningRadius or RoadVehicleProfile.DEFAULT_TURN_RADIUS
    local spec = vehicle.spec_articulatedAxis
    if spec == nil or spec.componentJoint == nil or spec.componentJoint.jointNode == nil or spec.rotMax == nil
        or math.abs(spec.rotMax) < 0.01 or vehicle.getWheels == nil then
        return radius, 1
    end

    local ahead, behind = getAxleDistances(vehicle, spec.componentJoint.jointNode)
    if ahead == nil then
        return radius, 1
    end

    local realRadius = RoadArticulation.getRadius(ahead, behind, math.abs(spec.rotMax))
    if realRadius <= radius then
        return radius, 1
    end

    return realRadius, math.min(realRadius / radius, RoadArticulation.MAX_FACTOR)
end
