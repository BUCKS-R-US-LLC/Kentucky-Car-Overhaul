require "SC/VehicleFunctions/SC_VehicleStations_Core"
local VehicleFunctions = SCKCO.VehicleFunctions
local Config = VehicleFunctions.Config
local function nearby(a,b,r)
    return a and b and math.floor(a:getZ()) == math.floor(b:getZ())
        and math.abs(math.floor(a:getX()) - math.floor(b:getX())) <= r
        and math.abs(math.floor(a:getY()) - math.floor(b:getY())) <= r
end
SCKCO_TankDrain = ISBaseTimedAction:derive("SCKCO_TankDrain")

function SCKCO_TankDrain:isValid()
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.TANK_PARTS)
    if not part then return false end
    local fc = item:getFluidContainer()
    if not fc or fc:isEmpty() then return false end
    return VehicleFunctions.near(self.character, self.vehicle)
end

function SCKCO_TankDrain:start()
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_TankDrain:waitToStart()
    if self.vehicle then self.character:faceThisObject(self.vehicle) end
    return self.character:shouldBeTurning()
end

function SCKCO_TankDrain:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_TankDrain:update()
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.TANK_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isEmpty() then return end
    local amount = math.min(Config.rate_drain * self.transferTicks, fc:getAmount())
    if amount > 0 then
        fc:removeFluid(amount)
        self.vehicle:transmitPartItem(part)
    end
end

function SCKCO_TankDrain:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_TankDrain:new(character, vehicle)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

SCKCO_TankXfer = ISBaseTimedAction:derive("SCKCO_TankXfer")

function SCKCO_TankXfer:getSoundRadius() return 15 end

function SCKCO_TankXfer:start()
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_TankXfer:waitToStart()
    if self.vehicle then self.character:faceThisObject(self.vehicle) end
    return self.character:shouldBeTurning()
end

function SCKCO_TankXfer:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_TankXfer:isValid()
    local sp, si = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.TANK_PARTS)
    local tp, ti = VehicleFunctions.markerAny(self.target, VehicleFunctions.TANK_PARTS)
    if not sp or not tp then return false end
    local sfc, tfc = si:getFluidContainer(), ti:getFluidContainer()
    return sfc ~= nil and tfc ~= nil and not sfc:isEmpty() and not tfc:isFull()
        and VehicleFunctions.near(self.character, self.vehicle)
end

function SCKCO_TankXfer:update()
    VehicleFunctions.updatePumpSound(self)
    local sp, si = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.TANK_PARTS)
    local tp, ti = VehicleFunctions.markerAny(self.target, VehicleFunctions.TANK_PARTS)
    if not sp or not tp then return end
    local sfc, tfc = si:getFluidContainer(), ti:getFluidContainer()
    if VehicleFunctions.stepTransfer(sfc, tfc, self, Config.rate_tank_to_tank) > 0 then
        self.vehicle:transmitPartItem(sp)
        self.target:transmitPartItem(tp)
    end
end

function SCKCO_TankXfer:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_TankXfer:new(character, vehicle, target)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.target           = target
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

SCKCO_FuelDispense = ISBaseTimedAction:derive("SCKCO_FuelDispense")

function SCKCO_FuelDispense:getSoundRadius() return 15 end

