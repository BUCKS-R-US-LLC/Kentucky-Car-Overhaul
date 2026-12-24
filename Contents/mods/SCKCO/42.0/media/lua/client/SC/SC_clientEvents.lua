local vehicleSoundController = require("SC/SC_vehicleSoundController.lua")
Events.OnPlayerUpdate.Add(vehicleSoundController.handleUpdate)

require "Vehicles/ISUI/ISVehicleDashboard"

-- Military ignition dashboard (moved from server/SC_vehiclePartVariation_createEvents.lua)
local SC_militaryIgnitionUI = {}
SC_militaryIgnitionUI.knob = getTexture("media/ui/militaryIgnitionUI.png")
SC_militaryIgnitionUI.panel = {}
SC_militaryIgnitionUI.panel.texture = getTexture("media/ui/militaryIgnitionUI_panel.png")
if SC_militaryIgnitionUI.panel.texture then
    SC_militaryIgnitionUI.panel.width = SC_militaryIgnitionUI.panel.texture:getWidth()
    SC_militaryIgnitionUI.panel.height = SC_militaryIgnitionUI.panel.texture:getHeight()
end

-- nil when the vehicle has no Engine part (trailers, towed wrecks)
local function militaryIgnition(vehicle)
    local part = vehicle:getPartById("Engine")
    local partTable = part and part:getTable("partVariation")
    return partTable and partTable.militaryIgnition
end


local ISVehicleDashboard_prerender = ISVehicleDashboard.prerender
function ISVehicleDashboard:prerender()
    if not self.vehicle or not ISUIHandler.allUIVisible then return end
    ISVehicleDashboard_prerender(self)

    if militaryIgnition(self.vehicle) then
        self.ignitionTex.texture = SC_militaryIgnitionUI.knob
        self.ignitionTex.mouseovertext = getText("Tooltip_MilitaryIgnition")
    end
end


local ISVehicleDashboard_render = ISVehicleDashboard.render
function ISVehicleDashboard:render()
    if not self.vehicle then return end

    local panel = SC_militaryIgnitionUI.panel
    if panel.texture and militaryIgnition(self.vehicle) then
        self:drawTexture(panel.texture,
                self.ignitionTex.x-8,
                self.ignitionTex.y-8,
                1, 1, 1, 1)
    end

    ISVehicleDashboard_render(self)
end

-- Seated character depth.
-- BaseVehicle:getPassengerPositionWorldPos() floors Z, and ModelSlotRenderData derives the character's
-- depth from that Z while the vehicle's depth uses its physics height. Occupants get sorted behind the body.
-- The real seat height is applied only while the world renders: IsoZombie rejects attacks at a Z delta >= 0.2.
local LEVEL_HEIGHT = 2.44949 -- physics units per floor level
local seatPos = Vector3f.new()
local seated, simZ, drawZ = {}, {}, {}
local seatedCount = 0

local function raiseToSeat(player)
    local vehicle = player and player:getVehicle()
    if not vehicle then return end

    local seat = vehicle:getSeat(player)
    if seat < 0 or not vehicle:showPassenger(seat) then return end

    vehicle:getPassengerLocalPos(seat, seatPos)
    vehicle:getWorldPos(seatPos, seatPos)

    -- getWorldPos() returns Z as levels + unscaled local height
    local vehicleZ = vehicle:getDebugZ()
    local seatZ = vehicleZ + (seatPos:z() - vehicleZ) / LEVEL_HEIGHT

    seatedCount = seatedCount + 1
    seated[seatedCount] = player
    simZ[seatedCount] = player:getZ()
    player:setZ(seatZ)
    drawZ[seatedCount] = player:getZ()
end

local function applySeatDepth()
    if seatedCount > 0 then return end

    if isClient() then
        local players = getOnlinePlayers()
        for i = 0, players:size() - 1 do
            raiseToSeat(players:get(i))
        end
        return
    end

    for i = 0, getNumActivePlayers() - 1 do
        raiseToSeat(getSpecificPlayer(i))
    end
end

local function restoreSeatDepth()
    for i = 1, seatedCount do
        local player = seated[i]
        -- a differing Z was set by something else after the raise, keep it
        if player:getZ() == drawZ[i] then player:setZ(simZ[i]) end
        seated[i] = nil
    end
    seatedCount = 0
end

-- fires before the world update when running, and in place of it when paused
local function onTickEvenPaused()
    if isGamePaused() then
        applySeatDepth()
    else
        restoreSeatDepth()
    end
end

Events.OnTick.Add(applySeatDepth)
Events.OnTickEvenPaused.Add(onTickEvenPaused)
Events.OnPreUIDraw.Add(restoreSeatDepth)
