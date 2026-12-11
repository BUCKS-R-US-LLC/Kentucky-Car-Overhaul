require "Vehicles/TimedActions/ISOpenVehicleDoor"
require "Vehicles/TimedActions/ISEnterVehicle"
require "Vehicles/ISUI/ISVehicleMenu"

local JAM_RULES = {
	Front = { DoorFrontLeft = 100, DoorFrontRight = 100 },
	Rear = { TrunkDoor = 100 },
	Left = { DoorFrontLeft = 100, DoorRearLeft = 100 },
	Right = { DoorFrontRight = 100, DoorRearRight = 100 },
	Roof = { DoorFrontLeft = 50, DoorFrontRight = 50, DoorRearLeft = 50, DoorRearRight = 50, TrunkDoor = 30 },
}

local function isSCWreck(vehicle)
    local scriptName = vehicle and vehicle:getScriptName()
    local base, side = scriptName and string.match(scriptName, "^(.+)Smashed(%a+)$")
    return base ~= nil and string.find(base, "SC", 1, true) ~= nil and JAM_RULES[side] ~= nil
end

local function isJammed(part, vehicle)
	if not part then return false end
	vehicle = vehicle or part:getVehicle()
    if not isSCWreck(vehicle) then return false end
    local scriptName = vehicle:getScriptName()
    local _, side = string.match(scriptName, "^(.+)Smashed(%a+)$")
	local rule = JAM_RULES[side][part:getId()]
	-- Deterministic impact-side jams must not depend on replicated part metadata.
	if rule and rule >= 100 then return true end
	if SCWrecks and SCWrecks.IsJammed then
		return SCWrecks.IsJammed(part, vehicle)
	end
	local data = part:getModData()
	local item = part:getInventoryItem()
	if data.SCJammedItem ~= nil then
		return item ~= nil and item:getID() == data.SCJammedItem
	end
	if data.SCJamChecked then return false end
	if rule == nil then return false end
	local shouldJam = rule >= 100 or ZombRand(100) < rule
	data.SCJamChecked = true
	if shouldJam and item and part:getDoor() then
		data.SCJammedItem = item:getID()
	end
	if vehicle then vehicle:transmitPartModData(part) end
	return data.SCJammedItem ~= nil and item ~= nil and item:getID() == data.SCJammedItem
end
local function showJammedNote(character)
	if character then
		character:setHaloNote(getText("IGUI_SCWreck_Jammed"), 255, 110, 110, 300)
	end
end

local originalOpenIsValid = ISOpenVehicleDoor.isValid
function ISOpenVehicleDoor:isValid()
	if isJammed(self.part, self.vehicle) then
		showJammedNote(self.character)
		return false
	end
	return originalOpenIsValid(self)
end

local originalEnterAux = ISVehicleMenu.onEnterAux
function ISVehicleMenu.onEnterAux(character, vehicle, seat)
	if isSCWreck(vehicle) then
		showJammedNote(character)
		return
	end
	local part = vehicle:getPassengerDoor(seat)
	if isJammed(part, vehicle) then
		showJammedNote(character)
		return
	end
	return originalEnterAux(character, vehicle, seat)
end

local originalEnterAux2 = ISVehicleMenu.onEnterAux2
function ISVehicleMenu.onEnterAux2(character, vehicle, seat)
	if isSCWreck(vehicle) then
		showJammedNote(character)
		return
	end
	local part = vehicle:getPassengerDoor2(seat)
	if isJammed(part, vehicle) then
		showJammedNote(character)
		return
	end
	return originalEnterAux2(character, vehicle, seat)
end

-- Wrecks may still be searched from outside, but never let a player climb into a seat.
local originalEnter = ISVehicleMenu.onEnter
if originalEnter then
    function ISVehicleMenu.onEnter(character, vehicle, seat, ...)
        if isSCWreck(vehicle) then
            showJammedNote(character)
            return
        end
        return originalEnter(character, vehicle, seat, ...)
    end
end

local originalEnter2 = ISVehicleMenu.onEnter2
if originalEnter2 then
    function ISVehicleMenu.onEnter2(character, vehicle, seat, ...)
        if isSCWreck(vehicle) then
            showJammedNote(character)
            return
        end
        return originalEnter2(character, vehicle, seat, ...)
    end
end

local originalEnterIsValid = ISEnterVehicle.isValid
function ISEnterVehicle:isValid()
	if not self.started then
        if isSCWreck(self.vehicle) then
            showJammedNote(self.character)
            return false
        end
		local primary = self.vehicle:getPassengerDoor(self.seat)
		local secondary = self.vehicle:getPassengerDoor2(self.seat)
		if primary and isJammed(primary, self.vehicle) and (not secondary or isJammed(secondary, self.vehicle)) then
			showJammedNote(self.character)
			return false
		end
	end
	return originalEnterIsValid(self)
end
