-- Converts vanilla vehicles into SCKCO custom vehicles

SCKCO = SCKCO or {}
SCKCO.Replace = {}

local function vehicle(name, chance)
	return { vehicleName = name, chance = chance }
end

SCKCO.Data = {

	["Base.CarNormal"] = {
		vehicle("Base.SC_FordCrownVictoria85", 50),
		vehicle("Base.SC_ChevroletCaprice85", 50),
	},

	["Base.ModernCar"] = {
		vehicle("Base.SC_FordTaurus", 30),
		vehicle("Base.SC_ToyotaCamry", 30),
		vehicle("Base.SC_ChevroletCavalier", 30),
	},
	
	["Base.ModernCar02"] = {
		vehicle("Base.SC_FordTaurus", 30),
		vehicle("Base.SC_ToyotaCamry", 30),
		vehicle("Base.SC_ChevroletCavalier", 30),
	},

	["Base.SmallCar"] = {
		vehicle("Base.SC_HondaAccord", 30),
		vehicle("Base.SC_VWRabbit", 30),
		vehicle("Base.SC_VWRabbit_Pizza", 30),
	},

	["Base.SmallCar02"] = {
		vehicle("Base.SC_HondaAccord", 30),
		vehicle("Base.SC_VWRabbit", 30),
		vehicle("Base.SC_VWRabbit_Pizza", 30),
	},

	["Base.CarTaxi"]  = { vehicle("Base.SC_FordCrownVictoria85_Taxi", 100) },
	["Base.CarTaxi2"] = { vehicle("Base.SC_FordCrownVictoria85_Taxi", 100) },

	["Base.CarStationWagon"]  = { vehicle("Base.SC_FordCountrySquire", 100) },
	["Base.CarStationWagon2"] = { vehicle("Base.SC_FordCountrySquire", 100) },

	["Base.CarLuxury"] = {
		vehicle("Base.SC_Mercedes280", 30),
		vehicle("Base.SC_CadillacFleetwoodBrougham", 30),
		vehicle("Base.SC_CadillacLimo", 5),
		vehicle("Base.SC_Porsche911", 30),
		vehicle("Base.SC_BMW520i", 30),
	},

	["Base.PickUpTruck"] = {
		vehicle("Base.SC_ChevroletK10", 30),
		vehicle("Base.SC_FordF15092", 30),
		vehicle("Base.SC_DodgePowerWagon", 30),
		vehicle("Base.SC_MazdaB2000", 30),
	},

	["Base.PickUpTruck_Camo"]        = { vehicle("Base.SC_DodgeM880", 100) },
	["Base.PickUpTruckLightsRanger"] = { vehicle("Base.SC_ChevroletK10_ParkRanger", 100) },

	["Base.Van"] = { vehicle("Base.SC_ChevroletG30", 100) },

	["Base.VanSpiffo"] = { vehicle("Base.SC_ChevroletG30_Spiffo", 100) },
		
	["Base.VanSeats"] = {
		vehicle("Base.SC_ChevroletG30PassengerVan", 80),
		vehicle("Base.SC_ChevroletG30_ChurchVan", 5),
		vehicle("Base.SC_ChevroletG30_ChurchBus", 5),
		vehicle("Base.SC_PlymouthVoyager", 30),
	},

	["Base.VanAmbulance"] = {
		vehicle("Base.SC_ChevroletG30_Ambulance", 30),
		vehicle("Base.SC_FordF350Ambulance_Life", 30),
		vehicle("Base.SC_FordF350Ambulance_Meade", 30),
		vehicle("Base.SC_FordF350Ambulance_StPeregrin", 30),
	},

	["Base.VanRadio"] = {
		vehicle("Base.SC_ChevroletG30_LBMW", 50),
		vehicle("Base.SC_ChevroletG30_3N", 50),
	},

	["Base.PickUpVan"] = {
		vehicle("Base.SC_NissanPathfinder", 30),
		vehicle("Base.SC_ChevroletK5Blazer", 30),
		vehicle("Base.SC_ChevroletSuburban", 30),
		vehicle("Base.SC_GMCJimmyS15", 30),
	},

	["Base.PickUpVanLightsRanger"]      = { vehicle("Base.SC_ChevroletK5Blazer_ParkRanger", 50), vehicle("Base.SC_JeepCherokee_ParkRanger", 50) },
	["Base.PickUpVanLightsPolice"]      = { vehicle("Base.SC_ChevroletSuburban_StatePolice", 100) },
	["Base.PickUpVanLightsStatePolice"] = { vehicle("Base.SC_ChevroletSuburban_StatePolice", 100) },
	["Base.PickUpVan_Camo"]             = { vehicle("Base.SC_DodgeM880", 100) },

	["Base.SUV"] = {
		vehicle("Base.SC_FordBronco", 50),
		vehicle("Base.SC_FordExplorer", 30),
		vehicle("Base.SC_NissanPathfinder", 30),
		vehicle("Base.SC_JeepCherokee", 30),
		vehicle("Base.SC_ChevroletK5Blazer", 30),
		vehicle("Base.SC_ChevroletSuburban", 30),
	},

	["Base.OffRoad"] = {
		vehicle("Base.SC_JeepCJ7", 50),
		vehicle("Base.SC_JeepCJ7_Bubba", 10),
		vehicle("Base.SC_GeoTracker", 50),
	},

	["Base.StepVan"] = { vehicle("Base.SC_ChevroletP30", 100) },

	["Base.StepVan_LouisvilleSWAT"] = {
		vehicle("Base.SC_ChevroletP30_SWAT", 50),
		vehicle("Base.SC_ChevroletG30_JeffersonPD", 50),
	},

	-- Park Rangers
	["Base.CarLightsRanger"] = { vehicle("Base.SC_ChevroletCaprice85_ParkRanger", 100) },

	-- State Police / Generic Cops
	["Base.CarLightsKST"] = {
		vehicle("Base.SC_FordCrownVictoria85_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_StatePolice", 50),
	},
	
	["Base.CarLightsPolice"] = {
		vehicle("Base.SC_FordCrownVictoria85_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_StatePolice", 50),
	},

	-- Muldraugh Cops
	["Base.CarLightsMuldraughPolice"] = {
		vehicle("Base.SC_FordCrownVictoria85_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_MeadeSheriff", 50),
	},

	-- West Point Cops
	["Base.ModernCarLightsWestPoint"] = {
		vehicle("Base.SC_FordCrownVictoria85_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_StatePolice", 50),
		vehicle("Base.SC_FordCrownVictoria92_BullittSheriff", 50),
	},

	-- Jefferson County & Audubon PD
	["Base.CarLightsLouisvilleCounty"] = {
		vehicle("Base.SC_FordCrownVictoria92_JeffersonPD", 90),
		vehicle("Base.SC_FordMustang90_JeffersonPD", 10),
		vehicle("Base.SC_JeepCherokee_AudubonPD", 5),
	},

	-- Louisville PD
	["Base.ModernCarLightsCityLouisvillePD"] = {
		vehicle("Base.SC_FordCrownVictoria85_LouisvillePD", 50),
		vehicle("Base.SC_FordCrownVictoria92_LouisvillePD", 50),
	},

	-- Bullitt County
	["Base.CarLightsBulletinSheriff"] = {
		vehicle("Base.SC_FordCrownVictoria92_BullittSheriff", 50),
	},

	-- Meade County
	["Base.ModernCarLightsMeadeSheriff"] = {
		vehicle("Base.SC_FordCrownVictoria92_MeadeSheriff", 50),
		vehicle("Base.SC_FordCrownVictoria92_BrandenburgPD", 50),
	},
}

