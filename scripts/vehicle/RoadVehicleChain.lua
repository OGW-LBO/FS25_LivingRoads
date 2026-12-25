-- The combination the way it rolls along a road: the tractor turns about the centre of its
-- rear axle, every towed vehicle hangs on a drawbar from its hitch to its own axle. A
-- turntable trailer gives two links, the drawbar with the front axle and the body behind it.
-- Implements without wheels of their own move with whatever carries them.

RoadVehicleChain = {}
RoadVehicleChain.MIN_DRAWBAR = 0.5
-- a part of a vehicle that can turn further than this about the upright axis steers like a
-- turntable; less, and it only rocks like a bogie or a pendulum axle
RoadVehicleChain.TURNTABLE_ANGLE = math.rad(10)


local function getHeading(node)
    local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
    local length = MathUtil.vector2Length(dirX, dirZ)
    if length < 0.001 then
        return 0, 1
    end

    return dirX / length, dirZ / length
end


-- how far a joint between two parts lets them turn about the upright axis
local function getYawLimit(joint)
    local limits = joint.rotLimit
    if limits == nil or joint.jointNode == nil then
        return 0
    end

    local yaw = 0
    for axis = 1, 3 do
        local ax, ay, az = 0, 0, 0
        if axis == 1 then ax = 1 elseif axis == 2 then ay = 1 else az = 1 end
        local _, upright, _ = localDirectionToWorld(joint.jointNode, ax, ay, az)
        local limit = math.abs(limits[axis] or 0)
        if joint.rotMinLimit ~= nil and joint.rotMinLimit[axis] ~= nil then
            limit = math.max(limit, math.abs(joint.rotMinLimit[axis]))
        end
        yaw = yaw + limit * math.abs(upright)
    end

    return yaw
end


-- for every part of the vehicle the part it turns with: the main body, or the nearest part
-- on the way to it that turns about the upright axis like a turntable
local function getLinkNodes(vehicle)
    local links = {}
    local components = vehicle.components
    if components == nil or components[1] == nil then
        return links
    end

    local linkOf = {[1] = components[1].node}
    local open = {1}
    while #open > 0 do
        local index = table.remove(open, 1)
        for _, joint in ipairs(vehicle.componentJoints or {}) do
            local indices = joint.componentIndices
            if indices ~= nil then
                local other
                if indices[1] == index then
                    other = indices[2]
                elseif indices[2] == index then
                    other = indices[1]
                end
                if other ~= nil and linkOf[other] == nil and components[other] ~= nil then
                    if getYawLimit(joint) > RoadVehicleChain.TURNTABLE_ANGLE then
                        linkOf[other] = components[other].node
                    else
                        linkOf[other] = linkOf[index]
                    end
                    table.insert(open, other)
                end
            end
        end
    end

    for index, node in pairs(linkOf) do
        links[components[index].node] = node
    end

    return links
end


-- one centre per part that turns on its own; steered wheels follow the body, the others hold
-- it on its line, so only those count where there are any. Bogies and pendulum axles belong
-- to the part they hang from, so a tandem gives one centre between its axles.
local function getAxles(vehicle)
    local axles, list = {}, {}
    if vehicle.getWheels == nil then
        return list
    end

    local links = getLinkNodes(vehicle)
    for _, wheel in ipairs(vehicle:getWheels()) do
        local physics = wheel.physics
        if wheel.node ~= nil and wheel.node ~= 0 and physics ~= nil and physics.positionX ~= nil then
            local node = links[wheel.node] or wheel.node
            local axle = axles[node]
            if axle == nil then
                axle = {node = node, fixedX = 0, fixedZ = 0, numFixed = 0, allX = 0, allZ = 0, numAll = 0, wheels = {}}
                axles[node] = axle
                table.insert(list, axle)
            end
            local x, _, z = localToWorld(wheel.node, physics.positionX, physics.positionY, physics.positionZ)
            axle.allX, axle.allZ, axle.numAll = axle.allX + x, axle.allZ + z, axle.numAll + 1
            table.insert(axle.wheels, {x, z})
            if physics.rotSpeed == nil or physics.rotSpeed == 0 then
                axle.fixedX, axle.fixedZ, axle.numFixed = axle.fixedX + x, axle.fixedZ + z, axle.numFixed + 1
            end
        end
    end

    for _, axle in ipairs(list) do
        if axle.numFixed > 0 then
            axle.x, axle.z = axle.fixedX / axle.numFixed, axle.fixedZ / axle.numFixed
        else
            axle.x, axle.z = axle.allX / axle.numAll, axle.allZ / axle.numAll
        end
    end

    return list
