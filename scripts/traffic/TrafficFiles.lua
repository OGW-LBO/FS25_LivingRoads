-- File names and keys are still those of the former name NachbarFelder, so placed waypoints,
-- server configs and savegames carry over unchanged.
TrafficFiles = {}

TrafficFiles.LEGACY_FOLDER = "FS25_NachbarFelder"
TrafficFiles.MAP_ID_LENGTH = 80


-- reads fall back to the folder of the old mod name as long as the own file is missing,
-- writes always go to the own folder
function TrafficFiles.getReadPath(directory, filename)
    local path = directory .. filename
    if fileExists(path) then
        return path
    end

    local parent = string.match(directory, "^(.*[/\\])[^/\\]+[/\\]$")
    if parent ~= nil then
        local legacyPath = parent .. TrafficFiles.LEGACY_FOLDER .. "/" .. filename
        if fileExists(legacyPath) then
            return legacyPath
        end
    end

    return path
end


-- map id for file names, e.g. FS25_Beuren.MultifruitModMap_Beuren, else the last folder
-- of the map directory
function TrafficFiles.getMapId()
    local mission = g_currentMission
    if mission == nil then
        return nil
    end

    local mapId
    local missionInfo = mission.missionInfo
    if missionInfo ~= nil and type(missionInfo.mapId) == "string" and missionInfo.mapId ~= "" then
        mapId = missionInfo.mapId
    elseif type(mission.baseDirectory) == "string" then
        mapId = string.match(mission.baseDirectory, "([^/\\]+)[/\\]*$")
    end
    if mapId == nil or mapId == "" then
        return nil
    end

    mapId = string.gsub(mapId, "[^%w]", "_")
    mapId = string.gsub(mapId, "_+", "_")

    return string.sub(mapId, 1, TrafficFiles.MAP_ID_LENGTH)
end


function TrafficFiles.loadXML(path, name)
    if path == nil or not fileExists(path) then
        return nil
    end

    local xmlFile = loadXMLFile(name, path)
    if xmlFile == nil or xmlFile == 0 then
        return nil
    end

    return xmlFile
end


function TrafficFiles.createXML(path, name, rootName)
    local xmlFile = createXMLFile(name, path, rootName)
    if xmlFile == nil or xmlFile == 0 then
        print("[LivingRoads] Could not write " .. tostring(path))
        return nil
    end

    return xmlFile
end


function TrafficFiles.parseBool(value)
    if type(value) == "boolean" then
        return value
    end
    if type(value) == "number" then
        return value ~= 0
    end

    value = string.lower(tostring(value))
    if value == "true" or value == "1" or value == "on" or value == "an" then
        return true
    end
    if value == "false" or value == "0" or value == "off" or value == "aus" then
        return false
    end

    return nil
end
