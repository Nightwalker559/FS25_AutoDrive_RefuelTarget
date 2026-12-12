-- Lets the user choose which fuel station AutoDrive drives to when a vehicle needs fuel,
-- per vehicle and as default for all vehicles. AutoDrive itself always takes the closest one.
-- Two kinds of fuel have their own choice: diesel/electricity/methane and, with the DEF mod pack,
-- AdBlue (the game's DEF). Hooks AutoDrive's trigger manager; the settings rows are added by RefuelTargetGui.lua.

RefuelTarget = {}

-- stored choice: nil = not set (vehicle: use default), "" = nearest station, otherwise the AutoDrive marker name
RefuelTarget.NEAREST = ""
RefuelTarget.GROUP_FUEL = "fuel"
RefuelTarget.GROUP_DEF = "def"
-- the mod that makes AdBlue (DEF) a fuel of its own; without it the DEF choice does not exist
RefuelTarget.DEF_MOD = "FS25_DefModPack"
-- fuels of the base game; fuels of other mods are found through the vehicles' consumers
RefuelTarget.BASE_FUEL_NAMES = { "DIESEL", "ELECTRICCHARGE", "METHANE" }
RefuelTarget.DEF_NAME = "DEF"

local AD = FS25_AutoDrive

-- attribute of the savegame file per group
local XML_ATTRIBUTE = { fuel = "marker", def = "defMarker" }

local state = nil

local function getFilePath()
    local missionInfo = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    local index = missionInfo ~= nil and missionInfo.savegameIndex or 0
    return string.format("%smodSettings/%s/savegame%d.xml", getUserProfileAppPath(), g_currentModName, index)
end

local function loadState()
    local loaded = { default = {}, vehicles = {} }
    local path = getFilePath()
    if fileExists(path) then
        local xml = loadXMLFile("refuelTarget", path)
        for group, attribute in pairs(XML_ATTRIBUTE) do
            loaded.default[group] = getXMLString(xml, "refuelTarget.default#" .. attribute)
        end
        local i = 0
        while true do
            local key = string.format("refuelTarget.vehicles.vehicle(%d)", i)
            local id = getXMLString(xml, key .. "#id")
            if id == nil then break end
            local entry = {}
            for group, attribute in pairs(XML_ATTRIBUTE) do
                entry[group] = getXMLString(xml, key .. "#" .. attribute)
            end
            loaded.vehicles[id] = entry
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
    for group, attribute in pairs(XML_ATTRIBUTE) do
        if state.default[group] ~= nil then
            setXMLString(xml, "refuelTarget.default#" .. attribute, state.default[group])
        end
    end
    local i = 0
    for id, entry in pairs(state.vehicles) do
        local key = string.format("refuelTarget.vehicles.vehicle(%d)", i)
        setXMLString(xml, key .. "#id", id)
        for group, attribute in pairs(XML_ATTRIBUTE) do
            if entry[group] ~= nil then
                setXMLString(xml, key .. "#" .. attribute, entry[group])
            end
        end
        i = i + 1
    end
    saveXMLFile(xml)
    delete(xml)
end

function RefuelTarget.isDefActive()
    return g_modIsLoaded ~= nil and g_modIsLoaded[RefuelTarget.DEF_MOD] == true
end

function RefuelTarget.getVehicleChoice(vehicle, group)
    local entry = getState().vehicles[vehicle.uniqueId]
    return entry ~= nil and entry[group] or nil
end

function RefuelTarget.getDefaultChoice(group)
    return getState().default[group]
end

function RefuelTarget.setVehicleChoice(vehicle, group, choice)
    local vehicles = getState().vehicles
    local entry = vehicles[vehicle.uniqueId] or {}
    entry[group] = choice
    vehicles[vehicle.uniqueId] = next(entry) ~= nil and entry or nil
    saveState()
end

function RefuelTarget.setDefaultChoice(group, choice)
    getState().default[group] = choice
    saveState()
end

-- marker name the vehicle has to drive to for this kind of fuel, nil = nearest station
function RefuelTarget.getTargetName(vehicle, group)
    if group == RefuelTarget.GROUP_DEF and not RefuelTarget.isDefActive() then
        return nil
    end
    local choice = RefuelTarget.getVehicleChoice(vehicle, group)
    if choice == nil then
        choice = RefuelTarget.getDefaultChoice(group)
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

local function getDefFillType()
    return g_fillTypeManager:getFillTypeIndexByName(RefuelTarget.DEF_NAME)
end

-- fill types of one kind of fuel: AdBlue (DEF) on its own, or everything else AutoDrive refuels
local function getFuelFillTypes(group)
    local def = getDefFillType()
    local fillTypes = {}
    if group == RefuelTarget.GROUP_DEF then
        if def ~= nil then
            fillTypes[def] = true
        end
        return fillTypes
    end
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
                if consumer.fillType ~= def and not table.contains(AD.AutoDrive.nonFillableFillTypes, name) then
                    fillTypes[consumer.fillType] = true
                end
            end
        end
    end
    return fillTypes
end

-- kind of fuel the vehicle needs now: fuel first, AdBlue only when nothing else is needed (the next trip then)
local function getRequiredGroup(vehicle, ignoreFillLevel)
    local def = getDefFillType()
    local group = nil
    for _, fillType in ipairs(AD.AutoDrive.getRequiredRefuels(vehicle, ignoreFillLevel)) do
        if fillType ~= def then
            return RefuelTarget.GROUP_FUEL
        end
        group = RefuelTarget.GROUP_DEF
    end
    return group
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

-- sorted names of all AutoDrive markers that lie at a station of this kind of fuel (no productions), independent of the stock
function RefuelTarget.getFuelMarkers(group)
    local productions = getProductionStations()
    local fuelFillTypes = getFuelFillTypes(group)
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
        local group = getRequiredGroup(vehicle, ignoreFillLevel)
        local wanted = group ~= nil and RefuelTarget.getTargetName(vehicle, group) or nil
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
