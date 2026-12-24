-- Fleet assignments are idempotent and never delete inventory items.

-- ========================================
-- CONFIGURATION
-- ========================================

local FLEET_CONFIG = {
    -- '85 Crown Victoria State Police (KeyId: 88888801)
    ["Base.SC_FordCrownVictoria85_StatePolice"] = 88888801,
    -- '85 Crown Victoria Louisville PD (KeyId: 88888802)
    ["Base.SC_FordCrownVictoria85_LouisvillePD"] = 88888802,
    -- '85 Crown Victoria Louisville PD (KeyId: 88888803)
    ["Base.SC_FordCrownVictoria85_ParkRanger"] = 88888803,

    -- '92 Crown Victoria State Police (KeyId: 88888804)
    ["Base.SC_FordCrownVictoria92_StatePolice"] = 88888804,
    -- '92 Crown Victoria Louisville PD (KeyId: 88888805)
    ["Base.SC_FordCrownVictoria92_LouisvillePD"] = 88888805,
    -- '92 Crown Victoria Jefferson PD (KeyId: 88888806)
    ["Base.SC_FordCrownVictoria92_JeffersonPD"] = 88888806,
    -- '92 Crown Victoria Jefferson Sheriff (KeyId: 88888807)
    ["Base.SC_FordCrownVictoria92_JeffersonSheriff"] = 88888807,
    -- '92 Crown Victoria Meade Sheriff (KeyId: 88888808)
    ["Base.SC_FordCrownVictoria92_MeadeSheriff"] = 88888808,
    -- '92 Crown Victoria Muhlen Sheriff (KeyId: 88888809)
    ["Base.SC_FordCrownVictoria92_MuhlenSheriff"] = 88888809,
    -- '92 Crown Victoria Warren Sheriff (KeyId: 88888810)
    ["Base.SC_FordCrownVictoria92_WarrenSheriff"] = 88888810,
    -- '92 Crown Victoria Bullitt Sheriff (KeyId: 88888811)
    ["Base.SC_FordCrownVictoria92_BullittSheriff"] = 88888811,
    -- '92 Crown Victoria Brandenburg PD (KeyId: 88888812)
    ["Base.SC_FordCrownVictoria92_BrandenburgPD"] = 88888812,

    -- '85 Crown Victoria Taxi Fleet (KeyId: 88888803)
    ["Base.SC_FordCrownVictoria85_Taxi"] = 88888813,

    -- CUCV Fleet (KeyId: 88888814)
    ["Base.SC_ChevroletM1008_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1008_OD"] = 88888814,
    ["Base.SC_ChevroletM1008_DesertMERDC"] = 88888814,
    ["Base.SC_ChevroletM1008TroopCarrier_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1008TroopCarrier_OD"] = 88888814,
    ["Base.SC_ChevroletM1008TroopCarrier_DesertMERDC"] = 88888814,
    ["Base.SC_ChevroletM1009_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1009_OD"] = 88888814,
    ["Base.SC_ChevroletM1009_DesertMERDC"] = 88888814,
    ["Base.SC_ChevroletM1009MP_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1009MP_OD"] = 88888814,
    ["Base.SC_ChevroletM1009MP_DesertMERDC"] = 88888814,
    ["Base.SC_CUCVZhenjaEdition"] = 88888814,
    ["Base.SC_ChevroletM1028A3_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1028A3_OD"] = 88888814,
    ["Base.SC_ChevroletM1028A3_DesertMERDC"] = 88888814,
    ["Base.SC_ChevroletM1010Ambulance_3Tone"] = 88888814,
    ["Base.SC_ChevroletM1010Ambulance_OD"] = 88888814,
    ["Base.SC_ChevroletM1010Ambulance_DesertMERDC"] = 88888814,
}

local FLEET_KEYS = {
    [88888801] = "SCKCO.85CrownVicStatePoliceFleetKey",
    [88888802] = "SCKCO.85CrownVicLouisvillePDFleetKey",
    [88888803] = "SCKCO.85CrownVicParkRangerFleetKey",
    [88888804] = "SCKCO.92CrownVicStatePoliceFleetKey",
    [88888805] = "SCKCO.92CrownVicLouisvillePDFleetKey",
    [88888806] = "SCKCO.92CrownVicJeffersonPDFleetKey",
    [88888807] = "SCKCO.92CrownVicJeffersonSheriffFleetKey",
    [88888808] = "SCKCO.92CrownVicMeadeSheriffFleetKey",
    [88888809] = "SCKCO.92CrownVicMuhlenSheriffFleetKey",
    [88888810] = "SCKCO.92CrownVicWarrenSheriffFleetKey",
    [88888811] = "SCKCO.92CrownVicBullittSheriffFleetKey",
    [88888812] = "SCKCO.92CrownVicBrandenburgPDFleetKey",
    [88888813] = "SCKCO.85CrownVicTaxiFleetKey",
    [88888814] = "SCKCO.CUCVFleetKey",
}

SCKCO = SCKCO or {}
SCKCO.FleetKeys = { vehicles = FLEET_CONFIG, keys = FLEET_KEYS }
local keyIds = {}
for id, fullType in pairs(FLEET_KEYS) do keyIds[fullType] = id end

local function assignInventory(container)
    if not container then return end
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local item = items:get(i)
        local id = keyIds[item:getFullType()]
        if id and item:getKeyId() ~= id then
            item:setKeyId(id)
            if isServer() then item:syncItemFields() end
        end
        if item:IsInventoryContainer() then assignInventory(item:getInventory()) end
    end
end

function SCKCO.FleetKeys.assignVehicle(vehicle)
    if not vehicle or not instanceof(vehicle, "BaseVehicle") then return end
    local id = FLEET_CONFIG[vehicle:getScriptName()]
    if id and vehicle:getKeyId() ~= id then vehicle:setKeyId(id) end
    -- Existing ordinary keys and key rings belong to the player. Never remove them.
end

local function refresh()
    local cell = getCell()
    if cell then
        local vehicles = cell:getVehicles():iterator()
        while vehicles:hasNext() do SCKCO.FleetKeys.assignVehicle(vehicles:next()) end
    end
    if isServer() then
        local players = getOnlinePlayers()
        for i = 0, players:size() - 1 do assignInventory(players:get(i):getInventory()) end
    else
        for i = 0, getNumActivePlayers() - 1 do
            local player = getSpecificPlayer(i)
            if player then assignInventory(player:getInventory()) end
        end
    end
end
-- Server initializes fleet vehicles before keys are spawned. Both peers also refresh
-- existing saves, so client key/ignition UI agrees with authoritative vehicle IDs.
Events.OnSpawnVehicleStart.Add(SCKCO.FleetKeys.assignVehicle)
Events.OnGameStart.Add(refresh)
if not isServer() then
    Events.OnRefreshInventoryWindowContainers.Add(function()
        local player = getPlayer()
        if player then assignInventory(player:getInventory()) end
    end)
end
local ticks = 0
Events.OnTick.Add(function()
    ticks = ticks + 1
    if ticks >= 600 then ticks = 0; refresh() end
end)
