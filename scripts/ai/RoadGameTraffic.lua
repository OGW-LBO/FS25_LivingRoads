-- The cars of the game's traffic. They only brake for what is signed up with their traffic
-- system, the game does that for every vehicle a player sits in. A neighbour combination signs
-- up its vehicles and a point that runs ahead of its front along the path, so the cars stop
-- where the combination is about to be and not only short of its middle.
-- Should a car still stand in the way and wait for the combination, the combination signs off
-- for a while and the car drives on. Server only.
RoadGameTraffic = {}
local RoadGameTraffic_mt = Class(RoadGameTraffic)

-- the point ahead: seconds of travel at the current speed, within these metres
RoadGameTraffic.LEAD_TIME = 1.5
RoadGameTraffic.LEAD_MIN = 6
RoadGameTraffic.LEAD_MAX = 15
-- how long the combination waits for a car that does not move before it signs off
RoadGameTraffic.WAIT_TIME = 5000
RoadGameTraffic.STANDING_DISTANCE = 0.5
RoadGameTraffic.STANDING_SPEED = 1
-- signed off until the way has been free this long, at most OFF_TIME
RoadGameTraffic.CLEAR_TIME = 3000
RoadGameTraffic.OFF_TIME = 20000


local function getTrafficSystemId()
    local trafficSystem = g_currentMission.trafficSystem
    if trafficSystem == nil or trafficSystem.trafficSystemId == nil or trafficSystem.trafficSystemId == 0 then
        return nil
    end

    return trafficSystem.trafficSystemId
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
    if self.isSignedUp then
        self:signOff(isVehicleGone)
    end
    if self.leadNode ~= nil then
        delete(self.leadNode)
        self.leadNode = nil
    end
end


-- s is the path position of the vehicle, lead the distance to its leading end and index the
-- path point near s. scanner is the obstacle scanner of the drive, isWaiting tells whether
-- the drive stands for an obstacle.
function RoadGameTraffic:update(path, s, index, lead, sideOffset, isWaiting, scanner)
    if self.leadNode ~= nil then
        local speed = self.vehicle:getLastSpeed() / 3.6
        local ahead = math.clamp(speed * RoadGameTraffic.LEAD_TIME, RoadGameTraffic.LEAD_MIN, RoadGameTraffic.LEAD_MAX)
        local x, y, z, dirX, dirZ = RoadNetwork.getPathPoint(path, math.min(s + lead + ahead, path.length), index)
        setWorldTranslation(self.leadNode, x - dirZ * sideOffset, y, z + dirX * sideOffset)
    end

    if self.isSignedUp then
        local isStanding = self.vehicle:getLastSpeed() < RoadGameTraffic.STANDING_SPEED
        self:updateWaiting(isWaiting or (isStanding and scanner.distance < math.huge), scanner)
        return
    end

    if isWaiting then
        self.clearTime = nil
    else
        self.clearTime = self.clearTime or g_time
    end
    if g_time - self.offTime > RoadGameTraffic.OFF_TIME or (self.clearTime ~= nil and g_time - self.clearTime > RoadGameTraffic.CLEAR_TIME) then
        self:signUp()
        print(string.format("[LivingRoads] %s signed up with the game traffic again", self.vehicle:getName()))
    end
end


-- the time only runs while the same car stands in the way without moving
function RoadGameTraffic:updateWaiting(isWaiting, scanner)
    local carNode = nil
    if isWaiting and scanner.hitKind == RoadObstacleScanner.HIT_TRAFFIC then
        carNode = scanner.hitNode
    end
    if carNode == nil or not entityExists(carNode) then
        self.waitStart = nil
        return
    end

    local x, _, z = getWorldTranslation(carNode)
    if self.waitStart == nil or carNode ~= self.carNode
        or MathUtil.vector2Length(x - self.carX, z - self.carZ) > RoadGameTraffic.STANDING_DISTANCE then
        self.waitStart, self.carNode, self.carX, self.carZ = g_time, carNode, x, z
        return
    end

    if g_time - self.waitStart > RoadGameTraffic.WAIT_TIME then
        self.waitStart = nil
        self.offTime, self.clearTime = g_time, nil
        self:signOff(false)
        print(string.format("[LivingRoads] %s waits for a standing car of the game at %.0f %.0f, signed off from the game traffic until the way is free",
            self.vehicle:getName(), x, z))
    end
end
