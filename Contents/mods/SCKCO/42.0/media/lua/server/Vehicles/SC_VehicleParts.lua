SCKCO = SCKCO or {}
SCKCO.Create = SCKCO.Create or {}

-- No-op create/init for parts with no backing item. Vehicles.Create.Default calls
-- createPartInventoryItem, which appends mechanicType to itemType ("nil" -> "nil2")
-- and resolves to a nil item.
SCKCO.Create.Blank = function(vehicle, part) end

SCKCO.InstallComplete = SCKCO.InstallComplete or {}

-- setInventoryItem builds the spare's model with no animation applied, so for a frame it is
-- skinned with a stale palette and jumps. Snap it to the tailgate's current pose right away.
SCKCO.InstallComplete.SpareTire = function(vehicle, part)
	local door = part:getParent():getDoor()
	vehicle:playPartAnim(part, door:isOpen() and "Opened" or "Closed")
	vehicle:doDamageOverlay()
end
