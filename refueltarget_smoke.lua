-- Smoke test with stubbed engine and AutoDrive functions. Run from anywhere:
--   lua5.1.exe refueltarget_smoke.lua [source folder, e.g. a backup]
-- AutoDrive's own functions are stand-ins that follow its logic (stock check, 15 m marker radius,
-- nearest marker); the real settings screen, GuiElement.clone and saving are not covered.

local base = (arg[1] or (arg[0]:match("^(.*)[/\\]") or ".") .. "/src") .. "/scripts/"

local failures = 0
local function check(name, got, want)
    if got ~= want then
        failures = failures + 1
        print(string.format("FAIL %s: got %s, want %s", name, tostring(got), tostring(want)))
    end
end

local function joined(list)
    return table.concat(list, "|")
end

-- ---------------------------------------------------------------- engine stubs
g_currentModName = "FS25_AutoDrive_RefuelTarget"
Logging = { warning = function() end }
unpack = unpack or table.unpack
function table.contains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
function getUserProfileAppPath() return "profile/" end
function createFolder() end
function MathUtil_vector2Length(x, z) return math.sqrt(x * x + z * z) end
MathUtil = { vector2Length = MathUtil_vector2Length }
CollisionFlag = { FILLABLE = 1, TRIGGER = 2, getHasMaskFlagSet = function() return true end, getHasGroupFlagSet = function() return true end }
InGameMenuSettingsFrame = { COLOR_ALTERNATING = { [true] = { 1, 1, 1, 1 }, [false] = { 0, 0, 0, 1 } } }
g_i18n = { getText = function(_, key) return key end }

local fillTypes = { DIESEL = 1, DEF = 2, ADBLUE = 7 }
g_fillTypeManager = { getFillTypeIndexByName = function(_, name) return fillTypes[name] end }

-- XML files in memory
local files = {}
function fileExists(path) return files[path] ~= nil end
function createXMLFile(_, path) return { path = path, data = {} } end
function setXMLString(handle, key, value) handle.data[key] = value end
function saveXMLFile(handle)
    local copy = {}
    for key, value in pairs(handle.data) do copy[key] = value end
    files[handle.path] = copy
end
function loadXMLFile(_, path) return { path = path, data = files[path] } end
function getXMLString(handle, key) return handle.data[key] end
function delete() end

local listeners = {}
function addModEventListener(listener) table.insert(listeners, listener) end

-- ---------------------------------------------------------------- map
local function station(name) return { name = name } end
local stationA, tank, refinery, farmDiesel, adBlueTank, adBlueProduction =
    station("A"), station("tank"), station("refinery"), station("farmDiesel"), station("adBlueTank"), station("adBlueProduction")

local function trigger(source, x, z, fillType, stock)
    return { source = source, fillTypes = { [fillType] = true }, triggerNode = 1, x = x, z = z, stock = stock }
end
local triggerList = {
    trigger(stationA, 100, 0, 1, 1000),
    trigger(tank, 500, 0, 1, 1000),
    trigger(refinery, 10, 0, 1, 1000),
    trigger(farmDiesel, 20, 0, 1, 1000),
    trigger(adBlueTank, 300, 0, 7, 1000),
    trigger(adBlueProduction, 30, 0, 7, 1000),
}

-- marker name -> x position; the id is the index
local markerList = {
    { name = "Tankstelle A", x = 105 }, { name = "Tanklager Hof 1", x = 505 }, { name = "Raffinerie", x = 12 },
    { name = "Hofproduktion Diesel", x = 22 }, { name = "AdBlue Tank", x = 305 }, { name = "AdBlue Produktion", x = 32 },
    { name = "Feld 1", x = 900 },
}
local markers, wayPoints = {}, {}
for id, entry in ipairs(markerList) do
    markers[id] = { id = id, name = entry.name }
    wayPoints[id] = { x = entry.x, z = 0 }
end

