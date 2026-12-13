-- What a drive shows with lrDebug and what it reports at its end.

function RoadDriver:drawDebug(x, z, index, s, tx, ty, tz, leg)
    local path = self.path

    for i = math.max(1, index - 10), math.min(path.numPoints - 1, index + 60) do
        local y1 = math.max(path.y[i], getTerrainHeightAtWorldPos(g_terrainNode, path.x[i], 0, path.z[i])) + 0.3
        local y2 = math.max(path.y[i + 1], getTerrainHeightAtWorldPos(g_terrainNode, path.x[i + 1], 0, path.z[i + 1])) + 0.3
        local r, g, b = 0, 1, 0
        if path.isReverse[i + 1] then
            r, g, b = 1, 0.5, 0
        end
        drawDebugLine(path.x[i], y1, path.z[i], r, g, b, path.x[i + 1], y2, path.z[i + 1], r, g, b, true)
    end

    local px, py, pz = RoadNetwork.getPathPoint(path, s, index)
    local vy = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    drawDebugLine(x, vy + 0.5, z, 1, 0, 0, px, math.max(py, vy) + 0.5, pz, 1, 0, 0, true)
    drawDebugLine(tx, ty, tz, 0, 0, 1, tx, ty + 3, tz, 0, 0, 1, true)
end


function RoadDriver:printStats(result)
    local stats = self.stats
    if stats == nil then
        return
    end

    local distance = math.max(0, self.pathS - stats.startS)
    local seconds = math.max(0.001, (g_time - stats.startTime) / 1000)
    print(string.format("[LivingRoads] Drive %s after %.0f of %.0f m in %.0f s (%.1f km/h), off path avg %.2f m, max %.2f m at %.0f %.0f, %d obstacle stops",
        result, distance, self.path.length, seconds, distance / seconds * 3.6,
        stats.deviationSum / math.max(1, stats.deviationSamples), stats.deviationMax, stats.deviationX, stats.deviationZ,
        stats.obstacleStops))
end


function RoadDriver:printObstacleStop(distance)
    local scanner = self.scanner
    print(string.format("[LivingRoads] Obstacle stop: %s at %.0f %.0f, %.1f m ahead, own position %.0f %.0f",
        tostring(scanner.hitKind), scanner.hitX or 0, scanner.hitZ or 0, distance, self.path.x[self.pathIndex], self.path.z[self.pathIndex]))
end


function RoadEncounter:printRole(spotS)
    local names = {"waits", "backs up", "is stuck", "passes"}
    print(string.format("[LivingRoads] %s %s for %s, %.1f m to the %s", self.driver.vehicle:getName(), names[self.role],
        self.roleVehicle:getName(), self.roleOffset, RoadSide.getName()))
    if spotS ~= nil then
        print("[LivingRoads]   own side " .. self.yield:getStationText(spotS))
    end
end


-- free to pass and still standing beside the other one for a while: touching its trailer
-- or held by the verge, the line says which
function RoadEncounter:checkPassStuck(passState, partner, other)
    local driver = self.driver
    if passState ~= "passes" or driver.isWaiting or driver.vehicle:getLastSpeed() >= RoadEncounter.MOVING_SPEED * 0.25 then
        self.passStandTime = 0
        return
    end
    self.passStandTime = (self.passStandTime or 0) + RoadEncounter.INTERVAL
    if self.passStandTime >= RoadEncounter.PASS_STUCK_TIME and not self.hasReportedStuck and LivingRoads.debug then
        self.hasReportedStuck = true
        local x, _, z = getWorldTranslation(driver.vehicle.rootNode)
        local trailer = other ~= nil and other.yield:getTrailerDeviation() or nil
        print(string.format("[LivingRoads] %s stands beside %s at %.0f %.0f although free to pass: own shift %.1f m, off path %.1f m, %s over by %.1f m, its trailer %s",
            driver.vehicle:getName(), partner.vehicle:getName(), x, z, self.offset, driver.deviation or 0, partner.vehicle:getName(),
            other ~= nil and other.driver.deviation or 0, trailer ~= nil and string.format("by %.1f m", trailer) or "none"))
    end
end
