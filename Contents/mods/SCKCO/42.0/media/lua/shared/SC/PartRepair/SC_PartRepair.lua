require "TimedActions/ISBaseTimedAction"

-- Part repair: rules, the installed-part timed action and the bench recipe OnCreate.
-- Shared so the server runs complete() and OnCreate in MP. Menu: client/SC/PartRepair/SC_PartRepair_Menu.lua

SCKCO = SCKCO or {}
SCKCO.PartRepair = SCKCO.PartRepair or {}
local AR = SCKCO.PartRepair

-- read at call time: MP clients receive SandboxVars after Lua loads
local function enabled()
    local vars = SandboxVars.SCKCO
    return not vars or vars.RepairEnabled ~= false
end
local function materialScale()
    local vars = SandboxVars.SCKCO
    return (vars and tonumber(vars.RepairMaterialScale)) or 1.0
end
AR.isEnabled = enabled

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if hi and v > hi then return hi end
    return v
end

-- Fixed rules. One repair restores a part to its ceiling; each repair lowers the ceiling
-- until it reaches SCRAP_CEILING. Fail chance and time scale with damage, drop with skill.
AR.rules = {
    ceilingLossPerRepair = 8, scrapCeiling = 25, minGap = 1,
    baseTime = 100, timePerDamage = 6, timePerSkill = 10, minTime = 60,
    failBase = 5, failPerDamage = 0.3, failPerSkill = 4, failMax = 60, tapePenalty = 25,
    xpBase = 5, xpPerDamage = 0.2,
    torchFraction = 0.15, rodBase = 1, rodPerDamage = 0.1, tirePatch = 1, seatThread = 2, seatTape = 2,
    flatThreshold = 0.1,
}
local R = AR.rules
local DEFAULT_ANIM = "VehicleWorkOnMid"

local function wholeCost(n) return math.max(0, math.ceil(n * materialScale() - 1e-6)) end

-- ---------------------------------------------------------------------------------------
-- Tools and materials
-- ---------------------------------------------------------------------------------------

-- tag constant first, then explicit types; base:blowtorch is registered but empty
AR.tools = {
    torch  = { tag = "BLOW_TORCH", types = { "Base.BlowTorch" } },
    rods   = { types = { "Base.WeldingRods" } },
    mask   = { tag = "WELDING_MASK", types = { "Base.WeldingMask", "Base.Glasses_OldWeldingGoggles" } },
    patch  = { types = { "SCKCO.TirePatchKit" } },
    needle = { tag = "SEWING_NEEDLE", types = { "Base.Needle", "Base.SutureNeedle" } },
    thread = { tag = "THREAD", types = { "Base.Thread" } },
    strips = { types = { "Base.LeatherStrips", "Base.DenimStrips", "Base.RippedSheets" } },
    tape   = { tag = "REPAIR_WITH_TAPE", types = { "Base.DuctTape" } },
}

-- ItemTag is a class of static constants; getFirstTagRecurse needs the instance, not a string
local function tagValue(name)
    return type(ItemTag) == "table" and ItemTag[name] or nil
end

local function find(character, key)
    local tool, inv = AR.tools[key], character:getInventory()
    local tag = tool.tag and tagValue(tool.tag)
    local item = tag and inv:getFirstTagRecurse(tag)
    if item then return item end
    for _, t in ipairs(tool.types) do
        item = inv:getFirstTypeRecurse(t)
        if item then return item end
    end
end

-- UseAndSync is the only synced drainable mutator, so fractional costs round up to whole uses
local function consumeUses(item, uses)
    if item == nil or uses <= 0 or not item:IsDrainable() then return end
    for _ = 1, uses do
        if item:getContainer() == nil or item:getCurrentUses() <= 0 then return end
        item:UseAndSync()
    end
end

local function consumeFraction(item, fraction)
    if item == nil or fraction <= 0 or not item:IsDrainable() then return end
    local step = item:getUseDelta()
    if step == nil or step <= 0 then step = 0.1 end
    consumeUses(item, math.max(1, math.ceil(fraction / step - 1e-6)))
end

local function consumeAny(item, uses)
    if item == nil then return end
    if item:IsDrainable() then return consumeUses(item, uses) end
    local c = item:getContainer()
    if c then
        c:Remove(item)
        sendRemoveItemFromContainer(c, item)
    end
end

-- ---------------------------------------------------------------------------------------
-- Repair state on the inventory item: count lives in mod-owned ModData, synced with the item
-- ---------------------------------------------------------------------------------------

