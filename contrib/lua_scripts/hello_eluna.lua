-- Minimal Eluna smoke test: copy into <install>/bin/lua_scripts/
-- Logs on startup and greets players on login.
local PLAYER_EVENT_ON_LOGIN = 3
local WORLD_EVENT_ON_STARTUP = 14

RegisterServerEvent(WORLD_EVENT_ON_STARTUP, function()
    print("[Eluna] hello_eluna.lua loaded - " .. GetLuaEngine() .. " on " .. GetCoreName() .. " " .. GetCoreVersion())
end)

RegisterPlayerEvent(PLAYER_EVENT_ON_LOGIN, function(event, player)
    player:SendBroadcastMessage("Eluna is running on this server.")
end)
