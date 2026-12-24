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
FastCfg.instantEnter = false
FastCfg.instantExit = false
FastCfg.enterTransition = "Default"

-- Relayed to other clients by SetVariable. ClearVariable is local only, so remote state is ended by setting "".
addVariableToSyncList("bEnteringVehicle")
addVariableToSyncList("bExitingVehicle")
addVariableToSyncList("SCKCO_DoorClip")

-- One clip unit is 0.015 vehicle units; the player body is 98 clip units tall.
local CLIP_UNIT = 0.015

-- height: seat above ground the clip was authored for. release: clip fraction where the last foot leaves the ground.
-- cross: clip fraction where the body is through the doorway.
local doorClips = {
	DoorLow = { height = 22, seconds = 1.15, release = 0.50, cross = 0.54 },
	DoorCar = { height = 41, seconds = 1.15, release = 0.46, cross = 0.50 },
	DoorMid = { height = 59, seconds = 1.25, release = 0.40, cross = 0.44 },
	DoorTall = { height = 78, seconds = 1.40, release = 0.40, cross = 0.44 },
	DoorHigh = { height = 88, seconds = 1.55, release = 0.20, cross = 0.24 },
	RearLow = { height = 20, seconds = 1.45, release = 0.34, cross = 0.46 },
	RearHigh = { height = 50, seconds = 1.60, release = 0.34, cross = 0.46 },
	Square = { height = 26, seconds = 1.60, release = 0.36, cross = 0.46 },
	Hatch = { height = 32, seconds = 1.90, release = 0.28, cross = 0.56 },
	HatchRear = { height = 30, seconds = 2.20, release = 0.28, cross = 0.56 },
	Slide = { height = 62, seconds = 2.00, release = 0.13, cross = 0.36 },
	BedSide = { height = 95, seconds = 1.90, release = 0.14, cross = 0.18 },
	BedRear = { height = 90, seconds = 2.00, release = 0.13, cross = 0.17 },
}
local EXIT_SPEED = 1.25
local SETTLE = 0.3

-- Rear doors that are coach hinged or slide, so they are entered square on.
local squareRearDoors = { SC_CadillacFuneralCoach = true, SC_PlymouthVoyager = true }
-- Cabs with a running board to climb from.
local steppedCabs = {
	SC_AMGeneralM35A2 = true, SC_AMGeneralM49A2C = true, SC_ChevroletC70GrainTruck = true, SC_ChevroletC70Survivalist = true,
	SC_FordF700Armored = true, SC_FordF700BoxTruck = true, SC_FordF700DumpTruck = true, SC_FordF700PanelTruck = true,
}

