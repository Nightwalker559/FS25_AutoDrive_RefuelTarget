-- Lets the user choose which fuel station AutoDrive drives to when a vehicle needs fuel,
-- per vehicle and as default for all vehicles. AutoDrive itself always takes the closest one.
-- Hooks AutoDrive's trigger manager; the settings rows are added by RefuelTargetGui.lua.

RefuelTarget = {}

-- stored choice: nil = not set (vehicle: use default), "" = nearest station, otherwise the AutoDrive marker name
RefuelTarget.NEAREST = ""
-- fuels that exist in the base game; fuels of mods (e.g. AdBlue) are found through the vehicles' consumers
RefuelTarget.BASE_FUEL_NAMES = { "DIESEL", "ELECTRICCHARGE", "METHANE", "DEF" }

local AD = FS25_AutoDrive

local state = nil

local function getFilePath()
    local missionInfo = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    local index = missionInfo ~= nil and missionInfo.savegameIndex or 0
    return string.format("%smodSettings/%s/savegame%d.xml", getUserProfileAppPath(), g_currentModName, index)
end

local function loadState()
    local loaded = { default = nil, vehicles = {} }
    local path = getFilePath()
    if fileExists(path) then
        local xml = loadXMLFile("refuelTarget", path)
        loaded.default = getXMLString(xml, "refuelTarget.default#marker")
        local i = 0
        while true do
            local key = string.format("refuelTarget.vehicles.vehicle(%d)", i)
            local id = getXMLString(xml, key .. "#id")
            if id == nil then break end
            loaded.vehicles[id] = getXMLString(xml, key .. "#marker") or RefuelTarget.NEAREST
            i = i + 1
        end
        delete(xml)
    end
    return loaded
end

local function getState()
    if state == nil then
        state = loadState()
    end
    return state
end

local function saveState()
    createFolder(getUserProfileAppPath() .. "modSettings/")
    createFolder(getUserProfileAppPath() .. "modSettings/" .. g_currentModName .. "/")
    local xml = createXMLFile("refuelTarget", getFilePath(), "refuelTarget")
    if state.default ~= nil then
        setXMLString(xml, "refuelTarget.default#marker", state.default)
    end
    local i = 0
    for id, marker in pairs(state.vehicles) do
        local key = string.format("refuelTarget.vehicles.vehicle(%d)", i)
        setXMLString(xml, key .. "#id", id)
        setXMLString(xml, key .. "#marker", marker)
        i = i + 1
    end
    saveXMLFile(xml)
    delete(xml)
end

function RefuelTarget.getVehicleChoice(vehicle)
    return getState().vehicles[vehicle.uniqueId]
end

function RefuelTarget.getDefaultChoice()
    return getState().default
end

function RefuelTarget.setVehicleChoice(vehicle, choice)
    getState().vehicles[vehicle.uniqueId] = choice
    saveState()
end

function RefuelTarget.setDefaultChoice(choice)
    getState().default = choice
    saveState()
end

-- marker name the vehicle has to drive to, nil = nearest station
function RefuelTarget.getTargetName(vehicle)
    local choice = RefuelTarget.getVehicleChoice(vehicle)
    if choice == nil then
        choice = RefuelTarget.getDefaultChoice()
    end
    if choice == nil or choice == RefuelTarget.NEAREST then
        return nil
    end
    return choice
end

-- loading stations of all productions (refinery, farm diesel production, AdBlue production, ...)
local function getProductionStations()
    local stations = {}
    local placeables = g_currentMission.placeableSystem ~= nil and g_currentMission.placeableSystem.placeables or {}
    for _, placeable in pairs(placeables) do
        local spec = placeable.spec_productionPoint
        if spec ~= nil and spec.productionPoint ~= nil and spec.productionPoint.loadingStation ~= nil then
            stations[spec.productionPoint.loadingStation] = true
        end
    end
    return stations
end

local function getFuelFillTypes()
    local fillTypes = {}
    for _, name in ipairs(RefuelTarget.BASE_FUEL_NAMES) do
        local index = g_fillTypeManager:getFillTypeIndexByName(name)
        if index ~= nil then
            fillTypes[index] = true
        end
    end
    for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
        local spec = vehicle.spec_motorized
        if spec ~= nil and spec.consumersByFillTypeName ~= nil then
            for name, consumer in pairs(spec.consumersByFillTypeName) do
                if not table.contains(AD.AutoDrive.nonFillableFillTypes, name) then
                    fillTypes[consumer.fillType] = true
                end
            end
        end
    end
    return fillTypes
