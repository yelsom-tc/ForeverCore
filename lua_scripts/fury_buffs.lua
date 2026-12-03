-- lua_scripts/fury_buffs.lua
local ADDON_EVENT_ON_MESSAGE = 30
local PREFIX = "MYCTRL"

local B = {
    BATTLE_SHOUT   = 6673,   -- spell and aura share this ID
    BERSERKER_RAGE = 18499,
    RALLYING_CRY   = 97462,
}
local ENRAGE_AURA = 184362
local LOW_HP_PCT  = 35

local active = {}

-- GetSpellCooldownDelay returns a 64-bit userdata on this core, and in Lua
-- (userdata == 0) is always false, so convert it to a number first.
local function CdMs(p, id)
    return tonumber(tostring(p:GetSpellCooldownDelay(id))) or 0
end
local function Ready(p, id) return p:HasSpell(id) and CdMs(p, id) <= 0 end

local function GroupMembers(p)
    local list = { p }
    local grp = p:GetGroup()
    if grp then
        for _, m in ipairs(grp:GetMembers()) do
            if m:GetGUIDLow() ~= p:GetGUIDLow() and m:IsAlive() and p:IsWithinDistInMap(m, 40) then
                table.insert(list, m)
            end
        end
    end
    return list
end

local function Tick(eventId, delay, calls, p)
    if not p:IsAlive() or p:IsCasting() or p:IsMounted() then return end
    local members = GroupMembers(p)

    -- Battle Shout: recast if anyone nearby is missing it
    for _, m in ipairs(members) do
        if not m:HasAura(B.BATTLE_SHOUT) and Ready(p, B.BATTLE_SHOUT) then
            p:CastSpell(p, B.BATTLE_SHOUT, false)
            break
        end
    end

    if not p:IsInCombat() then return end

    -- Berserker Rage when not Enraged
    if not p:HasAura(ENRAGE_AURA) and Ready(p, B.BERSERKER_RAGE) then
        p:CastSpell(p, B.BERSERKER_RAGE, false)
    end

    -- Rallying Cry when you or 2+ group members are low
    local low = 0
    for _, m in ipairs(members) do
        if m:GetHealthPct() < LOW_HP_PCT then low = low + 1 end
    end
    if (p:GetHealthPct() < LOW_HP_PCT or low >= 2) and Ready(p, B.RALLYING_CRY) then
        p:CastSpell(p, B.RALLYING_CRY, false)
    end
end

local function OnAddonMsg(event, sender, msgType, prefix, msg)
    if prefix ~= PREFIX or msg ~= "buffs" or not sender then return end
    local g = sender:GetGUIDLow()
    if active[g] then
        sender:RemoveEventById(active[g]); active[g] = nil
        sender:SendBroadcastMessage("Auto-buffs OFF")
    else
        active[g] = sender:RegisterEvent(Tick, 2000, 0)
        sender:SendBroadcastMessage("Auto-buffs ON")
    end
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, OnAddonMsg)
RegisterPlayerEvent(4, function(e, p) active[p:GetGUIDLow()] = nil end)

MYCTRL_MODULES = MYCTRL_MODULES or {}
MYCTRL_MODULES["buffs"] = {
    on = function(p)
        local g = p:GetGUIDLow()
        if not active[g] then active[g] = p:RegisterEvent(Tick, 2000, 0) end
    end,
    off = function(p)
        local g = p:GetGUIDLow()
        if active[g] then p:RemoveEventById(active[g]); active[g] = nil end
    end,
    isOn = function(p) return active[p:GetGUIDLow()] ~= nil end,
}
