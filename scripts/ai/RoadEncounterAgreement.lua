-- An agreement between two drives (one waits or backs up, the other passes) has to outlast
-- the moments one of them does not see the other as oncoming, e.g. while backing out of view
-- at a junction, or while a third vehicle comes nearer. Only the passing one ends it.


-- the other part of our agreement, as long as it still holds it with us
function RoadEncounter:getAgreedPartner()
    local vehicle = self.roleVehicle
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    local driver = LivingRoads.drivers[vehicle]
    if driver == nil or driver:getIsFinished() or driver.encounter == nil then
        return nil
    end
    local other = driver.encounter
    local ownVehicle = self.driver.vehicle
    if other.role == nil or other.roleVehicle ~= ownVehicle then
        return nil
    end

    local x, _, z = getWorldTranslation(ownVehicle:getAIRootNode())
    local otherX, _, otherZ = getWorldTranslation(vehicle:getAIRootNode())
    local toX, toZ = otherX - x, otherZ - z
    if MathUtil.vector2Length(toX, toZ) > RoadEncounter.RANGE_MAX then
        return nil
    end

    -- passing is over once the other one is behind us
    if self.role == RoadEncounter.ROLE_PASS then
        local dirX, _, dirZ = localDirectionToWorld(ownVehicle:getAIRootNode(), 0, 0, 1)
        if toX * dirX + toZ * dirZ < 0 then
            return nil
        end
    end

    return other
end


-- plans with the agreement alone while the partner is out of sight
function RoadEncounter:planAgreed(s, other)
    self.partner = nil
    self.holdS = nil
    self.usesVerge = false
    self.isTight = false
    self.speed = RoadEncounter.VERGE_SPEED

    if self.role == RoadEncounter.ROLE_PASS then
        self.targetOffset = math.min(self.targetOffset, self.offset)
        if not other:getIsInPlace() then
            self.isTight = true
            self.holdS = s
        end
        return
    end

    self:planMakingWay(s)
end