local productions = { refinery, farmDiesel, adBlueProduction }
local placeables = { { spec_productionPoint = nil } }
for _, loadingStation in ipairs(productions) do
    table.insert(placeables, { spec_productionPoint = { productionPoint = { loadingStation = loadingStation } } })
end

local function newVehicle(id, x, adBlueConsumer)
    local consumers = { DIESEL = { fillType = 1 } }
    if adBlueConsumer then consumers.ADBLUE = { fillType = 7 } end
    return { uniqueId = id, x = x, spec_motorized = { consumersByFillTypeName = consumers } }
end
local vehicleA, vehicleB = newVehicle("a", 0, false), newVehicle("b", 0, false)

g_currentMission = {
    missionInfo = { savegameIndex = 1 },
    placeableSystem = { placeables = placeables },
    vehicleSystem = { vehicles = { vehicleA, vehicleB } },
}

-- ---------------------------------------------------------------- AutoDrive stand-ins
local controlled = vehicleA
local ADTriggerManager = {}
function ADTriggerManager.getLoadTriggers() return triggerList end
function ADTriggerManager.getTriggerPos(t) return t.x, 0, t.z end
-- like AutoDrive: only triggers with stock of a fuel the vehicle needs
function ADTriggerManager.getRefuelTriggers(vehicle)
    local result = {}
    for _, t in ipairs(triggerList) do
        for fillType in pairs(t.fillTypes) do
            if fillType == 1 and t.stock > 0 then table.insert(result, t) end
        end
    end
    return result
end
function ADTriggerManager.getRefuelDestinations(vehicle, ignoreFillLevel)
    local result = {}
    for id in ipairs(markers) do
        for _, t in ipairs(ADTriggerManager.getRefuelTriggers(vehicle, ignoreFillLevel)) do
            local distance = math.abs(t.x - wayPoints[id].x)
            if distance < 15 then table.insert(result, { mapMarkerID = id, refuelTrigger = t, distance = distance }) end
        end
    end
    return result
end
function ADTriggerManager.getClosestRefuelDestination(vehicle, ignoreFillLevel)
    local best, bestDistance
    for _, item in pairs(ADTriggerManager.getRefuelDestinations(vehicle, ignoreFillLevel)) do
        local distance = math.abs(wayPoints[item.mapMarkerID].x - vehicle.x)
        if bestDistance == nil or distance <= bestDistance then best, bestDistance = item.mapMarkerID, distance end
    end
    return best
end

local ADGraphManager = {}
function ADGraphManager:getMapMarkers() return markers end
function ADGraphManager:getMapMarkerById(id) return markers[id] end
function ADGraphManager:getWayPointById(id) return wayPoints[id] end

-- settings screen: elements that can be cloned
local Element = {}
-- only option elements have setTexts, like the game's MultiTextOption
Element.__index = function(element, key)
    if key == "setTexts" then return element.isOption and Element.storeTexts or nil end
    return Element[key]
end
function Element.new(parent) local e = setmetatable({ elements = {}, parent = parent }, Element) if parent then table.insert(parent.elements, e) end return e end
function Element:clone(parent)
    local copy = Element.new(parent)
    copy.name, copy.isOption = self.name, self.isOption
    for _, child in ipairs(self.elements) do
        local childCopy = child:clone(copy)
        childCopy.parent = copy
    end
    return copy
end
function Element:storeTexts(texts) self.texts = texts end
function Element:setText(text) self.text = text end
function Element:setImageColor(_, ...) self.color = { ... } end
function Element:invalidateLayout() self.invalidated = true end

local function buildPage(names)
    local boxLayout = Element.new(nil)
    local page = { boxLayout = boxLayout, settingElements = {} }
    for _, name in ipairs(names) do
        local row = Element.new(boxLayout)
        local option = Element.new(row)
        option.name, option.isOption = name, true
        Element.new(option)
        Element.new(row)
        page.settingElements[name] = option
    end
    return page
end

