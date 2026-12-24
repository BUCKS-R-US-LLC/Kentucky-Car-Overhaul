-- Sole armor damage path: single player and MP server. Never accept client-supplied part health.
if isClient() then return end

-- Hits at or below the threshold do not wear the plate; the overmatch scales by damageAbsorptionOneTo.
local DEFAULT_THRESHOLD = 5

local function absorb(plate, damage)
    local behavior = plate:getTable("armorBehavior")
    if not behavior then return damage end
    local over = damage - (tonumber(behavior.damageThreshold) or DEFAULT_THRESHOLD)
    if over <= 0 then return 0 end
    return over * (tonumber(behavior.damageAbsorptionOneTo) or 1)
end

local function setCondition(vehicle, part, value)
    part:setCondition(math.max(0, math.min(100, value)))
    part:doInventoryItemStats(part:getInventoryItem(), part:getMechanicSkillInstaller())
    vehicle:transmitPartCondition(part)
end

-- Only installed plates are tracked; prior state carries over so a refresh does not drop a pending hit.
local function watch(vehicle, prior)
    local current = {}
    for i = 0, vehicle:getPartCount() - 1 do
        local plate = vehicle:getPartByIndex(i)
        if string.sub(plate:getId(), 1, 7) == "SCArmor" and plate:getInventoryItem() and plate:getParent() then
            current[plate] = (prior and prior[plate]) or { parent = plate:getParent() }
        end
    end
    return not table.isempty(current) and current or nil
end

local function update(vehicle, plates)
    for plate, state in pairs(plates) do
        local parent = state.parent
        local item, protected = plate:getInventoryItem(), parent:getInventoryItem()
        local before = state.condition
        if item and plate:getCondition() > 1 and item == state.item
                and protected == state.protected and before and parent:getCondition() < before then
            local wear = absorb(plate, before - parent:getCondition())
            setCondition(vehicle, parent, before)
            if wear > 0 then setCondition(vehicle, plate, plate:getCondition() - wear) end
        end
        state.item, state.protected, state.condition = item, protected, parent:getCondition()
    end
end

local tracked = {}
local ticks = 0
Events.OnTick.Add(function()
    if ticks == 0 then
        local cell = getCell()
        if not cell then return end
        local nextSet = {}
        local vehicles = cell:getVehicles():iterator()
        while vehicles:hasNext() do
            local vehicle = vehicles:next()
            if vehicle:getSquare() then nextSet[vehicle] = watch(vehicle, tracked[vehicle]) end
        end
        tracked = nextSet
    end
    ticks = (ticks + 1) % 60
    for vehicle, plates in pairs(tracked) do
        if vehicle:getSquare() then update(vehicle, plates) else tracked[vehicle] = nil end
    end
end)