function SCKCO_FuelDispense:start()
    -- Mirror vanilla pump refuel; face the target so the crouch is aimed right.
    if self.setActionAnim then self:setActionAnim(Config.dispense_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_FuelDispense:waitToStart()
    if self.target then self.character:faceThisObject(self.target) end
    return self.character:shouldBeTurning()
end

function SCKCO_FuelDispense:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

-- Locate a vehicle's fuel storage part. Falls back to any Gasoline-container part.
local function findGasTankPart(vehicle)
    if not vehicle then return nil end
    local p = vehicle:getPartById("GasTank")
    if p then return p end
    for i = 1, vehicle:getPartCount() do
        local q = vehicle:getPartByIndex(i - 1)
        if q:isContainer() and q:getContainerContentType() == "Gasoline" then return q end
    end
    return nil
end

function SCKCO_FuelDispense:isValid()
    if not (self.vehicle and self.target and self.character) then return false end
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    local fc = part and item and item:getFluidContainer()
    if not fc or fc:isEmpty() then return false end                                       -- source dry
    if not fc:isPrimaryFluidType("Petrol") then return false end                          -- wrong fluid
    local gas = findGasTankPart(self.target)
    if not gas then return false end
    if gas:getContainerContentAmount() >= gas:getContainerCapacity() then return false end -- target full
    return true
end

function SCKCO_FuelDispense:update()
    VehicleFunctions.updatePumpSound(self)
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end
    local srcFC = item:getFluidContainer()
    local gas = findGasTankPart(self.target)
    if not srcFC or not gas then return end

    -- Vanilla pump refuel writes the target vehicle's fuel via setContainerContentAmount(litres)
    -- and syncs via transmitPartModData(part) -- confirmed from ISRefuelFromGasPump. The
    -- getFluidContainer path on a vehicle gas tank part is not the storage; the container-amount
    -- accessor IS the fuel (in litres), scaled by capacity.
    local cur = gas:getContainerContentAmount()
    local cap = gas:getContainerCapacity()
    local room = cap - cur
    if room <= 0 then return end
    local requested = math.min(Config.rate_fuel_dispense * self.transferTicks, srcFC:getAmount(), room)
    if requested <= 0 then return end

    gas:setContainerContentAmount(cur + requested)
    srcFC:removeFluid(requested)
    self.target:transmitPartModData(gas)
    self.vehicle:transmitPartItem(part)
end

function SCKCO_FuelDispense:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_FuelDispense:new(character, vehicle, target)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.target           = target
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

SCKCO_TankerToGenerator = ISBaseTimedAction:derive("SCKCO_TankerToGenerator")

function SCKCO_TankerToGenerator:isValid()
    VehicleFunctions.adoptGenerator(self.target)
    local e = VehicleFunctions.liveGens[self.target]
    if not e or e.part:getInventoryItem() ~= e.item or not e.item:getModData().SCGenHooked
        or e.gen:getModData().SCKCOOwner ~= e.item:getID() then return false end
    if not e.gen or not nearby(self.vehicle, e.gen:getSquare(), Config.proximity_target) then return false end
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    local fc = part and item and item:getFluidContainer()
    if not fc or fc:isEmpty() or not fc:isPrimaryFluidType("Petrol") then return false end
    if VehicleFunctions.liveGens[self.target].gen:getFuel() >= 100 then return false end
    return VehicleFunctions.near(self.character, self.vehicle)
end

function SCKCO_TankerToGenerator:start()
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_TankerToGenerator:waitToStart()
    if self.vehicle then self.character:faceThisObject(self.vehicle) end
    return self.character:shouldBeTurning()
end

function SCKCO_TankerToGenerator:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_TankerToGenerator:update()
    VehicleFunctions.updatePumpSound(self)
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    local entry = VehicleFunctions.liveGens[self.target]
    local gen = entry and entry.gen
    if not fc or not gen then return end
    local curFuel = gen:getFuel()
    local room = 100 - curFuel
    if room <= 0 then return end
    -- Generator fuel is a 0-100 %; treat 1 unit = 1 L for parity with pump refuel.
    local requested = math.min(Config.rate_pump_refuel * self.transferTicks, fc:getAmount(), room)
    if requested <= 0 then return end
    fc:removeFluid(requested)
    gen:setFuel(curFuel + requested)
    -- mirror into modData so our persistent state matches, and sync the tanker part
    entry.item:getModData().SCGenFuel = gen:getFuel()
    self.target:transmitPartItem(entry.part)
    if isServer() then gen:sync() end
    self.vehicle:transmitPartItem(part)
end

function SCKCO_TankerToGenerator:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_TankerToGenerator:new(character, vehicle, target)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.target           = target
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

local HYDRANT_SPRITE = "street_decoration_01_12"

-- FLAG: no direct isWaterOn() exists; prefer it if the build exposes it, else fall back to the
-- sandbox water-shutoff day vs world age (approximate). Verify this against your build.
-- Vanilla-like square power check with graceful fallback.
--   A) real per-square getter when exposed (haveElectricity/hasElectricity),
--   B) mains-on proxy (grid still on) as world-clock fallback,
--   C) an active SCKCO generator whose anchor square is within vanilla generator range of sq
--      (20 tiles horiz, +/-3 z). Any hit powers the square.
local function genElectricityOn()
    local w = getWorld()
    if w and w.isElectricityOn then return w:isElectricityOn() end
    local shut = SandboxVars and SandboxVars.ElecShutModifier
    if shut == nil then return true end
    if shut < 0 then return false end
    return (getGameTime():getWorldAgeHours() / 24.0) < shut
