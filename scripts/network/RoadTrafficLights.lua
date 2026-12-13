-- The traffic lights of the map. Each of them has movements: a set of lamps that switch
-- together and the points where the cars of the game stop for them. The game tells a movement
-- its colour with every phase, that is listened to here. A movement and its stopping points are
-- known from its first change on, maps without traffic lights never call. Server only.
RoadTrafficLights = {}

RoadTrafficLights.AMBER = "AMBER"
RoadTrafficLights.IS_CLOSED = {RED = true, RED_AMBER = true, AMBER = true}
-- the tables of a movement are searched this deep for the nodes of its stopping points
RoadTrafficLights.MAX_DEPTH = 4
RoadTrafficLights.MAX_VALUES = 2000
RoadTrafficLights.MAX_LEVELS = 10
-- a stopping point this close to a path that runs its way is on it
RoadTrafficLights.PATH_DISTANCE = 2.5
RoadTrafficLights.PATH_HEIGHT = 4
RoadTrafficLights.PATH_MIN_DOT = 0.7

RoadTrafficLights.movements = {}
RoadTrafficLights.points = {}


function RoadTrafficLights.install()
    RoadTrafficLights.reset()
    local class = TrafficLight
    if type(class) ~= "table" or type(class.setMovementState) ~= "function" then
        return
    end

    local original = class.setMovementState
    RoadTrafficLights.original = original
    RoadTrafficLights.listener = function(light, movement, state, ...)
        RoadTrafficLights.onMovementState(light, movement, state)

        return original(light, movement, state, ...)
    end
    class.setMovementState = RoadTrafficLights.listener
end


function RoadTrafficLights.uninstall()
    if RoadTrafficLights.listener ~= nil and TrafficLight.setMovementState == RoadTrafficLights.listener then
        TrafficLight.setMovementState = RoadTrafficLights.original
    end
    RoadTrafficLights.listener = nil
    RoadTrafficLights.original = nil
    RoadTrafficLights.reset()
end


function RoadTrafficLights.reset()
    RoadTrafficLights.movements = {}
    RoadTrafficLights.points = {}
end


local function getIsBelow(node, root)
    for _ = 1, RoadTrafficLights.MAX_LEVELS do
        if node == root then
            return true
        elseif node == nil or node == 0 then
            return false
        end
        node = getParent(node)
    end

    return false
end


-- the lamps are shapes, lights or groups of them, a stopping point is an empty transform group
local function getIsStoppingPoint(value, root)
    if value <= 0 or value ~= math.floor(value) or value == root or not entityExists(value) then
        return false
    end

    return getNumOfChildren(value) == 0 and not getHasClassId(value, ClassIds.SHAPE) and not getHasClassId(value, ClassIds.LIGHT_SOURCE)
        and getIsBelow(value, root)
end


local function collectNodes(entry, depth, root, search)
    search.seen[entry] = true
    for key, value in pairs(entry) do
        search.numValues = search.numValues + 1
        if search.numValues > RoadTrafficLights.MAX_VALUES then
            return
        end
        if type(value) == "number" then
            if not search.isFound[value] and getIsStoppingPoint(value, root) then
                search.isFound[value] = true
                table.insert(search.nodes, value)
            end
        elseif type(value) == "table" and depth < RoadTrafficLights.MAX_DEPTH and not search.seen[value] then
            if type(key) == "string" then
                table.insert(search.names, key)
            end
            collectNodes(value, depth + 1, root, search)
        end
    end
end


function RoadTrafficLights.addMovement(light, movement)
    local entry = {numPoints = 0}
    RoadTrafficLights.movements[movement] = entry
    if type(light.node) ~= "number" then
        return entry
    end

    local search = {seen = {[light] = true}, isFound = {}, nodes = {}, names = {}, numValues = 0}
    collectNodes(movement, 1, light.node, search)
    for _, node in ipairs(search.nodes) do
        local x, y, z = getWorldTranslation(node)
        local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
        local length = MathUtil.vector2Length(dirX, dirZ)
        if length > 0.01 then
            entry.numPoints = entry.numPoints + 1
            table.insert(RoadTrafficLights.points, {node = node, movement = entry, x = x, y = y, z = z, dirX = dirX / length, dirZ = dirZ / length})
        end
    end
    print(string.format("[LivingRoads] Traffic light with %d stopping points (%s)", entry.numPoints, table.concat(search.names, " ")))

    return entry
end


function RoadTrafficLights.onMovementState(light, movement, state)
    if type(light) ~= "table" or type(movement) ~= "table" then
        return
    end

    local entry = RoadTrafficLights.movements[movement] or RoadTrafficLights.addMovement(light, movement)
    if entry.state ~= state then
        entry.state = state
        entry.changeTime = g_time
    end
end


-- red, amber or both; a light taken off the map is closed for nobody
function RoadTrafficLights.getIsClosed(point)
    return RoadTrafficLights.IS_CLOSED[point.movement.state] == true and entityExists(point.node)
end


-- adds the places where the path runs over the point, the way it points
local function addPathStops(path, point, stops)
    local range = RoadTrafficLights.PATH_DISTANCE
    local best, bestDistance = nil, range
    for i = 1, path.numPoints - 1 do
        local ax, az, bx, bz = path.x[i], path.z[i], path.x[i + 1], path.z[i + 1]
        local distance, f = math.huge, 0
        if point.x > math.min(ax, bx) - range and point.x < math.max(ax, bx) + range
            and point.z > math.min(az, bz) - range and point.z < math.max(az, bz) + range
            and math.abs(path.y[i] - point.y) < RoadTrafficLights.PATH_HEIGHT and not path.isReverse[i] then
            local dirX, dirZ = RoadNetwork.getPathHeading(path, i)
            if dirX * point.dirX + dirZ * point.dirZ > RoadTrafficLights.PATH_MIN_DOT then
                distance, f = RoadNetwork.getDistanceToSegment(point.x, point.z, ax, az, bx, bz)
            end
        end
        if distance < bestDistance then
            best, bestDistance = path.s[i] + (path.s[i + 1] - path.s[i]) * f, distance
        elseif distance >= range and best ~= nil then
            table.insert(stops, {s = best, point = point})
            best, bestDistance = nil, range
        end
    end
    if best ~= nil then
        table.insert(stops, {s = best, point = point})
    end
end


-- the stopping points on the path in the order it reaches them, looked up again once there
-- are new ones
function RoadTrafficLights.getPathStops(path)
    local numPoints = #RoadTrafficLights.points
    if path.lightStops == nil or path.numLightPoints ~= numPoints then
        path.lightStops, path.numLightPoints = {}, numPoints
        for _, point in ipairs(RoadTrafficLights.points) do
            addPathStops(path, point, path.lightStops)
        end
        table.sort(path.lightStops, function(a, b)
            return a.s < b.s
        end)
    end

    return path.lightStops
end
