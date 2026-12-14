-- Keeps one faulty combination from stopping the whole server. An error ends the update of the
-- game for that frame, and if it comes back every frame nothing is saved and nobody can join.
-- So the work on a combination is noted before it starts and crossed out when it is done. What
-- is still noted in the next update was broken off by an error: that combination goes, all the
-- others drive on. The error itself is in the log already. Combinations are the matter of the
-- server, the parts are also guarded where somebody plays.
TrafficGuard = {}

-- a path driver, the subject is its vehicle
TrafficGuard.DRIVE = 1
-- loading, parking, route search and removing, the subject is the combination
TrafficGuard.RIG = 2
-- work for no combination in particular, the subject is its name
TrafficGuard.PART = 3

TrafficGuard.PART_NETWORK = "road network"
TrafficGuard.PART_TRAFFIC = "traffic management"
TrafficGuard.PART_SCHEDULER = "sending out"
TrafficGuard.PART_MAP = "map symbols of the combinations"
TrafficGuard.PART_FIGURES = "driver figures"

-- what was being done to the subject, each step does less than the one before
TrafficGuard.STAGE_WORK = 0
TrafficGuard.STAGE_REMOVE = 1
TrafficGuard.STAGE_DELETE = 2

TrafficGuard.PART_PAUSE = 30000
TrafficGuard.PART_MAX_ERRORS = 3
TrafficGuard.PART_ERROR_WINDOW = 600000
-- nobody needs these to play, they go off with the first error
TrafficGuard.PART_LIMITS = {[TrafficGuard.PART_MAP] = 1}

TrafficGuard.count = 0
TrafficGuard.kinds = {}
TrafficGuard.subjects = {}
TrafficGuard.stages = {}
TrafficGuard.parts = {}
TrafficGuard.hasCulprit = false


function TrafficGuard.reset()
    TrafficGuard.count = 0
    TrafficGuard.kinds = {}
    TrafficGuard.subjects = {}
    TrafficGuard.stages = {}
    TrafficGuard.parts = {}
    TrafficGuard.hasCulprit = false
end


-- returns the level to hand to leave once the work is done
function TrafficGuard.enter(kind, subject, stage)
    local level = TrafficGuard.count
    local i = level + 1
    TrafficGuard.count = i
    TrafficGuard.kinds[i] = kind
    TrafficGuard.subjects[i] = subject
    TrafficGuard.stages[i] = stage or TrafficGuard.STAGE_WORK

    return level
end


function TrafficGuard.leave(level)
    for i = level + 1, TrafficGuard.count do
        TrafficGuard.subjects[i] = nil
    end
    TrafficGuard.count = level
end


-- a part that broke off pauses, after a few errors in a short time it stays off
function TrafficGuard.runPart(name, func, object, dt)
    local part = TrafficGuard.parts[name]
    if part ~= nil and (part.isOff or g_time < part.resumeTime) then
        return
    end

    local level = TrafficGuard.enter(TrafficGuard.PART, name)
    func(object, dt)
    TrafficGuard.leave(level)
end


-- at the start of every update. Each entry is taken off before it is dealt with, so an error in
-- here leaves the rest for the next update.
function TrafficGuard.handleAborted()
    while TrafficGuard.count > 0 do
        local i = TrafficGuard.count
        local kind, subject, stage = TrafficGuard.kinds[i], TrafficGuard.subjects[i], TrafficGuard.stages[i]
        TrafficGuard.leave(i - 1)

        if kind == TrafficGuard.DRIVE then
            TrafficGuard.hasCulprit = true
            TrafficGuard.onDriveAborted(subject, stage)
        elseif kind == TrafficGuard.RIG then
            TrafficGuard.hasCulprit = true
            TrafficGuard.onRigAborted(subject, stage)
        elseif not TrafficGuard.hasCulprit or subject == TrafficGuard.PART_SCHEDULER then
            -- the sending out tries again at once, so it pauses even when the combination is to blame
            TrafficGuard.hasCulprit = true
            TrafficGuard.onPartAborted(subject)
        end
    end
    TrafficGuard.hasCulprit = false
end