SCKCO.Replace.IsVanilla = function(v)
	if not v then return false end
	local scriptName = v:getScriptName()
	return scriptName and SCKCO.Data[scriptName] ~= nil
end

local function weightedVehicle(pool)
	if not pool then return nil end
	-- Chances are relative weights; the roll spans the pool total so every pool resolves.
	local total = 0
	for _, entry in ipairs(pool) do total = total + (entry.chance or 100) end
	local roll = ZombRandFloat(0, total)
	local cumulative = 0
	for _, entry in ipairs(pool) do
		cumulative = cumulative + (entry.chance or 100)
		if roll <= cumulative then return entry end
	end
	return pool[#pool]
end

SCKCO.Replace.GetRandomVehicle = function(scriptName)
	return weightedVehicle(SCKCO.Data[scriptName])
end

SCKCO.Replace.SetSkin = function(v, entry)
	local skinIndex
	if entry.skinIndexes then
		local si = entry.skinIndexes
		skinIndex = type(si) == "table" and si[ZombRand(#si) + 1] or si
	else
		local count = ScriptManager.instance:getVehicle(entry.vehicleName):getSkinCount()
		if count > 1 then skinIndex = ZombRand(count) end
	end
	if skinIndex then v:setSkinIndex(skinIndex) end
	v:transmitSkinIndex()
end

-- Vanilla map town bounds. West Point and Muldraugh lack fire parking stalls.
local townAreas = {
	{ "Riverside", 6000, 5035, 6899, 5669 },
	{ "Rosewood", 7900, 11140, 8604, 12139 },
	{ "Brandenburg", 1400, 5700, 2980, 6900 },
	{ "WestPoint", 10820, 6500, 12389, 7469 },
	{ "Muldraugh", 10540, 9240, 11217, 10696 },
}
-- Include direct zone spawns as well as vanilla patrol cars.
local patrolCars = {
	["Base.CarLightsPolice"] = true,
	["Base.CarLightsMuldraughPolice"] = true,
	["Base.ModernCarLightsWestPoint"] = true,
	["Base.CarLightsLouisvilleCounty"] = true,
	["Base.ModernCarLightsCityLouisvillePD"] = true,
	["Base.CarLightsBulletinSheriff"] = true,
	["Base.ModernCarLightsMeadeSheriff"] = true,
	["Base.SC_FordCrownVictoria85_LouisvillePD"] = true,
	["Base.SC_FordCrownVictoria92_LouisvillePD"] = true,
	["Base.SC_FordCrownVictoria92_JeffersonPD"] = true,
	["Base.SC_FordMustang90_JeffersonPD"] = true,
	["Base.SC_JeepCherokee_AudubonPD"] = true,
	["Base.SC_FordCrownVictoria92_BrandenburgPD"] = true,
	["Base.SC_FordCrownVictoria92_JeffersonSheriff"] = true,
	["Base.SC_FordCrownVictoria92_MuhlenSheriff"] = true,
	["Base.SC_FordCrownVictoria92_WarrenSheriff"] = true,
	["Base.SC_FordCrownVictoria92_MeadeSheriff"] = true,
	["Base.SC_FordCrownVictoria92_BullittSheriff"] = true,
}

local patrolPools = {
	Riverside = SCKCO.Data["Base.CarLightsPolice"],
	Rosewood = SCKCO.Data["Base.CarLightsPolice"],
	Brandenburg = SCKCO.Data["Base.ModernCarLightsMeadeSheriff"],
	WestPoint = SCKCO.Data["Base.ModernCarLightsWestPoint"],
	Muldraugh = SCKCO.Data["Base.CarLightsMuldraughPolice"],
	Louisville = {
		vehicle("Base.SC_FordCrownVictoria85_LouisvillePD", 30),
		vehicle("Base.SC_FordCrownVictoria92_LouisvillePD", 30),
		vehicle("Base.SC_FordCrownVictoria92_JeffersonPD", 20),
		vehicle("Base.SC_FordCrownVictoria92_JeffersonSheriff", 10),
		vehicle("Base.SC_FordMustang90_JeffersonPD", 5),
		vehicle("Base.SC_JeepCherokee_AudubonPD", 5),
	},
}

local function vehicleTown(v)
	local x, y = v:getX(), v:getY()
	-- Nine Louisville map sheets plus the southern approach.
	if x >= 11700 and x < 14700 and y >= 750 and y < 4800 then return "Louisville" end
	for _, area in ipairs(townAreas) do
		if x >= area[2] and y >= area[3] and x <= area[4] and y <= area[5] then
			return area[1]
		end
	end
end

local function localPatrol(v, name)
	if patrolCars[name] then return weightedVehicle(patrolPools[vehicleTown(v)]) end
end

-- Only automatic spawn sources enter this table. Named liveries can be spawned anywhere.
local enginesByTown = {
	Muldraugh = { "Base.SC_CrownFireCoach_Red_Muldraugh", "Base.SC_CrownFireCoach_White_Muldraugh" },
	Rosewood = { "Base.SC_CrownFireCoach_Red_Rosewood", "Base.SC_CrownFireCoach_White_Rosewood" },
	Riverside = { "Base.SC_HahnPumper_Red_Riverside", "Base.SC_HahnPumper_Yellow_Riverside" },
	WestPoint = { "Base.SC_HahnPumper_Red_WestPoint", "Base.SC_HahnPumper_Yellow_WestPoint" },
	Louisville = { "Base.SC_HahnPumper_Red_Louisville", "Base.SC_HahnPumper_Yellow_Louisville" },
	Brandenburg = { "Base.SC_HahnPumper_Red_Brandenburg", "Base.SC_HahnPumper_Yellow_Brandenburg" },
}

local function regionalEngine(town, color)
	local pool = enginesByTown[town]
	if pool then return vehicle(pool[color or (ZombRand(2) + 1)], 100) end
end

-- Skin 0 is the only unmarked livery.
local function unmarkedEngine()
	return { vehicleName = ZombRand(2) == 0 and "Base.SC_HahnPumper_Red" or "Base.SC_HahnPumper_Yellow", skinIndexes = 0 }
end

local function localEngine(v, name)
	if name == "Base.PickUpVanLightsFire" then return regionalEngine(vehicleTown(v)) or unmarkedEngine() end
	-- Traffic jams use the two generic Hahn entries. Leave unassigned areas unmarked.
	local color
	if name == "Base.SC_HahnPumper_Red" then color = 1
	elseif name == "Base.SC_HahnPumper_Yellow" then color = 2
	else return end
	return regionalEngine(vehicleTown(v), color) or { vehicleName = name, skinIndexes = 0 }
end

-- Zero-based order in SC_AMGeneralM35A2_Fire.txt.
local fireSkins = { Riverside = 0, Rosewood = 1, Brandenburg = 2, WestPoint = 3, Muldraugh = 4, Louisville = 5 }
local brushColors = { "Red", "White", "LimeYellow" }

local function localBrushTruck(v, name)
	local fire = name == "Base.PickUpTruckLightsFire"
	if not fire and name ~= "Base.SC_MazdaB2000" and name ~= "Base.PickUpTruck" then return end
	local town = vehicleTown(v)
	if not town then return fire and unmarkedEngine() or nil end
	if not fire then
		if town ~= "WestPoint" and town ~= "Muldraugh" then return end
		if ZombRand(100) >= 2 then return end
	end
	if ZombRand(10) == 0 then
		return { vehicleName = "Base.SC_AMGeneralM35A2_Fire", skinIndexes = fireSkins[town] }
	end
	-- Split the existing rare pickup roll after the M35 check.
	if not fire and ZombRand(3) == 0 then
		return regionalEngine(town)
	end
	-- Louisville has no brush truck livery.
	if town == "Louisville" then return regionalEngine(town) end
	local id = "Base.SC_DodgeM880_Fire_Muldraugh"
	if town ~= "Muldraugh" then
		local color = brushColors[1 + ZombRand(#brushColors)]
		id = "Base.SC_DodgePowerWagon_Fire_" .. color .. "_" .. town
	end
	return { vehicleName = id, skinIndexes = 0 }
end

SCKCO.Replace.DoReplace = function(v)
	if isMultiplayer() and not isServer() then return end
	if not v then return end
	local scriptName = v:getScriptName()
	local entry = localPatrol(v, scriptName) or localEngine(v, scriptName)
		or localBrushTruck(v, scriptName)
		or SCKCO.Replace.GetRandomVehicle(scriptName)
	if not entry or not ScriptManager.instance:getVehicle(entry.vehicleName) then return end
	if entry.vehicleName == scriptName then
		-- Keep generic traffic spawns unmarked outside the mapped towns.
		if entry.skinIndexes ~= nil then SCKCO.Replace.SetSkin(v, entry) end
		return
	end
	v:setScriptName(entry.vehicleName)
	v:scriptReloaded(true)
	SCKCO.FleetKeys.assignVehicle(v)
	SCKCO.Replace.SetSkin(v, entry)
end

Events.OnSpawnVehicleStart.Add(SCKCO.Replace.DoReplace)