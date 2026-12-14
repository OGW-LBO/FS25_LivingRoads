-- The traffic lights of the map, with the points where the cars of the game stop for them. Those
-- points and the colours of every phase come from the file of the light. The game reports each
-- change, that is listened to here: it gives away the light itself and the phase it is in. Maps
-- without traffic lights never report anything. Server only.
RoadTrafficLights = {}

RoadTrafficLights.AMBER = "AMBER"
RoadTrafficLights.IS_CLOSED = {RED = true, RED_AMBER = true, AMBER = true}
-- a stopping point this close to a path that runs its way is on it
RoadTrafficLights.PATH_DISTANCE = 2.5
RoadTrafficLights.PATH_HEIGHT = 4
RoadTrafficLights.PATH_MIN_DOT = 0.7

-- by the light itself
RoadTrafficLights.lights = {}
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
        RoadTrafficLights.onChange(light)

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
    RoadTrafficLights.lights = {}
    RoadTrafficLights.points = {}
end


-- a light without a readable file stays in the list with no movements, so it is tried only once
function RoadTrafficLights.addLight(light)
    local entry = {movements = {}, steps = {}}
    RoadTrafficLights.lights[light] = entry

    local movements, steps, problem = RoadTrafficLightFile.load(light.xmlFilename, light.node)
    if problem ~= nil then
        print(string.format("[LivingRoads] Traffic light %s: %s", light.xmlFilename, problem))
    end
    if movements == nil then
        return entry
    end

    entry.steps = steps
    local numPoints = 0
    for id, movement in pairs(movements) do
        local state = {}
        entry.movements[id] = state
        for _, node in ipairs(movement.nodes) do
            local x, y, z = getWorldTranslation(node)
            local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
            local length = MathUtil.vector2Length(dirX, dirZ)
            if length > 0.01 then
                numPoints = numPoints + 1
                table.insert(RoadTrafficLights.points, {node = node, movement = state, x = x, y = y, z = z, dirX = dirX / length, dirZ = dirZ / length})
            end
        end
    end
    print(string.format("[LivingRoads] Traffic light with %d stopping points and %d steps", numPoints, #steps))

    return entry
end


-- the game has set the new step before it reports the colours
function RoadTrafficLights.onChange(light)
    if type(light) ~= "table" or type(light.node) ~= "number" or type(light.xmlFilename) ~= "string" then
        return
    end

    local entry = RoadTrafficLights.lights[light] or RoadTrafficLights.addLight(light)
    local step = entry.steps[light.currentPhaseArrangementIndex]
    if step == nil then
        return
    end
    for id, movement in pairs(entry.movements) do
        if movement.state ~= step[id] then
            movement.state = step[id]
            movement.changeTime = g_time
        end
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