AR.repairKey = "SCKCO_Repairs"

function AR.getRepairs(item)
    local n = item:getModData()[AR.repairKey]
    return type(n) == "number" and n or 0
end

function AR.getCeiling(item)
    return clamp(100 - AR.getRepairs(item) * R.ceilingLossPerRepair, R.scrapCeiling)
end

-- target is the VehiclePart when installed, the InventoryItem on the bench; both expose get/setCondition
local function missing(target, item) return clamp(AR.getCeiling(item) - target:getCondition(), 0) end

-- ---------------------------------------------------------------------------------------
-- Classes
-- ---------------------------------------------------------------------------------------

local function rodCost(target, item) return wholeCost(R.rodBase + missing(target, item) * R.rodPerDamage) end
AR.getRodCost = rodCost

local function metalBlock(character, target, item)
    local torch = find(character, "torch")
    if not torch then return getText("IGUI_SCKCO_MetalNeedTorch") end
    if torch:getCurrentUsesFloat() < R.torchFraction * materialScale() then return getText("IGUI_SCKCO_MetalTorchEmpty") end
    local rods = find(character, "rods")
    if not rods then return getText("IGUI_SCKCO_MetalNeedRods") end
    if rods:getCurrentUses() < rodCost(target, item) then return getText("IGUI_SCKCO_MetalNeedMoreRods") end
    if not find(character, "mask") then return getText("IGUI_SCKCO_MetalNeedMask") end
end

local function metalConsume(character, target, item)
    consumeFraction(find(character, "torch"), R.torchFraction * materialScale())
    consumeUses(find(character, "rods"), rodCost(target, item))
end

local function hasStitchKit(character)
    local thread = find(character, "thread")
    return find(character, "needle") ~= nil and thread ~= nil and thread:getCurrentUses() >= wholeCost(R.seatThread)
        and find(character, "strips") ~= nil
end

local function hasTape(character)
    local tape = find(character, "tape")
    return tape ~= nil and (not tape:IsDrainable() or tape:getCurrentUses() >= wholeCost(R.seatTape))
end

-- Text keys are <prefix><suffix>: Failed, Scrap, TooWorn. skill nil = best of Mechanics/MetalWelding.
AR.profiles = {
    armor = {
        prefix = "IGUI_SCKCO_Armor", verb = "IGUI_SCKCO_RepairVerb", sound = "BlowTorch",
        matchPart = function(part) return string.sub(part:getId(), 1, 7) == "SCArmor" end,
        block = metalBlock, consume = metalConsume,
    },
    body = {
        prefix = "IGUI_SCKCO_Body", verb = "IGUI_SCKCO_WeldVerb", sound = "BlowTorch", replaceVanilla = true,
        matchPart = function(part)
            local c = part:getCategory()
            return c == "door" or c == "bodywork"
        end,
        block = metalBlock, consume = metalConsume,
    },
    tire = {
        prefix = "IGUI_SCKCO_Tire", verb = "IGUI_SCKCO_PatchVerb", sound = "RepairWithGlue", skill = "Mechanics",
        matchPart = function(part) return string.sub(part:getId(), 1, 4) == "Tire" end,
        block = function(character)
            local kit = find(character, "patch")
            if not kit then return getText("IGUI_SCKCO_TireNeedPatch") end
            if kit:getCurrentUses() < wholeCost(R.tirePatch) then return getText("IGUI_SCKCO_TireKitEmpty") end
        end,
        consume = function(character) consumeUses(find(character, "patch"), wholeCost(R.tirePatch)) end,
    },
    seat = {
        prefix = "IGUI_SCKCO_Seat", verb = "IGUI_SCKCO_StitchVerb", skill = "Tailoring",
        matchPart = function(part) return part:getCategory() == "seat" end,
        block = function(character)
            if hasStitchKit(character) or hasTape(character) then return nil end
            if not find(character, "needle") then return getText("IGUI_SCKCO_SeatNeedNeedle") end
            if not find(character, "thread") then return getText("IGUI_SCKCO_SeatNeedThread") end
            return getText("IGUI_SCKCO_SeatNeedMaterial")
        end,
        consume = function(character)
            if hasStitchKit(character) then
                consumeUses(find(character, "thread"), wholeCost(R.seatThread))
                consumeAny(find(character, "strips"), 1)
            else
                consumeAny(find(character, "tape"), wholeCost(R.seatTape))
            end
        end,
        penalty = function(character) return hasStitchKit(character) and 0 or R.tapePenalty end,
    },
}
-- armor before body: armor plates sit on door/bodywork areas
local matchOrder = { "tire", "seat", "armor", "body" }

