-- The cars of the game's traffic. They only brake for what is signed up with their traffic
-- system, the game does that for every vehicle a player sits in. A neighbour combination signs
-- up its vehicles and a point that runs ahead of its front along the path, so the cars stop
-- where the combination is about to be and not only short of its middle. While the
-- combination gives way at a junction the point stays at its front, so the cars drive through.
-- After a long wait it asks for the way with a point of its own on every lane it has to cross.
-- Server only.
RoadGameTraffic = {}
local RoadGameTraffic_mt = Class(RoadGameTraffic)

-- the point ahead: seconds of travel at the current speed, within these metres
RoadGameTraffic.LEAD_TIME = 1.5
RoadGameTraffic.LEAD_MIN = 6
RoadGameTraffic.LEAD_MAX = 15


local function getTrafficSystemId()
    local trafficSystem = g_currentMission.trafficSystem
    if trafficSystem == nil or trafficSystem.trafficSystemId == nil or trafficSystem.trafficSystemId == 0 then
        return nil
    end

    return trafficSystem.trafficSystemId
end


-- whether the map has cars of the game and they are switched on
function RoadGameTraffic.getIsActive()
    local missionInfo = g_currentMission.missionInfo

    return getTrafficSystemId() ~= nil and (missionInfo == nil or missionInfo.trafficEnabled ~= false)
end


local function setTrafficPlayer(vehicle, isAdded)
    local trafficSystemId = getTrafficSystemId()
    if trafficSystemId == nil or vehicle.components == nil or vehicle.components[1] == nil then
        return
    end

    local node = vehicle.components[1].node
    if isAdded and vehicle.livingRoadsTrafficNode == nil then
        addTrafficSystemPlayer(trafficSystemId, node)
        vehicle.livingRoadsTrafficNode = node
    elseif not isAdded and vehicle.livingRoadsTrafficNode ~= nil then
        removeTrafficSystemPlayer(trafficSystemId, vehicle.livingRoadsTrafficNode)
        vehicle.livingRoadsTrafficNode = nil
    end
end


-- the whole combination; a vehicle a player has just got into stays signed up, the game has
-- done that itself
function RoadGameTraffic.setCombination(rootVehicle, isAdded)
    for _, vehicle in ipairs(rootVehicle.childVehicles or {rootVehicle}) do
        local isEntered = vehicle.getIsControlled ~= nil and vehicle:getIsControlled()
        if isAdded or not isEntered then
            setTrafficPlayer(vehicle, isAdded)
        else
            vehicle.livingRoadsTrafficNode = nil
        end
    end
end


function RoadGameTraffic.new(vehicle)
    local self = setmetatable({}, RoadGameTraffic_mt)

    self.vehicle = vehicle
    self.isSignedUp = false
    self.askNodes = {}

    return self
end


function RoadGameTraffic:signUp()
    RoadGameTraffic.setCombination(self.vehicle, true)

    local trafficSystemId = getTrafficSystemId()
    if trafficSystemId ~= nil then
        if self.leadNode == nil then
            self.leadNode = createTransformGroup("livingRoadsTrafficLead")
            link(getRootNode(), self.leadNode)
        end
        addTrafficSystemPlayer(trafficSystemId, self.leadNode)
    end
    self.isSignedUp = true
end


-- a vehicle that is gone has left the traffic system with its nodes
function RoadGameTraffic:signOff(isVehicleGone)
    if not isVehicleGone then
        RoadGameTraffic.setCombination(self.vehicle, false)
    end

    local trafficSystemId = getTrafficSystemId()
    if trafficSystemId ~= nil and self.leadNode ~= nil then
        removeTrafficSystemPlayer(trafficSystemId, self.leadNode)
    end
    self.isSignedUp = false
end


function RoadGameTraffic:delete(isVehicleGone)
    self:askForWay(nil)
    if self.isSignedUp then
        self:signOff(isVehicleGone)
    end
    if self.leadNode ~= nil then
        delete(self.leadNode)
        self.leadNode = nil
    end
end


-- points the cars are to stop before, one per lane, or nil to let them go on
function RoadGameTraffic:askForWay(points)
    local trafficSystemId = getTrafficSystemId()
    if trafficSystemId == nil then
        return
    end

    for key, node in pairs(self.askNodes) do
        if points == nil or points[key] == nil then
            removeTrafficSystemPlayer(trafficSystemId, node)
            delete(node)
            self.askNodes[key] = nil
        end
    end
    for key, point in pairs(points or {}) do
        local node = self.askNodes[key]
        if node == nil then
            node = createTransformGroup("livingRoadsTrafficAsk")
            link(getRootNode(), node)
            setWorldTranslation(node, point.x, point.y, point.z)
            addTrafficSystemPlayer(trafficSystemId, node)
            self.askNodes[key] = node
        end
    end
end


-- s is the path position of the vehicle, lead the distance to its leading end and index the
-- path point near s. The point does not run ahead beyond maxS, the other lane of a junction
-- the front has not reached yet: a car would stop for it right on our way.
function RoadGameTraffic:update(path, s, index, lead, sideOffset, isGivingWay, maxS)
    if self.leadNode == nil then
        return
    end

    local ahead = 0
    if not isGivingWay then
        local speed = self.vehicle:getLastSpeed() / 3.6
        ahead = math.clamp(speed * RoadGameTraffic.LEAD_TIME, RoadGameTraffic.LEAD_MIN, RoadGameTraffic.LEAD_MAX)
    end
    local frontS = s + lead
    local pointS = math.min(frontS + ahead, math.max(frontS, maxS or path.length), path.length)
    local x, y, z, dirX, dirZ = RoadNetwork.getPathPoint(path, pointS, index)
    x, z = RoadSide.getShifted(x, z, dirX, dirZ, sideOffset)
    setWorldTranslation(self.leadNode, x, y, z)
end