end

local function squarePoweredByOurGenerator(sq)
    local liveGens = VehicleFunctions.liveGens
    if not sq or not liveGens then return false end
    local sx, sy, sz = sq:getX(), sq:getY(), sq:getZ()
    for _, e in pairs(liveGens) do
        if e.gen and e.item and e.item:getModData().SCGenOn and math.abs(sz - e.z) <= 3 then
            local dx, dy = sx - e.x, sy - e.y
            if dx * dx + dy * dy <= 400 then return true end   -- 20-tile radius, same as vanilla
        end
    end
    return false
end

-- Object-level power (vanilla IsoObject.hasGridPower) is the authoritative check that
-- matches the tile report's "Fuel Pump has No Power" line. Square-level and world-clock
-- proxies are kept as fallbacks; the SCKCO-generator override still applies for post-shutoff.
local function objectPowered(o, sq)
    if o and o.hasGridPower and o:hasGridPower() then return true end
    if sq and sq.haveElectricity and sq:haveElectricity() then return true end
    if sq and sq.hasElectricity  and sq:hasElectricity()  then return true end
    if genElectricityOn() then return true end
    return squarePoweredByOurGenerator(sq)
end

-- Retained for callers that only have a square (no object). Same layered logic.
local function squarePowered(sq)
    return objectPowered(nil, sq)
end

local function mainsWaterOn()
    local w = getWorld()
    if w and w.isWaterOn then return w:isWaterOn() end
    local shut = SandboxVars and SandboxVars.WaterShutModifier
    if shut == nil then return true end
    if shut < 0 then return false end
    return (getGameTime():getWorldAgeHours() / 24.0) < shut
end

local function hydrantNear(vehicle)
    local cell = getCell()
    if not cell then return false end
    local vx, vy, vz = math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ())
    for dx = -Config.proximity_hydrant, Config.proximity_hydrant do
        for dy = -Config.proximity_hydrant, Config.proximity_hydrant do
            local sq = cell:getGridSquare(vx + dx, vy + dy, vz)
            if sq then
                local objs = sq:getObjects()
                for i = 0, objs:size() - 1 do
                    local o = objs:get(i)
                    local spr = o:getSprite()
                    if spr and spr:getName() == HYDRANT_SPRITE then return true end
                end
            end
        end
    end
    return false
end

-- Wrench detection across main inventory + worn bags. The container/item tag methods are not
-- reliably exposed in this build, so match known full types first (covers vanilla) and try the
-- tag paths for modded wrenches.
local WRENCH_TYPES = {
    ["Base.Wrench"] = true,
    ["Base.PipeWrench"] = true,
    ["Base.LugWrench"] = true,
}

-- Tag methods (hasTag/containsTag/getTags) all throw or return nil in this build, so match by
-- full type only. Add modded wrench types here as needed.
-- TODO: broaden this to resolve the Wrench tag generically (e.g. a getScriptManager
-- tag->items lookup built once at load) so modded wrenches are covered without a hardcoded list.
local function isWrench(it)
    return WRENCH_TYPES[it:getFullType()] == true
end

local function hasWrench(player)
    for name in pairs(WRENCH_TYPES) do
        if player:getInventory():getFirstTypeRecurse(name) then return true end
    end
    return false
end

SCKCO_HydrantFill = ISBaseTimedAction:derive("SCKCO_HydrantFill")

function SCKCO_HydrantFill:getSoundRadius() return 15 end

function SCKCO_HydrantFill:start()
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_HydrantFill:waitToStart()
    if self.vehicle then self.character:faceThisObject(self.vehicle) end
    return self.character:shouldBeTurning()
end

function SCKCO_HydrantFill:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_HydrantFill:isValid()
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return false end
    local fc = item:getFluidContainer()
    return fc ~= nil and not fc:isFull()
        and VehicleFunctions.near(self.character, self.vehicle)
        and hydrantNear(self.vehicle) and mainsWaterOn() and hasWrench(self.character)
end