-- Where the clip's ground end sits relative to the seat, fitted to the open door and body of each vehicle mesh.
-- One entry per seat row, in clip units: outboard, forward. Four values when the right seat differs from the left.
local doorways = {
	SC_AMGeneralM1025 = { { -6, 16 }, { -12, 12 } },
	SC_AMGeneralM1025MP = { { -6, 16 }, { -12, 12 } },
	SC_AMGeneralM1097TroopCarrier = { { -7, 12 } },
	SC_AMGeneralM151A2 = { { -6, 0 }, { 4, 8 } },
	SC_AMGeneralM151A2_Cleaners = { { -6, -4 }, { 4, 4 } },
	SC_AMGeneralM35A2 = { { -1, 8 } },
	SC_AMGeneralM35A2_Fire = { { 0, 0 } },
	SC_AMGeneralM49A2C = { { -1, 8 } },
	SC_AMGeneralM997Ambulance = { { -7, 12 } },
	SC_AMGeneralM998Hard = { { -7, 12 }, { -13, 8 } },
	SC_AMGeneralM998Soft = { { -7, 12 }, { -13, 8 } },
	SC_BMW520i = { { -4, 4 }, { -3, -8 } },
	SC_CUCVZhenjaEdition = { { 0, -16 }, { 1, -12 } },
	SC_CadillacFleetwoodBrougham = { { -4, 8 }, { -2, -4 } },
	SC_CadillacFuneralCoach = { { -5, 8 }, { 1, -8 } },
	SC_CadillacGageRanger = { { -4, -8 }, { -4, -6 }, { -4, 48 } },
	SC_CadillacGageRangerLights = { { -4, -6, -4, -4 }, { -4, -6 }, { -4, 40 } },
	SC_CadillacLimo = { { 2, 0 }, { -2, 8 } },
	SC_ChevroletC70GrainTruck = { { 18, -4 } },
	SC_ChevroletC70Survivalist = { { 18, -4 } },
	SC_ChevroletCamaro87 = { { 1, -12 }, { 8, -12, -10, -36 } },
	SC_ChevroletCaprice85 = { { 11, 8 }, { 8, 12 } },
	SC_ChevroletCavalier = { { -6, 0 }, { -6, -12 } },
	SC_ChevroletG30 = { { 5, 0 } },
	SC_ChevroletG30BoxVan = { { 3, 0 } },
	SC_ChevroletG30PassengerVan = { { 3, 0 }, { 7, -72 } },
	SC_ChevroletG30_ChurchBus = { { 20, 0 } },
	SC_ChevroletG30_ChurchVan = { { 3, 0 }, { 7, -72 } },
	SC_ChevroletG30_JeffersonPD = { { 3, 0 } },
	SC_ChevroletG30_SpecialForces = { { 20, 0 } },
	SC_ChevroletK10 = { { -1, 0 } },
	SC_ChevroletK5Blazer = { { -1, -4 } },
	SC_ChevroletM1008 = { { -1, 0 } },
	SC_ChevroletM1008TroopCarrier = { { -1, 0 } },
	SC_ChevroletM1009 = { { -1, -4 } },
	SC_ChevroletM1009MP = { { -1, -4 } },
	SC_ChevroletM1010Ambulance = { { -1, 0 } },
	SC_ChevroletM1028A3 = { { -1, 0 } },
	SC_ChevroletP30 = { { -3, -4 } },
	SC_ChevroletSuburban = { { 5, 0 }, { -4, 12 } },
	SC_DodgeM880 = { { 5, 0 } },
	SC_DodgeM880Ambulance = { { 5, 0 } },
	SC_DodgeM880TroopCarrier = { { 5, 0 } },
	SC_DodgePowerWagon = { { 5, 0 } },
	SC_FordBronco = { { 6, -4 }, { 7, 0 } },
	SC_FordCountrySquire = { { 6, 0 }, { 1, 0 } },
	SC_FordCrownVictoria85 = { { 6, 0 }, { 1, 0 } },
	SC_FordCrownVictoria92 = { { 0, 8 }, { 0, 4 } },
	SC_FordExplorer = { { 5, 12 }, { 0, 16 } },
	SC_FordF15092 = { { 5, 0 } },
	SC_FordF350Ambulance = { { 5, -12 } },
	SC_FordF700Armored = { { 6, 0 } },
	SC_FordF700BoxTruck = { { 16, 0 } },
	SC_FordF700DumpTruck = { { 16, 0 } },
	SC_FordF700PanelTruck = { { 16, 0 } },
	SC_FordMustang90 = { { -2, 4 }, { 7, -4 } },
	SC_FordTaurus = { { 1, 12 }, { -2, 0 } },
	SC_GMCJimmyS15 = { { 3, 0 } },
	SC_GeoTracker = { { -3, 8 }, { -15, -18, -2, 4 } },
	SC_GrummanLLV = { { 1, 16 } },
	SC_HondaAccord = { { -1, 8 }, { 1, -8 } },
	SC_JeepCJ7 = { { -11, 8 } },
	SC_JeepCherokee = { { -4, 4 }, { -6, 4 } },
	SC_JeepGrandWagoneer = { { 1, 16 }, { -1, 4 } },
	SC_MackDM800 = { { 0, 0 } },
	SC_MazdaB2000 = { { 1, 8 } },
	SC_Mercedes280 = { { 0, 12 }, { -4, 4 } },
	SC_NissanPathfinder = { { 1, 0 }, { 2, 0 } },
	SC_PlymouthVoyager = { { -5, 4 }, { 1, -60, 17, -8 }, { 2, -12, -11, 8 } },
	SC_Porsche911 = { { 0, 0 }, { 10, -8 } },
	SC_ToyotaCamry = { { -1, 4 }, { -13, 12 } },
	SC_VWRabbit = { { -3, 16 }, { -5, 0 } },
}

local function lookupByScript(map, scriptName)
	local base = scriptName:gsub("^Base%.", ""):gsub("Smashed%a*$", "")
	while base ~= "" do
		if map[base] ~= nil then return map[base] end
		base = base:match("^(.*)_[^_]*$") or ""
	end
end

-- Seat height above the road in clip units, including live suspension travel. getPassengerPositionWorldPos snaps z to
-- the floor, so this goes through getWorldPos, whose z is origin height in floors plus local height in vehicle units.
-- 2.44949 is one floor in vehicle units; 0.02 is the gap between the render origins of vehicles (0.70) and characters on foot (0.72).
local function getSeatHeight(vehicle, insidePos)
	local seat = insidePos:getOffset()
	local position = Vector3f.new(vehicle:getScript():getModel():getOffset()):add(seat:x(), seat:y(), seat:z())
	local originZ = vehicle:getWorldPos(Vector3f.new(), Vector3f.new()):z()
	local seatY = vehicle:getWorldPos(position, position):z() - originZ
	local floor = math.floor(vehicle:getZ() + 0.05)
	return ((originZ - floor) * 2.44949 + seatY + 0.02) / CLIP_UNIT
