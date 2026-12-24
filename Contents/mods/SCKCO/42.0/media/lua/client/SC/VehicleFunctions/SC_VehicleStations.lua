require "SC/VehicleFunctions/SC_StationActions"
--
-- SC_VehicleStations.lua
-- Shark and Cytt's Kentucky Car Overhaul -- vehicle-mounted stations
--
-- One file, one canonical Config, one shared VehicleFunctions API. Merged back from the
-- previously-split three-file version after cross-file dependencies and stale-file bugs.
--
-- Table of contents:
--   1. Core       -- SCKCO.VehicleFunctions init, Config, marker helpers, sound helpers,
--                    stepTransfer, context dispatcher, event binding.
--   2. Actions    -- Fluids (container <-> tank), tank-to-tank, fuel pump (tanker -> vehicle
--                    gas tank), hydrant fill, drafting, gas pump -> tanker refuel, and the
--                    ISVehicleMenu.FillPartMenu hooks for target-vehicle radials.
--   3. Generator  -- Vehicle-mounted generator: hookup, refuel, start/stop, safety sweeps.
--

-- Vehicle stations: capabilities backed by per-vehicle marker parts (installed + condition>0).
-- Shared core resolves the vehicle, gates on the marker part, checks proximity, and handles
-- item-modData state with MP sync via transmitPartItem (state rides the part's installed item,
-- so it travels + saves with the vehicle). Each capability registers a context contributor and
-- its own SCKCO.Create.* seed hook. Water is the first section; power/crafting slot in the same way.
--
-- Note: entity components (FluidContainer, CraftBench) cannot be attached to a VehiclePart and a
-- world component entity is chunk-bound, so stations store state in part-item modData rather than
-- hanging engine components off the vehicle.
require "TimedActions/ISBaseTimedAction"

SCKCO          = SCKCO or {}
SCKCO.Create   = SCKCO.Create or {}
SCKCO.Update   = SCKCO.Update or {}
SCKCO.VehicleFunctions = SCKCO.VehicleFunctions or {}

local VehicleFunctions = SCKCO.VehicleFunctions
VehicleFunctions.contributors = VehicleFunctions.contributors or {}

-- True when the right-click's worldobjects include this vehicle (i.e. clicked the vehicle,
-- not empty ground or an adjacent object). Contributors use this to decide whether to show
-- info readouts that only make sense when inspecting the vehicle.
function VehicleFunctions.clickedVehicle(vehicle)
    local wobjs = VehicleFunctions.currentWorldObjects
    if not wobjs then return false end
    for _, o in ipairs(wobjs) do
        if o == vehicle then return true end
        if instanceof(o, "BaseVehicle") and o == vehicle then return true end
        local sq = o.getSquare and o:getSquare()
        if sq and sq:getVehicleContainer() == vehicle then return true end
    end
    return false
end

-- Config, part lists, helpers and the converted actions live in
-- shared/SC/VehicleFunctions/SC_VehicleStations_Core.lua so the server has them.
local Config = SCKCO.VehicleFunctions.Config
local findGasTankPart = VehicleFunctions.findGasTankPart
local hydrantNear = VehicleFunctions.hydrantNear
local mainsWaterOn = VehicleFunctions.mainsWaterOn
local hasWrench = VehicleFunctions.hasWrench
local waterSourceNear = VehicleFunctions.waterSourceNear
local pumpAmount = VehicleFunctions.pumpAmount
local isPumpObject = VehicleFunctions.isPumpObject
local objectPowered = VehicleFunctions.objectPowered
local knowsGenerator = VehicleFunctions.knowsGenerator
local genFuel = VehicleFunctions.genFuel
local GEN_PART = VehicleFunctions.GEN_PART
local liveGens = VehicleFunctions.liveGens


--------------------------------------------------------------------------------
-- Shared core
--------------------------------------------------------------------------------

-- Vehicle from the player's seat, else a BaseVehicle among the clicked world objects.
function VehicleFunctions.contextVehicle(player, worldobjects)
    local v = player:getVehicle()
    if v then return v end
    for _, o in ipairs(worldobjects) do
        if instanceof(o, "BaseVehicle") then return o end
    end
    -- standing beside it: scan squares around the player for a vehicle occupant
    local cell = player:getCell()
    if cell then
        local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
        local r = 2
        for dx = -r, r do
            for dy = -r, r do
                local sq = cell:getGridSquare(px + dx, py + dy, pz)
                local vc = sq and sq:getVehicleContainer()
                if vc then return vc end
            end
        end
    end
    return nil
