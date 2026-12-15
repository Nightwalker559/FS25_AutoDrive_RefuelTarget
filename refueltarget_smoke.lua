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
MathUtil = { vector2Length = function(x, z) return math.sqrt(x * x + z * z) end }
CollisionFlag = { FILLABLE = 1, TRIGGER = 2, getHasMaskFlagSet = function() return true end, getHasGroupFlagSet = function() return true end }
InGameMenuSettingsFrame = { COLOR_ALTERNATING = { [true] = { 1, 1, 1, 1 }, [false] = { 0, 0, 0, 1 } } }
g_i18n = { getText = function(_, key) return key end }
g_modIsLoaded = { FS25_DefModPack = true }

local DIESEL, DEF, METHANE = 1, 2, 3
local fillTypes = { DIESEL = DIESEL, DEF = DEF, METHANE = METHANE }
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
local stationA, tank, refinery, farmDiesel, defStation, defProduction, combo =
    station("A"), station("tank"), station("refinery"), station("farmDiesel"), station("defStation"), station("defProduction"), station("combo")
-- not refuel stations: tank of another farm, shop for all liquids, selling point of a train
local foreignTank, liquidShop, trainPoint = station("foreignTank"), station("liquidShop"), station("trainPoint")
local WATER = 9
local methaneStation = station("methane")

local function trigger(source, x, stock, ...)
    local offered = {}
    for _, fillType in ipairs({ ... }) do offered[fillType] = true end
    return { source = source, fillTypes = offered, triggerNode = 1, x = x, z = 0, stock = stock }
end
local triggerList = {
    trigger(stationA, 100, 1000, DIESEL),
    trigger(tank, 500, 1000, DIESEL),
    trigger(refinery, 10, 1000, DIESEL),
    trigger(farmDiesel, 20, 1000, DIESEL),
    trigger(defStation, 300, 1000, DEF),
    trigger(defProduction, 30, 1000, DEF),
    trigger(combo, 800, 1000, DIESEL, DEF),
    trigger(foreignTank, -60, 1000, DIESEL),
    trigger(liquidShop, -90, 1000, DIESEL, WATER),
    trigger(trainPoint, -120, 1000, DIESEL),
    trigger(nil, -30, 1000, DIESEL),
    trigger(methaneStation, 1000, 1000, METHANE),
}

-- marker name -> x position; the id is the index
local markerList = {
    { name = "Tankstelle A", x = 105 }, { name = "Tanklager Hof 1", x = 505 }, { name = "Raffinerie", x = 12 },
    { name = "Hofproduktion Diesel", x = 22 }, { name = "AdBlue Station", x = 305 }, { name = "AdBlue Produktion", x = 32 },
    { name = "Kombi", x = 805 }, { name = "Feld 1", x = 900 },
    { name = "Fremdtank", x = -58 }, { name = "Fluessigkeitsladen", x = -88 }, { name = "Zugverladung", x = -118 }, { name = "Zugumlader", x = -28 }, { name = "Gastankstelle", x = 1005 },
}
local markers, wayPoints = {}, {}
for id, entry in ipairs(markerList) do
    markers[id] = { id = id, name = entry.name }
    wayPoints[id] = { x = entry.x, z = 0 }
end

local MY_FARM = 1
local placeables = { { spec_productionPoint = nil, getOwnerFarmId = function() return MY_FARM end } }
for _, loadingStation in ipairs({ refinery, farmDiesel, defProduction }) do
    table.insert(placeables, { spec_productionPoint = { productionPoint = { loadingStation = loadingStation } }, getOwnerFarmId = function() return MY_FARM end })
end
-- gas stations are open to everyone, tanks only for their owner
for _, loadingStation in ipairs({ stationA, defStation, combo, liquidShop, methaneStation }) do
    table.insert(placeables, { spec_buyingStation = { buyingStation = loadingStation }, getOwnerFarmId = function() return 0 end })
end
table.insert(placeables, { spec_silo = { loadingStation = tank }, getOwnerFarmId = function() return 1 end })
table.insert(placeables, { spec_silo = { loadingStation = foreignTank }, getOwnerFarmId = function() return 2 end })
table.insert(placeables, { spec_sellingStation = { sellingStation = trainPoint }, getOwnerFarmId = function() return 0 end })