function SCKCO_HydrantFill:update()
    VehicleFunctions.updatePumpSound(self)
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isFull() then return end
    local amount = math.min(Config.rate_hydrant * self.transferTicks, fc:getFreeCapacity())
    if amount > 0 then
        fc:addFluid("TaintedWater", amount)
        self.vehicle:transmitPartItem(part)
    end
end

function SCKCO_HydrantFill:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_HydrantFill:new(character, vehicle)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

local function isWaterSquare(sq)
    if not sq then return false end
    if sq.getWater and sq:getWater() then return true end
    if sq.hasWater and sq:hasWater() then return true end
    if sq.HasWater and sq:HasWater() then return true end
    if sq.getWaterGeometry and sq:getWaterGeometry() then return true end
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoWater") then return true end
    end
    local w = getWorld()
    local mg = w and w.getMetaGrid and w:getMetaGrid()
    if mg and mg.isValidSquare and mg:isValidSquare(sq:getX(), sq:getY()) then
        if mg.isWaterFast and mg:isWaterFast(sq:getX(), sq:getY()) then return true end
        if mg.isWater and mg:isWater(sq:getX(), sq:getY()) then return true end
    end
    return false
end

local function waterSourceNear(vehicle)
    local cell = getCell()
    if not cell then return false end
    local vx, vy, vz = math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ())
    for dx = -Config.proximity_draft, Config.proximity_draft do
        for dy = -Config.proximity_draft, Config.proximity_draft do
            if isWaterSquare(cell:getGridSquare(vx + dx, vy + dy, vz)) then return true end
        end
    end
    return false
end

SCKCO_Draft = ISBaseTimedAction:derive("SCKCO_Draft")

function SCKCO_Draft:getSoundRadius() return 15 end

function SCKCO_Draft:start()
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_Draft:waitToStart()
    if self.vehicle then self.character:faceThisObject(self.vehicle) end
    return self.character:shouldBeTurning()
end

function SCKCO_Draft:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_Draft:update()
    VehicleFunctions.updatePumpSound(self)
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isFull() then return end
    local amount = math.min(Config.rate_draft * self.transferTicks, fc:getFreeCapacity())
    if amount > 0 then
        fc:addFluid("TaintedWater", amount)
        self.vehicle:transmitPartItem(part)
    end
end

function SCKCO_Draft:isValid()
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return false end
    local fc = item:getFluidContainer()
    return fc ~= nil and not fc:isFull()
        and VehicleFunctions.near(self.character, self.vehicle) and waterSourceNear(self.vehicle)
end

function SCKCO_Draft:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_Draft:new(character, vehicle)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

-- Vanilla pump fuel is read via getPipedFuelAmount() (integer units); this is what the tile
-- report shows as "Fuel Pump Amount Remaining". Returns amount (number) or nil if unavailable.
local function pumpAmount(o)
    if o and o.getPipedFuelAmount then return o:getPipedFuelAmount() end
    return nil
end

-- Pump detection by sprite name: the IsoObject container/power getters aren't exposed here
-- (same overload family that has broken every enum-arg call in this build), but sprite name is
-- reliable and matches the pattern used for hydrant detection. Fuel/power gating is left to
-- the timed action -- transferring fuel out is attempted with a nil-guarded amount write.
local PUMP_SPRITE_PREFIXES = { "location_shop_fossoil_", "location_shop_gas2go_", "location_shop_gas_" }

local function isPumpSprite(name)
    if not name then return false end
    for i = 1, #PUMP_SPRITE_PREFIXES do
        if name:find(PUMP_SPRITE_PREFIXES[i], 1, true) == 1 then return true end
    end
    return false
end

local function isPumpObject(o)
    local spr = o and o:getSprite()
    return spr ~= nil and isPumpSprite(spr:getName())
end

SCKCO_PumpToTanker = ISBaseTimedAction:derive("SCKCO_PumpToTanker")

function SCKCO_PumpToTanker:getSoundRadius() return 15 end

function SCKCO_PumpToTanker:start()
    -- Mirroring vanilla ISRefuelFromGasPump: setActionAnim + setOverrideHandModels + playSound.
    if self.setActionAnim then self:setActionAnim(Config.pump_anim) end
    if self.setOverrideHandModels then self:setOverrideHandModels(nil, nil) end
    VehicleFunctions.startPumpSound(self)
