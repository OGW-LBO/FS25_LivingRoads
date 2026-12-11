-- Sends the neighbour combinations out by itself: after a first wait one every few minutes,
-- up to the number the hour of day allows, none at night. Combinations only come and go
-- where no player sees it. Server only.
TrafficScheduler = {}
local TrafficScheduler_mt = Class(TrafficScheduler)

TrafficScheduler.CHECK_INTERVAL = 5000
-- nothing to send out, or no free place found: try again after this
TrafficScheduler.RETRY_TIME = 30000
-- a player sees what is closer than NEAR, and what is closer than FAR in front of the camera
TrafficScheduler.SIGHT_NEAR = 80
TrafficScheduler.SIGHT_FAR = 250
TrafficScheduler.SIGHT_COS = math.cos(math.rad(70))


function TrafficScheduler.new(traffic)
    local self = setmetatable({}, TrafficScheduler_mt)

    self.traffic = traffic
    -- real time in ms until the next combination goes out, nil until the network is ready
    self.waitTime = nil
    self.checkTime = 0

    return self
end


-- the place a player looks from: the vehicle sat in, else the player
local function getPlayerPosition(player)
    local vehicle = player.getCurrentVehicle ~= nil and player:getCurrentVehicle() or nil
    if vehicle ~= nil and vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        return x, z
    end
    if player.rootNode ~= nil and player.rootNode ~= 0 then
        local x, _, z = getWorldTranslation(player.rootNode)
        return x, z
    end

    return nil
end


-- Only the local camera is known. Other players see everything within the far distance,
-- whichever way they look.
function TrafficScheduler.getIsSeen(x, z)
    local playerSystem = g_currentMission.playerSystem
    for _, player in pairs(playerSystem ~= nil and playerSystem.players or {}) do
        local px, pz = getPlayerPosition(player)
        if px ~= nil then
            local distance = MathUtil.vector2Length(x - px, z - pz)
            if distance < TrafficScheduler.SIGHT_NEAR then
                return true
            end
            if distance < TrafficScheduler.SIGHT_FAR then
                local camera = nil
                if player == g_localPlayer and g_cameraManager ~= nil then
                    camera = g_cameraManager:getActiveCamera()
                end
                if camera == nil or camera == 0 then
                    return true
                end
                local cx, _, cz = getWorldTranslation(camera)
                local dirX, _, dirZ = localDirectionToWorld(camera, 0, 0, -1)
                local toX, toZ = x - cx, z - cz
                local length = MathUtil.vector2Length(toX, toZ)
                local dirLength = MathUtil.vector2Length(dirX, dirZ)
                if length < 1 or dirLength < 0.01 or (toX * dirX + toZ * dirZ) / (length * dirLength) >= TrafficScheduler.SIGHT_COS then
                    return true
                end
            end
        end
    end

    return false
end


-- a player within this distance, whichever way they look
function TrafficScheduler.getIsNear(x, z, distance)
    local playerSystem = g_currentMission.playerSystem
    for _, player in pairs(playerSystem ~= nil and playerSystem.players or {}) do
        local px, pz = getPlayerPosition(player)
        if px ~= nil and MathUtil.vector2Length(x - px, z - pz) < distance then
            return true
        end
    end

    return false
end


function TrafficScheduler:getHour()
    local environment = g_currentMission.environment
    return environment ~= nil and environment.currentHour or nil
end


-- the number of combinations on the road the hour allows
function TrafficScheduler:getTargetCount()
    local settings = self.traffic.settings
    if not settings:get("active") then
        return 0
    end

    return settings:getEffectiveTrafficLimit(self:getHour())
end


function TrafficScheduler:getIsSurplus()
    return self.traffic.pool:getNumActive() > self:getTargetCount()
end


function TrafficScheduler:update(dt)
    if not LivingRoads.roadNetwork:getIsReady() then
        return
    end

    local settings = self.traffic.settings
    if self.waitTime == nil then
        self.waitTime = settings:get("firstSpawnDelaySecs") * 1000
        print(string.format("[LivingRoads] Traffic starts in %d s", settings:get("firstSpawnDelaySecs")))
    end

    self.checkTime = self.checkTime - dt
    if self.checkTime <= 0 then
        self.checkTime = TrafficScheduler.CHECK_INTERVAL
        self:removeSurplus()
    end

    self.waitTime = self.waitTime - dt
    if self.waitTime > 0 then
        return
    end

    if self:sendOut() > 0 then
        local minMinutes = settings:get("spawnIntervalMinMinutes")
        local maxMinutes = math.max(minMinutes, settings:get("spawnIntervalMaxMinutes"))
        self.waitTime = (minMinutes + math.random() * (maxMinutes - minMinutes)) * 60000
    else
        self.waitTime = TrafficScheduler.RETRY_TIME
    end
end


-- parked combinations whose break is over go first, new ones are loaded out of sight; returns
-- how many went out
function TrafficScheduler:sendOut()
    local pool = self.traffic.pool
    local numSent = 0
    for _ = 1, self.traffic.settings:get("spawnPerTick") do
        if pool:getNumActive() >= self:getTargetCount() then
            break
        end

        local isSent, text
        if pool:getNumReadyParked() > 0 then
            isSent, text = pool:wakeParked()
        else
            isSent, text = pool:spawn(nil, nil, nil, nil, true, true)
        end
        -- a failure that keeps coming back is told once
        if isSent or text ~= self.lastFailure then
            print("[LivingRoads] " .. tostring(text))
        end
        if not isSent then
            self.lastFailure = text
            break
        end
        self.lastFailure = nil
        numSent = numSent + 1
    end

    return numSent
end


-- more on the road than the hour allows: the ones nobody sees go
function TrafficScheduler:removeSurplus()
    local pool = self.traffic.pool
    local surplus = pool:getNumActive() - self:getTargetCount()
    if surplus <= 0 then
        return
    end

    local candidates = {}
    for _, rig in ipairs(pool.rigs) do
        if rig.state == TrafficPool.STATE_DRIVING and not rig.tractor.isDeleted and not rig.tractor:getIsControlled() then
            local x, _, z = getWorldTranslation(rig.tractor.rootNode)
            if not TrafficScheduler.getIsSeen(x, z) then
                table.insert(candidates, rig)
            end
        end
    end

    for i = 1, math.min(surplus, #candidates) do
        pool:removeRig(candidates[i], "more on the road than the hour allows")
    end
end


function TrafficScheduler:getText()
    local wait = self.waitTime ~= nil and string.format("next in %d s", math.max(0, math.floor(self.waitTime / 1000))) or "waiting for the road network"
    return string.format("Scheduler: %d of %d on the road at hour %s, %s", self.traffic.pool:getNumActive(), self:getTargetCount(),
        tostring(self:getHour()), wait)
end