function TrafficGuard.onDriveAborted(vehicle, stage)
    local traffic = TrafficData.instance
    if traffic ~= nil and traffic.pool ~= nil then
        for _, rig in ipairs(traffic.pool.rigs) do
            if rig.tractor == vehicle then
                TrafficGuard.onRigAborted(rig, stage)
                return
            end
        end
    end

    -- a drive of its own, by console command with any vehicle: only the drive ends
    local driver = LivingRoads.drivers[vehicle]
    if driver == nil then
        return
    end
    print("[LivingRoads] A drive ended by the error above, the vehicle stays")
    LivingRoads.drivers[vehicle] = nil
    local level = TrafficGuard.enter(TrafficGuard.DRIVE, vehicle, TrafficGuard.STAGE_REMOVE)
    driver:release("ended by an error")
    TrafficGuard.leave(level)
end


-- every stage runs once for a combination at most, and the next one is noted before anything of
-- the vehicle is asked, which may fail just the same
function TrafficGuard.onRigAborted(rig, stage)
    local pool = TrafficData.instance ~= nil and TrafficData.instance.pool or nil
    if pool == nil or stage <= (rig.abortedStage or -1) or (stage == TrafficGuard.STAGE_WORK and rig.isRemoved) then
        return
    end
    rig.abortedStage = stage

    if stage == TrafficGuard.STAGE_WORK then
        print(string.format("[LivingRoads] Combination %d (%s) ran into the error above and is taken off the road", rig.id, rig.vehicleEntry.filename))
        local level = TrafficGuard.enter(TrafficGuard.RIG, rig, TrafficGuard.STAGE_REMOVE)
        if TrafficGuard.getIsOccupied(rig) then
            TrafficGuard.dismantle(pool, rig)
        else
            pool:removeRig(rig, "error")
        end
        TrafficGuard.leave(level)
        return
    end

    if stage == TrafficGuard.STAGE_REMOVE then
        local level = TrafficGuard.enter(TrafficGuard.RIG, rig, TrafficGuard.STAGE_DELETE)
        TrafficGuard.dismantle(pool, rig)
        TrafficGuard.leave(level)
        return
    end

    TrafficGuard.takeOffLists(pool, rig)
    print(string.format("[LivingRoads] Combination %d could not be removed and stays where it is", rig.id))
end


-- a player sits in it, it is no longer ours to delete
function TrafficGuard.getIsOccupied(rig)
    local tractor = rig.tractor
    return tractor ~= nil and not tractor.isDeleted and tractor:getIsControlled()
end


-- nothing of the mod touches it afterwards; returns its path driver
function TrafficGuard.takeOffLists(pool, rig)
    rig.isRemoved = true
    rig.routeJob, rig.deadEndJob = nil, nil
    table.removeElement(pool.rigs, rig)
    if rig.tractor == nil then
        return nil
    end

    local driver = LivingRoads.drivers[rig.tractor]
    LivingRoads.drivers[rig.tractor] = nil

    return driver
end


-- the same as removing it, without the steps that may have failed
function TrafficGuard.dismantle(pool, rig)
    local driver = TrafficGuard.takeOffLists(pool, rig)
    if TrafficGuard.getIsOccupied(rig) then
        if driver ~= nil then
            driver:release("ended by an error")
        end
        print(string.format("[LivingRoads] Combination %d left to the player", rig.id))
        return
    end

    TrafficSpawner.deleteRig(rig)
    if driver ~= nil and driver.gameTraffic ~= nil then
        driver.gameTraffic:delete(true)
    end
    print(string.format("[LivingRoads] Combination %d deleted after an error", rig.id))
end


function TrafficGuard.onPartAborted(name)
    local part = TrafficGuard.parts[name]
    if part == nil or g_time - part.errorTime > TrafficGuard.PART_ERROR_WINDOW then
        part = {numErrors = 0}
        TrafficGuard.parts[name] = part
    end
    part.numErrors = part.numErrors + 1
    part.errorTime = g_time
    part.resumeTime = g_time + TrafficGuard.PART_PAUSE
    part.isOff = part.numErrors >= (TrafficGuard.PART_LIMITS[name] or TrafficGuard.PART_MAX_ERRORS)

    if part.isOff then
        print(string.format("[LivingRoads] %d error(s) in the %s, off until the next start", part.numErrors, name))
    else
        print(string.format("[LivingRoads] The error above stopped the %s, it goes on in %d s", name, TrafficGuard.PART_PAUSE / 1000))
    end
end