end


-- Deduped list of inventory items matching predicate (one entry per full type).
function VehicleFunctions.inventoryMatching(player, predicate)
    local list = player:getInventory():getItems()
    local found, seen = {}, {}
    for i = 0, list:size() - 1 do
        local item = list:get(i)
        if predicate(item) then
            local t = item:getFullType()
            if not seen[t] then seen[t] = true; found[#found + 1] = item end
        end
    end
    return found
end

-- Submenu whose entries call fn(player, vehicle, item).
function VehicleFunctions.addSub(context, label, items, player, vehicle, fn)
    local option = context:addOption(label, nil, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(option, sub)
    for i = 1, #items do
        sub:addOption(items[i]:getName(), player, fn, vehicle, items[i])
    end
end

function VehicleFunctions.register(fn)
    VehicleFunctions.contributors[#VehicleFunctions.contributors + 1] = fn
end

local function onContext(playerNum, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player then return end
    local vehicle = VehicleFunctions.contextVehicle(player, worldobjects)
    if not vehicle or not VehicleFunctions.near(player, vehicle) then return end
    VehicleFunctions.currentWorldObjects = worldobjects   -- exposed so contributors can inspect the clicked square
    for i = 1, #VehicleFunctions.contributors do
        VehicleFunctions.contributors[i](context, player, vehicle)
    end
    VehicleFunctions.currentWorldObjects = nil
end
Events.OnFillWorldObjectContextMenu.Add(onContext)


--------------------------------------------------------------------------------
-- 2. Actions
--------------------------------------------------------------------------------

-- SCKCO VehicleFunctions actions: fluids, tank-to-tank, fuel pump, hydrant, drafting, gas pump -> tanker.

--------------------------------------------------------------------------------
-- Fluids (any liquid)
--------------------------------------------------------------------------------
-- The tank part's installed item IS a FluidContainer (item WaterTankSC). Storage, fluid
-- identity, mixtures, whitelist/poison, save and MP sync are handled by the engine; fill/draw
-- is a container-to-container transfer. transmitPartItem carries the tank item's fluid state
-- to other clients. Options appear on the vehicle (world) and on any fluid container in an
-- inventory/trunk while near the tank.

local function tankContainer(item)
    return item:getFluidContainer()
end


-- SCKCO_FluidXfer (container <-> tank) is defined in SC_VehicleStations_Core.lua (shared).


-- the action only accepts items in the main inventory, so pull them out of bags and trunks first
local function onDraw(player, vehicle, item)
    ISInventoryPaneContextMenu.transferIfNeeded(player, item)
    ISTimedActionQueue.add(SCKCO_FluidXfer:new(player, vehicle, item, true))
end

local function onFill(player, vehicle, item)
    ISInventoryPaneContextMenu.transferIfNeeded(player, item)
    ISTimedActionQueue.add(SCKCO_FluidXfer:new(player, vehicle, item, false))
end

-- Fluid enabled + a valid tank container for this vehicle; returns tankFC or nil.
local function tankFor(vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.FluidsEnabled == false then return nil end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.TANK_PARTS)
    if not part then return nil end
    return tankContainer(item)
end

-- World menu: right-click the vehicle / nearby ground.
local function fluidsContext(context, player, vehicle)
    local tankFC = tankFor(vehicle)
    if not tankFC then return end

    if VehicleFunctions.clickedVehicle(vehicle) then
        context:addOption(getText("IGUI_SCKCO_TankLevel", string.format("%.0f", tankFC:getAmount()), string.format("%.0f", tankFC:getCapacity())), nil, nil)
    end


    if not tankFC:isEmpty() then
        local recv = VehicleFunctions.inventoryMatching(player, function(it)
            local fc = it:getFluidContainer()
            return fc ~= nil and not fc:isFull() and not fc:isInputLocked()
        end)
        if #recv > 0 then
            VehicleFunctions.addSub(context, getText("IGUI_SCKCO_FillFromTank"), recv, player, vehicle, onDraw)
        end
    end
    if not tankFC:isFull() then
        local give = VehicleFunctions.inventoryMatching(player, function(it)
            local fc = it:getFluidContainer()
            return fc ~= nil and not fc:isEmpty()
        end)
        if #give > 0 then
            VehicleFunctions.addSub(context, getText("IGUI_SCKCO_EmptyIntoTank"), give, player, vehicle, onFill)
        end
    end
end

VehicleFunctions.register(fluidsContext)

--------------------------------------------------------------------------------
-- Drain tank to ground
--------------------------------------------------------------------------------
-- Empties a station tank onto the ground (fluid discarded). Incremental like the other pump
-- actions -- interruptible, self-terminates when the tank hits empty.

local function onDrainTank(player, vehicle)
    ISTimedActionQueue.add(SCKCO_TankDrain:new(player, vehicle))
end

local function drainContext(context, player, vehicle)
    if not VehicleFunctions.clickedVehicle(vehicle) then return end   -- vehicle-click only
    local fc = tankFor(vehicle)
    if not fc or fc:isEmpty() then return end
    context:addOption("Drain tank", player, onDrainTank, vehicle)
end

VehicleFunctions.register(drainContext)

-- Inventory/trunk menu: right-click a fluid container while near the tank (e.g. standing on
-- the trunk area with the trailer trunk open).
local function resolveItem(entry)
    if instanceof(entry, "InventoryItem") then return entry end
    if type(entry) == "table" and entry.items and entry.items[1] then return entry.items[1] end
    return nil
end

local function onInvContext(playerNum, context, items)
    local player = getSpecificPlayer(playerNum)
    if not player then return end
    local vehicle = VehicleFunctions.contextVehicle(player, {})
    if not vehicle or not VehicleFunctions.near(player, vehicle) then return end
    local tankFC = tankFor(vehicle)
    if not tankFC then return end

    for _, entry in ipairs(items) do
        local it = resolveItem(entry)
        local fc = it and it:getFluidContainer()
        if fc then
            if not fc:isEmpty() and not tankFC:isFull() then
                context:addOption(getText("IGUI_SCKCO_EmptyIntoTank"), player, onFill, vehicle, it)
            end
            if not fc:isFull() and not fc:isInputLocked() and not tankFC:isEmpty() then
                context:addOption(getText("IGUI_SCKCO_FillFromTank"), player, onDraw, vehicle, it)
            end
            break
        end
    end
end

Events.OnFillInventoryObjectContextMenu.Add(onInvContext)

--------------------------------------------------------------------------------
-- Vehicle-to-vehicle content transfer
--------------------------------------------------------------------------------
-- A tank vehicle dispenses its fluid into a nearby vehicle's tank (e.g. cistern/pump -> water
-- buffalo). Type/whitelist/fullness are enforced by the FluidContainer transfer.

local function nearestTankVehicle(source)
    local cell = getCell()
    if not cell then return nil end
    local sx, sy, sz = math.floor(source:getX()), math.floor(source:getY()), math.floor(source:getZ())
    local best, bestD
    local r = Config.proximity_target
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(sx + dx, sy + dy, sz)
            local v = sq and sq:getVehicleContainer()
            if v and v ~= source then
                local tp, ti = VehicleFunctions.markerAny(v, VehicleFunctions.TANK_PARTS)
                local tfc = ti and ti:getFluidContainer()
                if tfc and not tfc:isFull() then
                    local ddx, ddy = v:getX() - source:getX(), v:getY() - source:getY()
                    local d = ddx * ddx + ddy * ddy
                    if not bestD or d < bestD then best, bestD = v, d end
                end
            end
        end
    end
    return best
end

local function onTankXfer(player, vehicle, target)
    ISTimedActionQueue.add(SCKCO_TankXfer:new(player, vehicle, target))
end

local function contentsTransferContext(context, player, vehicle)
    local fc = tankFor(vehicle)
    if not fc or fc:isEmpty() then return end
    local target = nearestTankVehicle(vehicle)
    if not target then return end
    context:addOption("Transfer contents to nearby vehicle", player, onTankXfer, vehicle, target)
end

VehicleFunctions.register(contentsTransferContext)

-- Nearest cistern-carrying vehicle within Config.proximity_target of `target`. Source must
-- hold Water; refuses Petrol/other-fluid sources so the wrong fluid can't reach a water tank.
local function nearestCisternFor(target, player)
    local cell = getCell()
    if not cell then return nil end
    local tx, ty, tz = math.floor(target:getX()), math.floor(target:getY()), math.floor(target:getZ())
    local best, bestD
    local r = Config.proximity_target
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(tx + dx, ty + dy, tz)
            local v = sq and sq:getVehicleContainer()
            if v and v ~= target then
                local sp, si = VehicleFunctions.markerAny(v, VehicleFunctions.CISTERN_PARTS)
                local sfc = si and si:getFluidContainer()
                if sfc and VehicleFunctions.near(player, v) and not sfc:isEmpty()
                   and (sfc:isPrimaryFluidType("Water") or sfc:isPrimaryFluidType("TaintedWater")) then
                    local ddx, ddy = v:getX() - target:getX(), v:getY() - target:getY()
                    local d = ddx * ddx + ddy * ddy
                    if not bestD or d < bestD then best, bestD = v, d end
                end
            end
        end
    end
    return best
end

-- Hook ISVehicleMenu.FillPartMenu on the target vehicle to inject "Refill from cistern" when
-- the target has a water-capable tank part with room and a cistern truck is parked nearby.
-- Vanilla runs first; we add our slice/option after.
local ISVehicleMenu_FillPartMenu_forCistern = ISVehicleMenu.FillPartMenu
function ISVehicleMenu.FillPartMenu(playerIndex, context, slice, vehicle)
    ISVehicleMenu_FillPartMenu_forCistern(playerIndex, context, slice, vehicle)

    local sv = SandboxVars.SCKCO or {}
    if sv.FluidsEnabled == false or sv.CisternRefillEnabled == false then return end

    local playerObj = getSpecificPlayer(playerIndex)
    if not playerObj or not vehicle then return end
    if playerObj:DistToProper(vehicle) >= 4 then return end

    -- Target must have a water-capable tank part (WaterTankSC or any cistern) with room.
    local tp, ti = VehicleFunctions.markerAny(vehicle, VehicleFunctions.TANK_PARTS)
    if not tp then return end
    local tfc = ti:getFluidContainer()
    if not tfc or tfc:isFull() then return end
    -- If the target tank currently holds petrol (installed as a fuel tank), don't offer water.
    if not tfc:isEmpty() and tfc:isPrimaryFluidType("Petrol") then return end

    local cistern = nearestCisternFor(vehicle, playerObj)
    if not cistern then return end

    local label = "Refill from Cistern"
    local onSelect = function(pObj, targetVeh)
        ISTimedActionQueue.add(SCKCO_TankXfer:new(pObj, cistern, targetVeh))
    end
    if slice then
        slice:addSlice(label, getTexture(Config.dispense_icon), onSelect, playerObj, vehicle)
    elseif context then
        context:addOption(label, playerObj, onSelect, vehicle)
    end
end


--------------------------------------------------------------------------------
-- Fuel pump (mobile gas station)
--------------------------------------------------------------------------------
-- A vehicle with a FuelTankSC (a FluidContainer holding petrol) can dispense into a nearby
-- vehicle's fuel tank. Filling the tanker itself uses the generic fluids station above. B42
-- vehicle fuel is a FluidContainer on the gas-tank part, so this is a container-to-container
-- transfer; a container-amount fallback covers the legacy fuel path.

-- Nearest OTHER vehicle with a gas tank, within range of the tanker.
local function nearestFuelTarget(source)
    local cell = getCell()
    if not cell then return nil end
    local sx, sy, sz = math.floor(source:getX()), math.floor(source:getY()), math.floor(source:getZ())
    local best, bestD
    local r = Config.proximity_target
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(sx + dx, sy + dy, sz)
            local v = sq and sq:getVehicleContainer()
            if v and v ~= source and v:getPartById("GasTank") then
                local ddx, ddy = v:getX() - source:getX(), v:getY() - source:getY()
                local d = ddx * ddx + ddy * ddy
                if not bestD or d < bestD then best, bestD = v, d end
            end
        end
    end
    return best
end

local function onDispense(player, vehicle, target)
    ISTimedActionQueue.add(SCKCO_FuelDispense:new(player, vehicle, target))
end

local function fuelPumpContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.FuelPumpEnabled == false then return end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end

    local target = nearestFuelTarget(vehicle)
    if not target then return end
    local gas = findGasTankPart(target)
    if not gas then return end
    if gas:getContainerContentAmount() >= gas:getContainerCapacity() then return end   -- target full
    context:addOption("Pump from Fuel Tanker", player, onDispense, vehicle, target)
end

VehicleFunctions.register(fuelPumpContext)

-- Refuel an SCKCO generator (hooked up to another nearby vehicle) from a fuel tanker.
-- Vanilla hand-placed generators are not offered by intent.
local function nearestOurGenerator(source)
    local liveGens = VehicleFunctions.liveGens
    if not liveGens then return nil end
    local best, bestD
    local sx, sy = source:getX(), source:getY()
    local r = Config.proximity_target
    for vehicle, e in pairs(liveGens) do
        if e.gen and e.item and e.item:getModData().SCGenHooked then
            local dx, dy = e.x - sx, e.y - sy
            local d = dx * dx + dy * dy
            if d <= r * r and (not bestD or d < bestD) then best, bestD = vehicle, d end
        end
    end
    return best
end

local function onTankerToGen(player, vehicle, entry)
    ISTimedActionQueue.add(SCKCO_TankerToGenerator:new(player, vehicle, entry))
end

local function tankerToGenContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.FuelPumpEnabled == false then return end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isEmpty() or not fc:isPrimaryFluidType("Petrol") then return end
    local entry = nearestOurGenerator(vehicle)
    if not entry then return end
    if liveGens[entry].gen:getFuel() >= 100 then return end
    context:addOption("Refuel generator from tanker", player, onTankerToGen, vehicle, entry)
end

VehicleFunctions.register(tankerToGenContext)

--------------------------------------------------------------------------------
-- Hydrant tap (firetruck cistern)
--------------------------------------------------------------------------------
-- A vehicle with a CisternSC parked next to a fire hydrant (tile street_decoration_01_12) can
-- be filled with water, provided the player holds a wrench and the city mains are still on.
-- Hydrants are decorative in vanilla, so this is a custom water source.
local function onHydrantFill(player, vehicle)
    ISTimedActionQueue.add(SCKCO_HydrantFill:new(player, vehicle))
end

local function disabledOption(context, label, reason)
    local opt = context:addOption(label, nil, nil)
    opt.notAvailable = true
    local tt = ISWorldObjectContextMenu.addToolTip()
    tt.description = reason
    opt.toolTip = tt
end

local function hydrantContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.HydrantEnabled == false then return end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isFull() then return end
    if not hydrantNear(vehicle) then return end

    if not mainsWaterOn() then
        disabledOption(context, "Fill cistern from hydrant", "The hydrant is dry -- city water has been shut off.")
    elseif not hasWrench(player) then
        disabledOption(context, "Fill cistern from hydrant", "Requires a wrench to open the hydrant.")
    else
        context:addOption("Fill cistern from hydrant", player, onHydrantFill, vehicle)
    end
end

VehicleFunctions.register(hydrantContext)

--------------------------------------------------------------------------------
-- Drafting (pull from rivers / lakes)
--------------------------------------------------------------------------------
-- A cistern pumper parked next to open water (a water tile) can draft water into its cistern.
-- River/lake water is tainted. No wrench or mains needed -- open source, always available.

-- Water tile detection without enum-arg calls. Tries several accessors the build may expose,
-- so whichever is present will resolve: IsoWaterGeometry on the square, IsoRoom water flags,
-- IsoWater in the object list, or an IsoWorld.MetaGrid river lookup as a last resort.
local function onDraft(player, vehicle)
    ISTimedActionQueue.add(SCKCO_Draft:new(player, vehicle))
end

local function draftContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.DraftEnabled == false then return end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.CISTERN_PARTS)
    if not part then return end
    local fc = item:getFluidContainer()
    if not fc or fc:isFull() then return end
    if not waterSourceNear(vehicle) then return end
    if hydrantNear(vehicle) then return end   -- prefer tapping the hydrant over drafting when both are in range
    context:addOption("Draft water from source", player, onDraft, vehicle)
end

VehicleFunctions.register(draftContext)

--------------------------------------------------------------------------------
-- Gas pump -> fuel tanker
--------------------------------------------------------------------------------
-- Vanilla only refuels a vehicle GasTank at a pump, so a FuelTankSC tanker is skipped. A pump
-- is an IsoObject holding a fuel container (contentType Gasoline). Detection scans nearby
-- squares for an object with a Gasoline container; the pump square must also be powered.

-- Nearest working pump within 3 tiles. A dry or unpowered neighbor doesn't block a live one
-- (each nozzle is independent, matching how vanilla treats pumps).
local function nearestPump(vehicle)
    local cell = getCell()
    if not cell then return nil end
    local vx, vy, vz = math.floor(vehicle:getX()), math.floor(vehicle:getY()), math.floor(vehicle:getZ())
    local best, bestD
    local r = Config.proximity_pump
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(vx + dx, vy + dy, vz)
            if sq then
                local objs = sq:getObjects()
                for i = 0, objs:size() - 1 do
                    local o = objs:get(i)
                    if isPumpObject(o) and objectPowered(o, sq) then
                        local a = pumpAmount(o)
                        if a ~= nil and a > 0 then
                            local d = dx * dx + dy * dy
                            if not bestD or d < bestD then best, bestD = o, d end
                        end
                    end
                end
            end
        end
    end
    return best
end

local function onPumpToTanker(player, vehicle, pump)
    ISTimedActionQueue.add(SCKCO_PumpToTanker:new(player, vehicle, pump))
end

-- Pump directly under the cursor if the player clicked a pump sprite, else nil.
local function clickedPump()
    local wobjs = VehicleFunctions.currentWorldObjects
    if not wobjs then return nil end
    for _, o in ipairs(wobjs) do
        if isPumpObject(o) then return o end
    end
    return nil
end

local function pumpToTankerContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.PumpRefuelEnabled == false then return end
    local part, item = VehicleFunctions.markerAny(vehicle, VehicleFunctions.FUELTANK_PARTS)
    if not part then return end
    local dstFC = item:getFluidContainer()
    if not dstFC or dstFC:isFull() then return end

    -- If the click was on a pump, gate strictly on THAT pump. Otherwise (click on the tanker
    -- or empty ground) fall through to the nearest live pump.
    local pump = clickedPump()
    if pump then
        if not objectPowered(pump, pump:getSquare()) then return end
        local a = pumpAmount(pump)
        if a == nil or a <= 0 then return end
    else
        pump = nearestPump(vehicle)
        if not pump then return end
    end

    -- Show the amount only when the player clicked a pump directly; the fallback (nearest live
    -- pump) omits the number to avoid presenting a figure that doesn't match the tile-report on
    -- the pump the player is actually looking at.
    local label = "Refuel tanker from gas pump"
    if clickedPump() then
        label = string.format("%s (%d L available)", label, math.floor(pumpAmount(pump) or 0))
    end
    context:addOption(label, player, onPumpToTanker, vehicle, pump)
end

VehicleFunctions.register(pumpToTankerContext)


--------------------------------------------------------------------------------
-- 3. Generator
--------------------------------------------------------------------------------

-- SCKCO Vehicle generator: hookup phase, refuel, start/stop, safety sweeps.
-- Depends on SC_VehicleFunctions_1_Core.lua (loaded first alphabetically).

--------------------------------------------------------------------------------
-- Generator (power)
--------------------------------------------------------------------------------
-- Power flows through the engine grid, so while hooked up we anchor a real (sprite-hidden)
-- IsoGenerator at the vehicle's square and let vanilla distribute power and drain fuel. Two
-- phases mirror vanilla: HOOK UP (connect) is a knowledge-gated timed action; START/STOP just
-- toggles activation. State (hooked, on, fuel 0-100) lives in the part-item modData and syncs
-- via transmitPartItem. The generator only powers a building/radius when parked in or beside
-- one -- same as a hand-placed generator.

local function q(kind)
    return function(player, vehicle, target)
        ISTimedActionQueue.add(SCKCO_GenAction:new(player, vehicle, kind, target))
    end
end
local qHookup, qDisconnect, qStart, qStop, qRefuel = q("hookup"), q("disconnect"), q("start"), q("stop"), q("refuel")


local function generatorContext(context, player, vehicle)
    local sv = SandboxVars.SCKCO or {}
    if sv.GeneratorEnabled == false then return end
    local part, item = VehicleFunctions.marker(vehicle, GEN_PART)
    if not part then return end
    local md = item:getModData()
    local hooked = md.SCGenHooked == true
    local on = md.SCGenOn == true
    VehicleFunctions.adoptGenerator(vehicle)
    local e = liveGens[vehicle]
    local fuel = (e and e.gen and e.gen:getFuel()) or genFuel(item)
    local cond = (e and e.gen and e.gen:getCondition()) or md.SCGenCondition or part:getCondition()

    local status = (not hooked) and "not hooked up" or (on and "running" or "hooked up, off")
    context:addOption(string.format("Generator: %s  (condition %d%%, fuel %d%%)", status, math.floor(cond), math.floor(fuel)), nil, nil)

    if not hooked then
        if knowsGenerator(player) then
            context:addOption("Hook up generator", player, qHookup, vehicle)
        else
            local opt = context:addOption("Hook up generator", nil, nil)
            opt.notAvailable = true
            local tt = ISWorldObjectContextMenu.addToolTip()
            tt.description = "You don't know how to hook up a generator."
            opt.toolTip = tt
        end
    else
        if on then
            context:addOption("Stop generator", player, qStop, vehicle)
        elseif fuel > 0 then
            context:addOption("Start generator", player, qStart, vehicle)
        end
        context:addOption("Disconnect generator", player, qDisconnect, vehicle)
    end

    if fuel < 100 then
        local cans = VehicleFunctions.inventoryMatching(player, function(it)
            local fc = it:getFluidContainer()
            return fc ~= nil and fc:isPrimaryFluidType("Petrol") and fc:getPrimaryFluidAmount() > 0
        end)
        if #cans > 0 then
            VehicleFunctions.addSub(context, "Add petrol to generator", cans, player, vehicle, qRefuel)
        end
    end
end

VehicleFunctions.register(generatorContext)



--------------------------------------------------------------------------------
-- Vehicle radial: "Refuel from tanker" (mirrors vanilla "Refuel from Gas Pump")
--------------------------------------------------------------------------------
-- Hook ISVehicleMenu.FillPartMenu, which is called for the target vehicle from both the
-- outside radial (with slice) and the world context menu (with context). We inject a slice /
-- option targeting a nearby fuel tanker, following the exact vanilla pump-refuel pattern.

local function nearestTankerFor(target)
    local cell = getCell()
    if not cell then return nil end
    local tx, ty, tz = math.floor(target:getX()), math.floor(target:getY()), math.floor(target:getZ())
    local best, bestD
    local r = Config.proximity_target
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(tx + dx, ty + dy, tz)
            local v = sq and sq:getVehicleContainer()
            if v and v ~= target then
                local part, item = VehicleFunctions.markerAny(v, VehicleFunctions.FUELTANK_PARTS)
                local fc = item and item:getFluidContainer()
                if fc and not fc:isEmpty() and fc:isPrimaryFluidType("Petrol") then
                    local ddx, ddy = v:getX() - target:getX(), v:getY() - target:getY()
                    local d = ddx * ddx + ddy * ddy
                    if not bestD or d < bestD then best, bestD = v, d end
                end
            end
        end
    end
    return best
end

local ISVehicleMenu_FillPartMenu = ISVehicleMenu.FillPartMenu
function ISVehicleMenu.FillPartMenu(playerIndex, context, slice, vehicle)
    -- run vanilla first so their pump option (if any) still appears alongside ours
    ISVehicleMenu_FillPartMenu(playerIndex, context, slice, vehicle)

    local sv = SandboxVars.SCKCO or {}
    if sv.FuelPumpEnabled == false then return end

    local playerObj = getSpecificPlayer(playerIndex)
    if not playerObj or not vehicle then return end
    if playerObj:DistToProper(vehicle) >= 4 then return end

    -- target must have a gas tank part with room
    local gas
    for i = 1, vehicle:getPartCount() do
        local part = vehicle:getPartByIndex(i - 1)
        if part:isContainer() and part:getContainerContentType() == "Gasoline"
           and part:getContainerContentAmount() < part:getContainerCapacity() then
            gas = part; break
        end
    end
    if not gas then return end

    if gas:getContainerContentAmount() >= gas:getContainerCapacity() then return end   -- target full
    local tanker = nearestTankerFor(vehicle)
    if not tanker then return end

    local label = "Pump from Fuel Tanker"
    local onSelect = function(pObj, targetVeh)
        ISTimedActionQueue.add(SCKCO_FuelDispense:new(pObj, tanker, targetVeh))
    end
    if slice then
        slice:addSlice(label, getTexture(Config.dispense_icon), onSelect, playerObj, vehicle)
    elseif context then
        context:addOption(label, playerObj, onSelect, vehicle)
    end
end
