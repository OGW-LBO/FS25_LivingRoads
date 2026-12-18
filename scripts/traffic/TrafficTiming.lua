-- Real time of the work the mod does in one go, only while the debug log is on. A slow step
-- on the server stops the game for every player for a moment, so slow steps and long frames
-- go into the log, together with what the mod did in that frame. Long frames are summed up
-- every few minutes with the longest of them. A long frame without any work of the mod came
-- from elsewhere. A dedicated server without players slows itself down to a few frames a
-- second, its frames are not reported then, slow steps still are.
TrafficTiming = {}

TrafficTiming.STEP_LIMIT = 0.03
TrafficTiming.FRAME_LIMIT = 0.15
TrafficTiming.MAX_STEPS = 8
TrafficTiming.SUMMARY_INTERVAL = 300

TrafficTiming.steps = {}
TrafficTiming.lastFrame = nil
TrafficTiming.summaryStart = nil
TrafficTiming.numLongFrames = 0
TrafficTiming.longestFrame = 0
TrafficTiming.longestWork = nil


function TrafficTiming.getIsActive()
    local traffic = TrafficData.instance
    return traffic ~= nil and traffic.settings ~= nil and traffic.settings:get("debugLog") == true
end


-- nil while the debug log is off, measure then does nothing
function TrafficTiming.start()
    if not TrafficTiming.getIsActive() then
        return nil
    end

    return getTimeSec()
end


-- a step without a time of its own, named by a format string and its values
function TrafficTiming.note(what, ...)
    local steps = TrafficTiming.steps
    if #steps < TrafficTiming.MAX_STEPS and TrafficTiming.getIsActive() then
        table.insert(steps, string.format(what, ...))
    end
end


-- startTime from TrafficTiming.start(), the step is named by a format string and its values
function TrafficTiming.measure(startTime, what, ...)
    if startTime == nil then
        return
    end

    local secs = getTimeSec() - startTime
    local name = string.format(what, ...)
    if secs >= TrafficTiming.STEP_LIMIT then
        LivingRoads.logDebug("%s took %.0f ms", name, secs * 1000)
    end
    TrafficTiming.note("%s %.0f ms", name, secs * 1000)
end


-- once per update, on the server and on the clients
function TrafficTiming.update()
    if not TrafficTiming.getIsActive() then
        TrafficTiming.reset()
        return
    end

    local now = getTimeSec()
    local last = TrafficTiming.lastFrame
    TrafficTiming.lastFrame = now

    local steps = TrafficTiming.steps
    if last ~= nil and now - last >= TrafficTiming.FRAME_LIMIT and not TrafficTiming.getIsServerEmpty() then
        TrafficTiming.numLongFrames = TrafficTiming.numLongFrames + 1
        if now - last > TrafficTiming.longestFrame then
            TrafficTiming.longestFrame = now - last
            TrafficTiming.longestWork = #steps > 0 and table.concat(steps, ", ") or "nothing of the mod in it"
        end
    end
    if #steps > 0 then
        TrafficTiming.steps = {}
    end

    TrafficTiming.summaryStart = TrafficTiming.summaryStart or now
    if now - TrafficTiming.summaryStart >= TrafficTiming.SUMMARY_INTERVAL then
        TrafficTiming.writeSummary()
        TrafficTiming.summaryStart = now
    end
end


function TrafficTiming.writeSummary()
    if TrafficTiming.numLongFrames > 0 then
        LivingRoads.logDebug("Long frames in the last %d min: %d, longest %.0f ms, %s", TrafficTiming.SUMMARY_INTERVAL / 60,
            TrafficTiming.numLongFrames, TrafficTiming.longestFrame * 1000, TrafficTiming.longestWork)
    end
    TrafficTiming.numLongFrames = 0
    TrafficTiming.longestFrame = 0
    TrafficTiming.longestWork = nil
end


-- only known on a dedicated server, there it counts the players who joined
function TrafficTiming.getIsServerEmpty()
    local traffic = TrafficData.instance
    return traffic ~= nil and traffic.numPlayers == 0
end


function TrafficTiming.reset()
    if #TrafficTiming.steps > 0 then
        TrafficTiming.steps = {}
    end
    TrafficTiming.lastFrame = nil
    TrafficTiming.summaryStart = nil
    TrafficTiming.numLongFrames = 0
    TrafficTiming.longestFrame = 0
    TrafficTiming.longestWork = nil
end