local AutoDrive = {
    MAX_REFUEL_TRIGGER_DISTANCE = 15, nonFillableFillTypes = {}, getControlledVehicle = function() return controlled end,
    settings = {
        autoRefuel = { texts = { "no", "yes" } }, rotateTargets = { texts = { "1", "2", "3" } }, driverWages = { texts = { "1", "2", "3" } },
        maxTriggerDistance = { texts = { "1", "2", "3" } },
    },
}
local ADSettingsPage = { loadGUISettings = function(self) self.loaded = (self.loaded or 0) + 1 end }
local ADSettings = { onClickOK = function(self) self.applied = true end }

FS25_AutoDrive = { AutoDrive = AutoDrive, ADTriggerManager = ADTriggerManager, ADGraphManager = ADGraphManager, ADSettingsPage = ADSettingsPage, ADSettings = ADSettings }

dofile(base .. "RefuelTarget.lua")
dofile(base .. "RefuelTargetGui.lua")

local function destination(vehicle)
    local id = ADTriggerManager.getClosestRefuelDestination(vehicle, false)
    return id and markers[id].name or nil
end

-- ---------------------------------------------------------------- fallback: nearest, never a production
check("nearest skips productions", destination(vehicleA), "Tankstelle A")
vehicleA.x = 400
check("nearest from the other side", destination(vehicleA), "Tanklager Hof 1")
vehicleA.x = 0

-- ---------------------------------------------------------------- choice
RefuelTarget.setVehicleChoice(vehicleA, "Tanklager Hof 1")
check("vehicle choice wins over nearest", destination(vehicleA), "Tanklager Hof 1")
check("other vehicle unaffected", destination(vehicleB), "Tankstelle A")

RefuelTarget.setDefaultChoice("Tanklager Hof 1")
check("default applies to vehicle without choice", destination(vehicleB), "Tanklager Hof 1")
RefuelTarget.setVehicleChoice(vehicleA, RefuelTarget.NEAREST)
check("own 'nearest' beats default", destination(vehicleA), "Tankstelle A")
RefuelTarget.setVehicleChoice(vehicleA, nil)
check("no own choice uses default", destination(vehicleA), "Tanklager Hof 1")

triggerList[2].stock = 0
check("empty choice falls back to nearest station", destination(vehicleB), "Tankstelle A")
triggerList[1].stock = 0
check("nothing left but productions", destination(vehicleB), nil)
triggerList[1].stock, triggerList[2].stock = 1000, 1000

RefuelTarget.setDefaultChoice("Raffinerie")
check("a production cannot be chosen", destination(vehicleB), "Tankstelle A")
RefuelTarget.setDefaultChoice("Gibt es nicht")
check("unknown marker falls back to nearest", destination(vehicleB), "Tankstelle A")
RefuelTarget.setDefaultChoice(nil)

-- ---------------------------------------------------------------- saved per savegame
RefuelTarget.setVehicleChoice(vehicleA, "Tanklager Hof 1")
RefuelTarget.setDefaultChoice("Tankstelle A")
listeners[1]:deleteMap()
check("vehicle choice survives reload", RefuelTarget.getVehicleChoice(vehicleA), "Tanklager Hof 1")
check("default survives reload", RefuelTarget.getDefaultChoice(), "Tankstelle A")
g_currentMission.missionInfo.savegameIndex = 2
listeners[1]:loadMap()
check("other savegame starts empty", RefuelTarget.getDefaultChoice(), nil)
g_currentMission.missionInfo.savegameIndex = 1
listeners[1]:loadMap()
RefuelTarget.setVehicleChoice(vehicleA, nil)
RefuelTarget.setDefaultChoice(nil)

-- ---------------------------------------------------------------- station list
check("fuel markers without AdBlue mod", joined(RefuelTarget.getFuelMarkers()), "Tanklager Hof 1|Tankstelle A")
vehicleB.spec_motorized.consumersByFillTypeName.ADBLUE = { fillType = 7 }
check("fuel markers with AdBlue consumer, production still excluded", joined(RefuelTarget.getFuelMarkers()), "AdBlue Tank|Tanklager Hof 1|Tankstelle A")
vehicleB.spec_motorized.consumersByFillTypeName.ADBLUE = nil

