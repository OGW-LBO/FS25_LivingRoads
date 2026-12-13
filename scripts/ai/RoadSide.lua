-- The side of the road people drive on. The vehicles keep to it by themselves, they follow the
-- lanes of the map. What has to know it is everything that moves over: an offset or a lateral
-- value counts towards the own edge of the road, that is the right or the left.
RoadSide = {}

-- sign of an offset along (-dirZ, dirX), which points to the right
RoadSide.RIGHT = 1
RoadSide.LEFT = -1
-- two-lane places it takes to tell, and how many of them have to agree
RoadSide.MIN_PLACES = 20
RoadSide.MIN_SHARE = 0.75

RoadSide.sign = RoadSide.RIGHT


-- The lane of the oncoming traffic lies on the other side of the two-lane roads. Maps without
-- such roads only have the setting for the helpers of the game, which is easily forgotten.
function RoadSide.measure(network)
    local numLeft, numRight = 0, 0
    for _, node in ipairs(network.nodes) do
        if node.twinX ~= nil then
            if node.twinX * -node.dirZ + node.twinZ * node.dirX > 0 then
                numLeft = numLeft + 1
            else
                numRight = numRight + 1
            end
        end
    end

    local numPlaces = numLeft + numRight
    local isMeasured = numPlaces >= RoadSide.MIN_PLACES and math.max(numLeft, numRight) >= numPlaces * RoadSide.MIN_SHARE
    local isLeft = numLeft > numRight
    if not isMeasured then
        local aiSystem = g_currentMission.aiSystem
        isLeft = aiSystem ~= nil and aiSystem.isLeftHandTraffic == true
    end
    RoadSide.sign = isLeft and RoadSide.LEFT or RoadSide.RIGHT

    print(string.format("[LivingRoads] Traffic keeps to the %s, %s", RoadSide.getName(),
        isMeasured and string.format("so do %d of %d two-lane places", math.max(numLeft, numRight), numPlaces) or "from the settings of the map"))
end


function RoadSide.getName()
    return RoadSide.sign == RoadSide.LEFT and "left" or "right"
end


-- the point moved by the offset towards the own edge of the road
function RoadSide.getShifted(x, z, dirX, dirZ, offset)
    offset = offset * RoadSide.sign

    return x - dirZ * offset, z + dirX * offset
end


-- how far (dx, dz) reaches towards the own edge of the road, negative towards the other lane
function RoadSide.getLateral(dx, dz, dirX, dirZ)
    return (dz * dirX - dx * dirZ) * RoadSide.sign
end
