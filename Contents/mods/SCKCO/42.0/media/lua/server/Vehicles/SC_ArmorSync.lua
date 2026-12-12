-- Observe server-side condition changes. Never accept client-supplied part health.
if not isServer() then return end
local armorRules = require "SC/SC_miscVehicleLua"
local tracked = {}
local function watch(vehicle, prior)
    local current = {}
    for i = 0, vehicle:getPartCount() - 1 do
        local plate = vehicle:getPartByIndex(i)
        if plate and (string.sub(plate:getId(), 1, 7) == "SCArmor" or plate:getTable("armorBehavior")) then
            local parent = plate:getParent()
            if parent then
                local state = prior and prior[plate]
                current[plate] = state or { parent = parent }
            end
        end
    end
    return current
end

local function setCondition(vehicle, part, value)
    part:setCondition(math.max(0, math.min(100, value)))
    part:doInventoryItemStats(part:getInventoryItem(), part:getMechanicSkillInstaller())
    vehicle:transmitPartCondition(part)
end

local function update(vehicle, parts)
    for plate, state in pairs(parts) do
        local parent = state.parent
        local item, protected = plate:getInventoryItem(), parent:getInventoryItem()
        local before = state.condition
        if item and plate:getCondition() > 1 and item == state.item
                and protected == state.protected and before and parent:getCondition() < before then
            local wear = armorRules.armorAbsorb(plate, before - parent:getCondition())
            setCondition(vehicle, parent, before)
            if wear > 0 then setCondition(vehicle, plate, plate:getCondition() - wear) end
        end
        state.item, state.protected, state.condition = item, protected, parent:getCondition()
    end
end

-- Refresh membership periodically. Only installed plates need frequent checks.
local ticks = 0
Events.OnTick.Add(function()
    if ticks == 0 then
        local cell = getCell()
        if not cell then return end
        local nextSet = {}
        local it = cell:getVehicles():iterator()
        while it:hasNext() do
            local vehicle = it:next()
            if vehicle and instanceof(vehicle, "BaseVehicle") and vehicle:getSquare() then
                local parts = watch(vehicle, tracked[vehicle])
                if next(parts) then nextSet[vehicle] = parts end
            end
        end
        tracked = nextSet
    end
    ticks = (ticks + 1) % 60
    for vehicle, parts in pairs(tracked) do
        if vehicle:getSquare() then update(vehicle, parts) else tracked[vehicle] = nil end
    end
end)
