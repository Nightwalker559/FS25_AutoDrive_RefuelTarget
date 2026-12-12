-- Adds the "refuel destination" rows to AutoDrive's settings: in the vehicle page (this vehicle) and in
-- the global page (default for all vehicles), one row for diesel/electricity/methane and, while the DEF
-- mod pack is loaded, one for AdBlue. AutoDrive's settings screen only knows fixed lists, so the rows are
-- cloned from an existing one and filled with the current stations each time the page opens.
-- The choice itself is stored by RefuelTarget, not by AutoDrive.

RefuelTargetGui = {}

local AD = FS25_AutoDrive

-- first entry of a vehicle list: no own choice, the default applies
local USE_DEFAULT = false

-- one entry per kind of fuel, in the order of the rows; the setting names are the row names in AutoDrive's pages
local KINDS = {
    {
        group = "fuel", vehicle = "refuelTargetVehicle", default = "refuelTargetDefault", nearest = "rt_nearest",
        vehicleTitle = "rt_title", vehicleTooltip = "rt_tooltip", defaultTitle = "rt_titleDefault", defaultTooltip = "rt_tooltipDefault",
    },
    {
        group = "def", vehicle = "refuelTargetVehicleDef", default = "refuelTargetDefaultDef", nearest = "rt_nearestDef",
        vehicleTitle = "rt_titleDef", vehicleTooltip = "rt_tooltipDef", defaultTitle = "rt_titleDefaultDef", defaultTooltip = "rt_tooltipDefaultDef",
    },
}

-- what the pages showed when they were loaded, to find out what "Apply" changed
local shown = { vehicle = nil, vehicleIndex = {}, defaultIndex = {}, usable = {} }

local function getKinds()
    local kinds = {}
    for _, kind in ipairs(KINDS) do
        if kind.group ~= RefuelTarget.GROUP_DEF or RefuelTarget.isDefActive() then
            table.insert(kinds, kind)
        end
    end
    return kinds
end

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
    local vehicle = AD.AutoDrive.getControlledVehicle()
    shown.vehicle = vehicle
    local farmId = vehicle ~= nil and vehicle:getOwnerFarmId() or g_currentMission:getFarmId()
    for _, kind in ipairs(getKinds()) do
        local nearest = { target = RefuelTarget.NEAREST, text = kind.nearest }

        local defaultSetting = AD.AutoDrive.settings[kind.default]
        fillSetting(defaultSetting, RefuelTarget.getFuelMarkers(kind.group, farmId), { nearest })
        defaultSetting.current = indexOfChoice(defaultSetting, RefuelTarget.getDefaultChoice(kind.group) or RefuelTarget.NEAREST)
        shown.defaultIndex[kind.group] = defaultSetting.current

        -- the vehicle rows only list what this vehicle can take; a vehicle without that fuel gets no row
        shown.usable[kind.group] = vehicle == nil or RefuelTarget.canRefuel(vehicle, kind.group)
        local vehicleSetting = AD.AutoDrive.settings[kind.vehicle]
        fillSetting(vehicleSetting, RefuelTarget.getFuelMarkers(kind.group, farmId, vehicle), { { target = USE_DEFAULT, text = "rt_useDefault" }, nearest })
        local choice = vehicle ~= nil and RefuelTarget.getVehicleChoice(vehicle, kind.group) or nil
        if choice == nil then
            choice = USE_DEFAULT
        end
        vehicleSetting.current = indexOfChoice(vehicleSetting, choice)
        shown.vehicleIndex[kind.group] = vehicleSetting.current
    end
end

local function colorRows(boxLayout)
    local index = 0
    for _, row in ipairs(boxLayout.elements) do
        if row.setImageColor ~= nil and row.visible ~= false then
            index = index + 1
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
    -- the tooltip is the first child of the option (AutoDrive names it "ignore"); the other texts are the arrows' and the value's
    for _, child in ipairs(option.elements) do
        if child.setText ~= nil and (tooltip == nil or child.name == "ignore") then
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
        local after = "autoRefuel"
        for _, kind in ipairs(getKinds()) do
            addRow(page, kind.vehicle, kind.vehicleTitle, kind.vehicleTooltip, after)
            after = kind.vehicle
        end
    elseif page.settingElements.driverWages ~= nil then
        for _, kind in ipairs(getKinds()) do
            addRow(page, kind.default, kind.defaultTitle, kind.defaultTooltip)
        end
    end