end


local function newUnit(x, z, dirX, dirZ, hitch, length)
    return {x = x, z = z, dirX = dirX, dirZ = dirZ, hitch = hitch, length = length, front = 0, back = 0, width = 0,
        wheelFront = 0, wheelBack = 0, track = 0}
end


-- where the tyres touch the ground, from the axle along the unit and across it
local function addWheels(unit, axle)
    for _, wheel in ipairs(axle.wheels) do
        local along = (wheel[1] - unit.x) * unit.dirX + (wheel[2] - unit.z) * unit.dirZ
        local side = math.abs((wheel[2] - unit.z) * unit.dirX - (wheel[1] - unit.x) * unit.dirZ)
        unit.wheelFront = math.max(unit.wheelFront, along)
        unit.wheelBack = math.min(unit.wheelBack, along)
        unit.track = math.max(unit.track, side * 2)
    end
end


-- front and back of the body measured from the axle along the unit, width both sides alike
local function addBox(unit, vehicle)
    local size = vehicle.size
    if size == nil or size.width == nil or size.length == nil or vehicle.rootNode == nil then
        return
    end

    for sx = -1, 1, 2 do
        for sz = -1, 1, 2 do
            local lx = (size.widthOffset or 0) + sx * size.width * 0.5
            local lz = (size.lengthOffset or 0) + sz * size.length * 0.5
            local wx, _, wz = localToWorld(vehicle.rootNode, lx, 0, lz)
            local along = (wx - unit.x) * unit.dirX + (wz - unit.z) * unit.dirZ
            local side = math.abs((wz - unit.z) * unit.dirX - (wx - unit.x) * unit.dirZ)
            unit.front = math.max(unit.front, along)
            unit.back = math.min(unit.back, along)
            unit.width = math.max(unit.width, side * 2)
        end
    end
end