function AR.getClass(part)
    for _, cls in ipairs(matchOrder) do
        if AR.profiles[cls].matchPart(part) then return cls end
    end
end

-- SC vehicles only: body repair replaces vanilla's, which must stay untouched on other vehicles
function AR.isSCVehicle(vehicle)
    local name = vehicle and vehicle:getScriptName() or ""
    return string.sub(string.match(name, "%.(.+)$") or name, 1, 3) == "SC_"
end

function AR.isClaimed(part)
    if not enabled() or part == nil or part:getInventoryItem() == nil or not AR.isSCVehicle(part:getVehicle()) then return nil end
    return AR.getClass(part)
end

-- ---------------------------------------------------------------------------------------
-- Maths
-- ---------------------------------------------------------------------------------------

function AR.getSkill(character, cls)
    local skill = AR.profiles[cls].skill
    if skill then return character:getPerkLevel(Perks[skill]) end
    return math.max(character:getPerkLevel(Perks.Mechanics), character:getPerkLevel(Perks.MetalWelding))
end

function AR.getTime(character, cls, target, item)
    return clamp(R.baseTime + missing(target, item) * R.timePerDamage - AR.getSkill(character, cls) * R.timePerSkill, R.minTime)
end

function AR.getFailChance(character, cls, target, item)
    local profile = AR.profiles[cls]
    local penalty = profile.penalty and profile.penalty(character) or 0
    return clamp(R.failBase + missing(target, item) * R.failPerDamage - AR.getSkill(character, cls) * R.failPerSkill + penalty, 0, R.failMax)
end

-- nil when repairable, else the reason; tools=false skips the tool check (bench recipe supplies them)
function AR.getBlockReason(character, cls, target, item, tools)
    if target:getCondition() <= 0 then return getText("IGUI_SCKCO_TotalLoss") end
    local ceiling = AR.getCeiling(item)
    if ceiling <= R.scrapCeiling then return getText(AR.profiles[cls].prefix .. "Scrap") end
    if missing(target, item) < R.minGap then
        if ceiling >= 100 then return getText("IGUI_SCKCO_AlreadyFull") end
        return getText(AR.profiles[cls].prefix .. "TooWorn", tostring(math.floor(ceiling)))
    end
    if cls == "tire" and target ~= item then
        local psi, max = target:getContainerContentAmount(), target:getContainerCapacity()
        if max and max > 0 and psi / max <= R.flatThreshold then return getText("IGUI_SCKCO_TireFlat") end
    end
    if tools ~= false then return AR.profiles[cls].block(character, target, item) end
end

-- complete() and OnCreate run on the server in MP, where a halo draws for nobody
AR.netModule = "SCKCO_PartRepair"
function AR.notify(character, key, r, g, b)
    if isServer() then
        sendServerCommand(character, AR.netModule, "halo", { key = key, r = r, g = g, b = b })
    else
        character:setHaloNote(getText(key), r, g, b, 300)
    end
end

-- Fail roll, else restore to the ceiling and count the repair. Returns the damage repaired, or nil on failure.
local function roll(character, cls, target, item)
    if ZombRand(100) < AR.getFailChance(character, cls, target, item) then
        AR.notify(character, AR.profiles[cls].prefix .. "Failed", 255, 160, 60)
        return nil
    end
    local repaired = missing(target, item)
    target:setCondition(AR.getCeiling(item))
    item:getModData()[AR.repairKey] = AR.getRepairs(item) + 1
    return repaired
end

local function awardXp(character, cls, xp)
    local skill = AR.profiles[cls].skill
    if skill then return addXp(character, Perks[skill], xp) end
    addXp(character, Perks.Mechanics, xp)
    addXp(character, Perks.MetalWelding, xp)
end

-- ---------------------------------------------------------------------------------------
-- Installed part timed action. B42 MP: the server rebuilds it from new()'s arguments and
-- runs complete(), where every state change happens.
-- ---------------------------------------------------------------------------------------

ISSCKCORepairPart = ISBaseTimedAction:derive("ISSCKCORepairPart")

function ISSCKCORepairPart:new(character, part)
    local o = ISBaseTimedAction.new(self, character)
    o.part, o.vehicle, o.cls = part, part:getVehicle(), AR.getClass(part)
    o.stopOnWalk, o.stopOnRun = true, true
    o.maxTime = o:getDuration()
    return o