end

function SCKCO_PumpToTanker:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_PumpToTanker:isValid()
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return false end
    local dstFC = item:getFluidContainer()
    if not dstFC or dstFC:getFreeCapacity() < 1 then return false end
    -- Same-fluid guard: refuse if the tanker is holding anything but petrol.
    if not dstFC:isEmpty() and not dstFC:isPrimaryFluidType("Petrol") then return false end
    local amt = pumpAmount(self.pump)
    return self.pump ~= nil and isPumpObject(self.pump)
        and objectPowered(self.pump, self.pump:getSquare())
        and amt ~= nil and amt > 0
        and VehicleFunctions.near(self.character, self.vehicle)
end

function SCKCO_PumpToTanker:update()
    VehicleFunctions.updatePumpSound(self)
    local part, item = VehicleFunctions.markerAny(self.vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end
    local dstFC = item:getFluidContainer()
    if not dstFC or dstFC:isFull() then return end
    local pumpAmt = pumpAmount(self.pump)
    if pumpAmt == nil or pumpAmt <= 0 then return end
    -- Pump storage is integral. Bank progress, never round the pump balance down.
    self.credit = (self.credit or 0) + Config.rate_pump_refuel * self.transferTicks
    local units = math.floor(math.min(self.credit, dstFC:getFreeCapacity(), pumpAmt))
    if units < 1 or not self.pump.setPipedFuelAmount then return end
    local before = dstFC:getAmount()
    dstFC:addFluid("Petrol", units)
    local moved = dstFC:getAmount() - before
    if moved <= 0 then return end
    self.credit = self.credit - moved
    self.pump:setPipedFuelAmount(pumpAmt - moved)
    self.vehicle:transmitPartItem(part)
end

function SCKCO_PumpToTanker:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_PumpToTanker:waitToStart()
    if self.pump then self.character:faceThisObject(self.pump) end
    return self.character:shouldBeTurning()
end

function SCKCO_PumpToTanker:new(character, vehicle, pump)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.pump             = pump
    o.maxTime          = Config.time_ceiling
    o.forceProgressBar = true
    return o
end

local GEN_PART = "GeneratorSC"
local GEN_ITEM = "Base.Generator"
VehicleFunctions.liveGens = VehicleFunctions.liveGens or {}
local liveGens = VehicleFunctions.liveGens  -- shared; Actions section reads this too

local function vehSquare(vehicle)
    local cell = getCell()
    if not cell then return nil end
    return cell:getGridSquare(math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ()))
end

local function genFuel(item)
    return VehicleFunctions.get(item, "SCGenFuel", 0)
end

local function setGenFuel(vehicle, part, item, v)
    if v < 0 then v = 0 elseif v > 100 then v = 100 end
    VehicleFunctions.set(vehicle, part, item, "SCGenFuel", v)
end

-- Same gate as vanilla: the "Generator" recipe (How to Use Generators magazine, or granted by
-- Electrical 3 / Electrician / Engineer).
local function knowsGenerator(player)
    local known = player:getKnownRecipes()
    return known ~= nil and known:contains("Generator")
end

-- Hide the generator: null its sprite (render is null-guarded) and refresh the square. The
-- object stays on the square so it still powers; reasserted each tick in case state changes
-- restore a sprite.
local function hideGen(gen)
    if gen:getSprite() ~= nil then
        gen:setSprite(nil)
        local sq = gen:getSquare()
        if sq then sq:RecalcAllWithNeighbours(true) end
    end
end

-- Build or adopt the generator at the vehicle square, configured from modData state.
-- Entry carries part/item so the sweep can clear state without re-resolving.
local function owned(gen, item)
    if not gen or not item then return false end
    local md = gen:getModData()
    return md.SCKCOGen == true and md.SCKCOOwner == item:getID()
end