-- links for a vehicle with wheels behind its hitch, nil for anything carried
local function addTowed(units, parent, child)
    if child.getActiveInputAttacherJoint == nil or child.rootNode == nil then
        return nil
    end
    local joint = child:getActiveInputAttacherJoint()
    if joint == nil or joint.node == nil then
        return nil
    end

    local axles = getAxles(child)
    if #axles == 0 then
        return nil
    end

    local hitchX, _, hitchZ = getWorldTranslation(joint.node)
    local dirX, dirZ = getHeading(child.rootNode)
    table.sort(axles, function(a, b)
        return a.x * dirX + a.z * dirZ > b.x * dirX + b.z * dirZ
    end)
    if (hitchX - axles[1].x) * dirX + (hitchZ - axles[1].z) * dirZ < RoadVehicleChain.MIN_DRAWBAR then
        return nil
    end

    -- the first link starts at the hitch, every further one at the axle before it
    local hitch = (parent.x - hitchX) * parent.dirX + (parent.z - hitchZ) * parent.dirZ
    local startX, startZ = hitchX, hitchZ
    local body
    for _, axle in ipairs(axles) do
        local dx, dz = startX - axle.x, startZ - axle.z
        local length = MathUtil.vector2Length(dx, dz)
        local unitDirX, unitDirZ = dirX, dirZ
        if axle.node ~= child.rootNode and length > 0.01 then
            unitDirX, unitDirZ = dx / length, dz / length
        end
        local unit = newUnit(axle.x, axle.z, unitDirX, unitDirZ, hitch, length)
        unit.front = length
        addWheels(unit, axle)
        table.insert(units, unit)
        if axle.node == child.rootNode then
            body = unit
        else
            unit.width = child.size ~= nil and child.size.width or 0
        end
        startX, startZ, hitch = axle.x, axle.z, 0
    end

    body = body or units[#units]
    addBox(body, child)

    return body
end


local function addImplements(units, parent, vehicle)
    if vehicle.getAttachedImplements == nil then
        return
    end

    for _, implement in ipairs(vehicle:getAttachedImplements()) do
        local child = implement.object
        if child ~= nil then
            -- one chain only, a second towed vehicle on the same parent is treated as carried
            local unit
            if not parent.isTowing then
                unit = addTowed(units, parent, child)
            end
            if unit ~= nil then
                parent.isTowing = true
                addImplements(units, unit, child)
            else
                addBox(parent, child)
                addImplements(units, parent, child)
            end
        end
    end
end


-- units from the tractor backwards, the node the tractor turns about and how far the AI root
-- node sits ahead of it
function RoadVehicleChain.read(rootVehicle)
    local aiNode = rootVehicle:getAIRootNode()
    local dirX, dirZ = getHeading(aiNode)
    local steerNode = aiNode
    local x, z

    local spec = rootVehicle.spec_wheels
    if spec ~= nil and spec.steeringCenterNode ~= nil then
        steerNode = spec.steeringCenterNode
        x, _, z = getWorldTranslation(steerNode)
    else
        for _, axle in ipairs(getAxles(rootVehicle)) do
            if axle.node == rootVehicle.rootNode then
                x, z = axle.x, axle.z
            end
        end
        if x == nil then
            x, _, z = getWorldTranslation(aiNode)
        end
    end

    local tractor = newUnit(x, z, dirX, dirZ, 0, 0)
    addBox(tractor, rootVehicle)
    for _, axle in ipairs(getAxles(rootVehicle)) do
        addWheels(tractor, axle)
    end
    local units = {tractor}
    addImplements(units, tractor, rootVehicle)
    for _, unit in ipairs(units) do
        if unit.track <= 0 then
            unit.track = unit.width
        end
    end

    local aiX, _, aiZ = getWorldTranslation(aiNode)
    local steerOffset = (aiX - x) * dirX + (aiZ - z) * dirZ

    return units, steerNode, steerOffset
end


-- front and back end from the rear axle of the tractor once everything is pulled out straight,
-- standing in a bend a combination takes up less length than on the road
function RoadVehicleChain.getExtent(units)
    local front, back, axle = 0, 0, 0
    for _, unit in ipairs(units) do
        axle = axle - unit.hitch - unit.length
        front = math.max(front, axle + unit.front)
        back = math.min(back, axle + unit.back)
    end

    return front, back
end


-- the combination for the check on the PC: the links as the mod reads them, then what they
-- were read from, all in the frame of the AI root node of the tractor (x left, z ahead)
function RoadVehicleChain.writeToFile(file, rootVehicle)
    local aiNode = rootVehicle:getAIRootNode()
    local profile = RoadVehicleProfile.new(rootVehicle)
    local function toLocal(x, z)
        local lx, _, lz = worldToLocal(aiNode, x, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z), z)
        return lx, lz
    end

    file:write(string.format("V %.2f %.2f %.2f %.2f %s\n", profile.turnRadius, profile.width, profile.length, profile.steerOffset, rootVehicle:getName()))
    for _, unit in ipairs(profile.units) do
        file:write(string.format("U %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f\n", unit.hitch, unit.length, unit.width, unit.front, unit.back,
            unit.track, unit.wheelFront, unit.wheelBack))
    end

    local spec = rootVehicle.spec_wheels
    if spec ~= nil and spec.steeringCenterNode ~= nil then
        local x, _, z = getWorldTranslation(spec.steeringCenterNode)
        file:write(string.format("T %.2f %.2f\n", toLocal(x, z)))
    end

    for i, vehicle in ipairs(rootVehicle.childVehicles or {rootVehicle}) do
        local size = vehicle.size
        if size ~= nil and size.width ~= nil and size.length ~= nil and vehicle.rootNode ~= nil then
            local corners = {}
            for sx = -1, 1, 2 do
                for sz = -1, 1, 2 do
                    local wx, _, wz = localToWorld(vehicle.rootNode, (size.widthOffset or 0) + sx * size.width * 0.5, 0,
                        (size.lengthOffset or 0) + sz * size.length * 0.5)
                    local lx, lz = toLocal(wx, wz)
                    table.insert(corners, string.format("%.2f %.2f", lx, lz))
                end
            end
            file:write(string.format("C %d %s %s\n", i, table.concat(corners, " "), vehicle:getName()))
        end

        if vehicle ~= rootVehicle and vehicle.getActiveInputAttacherJoint ~= nil then
            local joint = vehicle:getActiveInputAttacherJoint()
            if joint ~= nil and joint.node ~= nil then
                local x, _, z = getWorldTranslation(joint.node)
                file:write(string.format("H %d %.2f %.2f\n", i, toLocal(x, z)))
            end
        end

        if vehicle.getWheels ~= nil then
            for _, wheel in ipairs(vehicle:getWheels()) do
                local physics = wheel.physics
                if wheel.node ~= nil and wheel.node ~= 0 and physics ~= nil and physics.positionX ~= nil then
                    local x, _, z = localToWorld(wheel.node, physics.positionX, physics.positionY, physics.positionZ)
                    local lx, lz = toLocal(x, z)
                    file:write(string.format("W %d %d %.2f %.2f %.3f\n", i, wheel.node == vehicle.rootNode and 1 or 0, lx, lz, physics.rotSpeed or 0))
                end
            end
        end
    end
end
