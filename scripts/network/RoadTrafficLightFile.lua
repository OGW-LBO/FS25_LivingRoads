-- The file of a traffic light. It names the movements with their stopping points, the phases
-- that set the colours of the movements, and the order the phases run in.
RoadTrafficLightFile = {}

RoadTrafficLightFile.ROOT = "trafficLight"
RoadTrafficLightFile.TYPE_TRAFFIC = "TRAFFIC"
RoadTrafficLightFile.MAX_LEVELS = 10


-- calls the function with the key of every element of that name
local function forEach(xmlFile, name, callback)
    local i = 0
    while true do
        local key = string.format("%s(%d)", name, i)
        if not hasXMLProperty(xmlFile, key) then
            return
        end
        callback(key)
        i = i + 1
    end
end


-- a path like 0>0|3|1 starts at the children of the light, one without > does so too
local function getNodeByPath(root, path)
    local node = root
    for digits in string.gmatch(path, "%d+") do
        local index = tonumber(digits)
        if index >= getNumOfChildren(node) then
            return nil
        end
        node = getChildAt(node, index)
    end

    return node ~= root and node or nil
end


local function getNodeByName(node, name, level)
    for i = 0, getNumOfChildren(node) - 1 do
        local child = getChildAt(node, i)
        if getName(child) == name then
            return child
        end
        local found = level < RoadTrafficLightFile.MAX_LEVELS and getNodeByName(child, name, level + 1) or nil
        if found ~= nil then
            return found
        end
    end

    return nil
end


local function loadMovements(xmlFile, root, paths)
    local movements, missing = {}, {}
    forEach(xmlFile, RoadTrafficLightFile.ROOT .. ".movements.movement", function(key)
        local movement = {id = getXMLString(xmlFile, key .. "#id"), nodes = {}}
        forEach(xmlFile, key .. ".blocker", function(blockerKey)
            local name = getXMLString(xmlFile, blockerKey .. "#node")
            local kind = getXMLString(xmlFile, blockerKey .. "#type") or RoadTrafficLightFile.TYPE_TRAFFIC
            if name ~= nil and string.upper(kind) == RoadTrafficLightFile.TYPE_TRAFFIC then
                local path = paths[name] or string.match(name, "^[%d>|]+$")
                local node = path ~= nil and getNodeByPath(root, path) or getNodeByName(root, name, 1)
                if node ~= nil then
                    table.insert(movement.nodes, node)
                else
                    table.insert(missing, string.format("%s (%s)", name, tostring(path)))
                end
            end
        end)
        if movement.id ~= nil then
            movements[movement.id] = movement
        end
    end)

    return movements, missing
end


local function loadPhases(xmlFile)
    local phases = {}
    forEach(xmlFile, RoadTrafficLightFile.ROOT .. ".phases.phase", function(key)
        local id = getXMLString(xmlFile, key .. "#id")
        if id ~= nil then
            phases[id] = {}
            forEach(xmlFile, key .. ".movement", function(movementKey)
                local movementId = getXMLString(xmlFile, movementKey .. "#id")
                if movementId ~= nil then
                    phases[id][movementId] = getXMLString(xmlFile, movementKey .. "#set")
                end
            end)
        end
    end)

    return phases
end


-- the colours of all movements at every step of the arrangement; a phase only names the ones it
-- changes, the others keep theirs from the steps before
local function loadSteps(xmlFile, phases)
    local order = {}
    forEach(xmlFile, RoadTrafficLightFile.ROOT .. ".phaseArrangement.phase", function(key)
        table.insert(order, phases[getXMLString(xmlFile, key .. "#id") or ""] or {})
    end)

    local steps, states = {}, {}
    for _ = 1, 2 do
        for i, phase in ipairs(order) do
            for id, state in pairs(phase) do
                states[id] = state
            end
            steps[i] = {}
            for id, state in pairs(states) do
                steps[i][id] = state
            end
        end
    end

    return steps
end


-- Returns the movements by id, each with the nodes of its stopping points, and the colours by
-- step of the arrangement. Without them the third value says what is wrong.
function RoadTrafficLightFile.load(filename, root)
    local path = Utils.getFilename(filename, "")
    local xmlFile = loadXMLFile("LivingRoadsTrafficLight", path)
    if xmlFile == nil or xmlFile == 0 then
        return nil, nil, "the file could not be read"
    end

    local paths = {}
    forEach(xmlFile, RoadTrafficLightFile.ROOT .. ".i3dMappings.i3dMapping", function(key)
        local id = getXMLString(xmlFile, key .. "#id")
        if id ~= nil then
            paths[id] = getXMLString(xmlFile, key .. "#node")
        end
    end)
    local movements, missing = loadMovements(xmlFile, root, paths)
    local steps = loadSteps(xmlFile, loadPhases(xmlFile))
    delete(xmlFile)

    if next(movements) == nil then
        return nil, nil, "it has no movements"
    elseif #steps == 0 then
        return nil, nil, "it has no order of phases"
    end

    return movements, steps, #missing > 0 and "stopping points not found: " .. table.concat(missing, ", ") or nil
end