local function spawnGen(vehicle, part, item)
    local sq = vehSquare(vehicle)
    if not sq then return nil end
    local gen = sq:getGenerator()
    if gen and not owned(gen, item) then return nil end
    local created = not gen
    if not gen then
        local gitem = instanceItem(GEN_ITEM)
        if not gitem then return nil end
        gen = IsoGenerator.new(gitem, sq:getCell(), sq)
        gen:addToWorld()
    end
    local md = item:getModData()
    gen:setCondition(math.min(part:getCondition(), md.SCGenCondition or 100))
    gen:setFuel(genFuel(item))
    gen:setConnected(md.SCGenHooked == true)
    gen:setActivated(md.SCGenOn == true)
    gen:setSurroundingElectricity()
    if not isServer() then hideGen(gen) end
    gen:getModData().SCKCOGen = true
    gen:getModData().SCKCOOwner = item:getID()
    if isServer() then
        if created then gen:transmitCompleteItemToClients() end
        gen:transmitModData()
        gen:sync()
    end
    liveGens[vehicle] = { gen = gen, part = part, item = item, x = sq:getX(), y = sq:getY(), z = sq:getZ() }
    return gen
end

-- Deactivate (drops power), then remove from the world.
local function killGen(gen, item)
    if not owned(gen, item) then return end
    gen:setActivated(false)
    gen:setConnected(false)
    gen:setSurroundingElectricity()
    if isServer() and gen:getSquare() then
        gen:getSquare():transmitRemoveItemFromSquare(gen)
    else
        gen:remove()
    end
end

-- Clear all generator state on the part item (forces a fresh hook-up).
local function clearGenState(vehicle, part, item)
    local md = item:getModData()
    md.SCGenHooked = false
    md.SCGenOn = false
    if vehicle and vehicle.transmitPartItem then vehicle:transmitPartItem(part) end
end

local function teardownGen(vehicle, part, item)
    local e = liveGens[vehicle]
    if e and e.gen then
        item:getModData().SCGenFuel = e.gen:getFuel()
        item:getModData().SCGenCondition = e.gen:getCondition()
        killGen(e.gen, e.item)
    end
    liveGens[vehicle] = nil
end

-- Phase 1: hook up (connect). Creates the connected-but-off generator.
local function hookupGen(player, vehicle)
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    item:getModData().SCGenHooked = true
    if not spawnGen(vehicle, part, item) then clearGenState(vehicle, part, item); return end
    vehicle:transmitPartItem(part)
end

local function disconnectGen(player, vehicle)
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    teardownGen(vehicle, part, item)
    clearGenState(vehicle, part, item)
end

-- Phase 2: start / stop (activation only; requires being hooked up).
local function startGen(player, vehicle)
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    local md = item:getModData()
    if not md.SCGenHooked or genFuel(item) <= 0 then return end
    md.SCGenOn = true
    local e = liveGens[vehicle]
    if e and e.gen then
        e.gen:setActivated(true)
        e.gen:setSurroundingElectricity()
    else
        if not spawnGen(vehicle, part, item) then clearGenState(vehicle, part, item); return end
    end
    vehicle:transmitPartItem(part)
end

local function stopGen(player, vehicle)
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    item:getModData().SCGenOn = false
    local e = liveGens[vehicle]
    if e and e.gen then
        e.gen:setActivated(false)
        e.gen:setSurroundingElectricity()
    end
    vehicle:transmitPartItem(part)
end

local function refuelGen(player, vehicle, petrolItem)
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    local fc = petrolItem:getFluidContainer()
    if not fc or not fc:isPrimaryFluidType("Petrol") then return end
    local amount = math.min(fc:getPrimaryFluidAmount(), 100 - genFuel(item))
    if amount <= 0 then return end
    fc:removeFluid(amount)
    petrolItem:syncItemFields()
    setGenFuel(vehicle, part, item, genFuel(item) + amount)
    local e = liveGens[vehicle]
    if e and e.gen then e.gen:setFuel(genFuel(item)) end
end

SCKCO_GenAction = ISBaseTimedAction:derive("SCKCO_GenAction")

function SCKCO_GenAction:isValid()
    if (SandboxVars.SCKCO or {}).GeneratorEnabled == false then return false end
    local part, item = VehicleFunctions.marker(self.vehicle, GEN_PART)
    if not part then return false end
    local sq = vehSquare(self.vehicle)
    if not sq then return false end
    VehicleFunctions.adoptGenerator(self.vehicle)
    local gen = sq:getGenerator()
    if gen and not owned(gen, item) then return false end
    if self.kind == "hookup" then
        if gen or item:getModData().SCGenHooked or not knowsGenerator(self.character) then return false end
    elseif self.kind == "start" or self.kind == "stop" or self.kind == "disconnect" then
        if not item:getModData().SCGenHooked then return false end
    elseif self.kind ~= "refuel" or not self.target then return false end
    return VehicleFunctions.marker(self.vehicle, GEN_PART) ~= nil
        and VehicleFunctions.near(self.character, self.vehicle)
        and (self.kind ~= "refuel" or self.character:getInventory():contains(self.target))
