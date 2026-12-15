-- How far a combination sticks out of its line in a bend: the front swings out, a trailer cuts
-- in. Two that pass each other there need this much more room than on a straight road.
RoadBend = {}

-- never more than this for one combination, the line itself already keeps to the road
RoadBend.MAX_SWING = 1


-- the length that sticks out of the line: up to the front, or to the axle of a trailer about
-- halfway back
function RoadBend.getSwingLength(profile)
    if profile.hasTrailer then
        return math.max(profile.front, (profile.length - profile.front) * 0.5)
    end

    return profile.front
end


function RoadBend.getSwing(swingLength, curvature)
    return math.min(RoadBend.MAX_SWING, swingLength * swingLength * 0.5 * math.abs(curvature))
end


-- the tightest bend of the path between two positions
function RoadBend.getMaxCurvature(path, fromS, toS, hint)
    local _, _, _, _, _, index = RoadNetwork.getPathPoint(path, math.max(0, fromS), hint)
    local curvature = 0
    while index <= path.numPoints and path.s[index] <= toS do
        curvature = math.max(curvature, math.abs(RoadNetwork.getPathCurvature(path, index)))
        index = index + 1
    end

    return curvature
end