end

function ISSCKCORepairPart:getDuration()
    if self.character:isTimedActionInstant() then return 1 end
    local item = self.part:getInventoryItem()
    return item and AR.getTime(self.character, self.cls, self.part, item) or R.baseTime
end

function ISSCKCORepairPart:isValid()
    local item = self.part:getInventoryItem()
    return item ~= nil and AR.isClaimed(self.part) == self.cls and AR.getBlockReason(self.character, self.cls, self.part, item) == nil
end

function ISSCKCORepairPart:waitToStart()
    self.character:faceThisObject(self.vehicle)
    return self.character:shouldBeTurning()
end

function ISSCKCORepairPart:start()
    self:setActionAnim(DEFAULT_ANIM)
    self.character:setMetabolicTarget(Metabolics.HeavyWork)
    local sound = AR.profiles[self.cls].sound
    if sound then self.sound = self.character:playSound(sound) end
end

function ISSCKCORepairPart:update()
    self.character:setMetabolicTarget(Metabolics.HeavyWork)
end

function ISSCKCORepairPart:stopSound()
    if self.sound then self.character:stopOrTriggerSound(self.sound) end
end

function ISSCKCORepairPart:stop()
    self:stopSound()
    ISBaseTimedAction.stop(self)
end

function ISSCKCORepairPart:perform()
    self:stopSound()
    ISBaseTimedAction.perform(self)
end

-- materials burn whether the repair succeeds or fails. The server only runs complete(), so it revalidates here.
function ISSCKCORepairPart:complete()
    if not self:isValid() then return false end
    local item = self.part:getInventoryItem()
    if item == nil then return false end
    AR.profiles[self.cls].consume(self.character, self.part, item)
    local repaired = roll(self.character, self.cls, self.part, item)
    if repaired then
        awardXp(self.character, self.cls, R.xpBase + repaired * R.xpPerDamage)
    end
    self.vehicle:transmitPartCondition(self.part)
    self.vehicle:transmitPartItem(self.part)
    return true
end

function AR.onRepairPart(character, part) ISTimedActionQueue.add(ISSCKCORepairPart:new(character, part)) end

-- ---------------------------------------------------------------------------------------
-- Bench recipes (SCKCO_recipes_repair.txt): the recipe supplies tools, materials, skill gate
-- and xp; this applies the same ceiling rules so uninstall/repair/reinstall cannot skip decay.
-- OnCreate resolves one namespace level, hence the flat global.
-- ---------------------------------------------------------------------------------------

SCKCORepairOnCreate = SCKCORepairOnCreate or {}
local benchCategories = { VehicleMaintenance = true, VehicleArmor = true }
-- material inputs that share the part display category
local benchMaterials = { ["SCKCO.TirePatchKit"] = true }

local function isBenchPart(item)
    return benchCategories[item:getDisplayCategory()] and not benchMaterials[item:getFullType()]
end

-- OnTest runs per candidate input, before anything is consumed: unrepairable parts never qualify
local function benchTest(item, character, cls)
    if not isBenchPart(item) then return true end
    return enabled() and AR.getBlockReason(character, cls, item, item, false) == nil
end

SCKCORepairOnTest = SCKCORepairOnTest or {}
function SCKCORepairOnTest.armor(item, character) return benchTest(item, character, "armor") end
function SCKCORepairOnTest.tire(item, character) return benchTest(item, character, "tire") end

local function benchRepair(craftRecipeData, character, cls)
    local inputs = craftRecipeData:getAllInputItems()
    local item
    for i = 0, inputs:size() - 1 do
        local candidate = inputs:get(i)
        if isBenchPart(candidate) then item = candidate break end
    end
    if item == nil then error("[SCKCO PartRepair] bench recipe has no vehicle part input for " .. cls) end
    if not enabled() then return AR.notify(character, "IGUI_SCKCO_RepairDisabled", 255, 160, 60) end
    local reason = AR.getBlockReason(character, cls, item, item, false)
    if reason then
        if isServer() then
            sendServerCommand(character, AR.netModule, "haloText", { text = reason })
        else
            character:setHaloNote(reason, 255, 160, 60, 300)
        end
        return
    end
    roll(character, cls, item, item)
    syncItemFields(character, item)
end

function SCKCORepairOnCreate.armor(data, character) benchRepair(data, character, "armor") end
function SCKCORepairOnCreate.tire(data, character) benchRepair(data, character, "tire") end
