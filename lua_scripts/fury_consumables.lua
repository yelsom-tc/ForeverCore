-- lua_scripts/fury_consumables.lua
local ADDON_EVENT_ON_MESSAGE = 30
local PREFIX = "MYCTRL"

-- Fill these in: .lookup item <name> gives the item ID,
-- .lookup spell <name> gives the buff (aura) ID.
-- List several per slot in order of preference.
local CONSUMABLES = {
    flask = {
        -- { item = ITEM_ID, aura = AURA_ID },
    },
    food = {
        -- { item = ITEM_ID, aura = AURA_ID },
    },
    weapon = {
        -- { item = ITEM_ID, aura = AURA_ID },
    },
}
local WELL_FED_GENERIC = nil -- optional: shared "Well Fed" aura ID, if your food uses one

local active = {}

local function HasAnyAura(p, list)
    for _, c in ipairs(list) do
        if p:HasAura(c.aura) then return true end
    end
    return WELL_FED_GENERIC and list == CONSUMABLES.food and p:HasAura(WELL_FED_GENERIC)
end

local function UseFrom(p, slot, list)
    if HasAnyAura(p, list) then return end
    for _, c in ipairs(list) do
        if p:HasItem(c.item, 1) then
            p:RemoveItem(c.item, 1)
            p:AddAura(c.aura, p)
            p:SendBroadcastMessage("Applied " .. slot .. " (item " .. c.item .. ")")
            return
        end
    end
end

local function Tick(eventId, delay, calls, p)
    if not p:IsAlive() or p:IsInCombat() or p:IsMounted() then return end
    for slot, list in pairs(CONSUMABLES) do
        if #list > 0 then UseFrom(p, slot, list) end
    end
end

local function OnAddonMsg(event, sender, msgType, prefix, msg)
    if prefix ~= PREFIX or msg ~= "cons" or not sender then return end
    local g = sender:GetGUIDLow()
    if active[g] then
        sender:RemoveEventById(active[g]); active[g] = nil
        sender:SendBroadcastMessage("Auto-consumables OFF")
    else
        active[g] = sender:RegisterEvent(Tick, 10000, 0)
        sender:SendBroadcastMessage("Auto-consumables ON")
        Tick(nil, nil, nil, sender)
    end
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, OnAddonMsg)
RegisterPlayerEvent(4, function(e, p) active[p:GetGUIDLow()] = nil end)

MYCTRL_MODULES = MYCTRL_MODULES or {}
MYCTRL_MODULES["cons"] = {
    on = function(p)
        local g = p:GetGUIDLow()
        if not active[g] then
            active[g] = p:RegisterEvent(Tick, 10000, 0)
            Tick(nil, nil, nil, p)
        end
    end,
    off = function(p)
        local g = p:GetGUIDLow()
        if active[g] then p:RemoveEventById(active[g]); active[g] = nil end
    end,
    isOn = function(p) return active[p:GetGUIDLow()] ~= nil end,
}
