require "Vehicles/TimedActions/ISEnterVehicle"
require "Vehicles/TimedActions/ISExitVehicle"
require "Vehicles/TimedActions/ISSwitchVehicleSeat"

-- driver = seat 0, front = seat 1, rear = every other seat. "Bench" resolves to BenchLeft/BenchRight by side.
-- Low: floor 8-17cm under the hip. High: 18-35cm. Sport: hip shifted forward/down out of the seatback.
local seatProfiles = {
	Vanilla = { driver = "Bob_Idle_Driver", front = "Shark_Idle_Passenger", rear = "Shark_Idle_Passenger" },
	High = { driver = "SCKCO_Sit_HighDriver", front = "SCKCO_Sit_HighPassenger", rear = "SCKCO_Sit_HighPassenger" },
	HighLowRear = { driver = "SCKCO_Sit_HighDriver", front = "SCKCO_Sit_HighPassenger", rear = "SCKCO_Sit_LowRear" },
	Low = { driver = "SCKCO_Sit_LowDriver", front = "SCKCO_Sit_LowPassenger", rear = "SCKCO_Sit_LowRear" },
	Sport = { driver = "SCKCO_Sit_SportDriver", front = "SCKCO_Sit_SportPassenger", rear = "SCKCO_Sit_LowRear" },
	TroopCarrier = { driver = "SCKCO_Sit_HighDriver", front = "SCKCO_Sit_HighPassenger", rear = "Bench" },
	Hearse = { driver = "SCKCO_Sit_LowDriver", front = "SCKCO_Sit_LowPassenger", rear = "Bob_SitGround_Idle" },
	Ranger = { driver = "SCKCO_Sit_LowDriver", front = "Bob_SitGround_Idle", rear = "Bob_SitGround_Idle" },
	Tractor = { driver = "SCKCO_Sit_Tractor", front = "SCKCO_Sit_HighPassenger", rear = "SCKCO_Sit_HighPassenger" },
}

-- Keyed by base script name; livery and wreck suffixes fall back to it. Unlisted SC_ vehicles use High.
local vehicleProfiles = {
	SC_BMW520i = "Low",
	SC_CadillacFleetwoodBrougham = "Low",
	SC_CadillacLimo = "Low",
	SC_ChevroletCamaro87 = "Low",
	SC_ChevroletCaprice85 = "Low",
	SC_ChevroletCavalier = "Low",
	SC_FordCountrySquire = "Low",
	SC_FordCrownVictoria85 = "Low",
	SC_FordCrownVictoria92 = "Low",
	SC_FordF700BoxTruck = "Low",
	SC_FordF700DumpTruck = "Low",
	SC_FordF700PanelTruck = "Low",
	SC_FordMustang90 = "Low",
	SC_FordTaurus = "Low",
	SC_JeepGrandWagoneer = "Low",
	SC_Mercedes280 = "Low",
	SC_ToyotaCamry = "Low",

	SC_CUCVZhenjaEdition = "HighLowRear",
	SC_ChevroletK5Blazer = "HighLowRear",
	SC_ChevroletM1009 = "HighLowRear",
	SC_ChevroletM1009MP = "HighLowRear",

	SC_HondaAccord = "Sport",
	SC_Porsche911 = "Sport",
	SC_VWRabbit = "Sport",

	SC_AMGeneralM1097TroopCarrier = "TroopCarrier",
	SC_AMGeneralM35A2 = "TroopCarrier",
	SC_ChevroletM1008TroopCarrier = "TroopCarrier",
	SC_DodgeM880TroopCarrier = "TroopCarrier",
	SC_FordF700Armored = "TroopCarrier",

	SC_CadillacFuneralCoach = "Hearse",
	SC_CadillacGageRanger = "Ranger",
	SC_CadillacGageRangerLights = "Ranger",
	SC_Oliver2050 = "Tractor",
}

local profileCache = {}

local function getSeatProfile(scriptName)
	local cached = profileCache[scriptName]
	if cached then return cached end

	local base = scriptName:gsub("^Base%.", ""):gsub("Smashed%a*$", "")
	local id = base:find("^SC_") and "High" or "Vanilla"
	while base ~= "" do
		if vehicleProfiles[base] then
			id = vehicleProfiles[base]
			break
		end
		base = base:match("^(.*)_[^_]*$") or ""
	end

	profileCache[scriptName] = seatProfiles[id]
	return seatProfiles[id]
end

-- Pure function of script + seat: every client derives the same pose, so nothing has to be networked.
local function getSeatAnim(vehicle, seat)
	local profile = getSeatProfile(vehicle:getScriptName())
	local anim = (seat == 0 and profile.driver) or (seat == 1 and profile.front) or profile.rear
	if anim ~= "Bench" then return anim end

	-- vehicle space: +x is the left side
	local position = vehicle:getPassengerPosition(seat, "inside")
	if not position then return profile.front end
	return position:getOffset():get(0) > 0 and "SCKCO_Sit_BenchLeft" or "SCKCO_Sit_BenchRight"
