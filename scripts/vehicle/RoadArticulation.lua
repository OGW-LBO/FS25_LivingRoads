-- Vehicles that steer by bending in the middle. The game works out a turning radius for them
-- that is smaller than the circle they really drive, so they get less steering than was asked
-- for and swing wide in every bend. The joint does not move the way either half points but in
-- between, steering by one half alone swings from one side to the other.

RoadArticulation = {}
RoadArticulation.MAX_FACTOR = 3
-- the halves never bend further than this, anything else is no forward direction
RoadArticulation.MIN_ALIGNMENT = 0.5


-- mean distance of the axles ahead of the joint and behind it, nil if wheels are steered as well;
-- then the part the front wheels hang on and the one the rear wheels hang on
local function getAxleDistances(vehicle, jointNode)
    local jointX, _, jointZ = getWorldTranslation(jointNode)
    local dirX, _, dirZ = localDirectionToWorld(vehicle:getAIRootNode(), 0, 0, 1)
    local ahead, numAhead, behind, numBehind = 0, 0, 0, 0
    local frontNode, rearNode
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
                frontNode = wheel.node
            else
                behind, numBehind = behind - along, numBehind + 1
                rearNode = wheel.node
            end
        end
    end
    if numAhead == 0 or numBehind == 0 then
        return nil
    end

    return ahead / numAhead, behind / numBehind, frontNode, rearNode
end


-- the joint, the half the AI root node sits on, the other one and how much that one counts for
-- the way the joint moves: more, the nearer its own axle is
local function newJoint(vehicle, componentJoint, ahead, behind, frontNode, rearNode)
    local components, indices = vehicle.components, componentJoint.componentIndices
    if components == nil or indices == nil or components[indices[1]] == nil or components[indices[2]] == nil then
        return nil
    end

    local rootNode, otherNode = components[indices[1]].node, components[indices[2]].node
    if otherNode == vehicle:getAIRootNode() then
        rootNode, otherNode = otherNode, rootNode
    end
    if rootNode ~= vehicle:getAIRootNode() then
        return nil
    end

    -- crawlers and pendulum axles are parts of their own, one wheel right on a half tells enough
    local share = 0.5
    if frontNode == rootNode or rearNode == otherNode then
        share = ahead / (ahead + behind)
    elseif rearNode == rootNode or frontNode == otherNode then
        share = behind / (ahead + behind)
    end

    return {node = componentJoint.jointNode, rootNode = rootNode, otherNode = otherNode, otherShare = share}
end


-- the point as seen from the joint, ahead being the way it moves
function RoadArticulation.toLocal(joint, x, z)
    local dirX, _, dirZ = localDirectionToWorld(joint.rootNode, 0, 0, 1)
    local otherX, _, otherZ = localDirectionToWorld(joint.otherNode, 0, 0, 1)
    if dirX * otherX + dirZ * otherZ > RoadArticulation.MIN_ALIGNMENT then
        dirX = dirX + (otherX - dirX) * joint.otherShare
        dirZ = dirZ + (otherZ - dirZ) * joint.otherShare
    end
    local length = math.max(MathUtil.vector2Length(dirX, dirZ), 0.01)
    dirX, dirZ = dirX / length, dirZ / length
    local jointX, _, jointZ = getWorldTranslation(joint.node)
    local dx, dz = x - jointX, z - jointZ

    return dx * dirZ - dz * dirX, dx * dirX + dz * dirZ
end


function RoadArticulation.getRadius(ahead, behind, angle)
    local longer, shorter = math.max(ahead, behind), math.min(ahead, behind)

    return (longer + shorter * math.cos(angle)) / math.sin(angle)
end


-- the radius the vehicle really turns on, by how much more it has to be steered than the game
-- reckons, and the joint to steer by, nil for everything that does not bend
function RoadArticulation.read(vehicle)
    local radius = vehicle.maxTurningRadius or RoadVehicleProfile.DEFAULT_TURN_RADIUS
    local spec = vehicle.spec_articulatedAxis
    if spec == nil or spec.componentJoint == nil or spec.componentJoint.jointNode == nil or spec.rotMax == nil
        or math.abs(spec.rotMax) < 0.01 or vehicle.getWheels == nil then
        return radius, 1
    end

    local ahead, behind, frontNode, rearNode = getAxleDistances(vehicle, spec.componentJoint.jointNode)
    if ahead == nil then
        return radius, 1
    end

    local realRadius = RoadArticulation.getRadius(ahead, behind, math.abs(spec.rotMax))
    local joint = newJoint(vehicle, spec.componentJoint, ahead, behind, frontNode, rearNode)
    if realRadius <= radius and joint == nil then
        return radius, 1
    end

    return math.max(realRadius, radius), math.min(realRadius / radius, RoadArticulation.MAX_FACTOR), joint
end
