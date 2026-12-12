-- Lets the user choose which fuel station AutoDrive drives to when a vehicle needs fuel,
-- per vehicle and as default for all vehicles. AutoDrive itself always takes the closest one.
-- Two kinds of fuel have their own choice: diesel/electricity/methane and, with the DEF mod pack,
-- AdBlue (the game's DEF). Hooks AutoDrive's trigger manager; the settings rows are added by RefuelTargetGui.lua.

RefuelTarget = {}

-- g_currentModName only exists while the mod loads, later it is nil
RefuelTarget.MOD_NAME = g_currentModName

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
    return string.format("%smodSettings/%s/savegame%d.xml", getUserProfileAppPath(), RefuelTarget.MOD_NAME, index)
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
    createFolder(getUserProfileAppPath() .. "modSettings/" .. RefuelTarget.MOD_NAME .. "/")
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

local function getDefFillType()
    return g_fillTypeManager:getFillTypeIndexByName(RefuelTarget.DEF_NAME)
end

-- fill types a vehicle burns, as AutoDrive sees them (AdBlue = the game's DEF)
local function getVehicleFuelFillTypes(vehicle, group)
    local def = getDefFillType()
    local fillTypes = {}
    local spec = vehicle.spec_motorized
    if spec ~= nil and spec.consumersByFillTypeName ~= nil then
        for name, consumer in pairs(spec.consumersByFillTypeName) do
            local isDef = consumer.fillType == def
            if isDef == (group == RefuelTarget.GROUP_DEF) and not table.contains(AD.AutoDrive.nonFillableFillTypes, name) then
                fillTypes[consumer.fillType] = true
            end
        end
    end
    return fillTypes
end

-- fill types of one kind of fuel: AdBlue (DEF) on its own, or everything else AutoDrive refuels.
-- With a vehicle only what this vehicle can take, without one everything any vehicle of the savegame can take.
local function getFuelFillTypes(group, vehicle)
    if vehicle ~= nil then
        return getVehicleFuelFillTypes(vehicle, group)
    end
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
    for _, other in pairs(g_currentMission.vehicleSystem.vehicles) do
        for fillType in pairs(getVehicleFuelFillTypes(other, group)) do
            fillTypes[fillType] = true
        end
    end
    return fillTypes
end

-- does the vehicle take this kind of fuel at all (an electric vehicle has no AdBlue tank, a diesel vehicle may have)
function RefuelTarget.canRefuel(vehicle, group)
    return next(getVehicleFuelFillTypes(vehicle, group)) ~= nil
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

-- Loading stations a vehicle of this farm may refuel at: gas stations and charging points (open to everyone)
-- and tanks of the farm itself. Productions (refinery, farm diesel), shops, transfer points of trains and
-- tanks of other farms are left out, so are triggers that belong to no placeable.
local function getRefuelStations(farmId)
    local stations = {}
    local placeables = g_currentMission.placeableSystem ~= nil and g_currentMission.placeableSystem.placeables or {}
    for _, placeable in pairs(placeables) do
        if placeable.spec_productionPoint == nil then
            local gasStation = placeable.spec_buyingStation ~= nil and placeable.spec_buyingStation.buyingStation or nil
            local chargingStation = placeable.spec_chargingStation ~= nil and placeable.spec_chargingStation.buyingStation or nil
            local tank = placeable.spec_silo ~= nil and placeable.spec_silo.loadingStation or nil
            if gasStation ~= nil then
                stations[gasStation] = true
            elseif chargingStation ~= nil then
                stations[chargingStation] = true
            elseif tank ~= nil and placeable:getOwnerFarmId() == farmId then
                stations[tank] = true
            end
        end
    end
    return stations
end

-- a trigger that gives nothing but fuels (a shop for all liquids is no fuel station)
local function offersOnlyFuel(trigger, fuelFillTypes)
    for fillType, offered in pairs(trigger.fillTypes) do
        if offered and not fuelFillTypes[fillType] then
            return false
        end
    end
    return true
end

local function getAllFuelFillTypes()
    local fillTypes = getFuelFillTypes(RefuelTarget.GROUP_FUEL)
    for fillType in pairs(getFuelFillTypes(RefuelTarget.GROUP_DEF)) do
        fillTypes[fillType] = true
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

-- sorted names of all AutoDrive markers that lie at a refuel station of this kind of fuel, independent of the stock;
-- with a vehicle only stations that give a fuel this vehicle takes
function RefuelTarget.getFuelMarkers(group, farmId, vehicle)
    local stations = getRefuelStations(farmId)
    local fuelFillTypes = getFuelFillTypes(group, vehicle)
    local allFuelFillTypes = getAllFuelFillTypes()
    local positions = {}
    for _, trigger in pairs(AD.ADTriggerManager.getLoadTriggers()) do
        if trigger.fillTypes ~= nil and stations[trigger.source] and isVehicleTrigger(trigger)
                and offersFuel(trigger, fuelFillTypes) and offersOnlyFuel(trigger, allFuelFillTypes) then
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

    -- only real refuel stations are targets, for the choice as well as for the nearest-station fallback
    triggerManager.getRefuelTriggers = function(vehicle, ignoreFillLevel)
        local triggers = getRefuelTriggers(vehicle, ignoreFillLevel)
        if #triggers == 0 then
            return triggers
        end
        local stations = getRefuelStations(vehicle:getOwnerFarmId())
        local allFuelFillTypes = getAllFuelFillTypes()
        local result = {}
        for _, trigger in ipairs(triggers) do
            if stations[trigger.source] and offersOnlyFuel(trigger, allFuelFillTypes) then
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
    Logging.warning("[%s] AutoDrive not found, mod is inactive", RefuelTarget.MOD_NAME)
end