end

-- Clips carry the body from the ground to the "inside" position. +x is the left side, +z is forward.
local function getDoorClip(vehicle, seat)
	local insidePos = vehicle:getPassengerPosition(seat, "inside")
	local outsidePos = vehicle:getPassengerPosition(seat, "outside")
	if not insidePos or not outsidePos then return nil end

	local scriptName = vehicle:getScriptName()
	local profile = getSeatProfile(scriptName)
	local inside, outside = insidePos:getOffset(), outsidePos:getOffset()
	local dx = (outside:x() - inside:x()) / CLIP_UNIT
	local dz = (outside:z() - inside:z()) / CLIP_UNIT

	if seat >= 2 and profile.rear == "Bench" then
		local left = inside:x() > 0
		local outboard = left and dx or -dx
		local clip = (outboard < 15 or dz < -75) and "BedRear" or "BedSide"
		return clip .. (left and "Left" or "Right")
	end

	local side = dx > 0 and "Left" or "Right"
	if profile == seatProfiles.Ranger then return (seat < 2 and "Hatch" or "HatchRear") .. side end

	local height = getSeatHeight(vehicle, insidePos)
	if seat >= 2 then
		if math.abs(dx) > 80 then return "Slide" .. side end
		-- without a rear door part the back seat is reached through the front door
		if not vehicle:getPartById("DoorRear" .. side) then return (height < 35 and "RearLow" or "RearHigh") .. side end
		if lookupByScript(squareRearDoors, scriptName) then return (dz > 45 and "RearHigh" or "Square") .. side end
	end
	if height < 32 then return "DoorLow" .. side end
	if height < 50 then return "DoorCar" .. side end
	if height < 70 then return "DoorMid" .. side end
	return (lookupByScript(steppedCabs, scriptName) and "DoorHigh" or "DoorTall") .. side
end

local function getDoorwayShift(vehicle, seat)
	local rows = lookupByScript(doorways, vehicle:getScriptName())
	local row = rows and rows[math.floor(seat / 2) + 1]
	if not row then return 0, 0 end
	if seat % 2 == 1 and row[3] then return row[3], row[4] end
	return row[1], row[2]
end

-- Shifts the seated offset so planted feet meet the real ground at the real doorway, easing to the seat once they leave it.
-- Derived from the relayed variables, so it runs the same for local and remote players.
local groundFits = {}

local function easeOut(t)
	t = math.max(0, math.min(1, t))
	return 1 - t * t * (3 - 2 * t)
end

local function fitClipToGround(player)
	local vehicle = player:getVehicle()
	local exiting = player:GetVariable("bExitingVehicle") == "true"
	local moving = exiting or player:GetVariable("bEnteringVehicle") == "true"
	local fit = groundFits[player]

	if not vehicle or not moving then
		if not fit then return end
		groundFits[player] = nil
		if vehicle == fit.vehicle and vehicle:getCharacter(fit.seat) == player then
			vehicle:setPassenger(fit.seat, player, fit.inside)
		end
		return
	end

	if not fit or fit.exiting ~= exiting or fit.vehicle ~= vehicle then
		local clipName = player:GetVariable("SCKCO_DoorClip")
		local clip = doorClips[clipName:gsub("Left$", ""):gsub("Right$", "")]
		local seat = vehicle:getSeat(player)
		local insidePos = clip and seat >= 0 and vehicle:getPassengerPosition(seat, "inside")
		if not insidePos then return end
		local outboard, forward = getDoorwayShift(vehicle, seat)
		if clipName:find("Right$") then outboard = -outboard end
		fit = {
			vehicle = vehicle, seat = seat, exiting = exiting, clip = clip, start = getTimestampMs(),
			inside = Vector3f.new(insidePos:getOffset()),
			lift = math.max(-40, math.min(14, clip.height - getSeatHeight(vehicle, insidePos))) * CLIP_UNIT,
			shiftX = outboard * CLIP_UNIT, shiftZ = forward * CLIP_UNIT,
		}
		groundFits[player] = fit
	end
	if vehicle:getCharacter(fit.seat) ~= player then return end

	local progress = (getTimestampMs() - fit.start) / 1000 / fit.clip.seconds
	if exiting then progress = 1 - progress * EXIT_SPEED end
	local lift = fit.lift * easeOut((progress - fit.clip.release) / SETTLE)
	local shift = easeOut((progress - fit.clip.cross) / (0.94 - fit.clip.cross))
	vehicle:setPassenger(fit.seat, player, Vector3f.new(fit.inside):add(fit.shiftX * shift, lift, fit.shiftZ * shift))
