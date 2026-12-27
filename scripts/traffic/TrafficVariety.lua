-- Keeps the same neighbour from coming back right away: what was sent out last waits until
-- others had their turn, the vehicles as well as what they pull. Server only.
TrafficVariety = {}
local TrafficVariety_mt = Class(TrafficVariety)

TrafficVariety.MAX_WAITING = 20
-- of a short list only this share waits, the rest is there to choose from
TrafficVariety.MAX_WAITING_SHARE = 0.5


function TrafficVariety.new()
    local self = setmetatable({}, TrafficVariety_mt)

    -- filenames in the order they were sent out, each of them once
    self.sent = {}

    return self
end


function TrafficVariety:add(filename)
    table.removeElement(self.sent, filename)
    table.insert(self.sent, filename)
end


-- a random entry of the list, nil if there is none
function TrafficVariety:pick(entries)
    local isListed = {}
    for _, entry in ipairs(entries) do
        isListed[entry.filename] = true
    end

    local isWaiting = {}
    local numWaiting = math.min(TrafficVariety.MAX_WAITING, math.floor(#entries * TrafficVariety.MAX_WAITING_SHARE))
    for i = #self.sent, 1, -1 do
        if numWaiting <= 0 then
            break
        end
        local filename = self.sent[i]
        if isListed[filename] then
            isWaiting[filename] = true
            numWaiting = numWaiting - 1
        end
    end

    local free = {}
    for _, entry in ipairs(entries) do
        if not isWaiting[entry.filename] then
            table.insert(free, entry)
        end
    end
    if #free == 0 then
        return nil
    end

    return free[math.random(#free)]
end
