-- Wrecked variants: SC-marked vehicle scripts named "<Base>Smashed<Front|Rear|Left|Right|Roof>"
-- (as written by sc_wreckgen.py) is picked up at boot; no per-vehicle Lua needed.
-- The SCWreck part (declared last in each wreck script) never lets the engine start and
-- re-damages the impact zone after every other part's create has run.
-- Doors/trunk on the impact side are jammed shut: tied to the installed item, so uninstalling
-- the panel is the way in, and a replacement panel opens normally. The hood is never jammed.
-- Loaded by server and clients: checkEngine is evaluated on both sides.

SCWrecks = SCWrecks or {}

-- Spawn weight per zone for each wreck; override per base in SCWrecks.ZoneOverrides["Base.X"].
SCWrecks.ZoneChance = { trafficjamn = 2, trafficjams = 2, trafficjame = 2, trafficjamw = 2, junkyard = 4 }
SCWrecks.ZoneOverrides = SCWrecks.ZoneOverrides or {}
SCWrecks.Options = SCWrecks.Options or {}
if SCWrecks.Options.preserveGlass == nil then SCWrecks.Options.preserveGlass = true end

local DOORS = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }

-- cond: { partId, minCondition, maxCondition }; doors/lids floor at 5 so they still uninstall.
-- jam: always jammed; jamChance: { partId, percent }.
SCWrecks.Profiles = {
	Front = {
		cond = {
			{ "EngineDoor", 5, 15 }, { "Engine", 5, 30 }, { "Battery", 0, 25 }, { "Windshield", 5, 35 },
			{ "TireFrontLeft", 0, 40 }, { "TireFrontRight", 0, 40 },
			{ "SuspensionFrontLeft", 0, 30 }, { "SuspensionFrontRight", 0, 30 },
			{ "BrakeFrontLeft", 0, 40 }, { "BrakeFrontRight", 0, 40 },
			{ "DoorFrontLeft", 25, 60 }, { "DoorFrontRight", 35, 70 },
		},
		remove = { "HeadlightLeft", "HeadlightRight", "TireFrontLeft", "TireFrontRight" },
		jam = { "DoorFrontLeft", "DoorFrontRight" },
	},
	Rear = {
		cond = {
			{ "TrunkDoor", 5, 15 }, { "WindshieldRear", 5, 30 }, { "GasTank", 5, 25 }, { "Muffler", 0, 15 },
			{ "TireRearLeft", 0, 40 }, { "TireRearRight", 0, 40 },
			{ "SuspensionRearLeft", 0, 30 }, { "SuspensionRearRight", 0, 30 },
			{ "BrakeRearLeft", 0, 40 }, { "BrakeRearRight", 0, 40 },
			{ "DoorRearLeft", 30, 65 }, { "DoorRearRight", 30, 65 },
		},
		remove = { "HeadlightRearLeft", "HeadlightRearRight" },
		jam = { "TrunkDoor" },
		emptyTank = true,
	},
	Left = {
		cond = {
			{ "DoorFrontLeft", 5, 15 }, { "DoorRearLeft", 5, 20 }, { "SeatFrontLeft", 10, 40 }, { "SeatRearLeft", 20, 50 },
			{ "TireFrontLeft", 0, 35 }, { "TireRearLeft", 10, 50 },
			{ "SuspensionFrontLeft", 0, 30 }, { "SuspensionRearLeft", 10, 45 },
			{ "Windshield", 20, 60 },
		},
		remove = { "WindowFrontLeft", "WindowRearLeft" },
		jam = { "DoorFrontLeft", "DoorRearLeft" },
	},
	Right = {
		cond = {
			{ "DoorFrontRight", 5, 15 }, { "DoorRearRight", 5, 20 }, { "SeatFrontRight", 10, 40 }, { "SeatRearRight", 20, 50 },
			{ "TireFrontRight", 0, 35 }, { "TireRearRight", 10, 50 },
			{ "SuspensionFrontRight", 0, 30 }, { "SuspensionRearRight", 10, 45 },
			{ "Windshield", 20, 60 }, { "GloveBox", 10, 40 },
		},
		remove = { "WindowFrontRight", "WindowRearRight" },
		jam = { "DoorFrontRight", "DoorRearRight" },
	},
	Roof = {
		cond = {
			{ "Windshield", 0, 15 }, { "WindshieldRear", 0, 20 },
			{ "DoorFrontLeft", 15, 50 }, { "DoorFrontRight", 15, 50 }, { "DoorRearLeft", 15, 50 }, { "DoorRearRight", 15, 50 },
			{ "SeatFrontLeft", 20, 60 }, { "SeatFrontRight", 20, 60 }, { "SeatRearLeft", 20, 60 }, { "SeatRearRight", 20, 60 },
			{ "EngineDoor", 20, 55 }, { "TrunkDoor", 20, 55 }, { "Engine", 15, 45 },
		},
		removeChance = { { "WindowFrontLeft", 60 }, { "WindowFrontRight", 60 }, { "WindowRearLeft", 60 }, { "WindowRearRight", 60 } },
		jamChance = { { "DoorFrontLeft", 50 }, { "DoorFrontRight", 50 }, { "DoorRearLeft", 50 }, { "DoorRearRight", 50 }, { "TrunkDoor", 30 } },
	},
}