end

local function isVehicleTrigger(trigger)
    return trigger.triggerNode ~= nil
        and CollisionFlag.getHasMaskFlagSet(trigger.triggerNode, CollisionFlag.FILLABLE)
        and CollisionFlag.getHasGroupFlagSet(trigger.triggerNode, CollisionFlag.TRIGGER)
end

local function offersFuel(trigger, fuelFillTypes)
    for fillType in pairs(fuelFillTypes) do
        if trigger.fillTypes[fillType] then
            return true
        end
    end
    return false
end

-- sorted names of all AutoDrive markers that lie at a fuel station (no productions), independent of the stock
function RefuelTarget.getFuelMarkers()
    local productions = getProductionStations()
    local fuelFillTypes = getFuelFillTypes()
    local positions = {}
    for _, trigger in pairs(AD.ADTriggerManager.getLoadTriggers()) do
        if trigger.fillTypes ~= nil and not productions[trigger.source] and isVehicleTrigger(trigger) and offersFuel(trigger, fuelFillTypes) then
            local x, _, z = AD.ADTriggerManager.getTriggerPos(trigger)
            if x ~= 0 or z ~= 0 then
                table.insert(positions, { x = x, z = z })
            end
        end
    end

    local names, seen = {}, {}
    for _, marker in pairs(AD.ADGraphManager:getMapMarkers()) do
        local wayPoint = AD.ADGraphManager:getWayPointById(marker.id)
        if wayPoint ~= nil and not seen[marker.name] then
            for _, position in ipairs(positions) do
                if MathUtil.vector2Length(position.x - wayPoint.x, position.z - wayPoint.z) < AD.AutoDrive.MAX_REFUEL_TRIGGER_DISTANCE then
                    seen[marker.name] = true
                    table.insert(names, marker.name)
                    break
                end
            end
        end
    end
    table.sort(names)
    return names
end

-- marker with the wanted name at a station that still has fuel; nil if there is none
local function findChosenDestination(vehicle, ignoreFillLevel, wanted)
    local best, bestDistance = nil, math.huge
    for _, item in pairs(AD.ADTriggerManager.getRefuelDestinations(vehicle, ignoreFillLevel)) do
        local marker = AD.ADGraphManager:getMapMarkerById(item.mapMarkerID)
        if marker ~= nil and marker.name == wanted and item.distance < bestDistance then
            best, bestDistance = item.mapMarkerID, item.distance
        end
    end
    return best
end

function RefuelTarget.install()
    local triggerManager = AD.ADTriggerManager
    local getRefuelTriggers = triggerManager.getRefuelTriggers
    local getClosestRefuelDestination = triggerManager.getClosestRefuelDestination

    -- productions are never refuel targets, neither for the choice nor for the nearest-station fallback
    triggerManager.getRefuelTriggers = function(vehicle, ignoreFillLevel)
        local triggers = getRefuelTriggers(vehicle, ignoreFillLevel)
        if #triggers == 0 then
            return triggers
        end
        local productions = getProductionStations()
        local result = {}
        for _, trigger in ipairs(triggers) do
            if not productions[trigger.source] then
                table.insert(result, trigger)
            end
        end
        return result
    end

    triggerManager.getClosestRefuelDestination = function(vehicle, ignoreFillLevel)
        local wanted = RefuelTarget.getTargetName(vehicle)
        if wanted ~= nil then
            local destination = findChosenDestination(vehicle, ignoreFillLevel, wanted)
            if destination ~= nil then
                return destination
            end
        end
        return getClosestRefuelDestination(vehicle, ignoreFillLevel)
    end
end

-- the saved choices belong to the savegame, so they are read again on the next load
function RefuelTarget:loadMap()
    state = nil
end

function RefuelTarget:deleteMap()
    state = nil
end

if AD ~= nil and AD.ADTriggerManager ~= nil and AD.ADGraphManager ~= nil and AD.AutoDrive ~= nil then
    RefuelTarget.install()
    addModEventListener(RefuelTarget)
else
    Logging.warning("[%s] AutoDrive not found, mod is inactive", g_currentModName)
end