end


local CharVisuals = require "SC/SC_CharacterVisuals"

SCKCO = SCKCO or {}
SCKCO.FastEnter = SCKCO.FastEnter or {}
local FastCfg = SCKCO.FastEnter
FastCfg.instantEnter = true
FastCfg.instantExit = true
FastCfg.enterTransition = "Default"

local enter_start = ISEnterVehicle.start
function ISEnterVehicle:start()
    enter_start(self)
    self.character:SetVariable("SCUCK_Anim", "True")
	self.character:SetVariable("SCUCK_AnimTransition", FastCfg.enterTransition)
end

-- Vanilla update() spins on EnterAnimationFinished before forceComplete. The seat is already
-- taken by vehicle:enter() in start(), so completing early is safe once getCharacter confirms
-- it. Falls through to vanilla when start() hit its 2-tile early return and never entered.
local enter_update = ISEnterVehicle.update
function ISEnterVehicle:update()
	if FastCfg.instantEnter and self.vehicle:getCharacter(self.seat) == self.character then
		self.character:ClearVariable("EnterAnimationFinished")
		self.character:ClearVariable("bEnteringVehicle")
		self:forceComplete()
		return
	end
	enter_update(self)
end

-- Exit is symmetric but vehicle:exit() lives in perform(), not start(), so the character is
-- still seated for the whole action. isValid already asserts a vehicle and a stopped one.
local exit_update = ISExitVehicle.update
function ISExitVehicle:update()
	if FastCfg.instantExit and self.character:getVehicle() then
		self.character:ClearVariable("ExitAnimationFinished")
		self.character:ClearVariable("bExitingVehicle")
		self:forceComplete()
		return
	end
	exit_update(self)
end


local function syncSeatAnim(player)
	local vehicle = player:getVehicle()
	local seat = vehicle and vehicle:getSeat(player) or -1
	local anim = seat >= 0 and getSeatAnim(vehicle, seat) or ""
	if player:getVariableString("SCUCK_AnimSeated") ~= anim then
		player:SetVariable("SCUCK_AnimSeated", anim)
		player:SetVariable("SCUCK_Anim", anim ~= "" and "True" or "False")
	end
end

local function applySeatAnim(player)
	syncSeatAnim(player)
	CharVisuals.process(player)
end
Events.OnEnterVehicle.Add(applySeatAnim)
Events.OnSwitchVehicleSeat.Add(applySeatAnim)

-- The vehicle events only fire for the acting client, and not at all for a save loaded while seated.
local SYNC_TICKS = 10
local syncTick = 0
local function syncAllSeatAnims()
	syncTick = syncTick + 1
	if syncTick < SYNC_TICKS then return end
	syncTick = 0

	if isClient() then
		local players = getOnlinePlayers()
		for i = 0, players:size() - 1 do
			syncSeatAnim(players:get(i))
		end
		return
	end
	for i = 0, getNumActivePlayers() - 1 do
		local player = getSpecificPlayer(i)
		if player then syncSeatAnim(player) end
	end
end
Events.OnTick.Add(syncAllSeatAnims)


local function exitVehicle(player)
    player:SetVariable("SCUCK_AnimSeated", "")
    player:SetVariable("SCUCK_Anim", "False")
	player:SetVariable("SCUCK_AnimTransition", "Default")
	CharVisuals.process(player)
end
Events.OnExitVehicle.Add(exitVehicle)

-- Window roll-up visibility.
-- BaseVehicle:checkDamage() flags an open window's mask zone as uninstalled and the SCKCO glass shaders
-- discard it. Vanilla clears the open flag in complete(), so the pane is invisible for the whole roll-up.
-- Clearing it at start() is client-local: the server still owns the synced state.
local window_isValid = ISOpenCloseVehicleWindow.isValid
function ISOpenCloseVehicleWindow:isValid()
	if not self.scRollingUp then return window_isValid(self) end

	-- vanilla check minus the isOpen() ~= open comparison, which start() has already satisfied
	local installed = not self.part:getItemType() or self.part:getInventoryItem() ~= nil
	return installed and not self.window:isDestroyed()
end

local window_start = ISOpenCloseVehicleWindow.start
function ISOpenCloseVehicleWindow:start()
	window_start(self)
	if not self.open then
		self.scRollingUp = true
		self.window:setOpenDelta(1.0)
		self.window:setOpen(false)
	end
end

-- vanilla stop() picks the resting delta from isOpen(), so the flag goes back first
local window_stop = ISOpenCloseVehicleWindow.stop
function ISOpenCloseVehicleWindow:stop()
	if self.scRollingUp then
		self.scRollingUp = nil
		self.window:setOpen(true)
	end
	window_stop(self)
end
