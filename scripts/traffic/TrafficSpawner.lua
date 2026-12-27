-- Loads a combination one vehicle after the other and couples the implement in the next
-- update, the input attacher joints are only known once the load callback is done.
TrafficSpawner = {}
local TrafficSpawner_mt = Class(TrafficSpawner)

TrafficSpawner.STATE_LOADING = 1
TrafficSpawner.STATE_ATTACH = 2
TrafficSpawner.STATE_READY = 3
TrafficSpawner.STATE_FAILED = 4
TrafficSpawner.STATE_IMPLEMENT_WAIT = 5

TrafficSpawner.IMPLEMENT_DISTANCE = 9
TrafficSpawner.TERRAIN_CLEARANCE = 0.05
-- the implement starts loading a few frames after the tractor is done, not in the same one
TrafficSpawner.IMPLEMENT_WAIT_FRAMES = 20


function TrafficSpawner.new(catalog)
    local self = setmetatable({}, TrafficSpawner_mt)

    self.catalog = catalog

    return self
end


function TrafficSpawner:fail(rig, reason)
    rig.state = TrafficSpawner.STATE_FAILED
    rig.failReason = reason
end


function TrafficSpawner:start(rig)
    rig.state = TrafficSpawner.STATE_LOADING
    rig.vehicles = {}

    local place = rig.place
    if not self:loadVehicle(rig, rig.vehicleEntry, place.x, place.y, place.z, true) then
        self:fail(rig, "no shop item for " .. rig.vehicleEntry.filename)
    end
end


-- the equipment the shop offers first. Left to itself the game mixes the defaults of the single
-- parts and falls back to the set that comes closest, not always the one on sale.
function TrafficSpawner.getShopConfigurations(storeItem)
    local sets = storeItem.configurationSets
    if sets == nil or sets[1] == nil then
        return nil
    end

    local shopSet = sets[1]
    for _, set in ipairs(sets) do
        if set.isDefault then
            shopSet = set
            break
        end
    end

    -- a copy, the set itself belongs to the shop
    local configurations = {}
    for name, index in pairs(shopSet.configurations) do
        configurations[name] = index
    end

    return configurations
end


function TrafficSpawner:loadVehicle(rig, entry, x, y, z, addToPhysics)
    local data = VehicleLoadingData.new()
    data:setFilename(entry.filename)
    if not data.isValid then
        return false
    end

    data:setConfigurations(TrafficSpawner.getShopConfigurations(data.storeItem))
    data:setPosition(x, y, z)
    data:setRotation(0, rig.place.ry + (data.rotation[2] or 0), 0)
    data:setPropertyState(VehiclePropertyState.MISSION)
    data:setOwnerFarmId(rig.farmId)
    data:setIsSaved(false)
    data:setAddToPhysics(addToPhysics)

    rig.loadingData = data
    data:load(self.onVehicleLoaded, self, {rig = rig, entry = entry})

    return true
end


function TrafficSpawner:onVehicleLoaded(vehicles, loadingState, arguments)
    local rig = arguments.rig
    rig.loadingData = nil
    -- not part of the combination yet, an error in between must not leave them behind
    rig.newVehicles = vehicles

    local level = TrafficGuard.enter(TrafficGuard.RIG, rig)
    self:takeOver(rig, vehicles, loadingState, arguments)
    TrafficGuard.leave(level)
    rig.newVehicles = nil
end


function TrafficSpawner:takeOver(rig, vehicles, loadingState, arguments)
    if rig.isRemoved or loadingState ~= VehicleLoadingState.OK or vehicles[1] == nil then
        for _, vehicle in ipairs(vehicles) do
            vehicle:delete()
        end
        if rig.isRemoved then
            return
        end
        if rig.tractor ~= nil then
            LivingRoads.logDebug("Could not load " .. arguments.entry.filename .. ", the tractor drives alone")
            rig.implementEntry = nil
            rig.state = TrafficSpawner.STATE_READY
        else
            self:fail(rig, "could not load " .. arguments.entry.filename)
        end
        return
    end

    TrafficTiming.note("Combination %d %s loaded", rig.id, rig.tractor == nil and "tractor" or "implement")

    -- borrowed vehicles look used, like the ones of the contracts
    local vehicle = vehicles[1]
    vehicle.isLivingRoadsVehicle = true
    -- the neighbour farm may have changed during the load
    if vehicle:getOwnerFarmId() ~= rig.farmId then
        vehicle:setOwnerFarmId(rig.farmId)
    end
    vehicle:addWearAmount(math.random() * 0.3 + 0.1)
    vehicle:setOperatingTime(1000 * 60 * 60 * (math.random() * 40 + 30))

    if rig.tractor == nil then
        self:onTractorLoaded(rig, vehicle, arguments.entry)
    else
        self:onImplementLoaded(rig, vehicle, arguments.entry)
    end
end


function TrafficSpawner:onTractorLoaded(rig, vehicle, entry)
    if vehicle.spec_aiDrivable == nil or vehicle.setAITarget == nil or vehicle.getAIRootNode == nil then
        vehicle:delete()
        self.catalog:blockFile(entry.filename, "cannot drive on its own")
        self:fail(rig, "vehicle cannot drive on its own")
        return
    end

    rig.tractor = vehicle
    table.insert(rig.vehicles, vehicle)
    TrafficSpawner.checkHeading(rig)

    if rig.implementEntry == nil then
        rig.state = TrafficSpawner.STATE_READY
        return
    end

    rig.state = TrafficSpawner.STATE_IMPLEMENT_WAIT
    rig.waitFrames = TrafficSpawner.IMPLEMENT_WAIT_FRAMES