-- Absent parts are expected (2-doors, no glovebox, etc.) and skipped.
local function getPart(vehicle, id)
	return vehicle:getPartById(id)
end

local function rollCondition(part, lo, hi)
	local c = lo + ZombRand(hi - lo + 1)
	-- Only ever lowers: never repairs what Vehicles.Create already rolled.
	if c < part:getCondition() then
		part:setCondition(c)
	end
end

local function setJammed(part, shouldJam)
	if not part then return end
	local data = part:getModData()
	data.SCJamChecked = true
	data.SCJammedItem = nil
	local item = part:getInventoryItem()
	if shouldJam and item and part:getDoor() then
		data.SCJammedItem = item:getID()
	end
	local vehicle = part:getVehicle()
	if vehicle then
		vehicle:transmitPartModData(part)
	end
end

local function jam(part)
	setJammed(part, true)
end

local function parseWreckName(scriptName)
	if type(scriptName) ~= "string" then return nil, nil end
	local base, side = string.match(scriptName, "^(.+)Smashed(%a+)$")
	if not base or not string.find(base, "SC", 1, true) or not SCWrecks.Profiles[side] then
		return nil, nil
	end
	return base, side
end

function SCWrecks.ParseWreckName(scriptName)
	return parseWreckName(scriptName)
end

function SCWrecks.GetSide(vehicle)
	if not vehicle then return nil end
	local _, side = parseWreckName(vehicle:getScriptName())
	return side
end

function SCWrecks.IsJammed(part, vehicle)
	if not part then return false end
	vehicle = vehicle or part:getVehicle()
	local side = vehicle and SCWrecks.GetSide(vehicle)
	if not side then return false end

	local data = part:getModData()
	local item = part:getInventoryItem()
	if data.SCJammedItem ~= nil then
		return item ~= nil and item:getID() == data.SCJammedItem
	end
	if data.SCJamChecked then return false end

	local profile = SCWrecks.Profiles[side]
	local partId = part:getId()
	local chance
	for _, id in ipairs(profile.jam or {}) do
		if id == partId then chance = 100; break end
	end
	if chance == nil then
		for _, entry in ipairs(profile.jamChance or {}) do
			if entry[1] == partId then chance = entry[2]; break end
		end
	end
	if chance == nil then return false end
	local shouldJam = chance >= 100 or ZombRand(100) < chance
	setJammed(part, shouldJam)
	data = part:getModData()
	item = part:getInventoryItem()
	return data.SCJammedItem ~= nil and item ~= nil and item:getID() == data.SCJammedItem
