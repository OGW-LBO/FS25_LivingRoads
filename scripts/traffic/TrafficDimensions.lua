-- How wide an item of the shop is, whether it hangs on the three-point linkage and whether it is a
-- motorbike. The shop data tells none of it, so the vehicle file is read once per session.
TrafficDimensions = {}

TrafficDimensions.MOUNTED_JOINT = "implement"
TrafficDimensions.JOINT_PATHS = {
    "vehicle.attachable.inputAttacherJoints.inputAttacherJoint(0)",
    "vehicle.attachable.inputAttacherJointConfigurations.inputAttacherJointConfiguration(0).inputAttacherJoint(0)",
}
-- filename -> {width = metres or nil, isMounted = bool, isMotorbike = bool}
TrafficDimensions.items = {}


local function read(filename)
    local dimensions = {isMounted = false, isMotorbike = false}
    local xmlFile = XMLFile.load("livingRoadsDimensions", filename, Vehicle.xmlSchema)
    if xmlFile == nil then
        return dimensions
    end

    local width = xmlFile:getValue("vehicle.base.size#width")
    if width ~= nil and width > 0 then
        dimensions.width = width
    end
    dimensions.isMotorbike = xmlFile:hasProperty("vehicle.motorbike")
    for _, path in ipairs(TrafficDimensions.JOINT_PATHS) do
        local jointType = xmlFile:getValue(path .. "#jointType")
        if jointType ~= nil then
            dimensions.isMounted = jointType == TrafficDimensions.MOUNTED_JOINT
            break
        end
    end
    xmlFile:delete()

    return dimensions
end


function TrafficDimensions.get(filename)
    local dimensions = TrafficDimensions.items[filename]
    if dimensions == nil then
        dimensions = read(filename)
        TrafficDimensions.items[filename] = dimensions
    end

    return dimensions
end
