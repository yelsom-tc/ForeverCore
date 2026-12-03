-- lua_scripts/mycontrol.lua
-- Controller for the MyControl addon: handles "all" and "status", and routes
-- ".myc buffs" / ".myc cons" chat commands to the modules registered in
-- MYCTRL_MODULES by fury_rotation.lua, fury_buffs.lua and fury_consumables.lua.
local ADDON_EVENT_ON_MESSAGE = 30
local PLAYER_EVENT_ON_COMMAND = 42
local PREFIX = "MYCTRL"
local ORDER = { "fury", "buffs", "cons" }

MYCTRL_MODULES = MYCTRL_MODULES or {}

local function Status(p)
    local parts = {}
    for _, key in ipairs(ORDER) do
        local m = MYCTRL_MODULES[key]
        if m then
            local on = m.isOn(p)
            table.insert(parts, key .. "=" .. (on and "|cff00ff00ON|r" or "|cffff0000OFF|r"))
        end
    end
    -- The addon parses lines that start with "MyControl:" (no colour code in front)
    p:SendBroadcastMessage("MyControl: " .. table.concat(parts, " "))
end

local function All(p)
    local anyOn = false
    for _, key in ipairs(ORDER) do
        local m = MYCTRL_MODULES[key]
        if m and m.isOn(p) then anyOn = true end
    end
    for _, key in ipairs(ORDER) do
        local m = MYCTRL_MODULES[key]
        if m then
            if anyOn then m.off(p) else m.on(p) end
        end
    end
    p:SendBroadcastMessage("MyControl all " .. (anyOn and "OFF" or "ON"))
    Status(p)
end

local function Toggle(p, key)
    local m = MYCTRL_MODULES[key]
    if not m then
        p:SendBroadcastMessage("MyControl: no module '" .. key .. "' loaded")
        return
    end
    if m.isOn(p) then m.off(p) else m.on(p) end
    Status(p)
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, function(event, sender, msgType, prefix, msg)
    if prefix ~= PREFIX or not sender then return end
    if msg == "status" then Status(sender)
    elseif msg == "all" then All(sender)
    end
    -- fury/buffs/cons are handled by their own scripts on this event
end)

-- .myc <cmd> typed in chat only reaches fury_rotation.lua's handler, which
-- covers fury/aoe/opener/debug. Handle the rest here.
RegisterPlayerEvent(PLAYER_EVENT_ON_COMMAND, function(event, player, command)
    if not command then return end
    local cmd, rest = command:match("^(%S+)%s*(.-)%s*$")
    if not cmd or cmd:lower() ~= "myc" then return end
    rest = (rest or ""):lower()
    if rest == "status" then Status(player)
    elseif rest == "all" then All(player)
    elseif rest == "buffs" or rest == "cons" then Toggle(player, rest)
    end
    return false
end)