-- ---------------------------------------------------------------- settings screen
local vehiclePage = buildPage({ "cornerSpeed", "autoRefuel", "rotateTargets", "last" })
local defaultPage = buildPage({ "mapMarkerDetour", "driverWages", "maxTriggerDistance" })
AutoDrive.settings.cornerSpeed, AutoDrive.settings.last = { texts = { "1", "2", "3" } }, { texts = { "1", "2", "3" } }
AutoDrive.settings.mapMarkerDetour = { texts = { "1", "2", "3" } }

RefuelTarget.setDefaultChoice("Tankstelle A")
RefuelTarget.setVehicleChoice(vehicleA, "Tanklager Hof 1")
ADSettingsPage.loadGUISettings(vehiclePage)
ADSettingsPage.loadGUISettings(defaultPage)

local rows = vehiclePage.boxLayout.elements
local newRow
for index, row in ipairs(rows) do
    if row.elements[1] == vehiclePage.settingElements.refuelTargetVehicle then newRow = index end
end
check("vehicle row added behind autoRefuel", newRow, 3)
check("vehicle page has 5 rows", #rows, 5)
check("vehicle row keeps stripes alternating", rows[4].color[1] ~= rows[3].color[1], true)
check("vehicle row title", rows[3].elements[2].text, "rt_title")
check("vehicle row tooltip", vehiclePage.settingElements.refuelTargetVehicle.elements[1].text, "rt_tooltip")
check("vehicle list", joined(vehiclePage.settingElements.refuelTargetVehicle.texts), "rt_useDefault|rt_nearest|Tanklager Hof 1|Tankstelle A")
check("vehicle row shows the saved choice", AutoDrive.settings.refuelTargetVehicle.current, 3)
check("default list", joined(defaultPage.settingElements.refuelTargetDefault.texts), "rt_nearest|Tanklager Hof 1|Tankstelle A")
check("default row shows the saved choice", AutoDrive.settings.refuelTargetDefault.current, 3)
check("default row appended last", defaultPage.boxLayout.elements[4].elements[1], defaultPage.settingElements.refuelTargetDefault)
check("original rows still registered", vehiclePage.settingElements.autoRefuel ~= nil, true)
check("original page load still runs", vehiclePage.loaded, 1)

ADSettingsPage.loadGUISettings(vehiclePage)
check("second open adds no second row", #vehiclePage.boxLayout.elements, 5)

-- user changes both rows and presses Apply
AutoDrive.settings.refuelTargetVehicle.current = 1
AutoDrive.settings.refuelTargetDefault.current = 2
ADSettings.onClickOK({})
check("apply: vehicle back to default", RefuelTarget.getVehicleChoice(vehicleA), nil)
check("apply: new default", RefuelTarget.getDefaultChoice(), "Tanklager Hof 1")
AutoDrive.settings.refuelTargetVehicle.current = 2
ADSettings.onClickOK({})
check("apply: vehicle nearest", RefuelTarget.getVehicleChoice(vehicleA), RefuelTarget.NEAREST)
RefuelTarget.setDefaultChoice(nil)

-- a station that no longer exists stays selectable
RefuelTarget.setVehicleChoice(vehicleA, "Alt")
ADSettingsPage.loadGUISettings(vehiclePage)
check("missing station listed", vehiclePage.settingElements.refuelTargetVehicle.texts[5], "rt_missing")
check("missing station selected", AutoDrive.settings.refuelTargetVehicle.current, 5)

-- without a controlled vehicle the vehicle row still loads
controlled = nil
ADSettingsPage.loadGUISettings(vehiclePage)
check("no vehicle: use default shown", AutoDrive.settings.refuelTargetVehicle.current, 1)
ADSettings.onClickOK({})
check("no vehicle: nothing stored", RefuelTarget.getVehicleChoice(vehicleA), "Alt")

if failures == 0 then print("OK") else print(failures .. " failures") os.exit(1) end
