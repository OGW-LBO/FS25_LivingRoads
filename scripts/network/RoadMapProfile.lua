-- What kind of map this is: how much road the traffic can use, how much of it is single-lane,
-- how many tight bends there are and how many junctions turned out blocked. Measured on the
-- finished network, so it fits any map.
RoadMapProfile = {}

-- two lanes closer than this leave no room for two wide vehicles side by side
RoadMapProfile.MIN_LANE_WIDTH = 2.6
-- m, a bend where a long combination needs more than its lane
RoadMapProfile.TIGHT_RADIUS = 12


-- returns nil while the network is not ready. Lengths in km of road: each of two opposite lanes
-- counts half.
function RoadMapProfile.measure(network, terrainSize)
    if not network:getIsReady() then
        return nil
    end

    local wide, narrow, oneWay, numTight = 0, 0, 0, 0
    for index in pairs(network.mainNetwork) do
        local node = network.nodes[index]
        local nextNode = node.nextNode ~= nil and network.nodes[node.nextNode] or nil
        if nextNode ~= nil then
            local length = MathUtil.vector2Length(nextNode.x - node.x, nextNode.z - node.z) * 0.5
            if node.lanes == RoadNetwork.LANES_UNKNOWN then
                -- mostly the short arcs within junctions, nobody comes the other way there
                oneWay = oneWay + length
            else
                if node.lanes == RoadNetwork.LANES_DOUBLE and node.laneWidth >= RoadMapProfile.MIN_LANE_WIDTH then
                    wide = wide + length
                else
                    narrow = narrow + length
                end
                if node.radius < RoadMapProfile.TIGHT_RADIUS then
                    numTight = numTight + 0.5
                end
            end
        end
    end

    local stats = network.stats
    local numBlocked = stats.blockedJunctions or 0
    local numJunctions = (stats.junctions or 0) + numBlocked
    local twoWay = wide + narrow

    return {
        terrainSize = terrainSize,
        numSplines = #network.splines,
        laneLength = math.floor(stats.totalLength / 100 + 0.5) / 10,
        wideLength = (wide + oneWay) / 1000,
        narrowLength = narrow / 1000,
        narrowShare = twoWay > 0 and narrow / twoWay or 0,
        tightPerKm = twoWay > 0 and numTight / (twoWay / 1000) or 0,
        blockedShare = numJunctions > 0 and numBlocked / numJunctions or 0,
    }
end


-- a stored profile is only good for the same terrain with the same lanes
function RoadMapProfile.getIsFor(profile, network, terrainSize)
    return profile.terrainSize == terrainSize and profile.numSplines == #network.splines
        and math.abs(profile.laneLength - network.stats.totalLength / 1000) < 0.15
end


function RoadMapProfile.getText(profile)
    return string.format("terrain %d m, %.1f km of road in use, %d%% of it single-lane, %.1f tight bends per km, %d%% of the junctions blocked",
        profile.terrainSize, profile.wideLength + profile.narrowLength, math.floor(profile.narrowShare * 100 + 0.5), profile.tightPerKm,
        math.floor(profile.blockedShare * 100 + 0.5))
end
