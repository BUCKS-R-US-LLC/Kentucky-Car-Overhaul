local scripts = {"Base.PWLightTest", "Base.PWLightTestWhite", "Base.PWLightTestLimeYellow"}
local function spawn(player, sq, skinIndex, color)
    if player:getVehicle() or not sq:isOutside() or sq:getZ() ~= 0 then
        player:Say("Stand outside the truck and choose open ground.")
        return
    end
    local v = addVehicleDebug(scripts[color], IsoDirections.N, nil, sq)
    if not v then player:Say("Spawn failed. Try a clear parking lot.") return end
    v:repair()
    v:setSkinIndex(skinIndex)
    v:updateSkin()
    local key = v:createVehicleKey()
    if key then player:getInventory():AddItem(key) end
    v:setLightbarLightsMode(1)
    player:Say("Power Wagon ready. Check both amber lights.")
end
Events.OnFillWorldObjectContextMenu.Add(function(index, context, objects, test)
    if test or not getDebug() or isClient() or isServer() then return end
    local p = getSpecificPlayer(index)
    local sq = objects[1] and objects[1]:getSquare()
    if p and sq and sq:isOutside() and sq:getZ()==0 then
        local option = context:addOption("Spawn Power Wagon (lightbar test)", nil, nil)
        local fleet = ISContextMenu:getNew(context)
        context:addSubMenu(option, fleet)
        local towns = {"Riverside", "Rosewood", "Brandenburg (Meade County)", "West Point"}
        local colors = {"Red", "White", "Lime Yellow"}
        for town = 1, #towns do
            local entry = fleet:addOption(towns[town], nil, nil)
            local paints = ISContextMenu:getNew(fleet)
            fleet:addSubMenu(entry, paints)
            for color = 1, #colors do
                local index = town - 1
                paints:addOption(colors[color], p, spawn, sq, index, color)
            end
        end
    end
end)
Events.OnGameStart.Add(function()
    if ISCarMechanicsOverlay and ISCarMechanicsOverlay.CarList then
        for _, script in ipairs(scripts) do
            ISCarMechanicsOverlay.CarList[script] = {imgPrefix="powerwagon_",x=0,y=0}
        end
    end
end)