end

-- The finished flag is set by the clip's End event. A clip that never reports back would leave the player locked.
local CLIP_TIMEOUT_MS = 6000

local function isClipFinished(action, flag)
	if action.character:GetVariable(flag) == "true" then return true end
	if getTimestampMs() - action.scClipStart < CLIP_TIMEOUT_MS then return false end
	print("ERROR: SCKCO: no " .. flag .. " from clip " .. tostring(action.character:GetVariable("SCKCO_DoorClip"))
		.. " on " .. action.vehicle:getScriptName())
	action.character:SetVariable(flag, "true")
	return true
end

local enter_start = ISEnterVehicle.start
function ISEnterVehicle:start()
	local character = self.character
	local clip = not FastCfg.instantEnter and getDoorClip(self.vehicle, self.seat) or ""
	character:ClearVariable("EnterAnimationFinished")
	character:SetVariable("SCKCO_DoorClip", clip)
	-- ahead of the enter packet, which seats this player on other clients
	character:SetVariable("bEnteringVehicle", "true")
	enter_start(self)
	character:SetVariable("SCUCK_Anim", "True")
	character:SetVariable("SCUCK_AnimTransition", FastCfg.enterTransition)

	if clip ~= "" and self.vehicle:getCharacter(self.seat) == character then
		self.vehicle:setCharacterPosition(character, self.seat, "inside")
		self.scClipStart = getTimestampMs()
		fitClipToGround(character)
	end
end

-- Vanilla requires the player within 2 tiles of "outside", but clips play at "inside".
local enter_isValid = ISEnterVehicle.isValid
function ISEnterVehicle:isValid()
	if self.scClipStart then return self.vehicle:getCharacter(self.seat) == self.character end
	return enter_isValid(self)
end

-- The seat is already taken by vehicle:enter() in start(), so completing early is safe once
-- getCharacter confirms it.
local enter_update = ISEnterVehicle.update
function ISEnterVehicle:update()
	if FastCfg.instantEnter and self.vehicle:getCharacter(self.seat) == self.character then
		self.character:SetVariable("bEnteringVehicle", "")
		self.character:ClearVariable("EnterAnimationFinished")
		self.character:ClearVariable("bEnteringVehicle")
		self:forceComplete()
		return
	end
	if self.scClipStart and isClipFinished(self, "EnterAnimationFinished") then
		self.character:SetVariable("bEnteringVehicle", "")
	end
	enter_update(self)
end

local enter_stop = ISEnterVehicle.stop
function ISEnterVehicle:stop()
	self.character:SetVariable("bEnteringVehicle", "")
	enter_stop(self)
end

local exit_start = ISExitVehicle.start
function ISExitVehicle:start()
	local character = self.character
	local vehicle = character:getVehicle()
	local clip = not FastCfg.instantExit and getDoorClip(vehicle, vehicle:getSeat(character)) or ""
	character:ClearVariable("ExitAnimationFinished")
	character:SetVariable("SCKCO_DoorClip", clip)
	exit_start(self)
	if clip ~= "" then self.scClipStart = getTimestampMs() end
end

-- vehicle:exit() lives in perform(), so the character is still seated for the whole action.
-- isValid already asserts a vehicle and a stopped one.
local exit_update = ISExitVehicle.update
function ISExitVehicle:update()
	if FastCfg.instantExit and self.character:getVehicle() then
		self.character:ClearVariable("ExitAnimationFinished")
		self.character:ClearVariable("bExitingVehicle")
		self:forceComplete()
		return
	end
	if self.scClipStart then isClipFinished(self, "ExitAnimationFinished") end
	exit_update(self)
end

local exit_stop = ISExitVehicle.stop
function ISExitVehicle:stop()
	self.character:SetVariable("bExitingVehicle", "")
	exit_stop(self)
end

-- Clips are drawn in vehicle space, so the player's own heading can be stale by the time they step out.
local exit_perform = ISExitVehicle.perform
function ISExitVehicle:perform()
	local forward = self.character:getVehicle():getForwardVector(Vector3f.new())
	exit_perform(self)
	self.character:setForwardDirection(forward:x(), forward:z())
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
	syncTick = (syncTick + 1) % SYNC_TICKS

	if isClient() then
		local players = getOnlinePlayers()
		for i = 0, players:size() - 1 do
			local player = players:get(i)
			fitClipToGround(player)
			if syncTick == 0 then syncSeatAnim(player) end
		end
		return
	end
	for i = 0, getNumActivePlayers() - 1 do
		local player = getSpecificPlayer(i)
		if player then
			fitClipToGround(player)
			if syncTick == 0 then syncSeatAnim(player) end
		end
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