end

function SCKCO_GenAction:start()
    -- Only the hand-refuel branch: mirror vanilla ISAddFuel (refuelgascan anim + RefuelWithCan
    -- sound + petrol container held in primary hand). Other kinds (hookup/disconnect/start/stop)
    -- have no can involved, so they don't get the animation.
    if self.kind ~= "refuel" then return end
    if self.setActionAnim then self:setActionAnim(Config.container_anim) end
    if self.setOverrideHandModels and self.target then
        local model = self.target.getStaticModel and self.target:getStaticModel() or nil
        self:setOverrideHandModels(model, nil)
    end
    VehicleFunctions.startContainerSound(self)
end

function SCKCO_GenAction:stop()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.stop(self)
end

function SCKCO_GenAction:update() end

function SCKCO_GenAction:perform()
    VehicleFunctions.stopPumpSound(self)
    ISBaseTimedAction.perform(self)
end

function SCKCO_GenAction:getDuration()
    return ({ hookup = 300, disconnect = 200, refuel = 200 })[self.kind] or 100
end

function SCKCO_GenAction:complete()
    if isClient() or not self:isValid() then return false end
    if self.kind == "hookup" then
        hookupGen(self.character, self.vehicle)
    elseif self.kind == "disconnect" then
        disconnectGen(self.character, self.vehicle)
    elseif self.kind == "start" then
        startGen(self.character, self.vehicle)
    elseif self.kind == "stop" then
        stopGen(self.character, self.vehicle)
    elseif self.kind == "refuel" then
        refuelGen(self.character, self.vehicle, self.target)
    end
    local entry = liveGens[self.vehicle]
    if isServer() and entry then entry.gen:sync() end
    return true
end

function SCKCO_GenAction:new(character, vehicle, kind, target)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle          = vehicle
    o.kind             = kind
    o.target           = target
    o.maxTime          = ({ hookup = 300, disconnect = 200, refuel = 200 })[kind] or 100
    o.forceProgressBar = true
    return o
end

-- Lifecycle manager. The part update hook is unreliable for a parked, unoccupied trailer, so
-- all maintenance runs here off OnTick (throttled). For each live generator: if the vehicle has
-- left the anchor square (moved or removed) -> disconnect (kill + clear state, forcing a fresh
-- hook-up); otherwise keep it hidden, mirror fuel/condition, and switch off if it ran dry.
local sweepTick = 0
Events.OnTick.Add(function()
    sweepTick = sweepTick + 1
    if sweepTick < 15 then return end
    sweepTick = 0
    local cell = getCell()
    if not cell then return end
    for vehicle, e in pairs(liveGens) do
        local asq = cell:getGridSquare(e.x, e.y, e.z)
        if not asq then
            liveGens[vehicle] = nil                       -- unloaded; re-adopted on square load
        elseif not owned(e.gen, e.item) or asq:getGenerator() ~= e.gen then
            liveGens[vehicle] = nil
        elseif isClient() then
            hideGen(e.gen)
        elseif asq:getVehicleContainer() ~= vehicle or e.part:getInventoryItem() ~= e.item then
            if e.gen then
                e.item:getModData().SCGenFuel = e.gen:getFuel()
                e.item:getModData().SCGenCondition = e.gen:getCondition()
                killGen(e.gen, e.item)
            end
            clearGenState(vehicle, e.part, e.item)         -- moved/removed -> disconnect
            liveGens[vehicle] = nil
        elseif e.gen then
            if not isServer() then hideGen(e.gen) end
            local md = e.item:getModData()
            md.SCGenFuel = e.gen:getFuel()
            md.SCGenCondition = e.gen:getCondition()
            if md.SCGenOn and (md.SCGenFuel <= 0 or not e.gen:isActivated()) then
                md.SCGenOn = false
                e.gen:setActivated(false)
                e.gen:setSurroundingElectricity()
                if vehicle.transmitPartItem then vehicle:transmitPartItem(e.part) end
            end
        end
    end
end)