end

-- Stores what the user picked since the pages were loaded. Must run before AutoDrive applies its settings:
-- applying makes AutoDrive reload all pages, and that refills the lists from the stored choice.
-- asDefault ("save as default"): the choice of this vehicle also becomes the one for all vehicles, like AutoDrive does
-- with its own vehicle settings.
function RefuelTargetGui.storePicked(asDefault)
    for _, kind in ipairs(getKinds()) do
        local vehicleSetting = AD.AutoDrive.settings[kind.vehicle]
        local shownIndex = shown.vehicleIndex[kind.group]
        local picked = vehicleSetting.new
        if shown.vehicle ~= nil and shownIndex ~= nil and picked ~= nil and picked ~= shownIndex then
            local target = vehicleSetting.targets[picked]
            RefuelTarget.setVehicleChoice(shown.vehicle, kind.group, target ~= USE_DEFAULT and target or nil)
            shown.vehicleIndex[kind.group] = picked
        end

        local defaultSetting = AD.AutoDrive.settings[kind.default]
        shownIndex = shown.defaultIndex[kind.group]
        picked = defaultSetting.new
        if shownIndex ~= nil and picked ~= nil and picked ~= shownIndex then
            RefuelTarget.setDefaultChoice(kind.group, defaultSetting.targets[picked])
            shown.defaultIndex[kind.group] = picked
        end

        local own = asDefault and shown.vehicle ~= nil and RefuelTarget.getVehicleChoice(shown.vehicle, kind.group) or nil
        if own ~= nil then
            RefuelTarget.setDefaultChoice(kind.group, own)
        end
    end
end

function RefuelTargetGui.install()
    for _, kind in ipairs(KINDS) do
        AD.AutoDrive.settings[kind.vehicle] = newSetting()
        AD.AutoDrive.settings[kind.default] = newSetting()
    end

    local pageClass = AD.ADSettingsPage
    local loadGUISettings = pageClass.loadGUISettings
    pageClass.loadGUISettings = function(self)
        local ok, message = pcall(function()
            addRows(self)
            updateLists()
            for _, kind in ipairs(getKinds()) do
                for _, name in ipairs({ kind.vehicle, kind.default }) do
                    local element = self.settingElements[name]
                    if element ~= nil then
                        element:setTexts(AD.AutoDrive.settings[name].texts)
                    end
                end
                local vehicleElement = self.settingElements[kind.vehicle]
                if vehicleElement ~= nil then
                    vehicleElement.parent:setVisible(shown.usable[kind.group])
                end
            end
            colorRows(self.boxLayout)
            self.boxLayout:invalidateLayout()
        end)
        if not ok then
            Logging.warning("[%s] settings rows failed: %s", RefuelTarget.MOD_NAME, tostring(message))
        end
        loadGUISettings(self)
    end

    -- both buttons make AutoDrive reload the pages afterwards, so the pick has to be stored first
    local settingsClass = AD.ADSettings
    for _, button in ipairs({ { name = "onClickOK", asDefault = false }, { name = "onClickSetDefault", asDefault = true } }) do
        local original = settingsClass[button.name]
        settingsClass[button.name] = original ~= nil and function(self, ...)
            local ok, message = pcall(RefuelTargetGui.storePicked, button.asDefault)
            if not ok then
                Logging.warning("[%s] storing the choice failed: %s", RefuelTarget.MOD_NAME, tostring(message))
            end
            return original(self, ...)
        end or nil
    end
end

if AD ~= nil and AD.AutoDrive ~= nil and AD.ADSettingsPage ~= nil and AD.ADSettings ~= nil and RefuelTarget ~= nil then
    RefuelTargetGui.install()
end
