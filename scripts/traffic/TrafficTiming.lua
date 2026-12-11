-- Real time of the work the mod does in one go. A slow step on the server stops the game for
-- every player for a moment, so slow steps and long frames go into the log, together with
-- what the mod did in that frame. A long frame without any work of the mod came from elsewhere.
TrafficTiming = {}

TrafficTiming.STEP_LIMIT = 0.03
TrafficTiming.FRAME_LIMIT = 0.15
TrafficTiming.MAX_STEPS = 8

TrafficTiming.steps = {}
TrafficTiming.lastFrame = nil


function TrafficTiming.note(text)
    local steps = TrafficTiming.steps
    if #steps < TrafficTiming.MAX_STEPS then
        table.insert(steps, text)
    end
end


-- startTime from getTimeSec(), what names the step in the log
function TrafficTiming.measure(startTime, what)
    local secs = getTimeSec() - startTime
    if secs >= TrafficTiming.STEP_LIMIT then
        print(string.format("[LivingRoads] %s took %.0f ms", what, secs * 1000))
    end
    TrafficTiming.note(string.format("%s %.0f ms", what, secs * 1000))

    return secs
end


-- once per update, on the server and on the clients
function TrafficTiming.update()
    local now = getTimeSec()
    local last = TrafficTiming.lastFrame
    TrafficTiming.lastFrame = now

    local steps = TrafficTiming.steps
    if last ~= nil and now - last >= TrafficTiming.FRAME_LIMIT then
        local work = #steps > 0 and table.concat(steps, ", ") or "nothing of the mod in it"
        print(string.format("[LivingRoads] Long frame: %.0f ms, %s", (now - last) * 1000, work))
    end
    if #steps > 0 then
        TrafficTiming.steps = {}
    end
end


function TrafficTiming.reset()
    TrafficTiming.steps = {}
    TrafficTiming.lastFrame = nil
end