end
function SCWrecks.Create(vehicle, part)
	local side = SCWrecks.GetSide(vehicle)
	local profile = side and SCWrecks.Profiles[side]
	if not profile then
		error("SCWrecks: no wreck profile for " .. tostring(vehicle:getScriptName()))
	end
	-- Apply one configurable glass policy across every supported wreck.
	local preserveGlass = SCWrecks.Options.preserveGlass
	local function isGlassPart(id)
		return string.find(id, "Window", 1, true) or string.find(id, "Windshield", 1, true)
	end


	for _, e in ipairs(profile.cond) do
		local p = getPart(vehicle, e[1])
		if p and not (preserveGlass and isGlassPart(e[1])) then
			rollCondition(p, e[2], e[3])
		end
	end
	for _, id in ipairs(profile.remove or {}) do
		local p = getPart(vehicle, id)
		if p and not (preserveGlass and isGlassPart(id)) then
			p:setInventoryItem(nil)
		end
	end
	for _, e in ipairs(profile.removeChance or {}) do
		local p = getPart(vehicle, e[1])
		if p and not (preserveGlass and isGlassPart(e[1])) and ZombRand(100) < e[2] then
			p:setInventoryItem(nil)
		end
	end
	for _, id in ipairs(profile.jam or {}) do
		jam(getPart(vehicle, id))
	end
	for _, e in ipairs(profile.jamChance or {}) do
		local p = getPart(vehicle, e[1])
		if p then
			setJammed(p, ZombRand(100) < e[2])
		end
	end
	local tank = profile.emptyTank and getPart(vehicle, "GasTank")
	if tank then
		tank:setContainerContentAmount(0)
	end

	-- Abandoned wreck: everything that opens is unlocked.
	for _, id in ipairs(DOORS) do
		local p = getPart(vehicle, id)
		local door = p and p:getDoor()
		if door then
			door:setLocked(false)
		end
	end
end

-- Any part's checkEngine returning false blocks ignition (key, hotwire, repaired engine alike).
function SCWrecks.CheckEngine(vehicle, part)
	return false
end

-- Directional wrecks of a base go into SmashedCarDefinitions (vanilla crash stories swap them in,
-- needs all four); every wreck found goes into the spawn zones.
function SCWrecks.Register(base, sides)
	if type(base) ~= "string" or not string.find(base, "SC", 1, true) then return end
	local supportedSides = {}
	for side in pairs(sides or {}) do
		if SCWrecks.Profiles[side] then supportedSides[side] = true end
	end
	if not next(supportedSides) then return end

	if supportedSides.Front and supportedSides.Rear and supportedSides.Left and supportedSides.Right then
		SmashedCarDefinitions.cars[base] = {
			front = base .. "SmashedFront",
			rear = base .. "SmashedRear",
			left = base .. "SmashedLeft",
			right = base .. "SmashedRight",
			skin = -1,
		}
	end
	local zones = SCWrecks.ZoneOverrides[base] or SCWrecks.ZoneChance
	for zone, chance in pairs(zones) do
		local dist = VehicleZoneDistribution[zone]
		if not dist then
			error("SCWrecks: VehicleZoneDistribution." .. zone .. " does not exist")
		end
		for side in pairs(supportedSides) do
			dist.vehicles[base .. "Smashed" .. side] = { index = -1, spawnChance = chance }
		end
	end
end
function SCWrecks.Discover()
	local found = {}
	local scripts = getScriptManager():getAllVehicleScripts()
	for i = 0, scripts:size() - 1 do
		local script = scripts:get(i)
		local base, side = parseWreckName(script:getFullName())
		-- Only generated wrecks (they carry SCWreck); vanilla *Smashed* scripts are left alone.
		if base and SCWrecks.Profiles[side] and script:getPartById("SCWreck") then
			found[base] = found[base] or {}
			found[base][side] = true
		end
	end
	local n = 0
	for base, sides in pairs(found) do
		SCWrecks.Register(base, sides)
		n = n + 1
	end
	print("SCWrecks: registered wrecks for " .. n .. " vehicle(s)")
end

-- Every door/trunk open (outside, inside, entering a seat, mechanics panel) goes through
-- ISOpenVehicleDoor, which is validated on the client and again on the server.
function SCWrecks.HookDoors()
	-- Not defined on a dedicated server in builds where the action is client-only.
	if not ISOpenVehicleDoor then
		return
	end
	local isValid = ISOpenVehicleDoor.isValid
	function ISOpenVehicleDoor:isValid()
		local part = self.part or (self.seat and self.vehicle:getPassengerDoor(self.seat))
		if part and SCWrecks.IsJammed(part, self.vehicle) then
			if not self.scJamNoted and self.character and not isServer() then
				self.character:setHaloNote(getText("IGUI_SCWreck_Jammed"), 255, 110, 110, 300)
				self.scJamNoted = true
			end
			return false
		end
		return isValid(self)
	end
end

-- Deferred to OnGameBoot so scripts, timed actions and vanilla distribution tables are loaded
-- regardless of file order.
Events.OnGameBoot.Add(SCWrecks.Discover)
Events.OnGameBoot.Add(SCWrecks.HookDoors)
