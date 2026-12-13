-- Console command lrTrafficLights: looks up the traffic lights round the player, writes what can
-- be read from them to the log and notes for a minute what changes there. It only reads.
RoadTrafficLightProbe = {}
local RoadTrafficLightProbe_mt = Class(RoadTrafficLightProbe)

RoadTrafficLightProbe.CLASSES = {"TrafficLight", "TrafficSystem", "RailroadCrossing"}
RoadTrafficLightProbe.RANGE = 150
RoadTrafficLightProbe.NODES_PER_FRAME = 4000
RoadTrafficLightProbe.MAX_NODES = 200
RoadTrafficLightProbe.MAX_ENTRIES = 3000
RoadTrafficLightProbe.MAX_FIELDS = 250
RoadTrafficLightProbe.MAX_DEPTH = 4
RoadTrafficLightProbe.WATCH_TIME = 60000
RoadTrafficLightProbe.INTERVAL = 250
-- a value that changes more often than this is a timer
RoadTrafficLightProbe.MAX_CHANGES = 12
-- a whole group of lamps may be switched at once, its node can sit anywhere on the map
RoadTrafficLightProbe.MAX_GROUP_LEVELS = 4
-- these are listened to for the minute, if the game has them
RoadTrafficLightProbe.METHODS = {"setMovementState", "setMovementBlocker", "setPhase"}
RoadTrafficLightProbe.MAX_CALLS = 60


local function log(text, ...)
    print("[LivingRoads] Traffic lights: " .. string.format(text, ...))
end


function RoadTrafficLightProbe.new(x, z)
    local self = setmetatable({}, RoadTrafficLightProbe_mt)

    self.x, self.z = x, z
    self.stack = {{node = getRootNode(), isLight = false}}
    self.nodes, self.isKnown = {}, {}
    self.numNodes, self.numLightNodes = 0, 0
    self.methods, self.numCalls = {}, 0
    self.objects = {}
    self.values, self.changes = {}, {}
    self.timer = 0
    self.endTime = nil

    return self
end


local function getSortedKeys(list, filter)
    local keys = {}
    for key, value in pairs(list) do
        if filter == nil or filter(key, value) then
            table.insert(keys, tostring(key))
        end
    end
    table.sort(keys)

    return keys
end


function RoadTrafficLightProbe:printInterfaces()
    for _, name in ipairs(RoadTrafficLightProbe.CLASSES) do
        local class = _G[name]
        if type(class) == "table" then
            log("class %s: %s", name, table.concat(getSortedKeys(class), " "))
        else
            log("class %s not found", name)
        end
    end

    local functions = getSortedKeys(_G, function(key, value)
        return type(key) == "string" and type(value) == "function" and key:lower():find("traffic", 1, true) ~= nil
    end)
    log("functions: %s", table.concat(functions, " "))
end


local function getIsTrafficLight(object)
    if type(object) ~= "table" then
        return false
    end
    if rawget(object, "movements") ~= nil or rawget(object, "phaseArrangement") ~= nil then
        return true
    end
    local class = _G["TrafficLight"]

    return type(class) == "table" and type(object.isa) == "function" and object:isa(class)
end