end


function TrafficSpawner:updateImplementWait(rig)
    rig.waitFrames = rig.waitFrames - 1
    if rig.waitFrames > 0 then
        return
    end

    -- the implement waits out of physics behind the tractor until it is coupled
    rig.state = TrafficSpawner.STATE_LOADING
    local place = rig.place
    local x = place.x - math.sin(place.ry) * TrafficSpawner.IMPLEMENT_DISTANCE
    local z = place.z - math.cos(place.ry) * TrafficSpawner.IMPLEMENT_DISTANCE
    if not self:loadVehicle(rig, rig.implementEntry, x, place.y, z, false) then
        rig.state = TrafficSpawner.STATE_READY
    end
end


function TrafficSpawner:onImplementLoaded(rig, vehicle, entry)
    if vehicle.getInputAttacherJoints == nil or vehicle.getMotor ~= nil then
        vehicle:delete()
        self.catalog:blockFile(entry.filename, "cannot be pulled")
        rig.implementEntry = nil
        rig.state = TrafficSpawner.STATE_READY
        return
    end

    rig.implement = vehicle
    table.insert(rig.vehicles, vehicle)
    rig.state = TrafficSpawner.STATE_ATTACH
end


-- some shop items carry a rotation for the shop display, the tractor has to face along the lane
function TrafficSpawner.checkHeading(rig)
    local vehicle = rig.tractor
    local place = rig.place
    local dirX, _, dirZ = localDirectionToWorld(vehicle:getAIRootNode(), 0, 0, 1)
    if dirX * math.sin(place.ry) + dirZ * math.cos(place.ry) > 0 then
        return
    end

    local x, y, z = getWorldTranslation(vehicle.rootNode)
    local _, rootRy, _ = getWorldRotation(vehicle.rootNode)
    vehicle:setAbsolutePosition(x, y, z, 0, rootRy + math.pi, 0)
    LivingRoads.logDebug("%s turned round after loading", vehicle:getName())
end


-- a free rear attacher joint of the tractor that fits an input joint of the implement
function TrafficSpawner.findJoints(tractor, implement)
    for jointIndex, joint in ipairs(tractor:getAttacherJoints()) do
        if joint.jointIndex == 0 and joint.attacherJointDirection ~= nil and joint.attacherJointDirection < 0
            and tractor:getIsAttachingAllowed(joint) then
            for inputIndex, inputJoint in ipairs(implement:getInputAttacherJoints()) do
                if inputJoint.jointType == joint.jointType and implement:getIsInputAttacherActive(inputJoint)
                    and AttacherJoints.getAttacherJointCompatibility(tractor, joint, implement, inputJoint) then
                    return jointIndex, inputIndex
                end
            end
        end
    end

    return nil
end


-- puts the implement right at the hitch, so the coupling does not pull it across the road
function TrafficSpawner.placeAtHitch(tractor, jointIndex, implement, inputIndex)
    local joint = tractor:getAttacherJoints()[jointIndex]
    local inputJoint = implement:getInputAttacherJoints()[inputIndex]
    local x, y, z = localToWorld(joint.jointTransform, unpack(inputJoint.jointOrigOffsetComponent or {0, 0, 0}))

    local rx, ry, rz
    if inputJoint.jointOrigRotOffsetComponent ~= nil then
        rx, ry, rz = localRotationToWorld(joint.jointTransform, unpack(inputJoint.jointOrigRotOffsetComponent))
    else
        local dirX, _, dirZ = localDirectionToWorld(joint.jointTransform, 1, 0, 0)
        rx, ry, rz = 0, MathUtil.getYRotationFromDirection(dirX, dirZ), 0
    end

    local terrainY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    implement:setAbsolutePosition(x, math.max(y, terrainY + TrafficSpawner.TERRAIN_CLEARANCE), z, rx, ry, rz)
    if not implement.isAddedToPhysics then
        implement:addToPhysics()
    end
end


function TrafficSpawner:attach(rig)
    local tractor, implement = rig.tractor, rig.implement
    local jointIndex, inputIndex = TrafficSpawner.findJoints(tractor, implement)
    if jointIndex == nil then
        LivingRoads.logDebug("%s does not fit behind %s, the tractor drives alone", implement:getName(), tractor:getName())
        self.catalog:blockFile(rig.implementEntry.filename, "no fitting hitch")
        table.removeElement(rig.vehicles, implement)
        implement:delete()
        rig.implement = nil
        rig.implementEntry = nil
        rig.state = TrafficSpawner.STATE_READY
        return
    end

    TrafficSpawner.placeAtHitch(tractor, jointIndex, implement, inputIndex)
    -- clients that are already in the game couple on their own once the implement is there
    LivingRoadsAttachEvent.attach(tractor, implement, inputIndex, jointIndex)
    rig.state = TrafficSpawner.STATE_READY
end


-- deletes what is loaded, a load still running is cancelled and cleaned up in its callback
function TrafficSpawner.deleteRig(rig)
    rig.isRemoved = true
    if rig.loadingData ~= nil then
        rig.loadingData:cancelLoading()
    end

    for i = #rig.vehicles, 1, -1 do
        local vehicle = rig.vehicles[i]
        if not vehicle.isDeleted then
            vehicle:delete()
        end
    end
    rig.vehicles = {}
    for _, vehicle in ipairs(rig.newVehicles or {}) do
        if not vehicle.isDeleted then
            vehicle:delete()
        end
    end
    rig.newVehicles = nil
end
