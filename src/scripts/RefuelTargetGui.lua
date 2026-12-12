-- Adds the "refuel destination" rows to AutoDrive's settings: one in the vehicle page (this vehicle)
-- and one in the global page (default for all vehicles). AutoDrive's settings screen only knows fixed
-- lists, so the rows are cloned from an existing one and filled with the current stations each time
-- the page opens. The choice itself is stored by RefuelTarget, not by AutoDrive.

RefuelTargetGui = {}

local AD = FS25_AutoDrive

local VEHICLE = "refuelTargetVehicle"
local DEFAULT = "refuelTargetDefault"
-- first entry of the vehicle list: no own choice, the default applies
local USE_DEFAULT = false

-- what the pages showed when they were loaded, to find out what "Apply" changed
local shown = { vehicle = nil, vehicleIndex = nil, defaultIndex = nil }

local function newSetting()
    return { values = { 1 }, texts = { "" }, targets = { "" }, default = 1, current = 1, translate = false, isVehicleSpecific = false }
end

-- stored choice -> list entry; a station that is gone (marker deleted or renamed) stays selectable
local function indexOfChoice(setting, choice)
    for index, target in ipairs(setting.targets) do
        if target == choice then
            return index
        end
    end
    table.insert(setting.targets, choice)
    table.insert(setting.texts, string.format(g_i18n:getText("rt_missing"), choice))
    table.insert(setting.values, #setting.values + 1)
    return #setting.targets
end

local function fillSetting(setting, markers, firstEntries)
    setting.targets, setting.texts, setting.values = {}, {}, {}
    for _, entry in ipairs(firstEntries) do
        table.insert(setting.targets, entry.target)
        table.insert(setting.texts, g_i18n:getText(entry.text))
    end
    for _, name in ipairs(markers) do
        table.insert(setting.targets, name)
        table.insert(setting.texts, name)
    end
    for index = 1, #setting.targets do
        setting.values[index] = index
    end
end

local function updateLists()
    local markers = RefuelTarget.getFuelMarkers()
    local nearest = { target = RefuelTarget.NEAREST, text = "rt_nearest" }

    local defaultSetting = AD.AutoDrive.settings[DEFAULT]
    fillSetting(defaultSetting, markers, { nearest })
    defaultSetting.current = indexOfChoice(defaultSetting, RefuelTarget.getDefaultChoice() or RefuelTarget.NEAREST)
    shown.defaultIndex = defaultSetting.current

    local vehicle = AD.AutoDrive.getControlledVehicle()
    shown.vehicle = vehicle
    local vehicleSetting = AD.AutoDrive.settings[VEHICLE]
    fillSetting(vehicleSetting, markers, { { target = USE_DEFAULT, text = "rt_useDefault" }, nearest })
    local choice = vehicle ~= nil and RefuelTarget.getVehicleChoice(vehicle) or nil
    if choice == nil then
        choice = USE_DEFAULT
    end
    vehicleSetting.current = indexOfChoice(vehicleSetting, choice)
    shown.vehicleIndex = vehicleSetting.current
end

local function colorRows(boxLayout)
    for index, row in ipairs(boxLayout.elements) do
        if row.setImageColor ~= nil then
            row:setImageColor(nil, unpack(InGameMenuSettingsFrame.COLOR_ALTERNATING[index % 2 == 0]))
        end
    end
end

-- a row of the page that shows a list with more than two entries (not a yes/no switch)
local function findTemplateRow(page)
    for name, element in pairs(page.settingElements) do
        local setting = AD.AutoDrive.settings[name]
        if setting ~= nil and #setting.texts > 2 then
            return element.parent
        end
    end
    return nil
end

local function addRow(page, settingName, titleKey, tooltipKey, afterElementName)
    local template = findTemplateRow(page)
    if template == nil then
        return
    end

    local row = template:clone(page.boxLayout, false, true)
    local option, title, tooltip
    for _, child in ipairs(row.elements) do
        if child.setTexts ~= nil then
            option = child
        elseif child.setText ~= nil then
            title = child
        end
    end
    for _, child in ipairs(option.elements) do
        if child.setText ~= nil then
            tooltip = child
        end
    end
    option.name = settingName
    title:setText(g_i18n:getText(titleKey))
    tooltip:setText(g_i18n:getText(tooltipKey))
    page.settingElements[settingName] = option

    -- the clone sits at the end of the page; move it behind the wanted row
    local elements = page.boxLayout.elements
    table.remove(elements, #elements)
    local position = #elements + 1
    local anchor = afterElementName ~= nil and page.settingElements[afterElementName] or nil
    for index, element in ipairs(elements) do
        if anchor ~= nil and element == anchor.parent then
            position = index + 1
        end
    end
    table.insert(elements, position, row)
    colorRows(page.boxLayout)
    page.boxLayout:invalidateLayout()
end

local function addRows(page)
    if page.refuelTargetRowAdded then
        return
    end
    page.refuelTargetRowAdded = true
    if page.settingElements.autoRefuel ~= nil then
        addRow(page, VEHICLE, "rt_title", "rt_tooltip", "autoRefuel")
    elseif page.settingElements.driverWages ~= nil then
        addRow(page, DEFAULT, "rt_titleDefault", "rt_tooltipDefault")
    end
end

local function applyChoice(setting, shownIndex, store)
    if shownIndex ~= nil and setting.current ~= shownIndex then
        store(setting.targets[setting.current])
    end
end

-- called after AutoDrive applied the changed settings of the screen
function RefuelTargetGui.onApplied()
    local vehicleSetting = AD.AutoDrive.settings[VEHICLE]
    if shown.vehicle ~= nil then
        applyChoice(vehicleSetting, shown.vehicleIndex, function(target)
            RefuelTarget.setVehicleChoice(shown.vehicle, target ~= USE_DEFAULT and target or nil)
        end)
    end
    shown.vehicleIndex = vehicleSetting.current
    applyChoice(AD.AutoDrive.settings[DEFAULT], shown.defaultIndex, function(target)
        RefuelTarget.setDefaultChoice(target)
    end)
    shown.defaultIndex = AD.AutoDrive.settings[DEFAULT].current
end

function RefuelTargetGui.install()
    AD.AutoDrive.settings[VEHICLE] = newSetting()
    AD.AutoDrive.settings[DEFAULT] = newSetting()

    local pageClass = AD.ADSettingsPage
    local loadGUISettings = pageClass.loadGUISettings
    pageClass.loadGUISettings = function(self)
        local ok, message = pcall(function()
            addRows(self)
            updateLists()
            for _, name in ipairs({ VEHICLE, DEFAULT }) do
                local element = self.settingElements[name]
                if element ~= nil then
                    element:setTexts(AD.AutoDrive.settings[name].texts)
                end
            end
        end)
        if not ok then
            Logging.warning("[%s] settings rows failed: %s", g_currentModName, tostring(message))
        end
        loadGUISettings(self)
    end

    local settingsClass = AD.ADSettings
    local onClickOK = settingsClass.onClickOK
    settingsClass.onClickOK = function(self, ...)
        onClickOK(self, ...)
        RefuelTargetGui.onApplied()
    end
end

if AD ~= nil and AD.AutoDrive ~= nil and AD.ADSettingsPage ~= nil and AD.ADSettings ~= nil and RefuelTarget ~= nil then
    RefuelTargetGui.install()
end
