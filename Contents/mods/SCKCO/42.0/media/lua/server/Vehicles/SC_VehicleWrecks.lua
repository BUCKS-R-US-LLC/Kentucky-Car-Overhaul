-- Wrecked vehicle variants: any vehicle script named "<Base>Smashed<Front|Rear|Left|Right|Roof>"
-- (as written by sc_wreckgen.py) is picked up at boot; no per-vehicle Lua needed.
-- The SCWreck part (declared last in each wreck script) never lets the engine start and
-- re-damages the impact zone after every other part's create has run.
-- Loaded by server and clients: checkEngine is evaluated on both sides.

SCWrecks = SCWrecks or {}

-- Spawn weight per zone for each wreck; override per base in SCWrecks.ZoneOverrides["Base.X"].
SCWrecks.ZoneChance = { trafficjamn = 2, trafficjams = 2, trafficjame = 2, trafficjamw = 2, junkyard = 4 }
SCWrecks.ZoneOverrides = SCWrecks.ZoneOverrides or {}

local DOORS = { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }

-- { partId, minCondition, maxCondition }; doors/lids floor at 5 so they still open and uninstall.
SCWrecks.Profiles = {
	Front = {
		cond = {
			{ "EngineDoor", 5, 15 }, { "Engine", 5, 30 }, { "Battery", 0, 25 }, { "Windshield", 5, 35 },
			{ "TireFrontLeft", 0, 40 }, { "TireFrontRight", 0, 40 },
			{ "SuspensionFrontLeft", 0, 30 }, { "SuspensionFrontRight", 0, 30 },
			{ "BrakeFrontLeft", 0, 40 }, { "BrakeFrontRight", 0, 40 },
			{ "DoorFrontLeft", 25, 60 }, { "DoorFrontRight", 35, 70 },
		},
		remove = { "HeadlightLeft", "HeadlightRight" },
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
	},
	Right = {
		cond = {
			{ "DoorFrontRight", 5, 15 }, { "DoorRearRight", 5, 20 }, { "SeatFrontRight", 10, 40 }, { "SeatRearRight", 20, 50 },
			{ "TireFrontRight", 0, 35 }, { "TireRearRight", 10, 50 },
			{ "SuspensionFrontRight", 0, 30 }, { "SuspensionRearRight", 10, 45 },
			{ "Windshield", 20, 60 }, { "GloveBox", 10, 40 },
		},
		remove = { "WindowFrontRight", "WindowRearRight" },
	},
	Roof = {
		cond = {
			{ "Windshield", 0, 15 }, { "WindshieldRear", 0, 20 },
			{ "DoorFrontLeft", 15, 50 }, { "DoorFrontRight", 15, 50 }, { "DoorRearLeft", 15, 50 }, { "DoorRearRight", 15, 50 },
			{ "SeatFrontLeft", 20, 60 }, { "SeatFrontRight", 20, 60 }, { "SeatRearLeft", 20, 60 }, { "SeatRearRight", 20, 60 },
			{ "EngineDoor", 20, 55 }, { "TrunkDoor", 20, 55 }, { "Engine", 15, 45 },
		},
		removeChance = { { "WindowFrontLeft", 60 }, { "WindowFrontRight", 60 }, { "WindowRearLeft", 60 }, { "WindowRearRight", 60 } },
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

function SCWrecks.GetSide(vehicle)
	return string.match(vehicle:getScriptName(), "Smashed(%a+)$")
end

function SCWrecks.Create(vehicle, part)
	local side = SCWrecks.GetSide(vehicle)
	local profile = side and SCWrecks.Profiles[side]
	if not profile then
		error("SCWrecks: no wreck profile for " .. tostring(vehicle:getScriptName()))
	end

	for _, e in ipairs(profile.cond) do
		local p = getPart(vehicle, e[1])
		if p then
			rollCondition(p, e[2], e[3])
		end
	end
	for _, id in ipairs(profile.remove or {}) do
		local p = getPart(vehicle, id)
		if p then
			p:setInventoryItem(nil)
		end
	end
	for _, e in ipairs(profile.removeChance or {}) do
		local p = getPart(vehicle, e[1])
		if p and ZombRand(100) < e[2] then
			p:setInventoryItem(nil)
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
	if sides.Front and sides.Rear and sides.Left and sides.Right then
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
		for side in pairs(sides) do
			dist.vehicles[base .. "Smashed" .. side] = { index = -1, spawnChance = chance }
		end
	end
end

function SCWrecks.Discover()
	local found = {}
	local scripts = getScriptManager():getAllVehicleScripts()
	for i = 0, scripts:size() - 1 do
		local script = scripts:get(i)
		local base, side = string.match(script:getFullName(), "^(.+)Smashed(%a+)$")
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

-- Deferred to OnGameBoot so scripts and vanilla distribution tables are loaded regardless of file order.
Events.OnGameBoot.Add(SCWrecks.Discover)