-- the objects of the map sit in lists of the mission
function RoadTrafficLightProbe:findObjects()
    local known = {}
    local function add(object, path)
        if getIsTrafficLight(object) and not known[object] then
            known[object] = true
            table.insert(self.objects, object)
            log("object %d found in %s", #self.objects, path)
        end
    end

    for key, list in pairs(g_currentMission) do
        if type(list) == "table" then
            add(list, tostring(key))
            local numEntries = 0
            for entryKey, entry in pairs(list) do
                add(entryKey, tostring(key) .. " as key")
                add(entry, tostring(key))
                numEntries = numEntries + 1
                if numEntries > RoadTrafficLightProbe.MAX_ENTRIES then
                    break
                end
            end
        end
    end
    log("%d objects found", #self.objects)
end


-- the plain values of an object and of the tables in it, by their path
function RoadTrafficLightProbe:collectFields(object, path, depth, fields, seen)
    if seen[object] then
        return
    end
    seen[object] = true
    local tables = {}
    for key, value in pairs(object) do
        local name = path .. "." .. tostring(key)
        local kind = type(value)
        if kind == "table" then
            if value ~= g_currentMission then
                table.insert(tables, {name = name, value = value})
            end
        elseif kind ~= "function" and fields.count < RoadTrafficLightProbe.MAX_FIELDS then
            fields.values[name] = tostring(value)
            fields.count = fields.count + 1
        end
    end

    if depth < RoadTrafficLightProbe.MAX_DEPTH then
        table.sort(tables, function(x, y) return x.name < y.name end)
        for _, entry in ipairs(tables) do
            self:collectFields(entry.value, entry.name, depth + 1, fields, seen)
        end
    end
end


-- walks through the scene, a part of it per frame; everything below a node named after traffic
-- lights and every traffic blocker is kept if it is near
function RoadTrafficLightProbe:searchNodes()
    for _ = 1, RoadTrafficLightProbe.NODES_PER_FRAME do
        local entry = table.remove(self.stack)
        if entry == nil then
            return true
        end
        local node = entry.node
        if entityExists(node) then
            self.numNodes = self.numNodes + 1
            local name = (getName(node) or ""):lower()
            local isLight = entry.isLight or name:find("trafficlight", 1, true) ~= nil or name:find("trafficblocker", 1, true) ~= nil
            if isLight then
                self:addNode(node)
            end
            for i = getNumOfChildren(node) - 1, 0, -1 do
                table.insert(self.stack, {node = getChildAt(node, i), isLight = isLight})
            end
        end
    end

    return false
end


function RoadTrafficLightProbe:addNode(node)
    self.numLightNodes = self.numLightNodes + 1
    local x, _, z = getWorldTranslation(node)
    if #self.nodes < RoadTrafficLightProbe.MAX_NODES and MathUtil.vector2Length(x - self.x, z - self.z) < RoadTrafficLightProbe.RANGE then
        table.insert(self.nodes, node)
        self.isKnown[node] = true
        local group = getParent(node)
        for _ = 1, RoadTrafficLightProbe.MAX_GROUP_LEVELS do
            if group == nil or group == 0 or group == getRootNode() or self.isKnown[group] then
                break
            end
            table.insert(self.nodes, group)
            self.isKnown[group] = true
            group = getParent(group)
        end
    end
end


function RoadTrafficLightProbe:onBlockerOverlap(nodeId)
    if nodeId ~= nil and nodeId ~= 0 then
        self.hasHit = true
    end

    return not self.hasHit
end


function RoadTrafficLightProbe:getIsBlocking(node)
    local x, y, z = getWorldTranslation(node)
    self.hasHit = false
    overlapBox(x, y + 1, z, 0, 0, 0, 1, 1.5, 1, "onBlockerOverlap", self, CollisionFlag.TRAFFIC_VEHICLE_BLOCKING, true, true, true, true)

    return self.hasHit
end


-- everything there is to see right now, by name
function RoadTrafficLightProbe:getState()
    local fields = {values = {}, count = 0}
    for i, object in ipairs(self.objects) do
        self:collectFields(object, "object" .. i, 1, fields, {})
    end
    for i, node in ipairs(self.nodes) do
        if entityExists(node) then
            local name = string.format("node%d %s", i, getName(node))
            fields.values[name .. " visible"] = tostring(getVisibility(node))
            fields.values[name .. " shown"] = tostring(getEffectiveVisibility(node))
            if name:lower():find("blocker", 1, true) ~= nil then
                fields.values[name .. " blocks"] = tostring(self:getIsBlocking(node))
            end
        end
    end

    return fields.values
end


function RoadTrafficLightProbe:printNodes()
    log("%d nodes in the scene, %d belong to traffic lights, %d of them near %.0f %.0f", self.numNodes, self.numLightNodes, #self.nodes, self.x, self.z)
    for i, node in ipairs(self.nodes) do
        local x, y, z = getWorldTranslation(node)
        local dirX, _, dirZ = localDirectionToWorld(node, 0, 0, 1)
        log("node%d %s at %.1f %.1f %.1f, heading %.2f %.2f, below %s", i, getName(node), x, y, z, dirX, dirZ, getName(getParent(node)))
    end
end


function RoadTrafficLightProbe:noteChanges()
    local values = self:getState()
    for _, name in ipairs(getSortedKeys(values)) do
        local value = values[name]
        if value ~= self.values[name] then
            local numChanges = (self.changes[name] or 0) + 1
            self.changes[name] = numChanges
            if numChanges <= RoadTrafficLightProbe.MAX_CHANGES then
                log("after %.1f s %s: %s, was %s", (g_time - self.startTime) / 1000, name, value, tostring(self.values[name]))
            end
        end
    end
    self.values = values
end


local function getArgumentText(value)
    if type(value) ~= "table" then
        return tostring(value)
    end

    local parts = {}
    for _, key in ipairs(getSortedKeys(value)) do
        local entry = value[key]
        if type(entry) ~= "table" and type(entry) ~= "function" then
            table.insert(parts, key .. "=" .. tostring(entry))
        end
    end

    return "{" .. table.concat(parts, " ") .. "}"
end


-- notes what the game tells its traffic lights to do
function RoadTrafficLightProbe:listen()
    local class = _G["TrafficLight"]
    if type(class) ~= "table" then
        return
    end

    for _, name in ipairs(RoadTrafficLightProbe.METHODS) do
        local method = class[name]
        if type(method) == "function" then
            self.methods[name] = method
            class[name] = function(object, ...)
                self.numCalls = self.numCalls + 1
                if self.numCalls <= RoadTrafficLightProbe.MAX_CALLS then
                    local texts = {}
                    for i = 1, select("#", ...) do
                        table.insert(texts, getArgumentText((select(i, ...))))
                    end
                    log("after %.1f s %s(%s) of %s", (g_time - self.startTime) / 1000, name, table.concat(texts, ", "), getArgumentText(object))
                end

                return method(object, ...)
            end
        end
    end
end


function RoadTrafficLightProbe:stopListening()
    for name, method in pairs(self.methods) do
        _G["TrafficLight"][name] = method
    end
    self.methods = {}
end


-- true once it is done
function RoadTrafficLightProbe:update(dt)
    if self.startTime == nil then
        if not self:searchNodes() then
            return false
        end
        self:printInterfaces()
        self:findObjects()
        self:printNodes()
        self.values = self:getState()
        for _, name in ipairs(getSortedKeys(self.values)) do
            log("%s = %s", name, self.values[name])
        end
        self.startTime = g_time
        self:listen()
        return false
    end

    self.timer = self.timer - dt
    if self.timer <= 0 then
        self.timer = RoadTrafficLightProbe.INTERVAL
        self:noteChanges()
    end
    if g_time - self.startTime > RoadTrafficLightProbe.WATCH_TIME then
        self:stopListening()
        log("done, %d calls", self.numCalls)
        return true
    end

    return false
end
