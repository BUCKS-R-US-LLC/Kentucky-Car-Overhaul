require "SC/PartRepair/SC_PartRepair"

-- Client half of part repair: mechanics panel options with explainer tooltips, and halo notes raised on a dedicated server.
local AR = SCKCO.PartRepair
local R = AR.rules
local ARMOR_THRESHOLD = 5   -- matches SC_ArmorSync's default when a plate's armorBehavior omits damageThreshold

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= AR.netModule or type(args) ~= "table" then return end
    local player = getPlayer()
    if not player then return end
    if command == "halo" and args.key then
        player:setHaloNote(getText(args.key), args.r or 255, args.g or 255, args.b or 255, 300)
    elseif command == "haloText" and args.text then
        player:setHaloNote(args.text, 255, 160, 60, 300)
    end
end)

-- IGUI_VehiclePart<Id> resolves from this mod or vanilla; an unresolved key returns itself
local function partName(part)
    local key = "IGUI_VehiclePart" .. part:getId()
    local name = getText(key)
    return name == key and part:getId() or name
end

local function isArmorSlot(part)
    return string.sub(part:getId(), 1, 7) == "SCArmor"
end

-- ISToolTip renders rich text; <LINE> breaks
local function addTooltip(option, lines)
    local tooltip = ISWorldObjectContextMenu.addToolTip()
    tooltip.description = table.concat(lines, " <LINE> ")
    option.toolTip = tooltip
end

local function needsLine(cls, part, item)
    if cls == "armor" or cls == "body" then return getText("IGUI_SCKCO_MetalNeeds", tostring(AR.getRodCost(part, item))) end
    if cls == "tire" then return getText("IGUI_SCKCO_TireNeeds") end
    return getText("IGUI_SCKCO_SeatNeeds")
end

local function protectsLine(part)
    local parent = part:getParent()
    if not parent then return nil end
    local behavior = part:getTable("armorBehavior")
    local threshold = (behavior and tonumber(behavior.damageThreshold)) or ARMOR_THRESHOLD
    return getText("IGUI_SCKCO_ArmorProtects", partName(parent), tostring(threshold))
end

local function addRepairOption(context, character, cls, part)
    local profile, item = AR.profiles[cls], part:getInventoryItem()
    local option = context:addOption(getText(profile.verb), character, AR.onRepairPart, part)
    local lines = {}
    local reason = AR.getBlockReason(character, cls, part, item)
    if reason then
        option.notAvailable = true
        lines[#lines + 1] = " <RGB:1,0.4,0.4> " .. reason .. " <RGB:1,1,1> "
    else
        lines[#lines + 1] = getText("IGUI_SCKCO_Tip",
            tostring(math.floor(AR.getCeiling(item))),
            tostring(math.floor(AR.getFailChance(character, cls, part, item))))
    end
    lines[#lines + 1] = needsLine(cls, part, item)
    if cls == "armor" then lines[#lines + 1] = protectsLine(part) end
    lines[#lines + 1] = getText("IGUI_SCKCO_TipWear", tostring(R.ceilingLossPerRepair), tostring(R.scrapCeiling))
    addTooltip(option, lines)
end

-- an empty armor slot gets a guide entry: vanilla's install option there says nothing about how armor works
local function addArmorGuide(context, part)
    local option = context:addOption(getText("IGUI_SCKCO_ArmorGuide"), nil, nil)
    option.notAvailable = true
    addTooltip(option, { getText("IGUI_SCKCO_ArmorGuideTip"), protectsLine(part) })
end

-- guards mirror vanilla doPartContextMenu: on its early returns self.context is a stale menu
local original_doPartContextMenu = assert(ISVehicleMechanics.doPartContextMenu, "[SCKCO PartRepair] ISVehicleMechanics.doPartContextMenu missing")
function ISVehicleMechanics:doPartContextMenu(part, x, y)
    original_doPartContextMenu(self, part, x, y)
    if UIManager.getSpeedControls():getCurrentGameSpeed() == 0 then return end
    local character = getSpecificPlayer(self.playerNum)
    if character:getVehicle() ~= nil and not (isDebugEnabled()
        or (isClient() and (isAdmin() or getAccessLevel() == "moderator"))) then return end
    if not AR.isSCVehicle(part:getVehicle()) then return end

    if isArmorSlot(part) and part:getInventoryItem() == nil then return addArmorGuide(self.context, part) end
    local cls = AR.isClaimed(part)
    if not cls then return end
    if AR.profiles[cls].replaceVanilla then self.context:removeOptionByName(getText("ContextMenu_Repair")) end
    addRepairOption(self.context, character, cls, part)
end
