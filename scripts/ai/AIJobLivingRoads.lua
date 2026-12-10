AIJobLivingRoads = {}
local AIJobLivingRoads_mt = Class(AIJobLivingRoads, AIJob)


function AIJobLivingRoads.new(isServer, customMt)
    local self = AIJob.new(isServer, customMt or AIJobLivingRoads_mt)

    self.followRoadTask = AITaskFollowRoad.new(isServer, self)
    self:addTask(self.followRoadTask)

    self.vehicleParameter = AIParameterVehicle.new()
    self:addNamedParameter("vehicle", self.vehicleParameter)

    return self
end


-- path and profile only exist on the server, clients never drive
function AIJobLivingRoads:setRoute(path, profile)
    self.path = path
    self.profile = profile
end


function AIJobLivingRoads:start(farmId)
    AIJobLivingRoads:superClass().start(self, farmId)

    local vehicle = self.vehicleParameter:getVehicle()
    if vehicle ~= nil then
        if self.isServer then
            if vehicle.spec_drivable ~= nil then
                self.previousCruiseSpeed = vehicle.spec_drivable.cruiseControl.speed
            end
            if self.profile ~= nil then
                vehicle:setCruiseControlMaxSpeed(self.profile.maxSpeed, nil)
            end
            -- driveToPoint never exceeds the cruise control speed, createAgent resets this as well
            vehicle.spec_aiDrivable.cruiseControlLimit = math.huge
        end

        vehicle:aiJobStarted(self, self.helperIndex, farmId)
    end
end


function AIJobLivingRoads:stop(aiMessage)
    local vehicle = self.vehicleParameter:getVehicle()

    if self.isServer then
        print(string.format("[LivingRoads] Job ended: %s", aiMessage ~= nil and ClassUtil.getClassNameByObject(aiMessage) or "no message"))
    end
    if vehicle ~= nil then
        if self.isServer then
            vehicle:deleteAgent()
            if self.previousCruiseSpeed ~= nil then
                vehicle:setCruiseControlMaxSpeed(self.previousCruiseSpeed, nil)
            end
        end

        vehicle:aiJobFinished()
    end

    AIJobLivingRoads:superClass().stop(self, aiMessage)
end


function AIJobLivingRoads:setValues()
    self:resetTasks()
    self.followRoadTask:setVehicle(self.vehicleParameter:getVehicle())
end


function AIJobLivingRoads:validate(farmId)
    self:setParameterValid(true)

    local isValid, errorMessage = self.vehicleParameter:validate()
    if not isValid then
        self.vehicleParameter:setIsValid(false)
    end

    return isValid, errorMessage
end


function AIJobLivingRoads:getIsAvailableForVehicle(vehicle)
    return false
end


function AIJobLivingRoads:getPricePerMs()
    return 0
end