-- Re-adopt (or clean) generators as their square loads. A marked generator with a hooked-up
-- vehicle on the square is re-hidden and re-registered; otherwise it is an orphan and removed.
local function adopt(square)
    if not square then return end
    local gen = square:getGenerator()
    if not (gen and gen:getModData().SCKCOGen) then return end
    local vehicle = square:getVehicleContainer()
    local part = vehicle and vehicle:getPartById(GEN_PART)
    local item = part and part:getInventoryItem()
    if item and item:getModData().SCGenHooked and not isClient() and not gen:getModData().SCKCOOwner then
        -- Upgrade pre-ownership saves only when both halves already have SCKCO markers.
        gen:getModData().SCKCOOwner = item:getID()
        if isServer() then gen:transmitModData() end
    end
    if owned(gen, item) and item:getModData().SCGenHooked then
        if not isServer() then hideGen(gen) end
        liveGens[vehicle] = { gen = gen, part = part, item = item, x = square:getX(), y = square:getY(), z = square:getZ() }

    end
end
Events.LoadGridsquare.Add(adopt)
-- Clients can receive generator metadata after the square loads.
Events.OnObjectAdded.Add(function(obj)
    if instanceof(obj, "IsoGenerator") then adopt(obj:getSquare()) end
end)
VehicleFunctions.adoptGenerator = function(vehicle)
    if not vehicle then return end
    local entry = liveGens[vehicle]
    if entry and (entry.part:getInventoryItem() ~= entry.item or not owned(entry.gen, entry.item)) then
        liveGens[vehicle] = nil
    end
    if not liveGens[vehicle] then adopt(vehSquare(vehicle)) end
end
-- Shared timed actions. Only SP and the server may apply progress.
local function register(action, option)
    local valid, step = action.isValid, action.update
    function action:isValid()
        if (SandboxVars.SCKCO or {})[option] == false then return false end
        if not VehicleFunctions.near(self.character, self.vehicle) then return false end
        if self.target and (self.target == self.vehicle or not nearby(self.vehicle, self.target, Config.proximity_target)) then return false end
        if self.pump and not nearby(self.vehicle, self.pump:getSquare(), Config.proximity_pump) then return false end
        return valid(self)
    end
    function action:getDuration()
        return Config.time_ceiling
    end
    local function advance(self, progress)
        if isClient() or not self:isValid() then return end
        local ticks = math.min(1, progress) * self:getDuration()
        self.transferTicks = ticks - (self.appliedTicks or 0)
        if self.transferTicks <= 0 then return end
        self.appliedTicks = ticks
        step(self)
    end
    function action:update()
        if not isClient() and not isServer() then advance(self, self:getJobDelta()) end
    end
    function action:serverStart()
        emulateAnimEvent(self.netAction, 100, "SCStationProgress", nil)
    end
    function action:animEvent(event)
        if isServer() and event == "SCStationProgress" then advance(self, self.netAction:getProgress()) end
    end
    function action:complete()
        advance(self, 1)
        return true
    end
end
register(SCKCO_TankDrain, "FluidsEnabled")
register(SCKCO_TankXfer, "FluidsEnabled")
register(SCKCO_FuelDispense, "FuelPumpEnabled")
register(SCKCO_TankerToGenerator, "FuelPumpEnabled")
register(SCKCO_HydrantFill, "HydrantEnabled")
register(SCKCO_Draft, "DraftEnabled")
register(SCKCO_PumpToTanker, "PumpRefuelEnabled")

VehicleFunctions.findGasTankPart = findGasTankPart
VehicleFunctions.hydrantNear = hydrantNear
VehicleFunctions.mainsWaterOn = mainsWaterOn
VehicleFunctions.hasWrench = hasWrench
VehicleFunctions.waterSourceNear = waterSourceNear
VehicleFunctions.pumpAmount = pumpAmount
VehicleFunctions.isPumpObject = isPumpObject
VehicleFunctions.objectPowered = objectPowered
VehicleFunctions.knowsGenerator = knowsGenerator
VehicleFunctions.genFuel = genFuel
VehicleFunctions.GEN_PART = GEN_PART
VehicleFunctions.liveGens = liveGens
