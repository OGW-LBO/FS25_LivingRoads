-- The network is put together piece by piece, a few milliseconds per frame, so the game
-- does not stall when a savegame starts. Whoever needs it at once gets the rest done
-- right away.

RoadNetwork.BUILD_SLICE = 0.008


-- each stage works off its pieces one by one; a finish returning false stops the build
function RoadNetwork:getBuildStages()
    local work, joinDistance, search
    local function getNodeCount()
        return #self.nodes
    end

    return {
        {name = "splines", count = function() return #self.splines end, unit = function(i) self:sampleSplineAt(i) end},
        {name = "grid", finish = function() return self:fillGrid() end},
        {name = "joins", start = function() joinDistance = math.max(RoadNetwork.JOIN_DISTANCE, self.spacing * 0.6) end,
            count = getNodeCount, unit = function(i) self:joinSplineNode(i, joinDistance) end},
        {name = "junction search", start = function() work = self:startJunctions() end, count = getNodeCount, unit = function(i) work.addNode(i) end},
        {name = "junction detours", step = function() return work.detourNext() end},
        {name = "junction fitting", step = function() return work.fitNext() end, finish = function() work.finish() self.groundCache = nil end},
        {name = "turning places", start = function() self.stats.turns = 0 end, count = getNodeCount, unit = function(i) self:connectTurnNode(i) end},
        {name = "lanes", start = function() self:startLanes() end, count = getNodeCount, unit = function(i) self:detectLaneNode(i) end,
            finish = function() RoadSide.measure(self) end},
        {name = "main network", start = function() search = self:newMainNetworkSearch() end, step = function() return search.step() end,
            finish = function() self:printBuildStats() end}
    }
end


function RoadNetwork:continueBuild(deadline)
    local state = self.buildState
    while state ~= nil do
        local stage = state.stages[state.stage]
        if stage == nil then
            self:endBuild(true)
            return
        end

        if state.index == 0 then
            if stage.start ~= nil then
                stage.start()
            end
            state.count = stage.count ~= nil and stage.count() or 0
            state.index = 1
        end

        self.sliceStage = stage.name
        if stage.step ~= nil then
            while not stage.step() do
                if getTimeSec() >= deadline then
                    return
                end
            end
        end
        while state.index <= state.count do
            stage.unit(state.index)
            state.index = state.index + 1
            if getTimeSec() >= deadline then
                return
            end
        end

        if stage.finish ~= nil and stage.finish() == false then
            self:endBuild(false)
            return
        end
        state.stage = state.stage + 1
        state.index = 0
        if getTimeSec() >= deadline then
            return
        end
    end
end


function RoadNetwork:endBuild(isComplete)
    self.buildState = nil
    self.isBuilding = false
    if not isComplete then
        return
    end

    local stats = self.stats
    self:noteSlice()
    print(string.format("[LivingRoads] Built in %.0f ms over %d frames, longest frame %.1f ms (%s): %d lane probes, %d lanes cut, %d of %d ground cells with posts or walls, %d block probes",
        (getTimeSec() - self.buildStart) * 1000, self.buildFrames, self.longestSlice * 1000, self.longestStage or "-", stats.laneProbes or 0,
        stats.blockedLanes or 0, stats.obstructedCells or 0, stats.cellProbes or 0, stats.blockProbes or 0))
end


function RoadNetwork:noteSlice()
    local slice = getTimeSec() - self.sliceStart
    if slice > self.longestSlice then
        self.longestSlice, self.longestStage = slice, self.sliceStage
    end
end


-- called every frame on the server
function RoadNetwork:updateBuild()
    if not self.isBuilt then
        self:beginBuild()
        return
    end
    if self.buildState == nil then
        return
    end

    self.sliceStart = getTimeSec()
    self.buildFrames = self.buildFrames + 1
    self:continueBuild(self.sliceStart + RoadNetwork.BUILD_SLICE)
    if self.buildState ~= nil then
        self:noteSlice()
    end
end


function RoadNetwork:ensureBuilt()
    if not self.isBuilt then
        self:build()
    elseif self.buildState ~= nil then
        self.sliceStart = getTimeSec()
        self:continueBuild(math.huge)
    end
end