-- required: fill types the vehicle needs right now
local function newVehicle(id, x, required, consumers)
    consumers = consumers or { DIESEL = { fillType = DIESEL }, DEF = { fillType = DEF } }
    return { uniqueId = id, x = x, required = required, getOwnerFarmId = function() return MY_FARM end, spec_motorized = { consumersByFillTypeName = consumers } }
end
local vehicleA, vehicleB = newVehicle("a", 0, { DIESEL }), newVehicle("b", 0, { DIESEL })
-- a methane vehicle without AdBlue tank, a diesel vehicle without AdBlue tank
local gasVehicle = newVehicle("g", 0, { METHANE }, { METHANE = { fillType = METHANE } })
local dieselOnly = newVehicle("d", 0, { DIESEL }, { DIESEL = { fillType = DIESEL } })

g_currentMission = {
    getFarmId = function() return MY_FARM end,
    missionInfo = { savegameIndex = 1 },
    placeableSystem = { placeables = placeables },
    vehicleSystem = { vehicles = { vehicleA, vehicleB, gasVehicle, dieselOnly } },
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
        for _, fillType in ipairs(vehicle.required) do
            if t.fillTypes[fillType] and t.stock > 0 then table.insert(result, t) break end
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
function Element:setVisible(flag) self.visible = flag end
function Element:storeTexts(texts) self.texts = texts end
function Element:setText(text) self.text = text end
function Element:setImageColor(_, ...) self.color = { ... } end
function Element:invalidateLayout() self.invalidated = true end

local function buildPage(names)
    local boxLayout = Element.new(nil)
    local page = { boxLayout = boxLayout, settingElements = {}, loadGUISetting = FS25_AutoDrive.ADSettingsPage.loadGUISetting }
    for _, name in ipairs(names) do
        local row = Element.new(boxLayout)
        local option = Element.new(row)
        option.name, option.isOption = name, true
        -- like the game's option: the tooltip first, then the texts of the arrows/value
        local tooltip = Element.new(option)
        tooltip.name = "ignore"
        tooltip.text = "template tooltip"
        Element.new(option)
        Element.new(row)
        page.settingElements[name] = option
    end
    return page
end

local AutoDrive = {
    MAX_REFUEL_TRIGGER_DISTANCE = 15, nonFillableFillTypes = {}, getControlledVehicle = function() return controlled end,
    getRequiredRefuels = function(vehicle) return vehicle.required end,
    settings = {
        autoRefuel = { texts = { "no", "yes" } }, rotateTargets = { texts = { "1", "2", "3" } }, driverWages = { texts = { "1", "2", "3" } },
        maxTriggerDistance = { texts = { "1", "2", "3" } }, cornerSpeed = { texts = { "1", "2", "3" } }, last = { texts = { "1", "2", "3" } },
        mapMarkerDetour = { texts = { "1", "2", "3" } },
    },
}
-- like AutoDrive: every row of the page shows its setting's current entry, which is also the pending pick
local ADSettingsPage = {
    loadGUISettings = function(self)
        self.loaded = (self.loaded or 0) + 1
        for name in pairs(self.settingElements) do
            local setting = AutoDrive.settings[name]
            if setting ~= nil then self:loadGUISetting(name, setting.current) end
        end
    end,
    loadGUISetting = function(self, name, state)
        self.settingElements[name].state = state
        AutoDrive.settings[name].new = state
    end,
}
-- like AutoDrive: apply the picked values, then reload every page (which refills our lists from the stored choice)
local openPages = {}
local ADSettings = { onClickOK = function(self)
    self.applied = true
    for name, setting in pairs(AutoDrive.settings) do
        if setting.new ~= nil and setting.new ~= setting.current then setting.current = setting.new end
    end
    for _, page in ipairs(openPages) do
        FS25_AutoDrive.ADSettingsPage.loadGUISettings(page)
        for name in pairs(page.settingElements) do
            local setting = AutoDrive.settings[name]
            if setting ~= nil then setting.new = setting.current end
        end
    end
end }
ADSettings.onClickSetDefault = ADSettings.onClickOK -- same reload as applying

FS25_AutoDrive = { AutoDrive = AutoDrive, ADTriggerManager = ADTriggerManager, ADGraphManager = ADGraphManager, ADSettingsPage = ADSettingsPage, ADSettings = ADSettings }

dofile(base .. "RefuelTarget.lua")
dofile(base .. "RefuelTargetGui.lua")
-- in the game the name only exists while the mod loads
g_currentModName = nil

local FUEL, DEFGROUP = RefuelTarget.GROUP_FUEL, RefuelTarget.GROUP_DEF

local function destination(vehicle)
    local id = ADTriggerManager.getClosestRefuelDestination(vehicle, false)
    return id and markers[id].name or nil
end

-- ---------------------------------------------------------------- fallback: nearest, never a production
check("nearest skips productions", destination(vehicleA), "Tankstelle A")
vehicleA.x = 400
check("nearest from the other side", destination(vehicleA), "Tanklager Hof 1")
vehicleA.x = 0

-- nearer than the real stations but no refuel stations: foreign tank, liquid shop, train transfer
check("no foreign tank, shop or train point", destination(vehicleA), "Tankstelle A")
RefuelTarget.setDefaultChoice(FUEL, "Fremdtank")
check("a foreign tank cannot be chosen", destination(vehicleA), "Tankstelle A")
RefuelTarget.setDefaultChoice(FUEL, "Zugverladung")
check("a train point cannot be chosen", destination(vehicleA), "Tankstelle A")
RefuelTarget.setDefaultChoice(FUEL, nil)
MY_FARM = 2
check("tank of the other farm is usable for its owner", destination(vehicleA), "Fremdtank")
MY_FARM = 1

-- ---------------------------------------------------------------- choice
RefuelTarget.setVehicleChoice(vehicleA, FUEL, "Tanklager Hof 1")
check("vehicle choice wins over nearest", destination(vehicleA), "Tanklager Hof 1")
check("other vehicle unaffected", destination(vehicleB), "Tankstelle A")

RefuelTarget.setDefaultChoice(FUEL, "Tanklager Hof 1")
check("default applies to vehicle without choice", destination(vehicleB), "Tanklager Hof 1")
RefuelTarget.setVehicleChoice(vehicleA, FUEL, RefuelTarget.NEAREST)
check("own 'nearest' beats default", destination(vehicleA), "Tankstelle A")
RefuelTarget.setVehicleChoice(vehicleA, FUEL, nil)
check("no own choice uses default", destination(vehicleA), "Tanklager Hof 1")

triggerList[2].stock = 0
check("empty choice falls back to nearest station", destination(vehicleB), "Tankstelle A")
triggerList[1].stock = 0
check("only combo left besides productions", destination(vehicleB), "Kombi")
triggerList[7].stock = 0
check("nothing left but productions", destination(vehicleB), nil)
triggerList[1].stock, triggerList[2].stock, triggerList[7].stock = 1000, 1000, 1000

RefuelTarget.setDefaultChoice(FUEL, "Raffinerie")
check("a production cannot be chosen", destination(vehicleB), "Tankstelle A")
RefuelTarget.setDefaultChoice(FUEL, "Gibt es nicht")
check("unknown marker falls back to nearest", destination(vehicleB), "Tankstelle A")
RefuelTarget.setDefaultChoice(FUEL, nil)

-- ---------------------------------------------------------------- AdBlue has its own choice
vehicleB.required = { DEF }
check("AdBlue nearest skips the production", destination(vehicleB), "AdBlue Station")
RefuelTarget.setDefaultChoice(FUEL, "Tanklager Hof 1")
check("fuel default does not affect AdBlue", destination(vehicleB), "AdBlue Station")
RefuelTarget.setDefaultChoice(DEFGROUP, "Kombi")
check("AdBlue default", destination(vehicleB), "Kombi")
RefuelTarget.setVehicleChoice(vehicleB, DEFGROUP, "AdBlue Station")
check("AdBlue vehicle choice", destination(vehicleB), "AdBlue Station")
vehicleB.required = { DIESEL, DEF }
check("fuel comes first when both are needed", destination(vehicleB), "Tanklager Hof 1")
vehicleB.required = { DEF }
RefuelTarget.setVehicleChoice(vehicleB, DEFGROUP, "Tanklager Hof 1")
check("a diesel-only station cannot serve AdBlue", destination(vehicleB), "AdBlue Station")
g_modIsLoaded.FS25_DefModPack = nil
RefuelTarget.setVehicleChoice(vehicleB, DEFGROUP, nil)
RefuelTarget.setDefaultChoice(DEFGROUP, "Kombi")
check("without the DEF mod the AdBlue choice is ignored", destination(vehicleB), "AdBlue Station")
g_modIsLoaded.FS25_DefModPack = true
RefuelTarget.setDefaultChoice(DEFGROUP, nil)
RefuelTarget.setDefaultChoice(FUEL, nil)
vehicleB.required = { DIESEL }

-- ---------------------------------------------------------------- saved per savegame
RefuelTarget.setVehicleChoice(vehicleA, FUEL, "Tanklager Hof 1")
RefuelTarget.setVehicleChoice(vehicleA, DEFGROUP, "Kombi")
RefuelTarget.setDefaultChoice(FUEL, "Tankstelle A")
RefuelTarget.setDefaultChoice(DEFGROUP, "AdBlue Station")
listeners[1]:deleteMap()
check("vehicle fuel choice survives reload", RefuelTarget.getVehicleChoice(vehicleA, FUEL), "Tanklager Hof 1")
check("vehicle AdBlue choice survives reload", RefuelTarget.getVehicleChoice(vehicleA, DEFGROUP), "Kombi")
check("default fuel survives reload", RefuelTarget.getDefaultChoice(FUEL), "Tankstelle A")
check("default AdBlue survives reload", RefuelTarget.getDefaultChoice(DEFGROUP), "AdBlue Station")
g_currentMission.missionInfo.savegameIndex = 2
listeners[1]:loadMap()
check("other savegame starts empty", RefuelTarget.getDefaultChoice(FUEL), nil)
g_currentMission.missionInfo.savegameIndex = 1
listeners[1]:loadMap()
RefuelTarget.setVehicleChoice(vehicleA, FUEL, nil)
RefuelTarget.setVehicleChoice(vehicleA, DEFGROUP, nil)
RefuelTarget.setDefaultChoice(FUEL, nil)
RefuelTarget.setDefaultChoice(DEFGROUP, nil)

-- ---------------------------------------------------------------- station lists
check("fuel markers", joined(RefuelTarget.getFuelMarkers(FUEL, MY_FARM)), "Gastankstelle|Kombi|Tanklager Hof 1|Tankstelle A")
check("fuel markers of a diesel vehicle", joined(RefuelTarget.getFuelMarkers(FUEL, MY_FARM, vehicleA)), "Kombi|Tanklager Hof 1|Tankstelle A")
check("fuel markers of a methane vehicle", joined(RefuelTarget.getFuelMarkers(FUEL, MY_FARM, gasVehicle)), "Gastankstelle")
check("AdBlue markers of a vehicle with AdBlue tank", joined(RefuelTarget.getFuelMarkers(DEFGROUP, MY_FARM, vehicleA)), "AdBlue Station|Kombi")
check("AdBlue markers of a vehicle without AdBlue tank", joined(RefuelTarget.getFuelMarkers(DEFGROUP, MY_FARM, dieselOnly)), "")
check("diesel vehicle can take AdBlue", RefuelTarget.canRefuel(vehicleA, DEFGROUP), true)
check("diesel vehicle without tank cannot", RefuelTarget.canRefuel(dieselOnly, DEFGROUP), false)
check("methane vehicle has no diesel", RefuelTarget.canRefuel(gasVehicle, FUEL), true)
check("AdBlue markers", joined(RefuelTarget.getFuelMarkers(DEFGROUP, MY_FARM)), "AdBlue Station|Kombi")

-- ---------------------------------------------------------------- settings screen
local function newPages()
    return buildPage({ "cornerSpeed", "autoRefuel", "rotateTargets", "last" }), buildPage({ "mapMarkerDetour", "driverWages", "maxTriggerDistance" })
end
local vehiclePage, defaultPage = newPages()

RefuelTarget.setDefaultChoice(FUEL, "Tankstelle A")
RefuelTarget.setDefaultChoice(DEFGROUP, "Kombi")
RefuelTarget.setVehicleChoice(vehicleA, FUEL, "Tanklager Hof 1")
ADSettingsPage.loadGUISettings(vehiclePage)
ADSettingsPage.loadGUISettings(defaultPage)

local rows = vehiclePage.boxLayout.elements
local function rowOf(page, name)
    for index, row in ipairs(page.boxLayout.elements) do
        if row.elements[1] == page.settingElements[name] then return index end
    end
end
check("fuel row behind autoRefuel", rowOf(vehiclePage, "refuelTargetVehicle"), 3)
check("AdBlue row behind the fuel row", rowOf(vehiclePage, "refuelTargetVehicleDef"), 4)
check("vehicle page has 6 rows", #rows, 6)
check("stripes alternate", rows[5].color[1] ~= rows[4].color[1], true)
check("fuel row title", rows[3].elements[2].text, "rt_title")
check("AdBlue row title", rows[4].elements[2].text, "rt_titleDef")
check("AdBlue row tooltip", vehiclePage.settingElements.refuelTargetVehicleDef.elements[1].text, "rt_tooltipDef")
check("tooltip is the only text changed", vehiclePage.settingElements.refuelTargetVehicleDef.elements[2].text, nil)
check("vehicle fuel list", joined(vehiclePage.settingElements.refuelTargetVehicle.texts), "rt_useDefault|rt_nearest|Kombi|Tanklager Hof 1|Tankstelle A")
check("vehicle AdBlue list", joined(vehiclePage.settingElements.refuelTargetVehicleDef.texts), "rt_useDefault|rt_nearestDef|AdBlue Station|Kombi")
check("vehicle fuel row shows the saved choice", AutoDrive.settings.refuelTargetVehicle.current, 4)
check("vehicle AdBlue row shows use default", AutoDrive.settings.refuelTargetVehicleDef.current, 1)
check("default fuel list", joined(defaultPage.settingElements.refuelTargetDefault.texts), "rt_nearest|Gastankstelle|Kombi|Tanklager Hof 1|Tankstelle A")
check("default fuel row", AutoDrive.settings.refuelTargetDefault.current, 5)
check("default AdBlue row", AutoDrive.settings.refuelTargetDefaultDef.current, 3)
check("default page rows appended in order", defaultPage.boxLayout.elements[4].elements[1], defaultPage.settingElements.refuelTargetDefault)
check("default page AdBlue row last", defaultPage.boxLayout.elements[5].elements[1], defaultPage.settingElements.refuelTargetDefaultDef)
check("original page load still runs", vehiclePage.loaded, 1)
check("row state set on first open", vehiclePage.settingElements.refuelTargetVehicle.state, 4)
check("no pending pick after opening", AutoDrive.settings.refuelTargetVehicle.new, 4)

-- an error in our part comes after AutoDrive has filled its page
local getFuelMarkers = RefuelTarget.getFuelMarkers
RefuelTarget.getFuelMarkers = function() error("broken") end
check("error in our rows is not swallowed", pcall(ADSettingsPage.loadGUISettings, defaultPage), false)
check("AutoDrive's page is loaded anyway", defaultPage.loaded, 2)
RefuelTarget.getFuelMarkers = getFuelMarkers

ADSettingsPage.loadGUISettings(vehiclePage)
check("second open adds no second row", #vehiclePage.boxLayout.elements, 6)

-- user changes rows and presses Apply
openPages = { vehiclePage, defaultPage }
AutoDrive.settings.refuelTargetVehicle.new = 1
AutoDrive.settings.refuelTargetVehicleDef.new = 3
AutoDrive.settings.refuelTargetDefault.new = 3
AutoDrive.settings.refuelTargetDefaultDef.new = 2
ADSettings.onClickOK({})
check("apply: vehicle fuel back to default", RefuelTarget.getVehicleChoice(vehicleA, FUEL), nil)
check("apply: vehicle AdBlue", RefuelTarget.getVehicleChoice(vehicleA, DEFGROUP), "AdBlue Station")
check("apply: default fuel", RefuelTarget.getDefaultChoice(FUEL), "Kombi")
check("apply: default AdBlue", RefuelTarget.getDefaultChoice(DEFGROUP), "AdBlue Station")
check("apply: list still shows the pick after the reload", AutoDrive.settings.refuelTargetVehicleDef.current, 3)
AutoDrive.settings.refuelTargetVehicle.new = 2
ADSettings.onClickOK({})
check("apply: vehicle nearest", RefuelTarget.getVehicleChoice(vehicleA, FUEL), RefuelTarget.NEAREST)

-- "save as default": the vehicle's pick stays and becomes the default for all vehicles
AutoDrive.settings.refuelTargetVehicle.new = 3
AutoDrive.settings.refuelTargetVehicleDef.new = 3
ADSettings.onClickSetDefault({})
local pickedStation = AutoDrive.settings.refuelTargetVehicle.targets[3]
check("save as default: vehicle keeps its pick", RefuelTarget.getVehicleChoice(vehicleA, FUEL), pickedStation)
check("save as default: list still shows it", AutoDrive.settings.refuelTargetVehicle.current, 3)
check("save as default: default for fuel", RefuelTarget.getDefaultChoice(FUEL), pickedStation)
check("save as default: default for AdBlue", RefuelTarget.getDefaultChoice(DEFGROUP), "AdBlue Station")
RefuelTarget.setVehicleChoice(vehicleA, FUEL, RefuelTarget.NEAREST)
RefuelTarget.setVehicleChoice(vehicleA, DEFGROUP, nil)
RefuelTarget.setDefaultChoice(FUEL, nil)
RefuelTarget.setDefaultChoice(DEFGROUP, nil)

-- a station that no longer exists stays selectable
RefuelTarget.setVehicleChoice(vehicleA, FUEL, "Alt")
ADSettingsPage.loadGUISettings(vehiclePage)
check("missing station listed", vehiclePage.settingElements.refuelTargetVehicle.texts[6], "rt_missing")
check("missing station selected", AutoDrive.settings.refuelTargetVehicle.current, 6)

-- without a controlled vehicle the vehicle rows still load
controlled = nil
ADSettingsPage.loadGUISettings(vehiclePage)
check("no vehicle: use default shown", AutoDrive.settings.refuelTargetVehicle.current, 1)
ADSettings.onClickOK({})
check("no vehicle: nothing stored", RefuelTarget.getVehicleChoice(vehicleA, FUEL), "Alt")
controlled = vehicleA

-- a vehicle without AdBlue tank gets no AdBlue row, a methane vehicle only sees the gas station
controlled = dieselOnly
ADSettingsPage.loadGUISettings(vehiclePage)
check("no AdBlue tank: AdBlue row hidden", vehiclePage.settingElements.refuelTargetVehicleDef.parent.visible, false)
check("no AdBlue tank: fuel row shown", vehiclePage.settingElements.refuelTargetVehicle.parent.visible, true)
controlled = gasVehicle
ADSettingsPage.loadGUISettings(vehiclePage)
check("methane vehicle list", joined(vehiclePage.settingElements.refuelTargetVehicle.texts), "rt_useDefault|rt_nearest|Gastankstelle")
check("methane vehicle: AdBlue row hidden", vehiclePage.settingElements.refuelTargetVehicleDef.parent.visible, false)
controlled = vehicleA
ADSettingsPage.loadGUISettings(vehiclePage)
check("AdBlue row shown again", vehiclePage.settingElements.refuelTargetVehicleDef.parent.visible, true)

-- without the DEF mod pack there are no AdBlue rows
g_modIsLoaded.FS25_DefModPack = nil
local plainVehiclePage, plainDefaultPage = newPages()
ADSettingsPage.loadGUISettings(plainVehiclePage)
ADSettingsPage.loadGUISettings(plainDefaultPage)
check("no DEF mod: vehicle page has 5 rows", #plainVehiclePage.boxLayout.elements, 5)
check("no DEF mod: no AdBlue vehicle row", plainVehiclePage.settingElements.refuelTargetVehicleDef, nil)
check("no DEF mod: default page has 4 rows", #plainDefaultPage.boxLayout.elements, 4)
check("no DEF mod: no AdBlue default row", plainDefaultPage.settingElements.refuelTargetDefaultDef, nil)

if failures == 0 then print("OK") else print(failures .. " failures") os.exit(1) end
