-- lua_scripts/fury_rotation.lua
-- Fury ST opener + ST/AoE priority in and out of Recklessness (WoW 12.1.5 IDs from SimC dump)
local ADDON_EVENT_ON_MESSAGE = 30
local PREFIX = "MYCTRL"

local S = {
    CHARGE         = 100,
    RECKLESSNESS   = 1719,
    RAMPAGE        = 184367,
    EXECUTE        = 5308,     -- Fury Execute; 280735 on some cores
    EXECUTE_ALT    = 280735,
    BLADESTORM     = 227847,   -- Fury talent; 446035 is the other Bladestorm spell
    BLADESTORM_ALT = 446035,
    RAGING_BLOW    = 85288,
    CRUSHING_BLOW  = 335097,   -- replaces Raging Blow during Recklessness (Reckless Abandon)
    BLOODTHIRST    = 23881,
    BLOODBATH      = 335096,   -- replaces Bloodthirst during Recklessness
    ODYNS_FURY     = 385059,
    WHIRLWIND      = 190411,
}
local ENRAGE_AURA     = 184362
local WW_BUFF         = 85739   -- Improved Whirlwind / Meat Cleaver
local SUDDEN_DEATH    = { 280776, 52437 }
local HACK_AND_SLASH  = 383873
local BLADESTORM_AURA = { 227847, 446035, 50622 }
local RAGE, RAGE_SCALE = 1, 10
local RAMPAGE_COST, RAMPAGE_COST_RECK = 80, 40  -- Reck reduces Rampage cost; adjust if it never/always fires
local ENRAGE_EXPIRE_MS = 1500
local AOE_RANGE, AOE_COUNT = 8, 3
local CHARGE_MIN, CHARGE_MAX, MELEE = 8, 25, 8
local DUMMY_MELEE = 12

local active, mode, opener, inCombat = {}, {}, {}, {}
local dummyMelee, lastStatus = {}, {}
local debugOn, lastWaitMsg, waitTicks = {}, {}, {}
local announceOn = {}  -- nil means ON (default); /myc quiet turns it off
local lastEnemy, cdIsMs, tickEnemy, noEnemy = {}, {}, {}, {}
local reckFails, reckSeen, restoreFailed = {}, {}, {}
local lastCastMs, gcdTicks, lastFailMs = {}, {}, {}
local GCD_SPELL, GCD_HOLD_MS, FAIL_THROTTLE_MS = 61304, 1000, 1500

local function ArmOpener(g)
    opener[g] = 1
    reckFails[g] = nil
    reckSeen[g] = nil
end

-- Forget the enemy we were tracking (rotation toggled off/on, logout, target gone)
local function ClearEnemyState(g)
    lastEnemy[g] = nil
    tickEnemy[g] = nil
    noEnemy[g] = nil
    dummyMelee[g] = nil
    inCombat[g] = nil
    restoreFailed[g] = nil
    lastCastMs[g] = nil
    gcdTicks[g] = nil
    lastFailMs[g] = nil
end

-- Retail Eluna GetSpellCooldownDelay can return a cooldown object, not a number.
-- "or 0" does not help, and string.format("%.2f", userdata) is the error at line 398.
local function AsNumber(v, depth)
    depth = depth or 0
    if depth > 4 then return nil end
    local tv = type(v)
    if tv == "number" then return v end
    if tv == "string" then return tonumber(v) end
    if tv == "boolean" then return v and 1 or 0 end
    if v == nil then return nil end
    if tv == "table" then
        for _, k in ipairs({ "remaining", "delay", "duration", "value", 1, 2 }) do
            local n = AsNumber(v[k], depth + 1)
            if n then return n end
        end
        return nil
    end
    if tv == "userdata" then
        for _, m in ipairs({
            "GetRemaining", "GetRemainingTime", "GetDelay", "GetDuration",
            "GetTimeRemaining", "GetValue", "GetStartTime", "GetEndTime"
        }) do
            local ok, r = pcall(function()
                local f = v[m]
                if type(f) == "function" then return f(v) end
            end)
            local n = ok and AsNumber(r, depth + 1)
            if n then return n end
        end
        local ok, r = pcall(function() return v + 0 end)
        if ok and type(r) == "number" then return r end
        ok, r = pcall(function() return v * 1 end)
        if ok and type(r) == "number" then return r end
        ok, r = pcall(function() return tonumber(tostring(v)) end)
        if ok and type(r) == "number" then return r end
        ok, r = pcall(function()
            local f = v.GetObjectType
            if type(f) == "function" then return f(v) end
        end)
        if ok and r ~= nil then
            print("[MyControl] cooldown object type=" .. tostring(r) .. " tostring=" .. tostring(v))
        end
    end
    return nil
end

local lastCdDump = {}

local function DumpVal(v)
    local tv = type(v)
    local extra = tv .. ":" .. tostring(v)
    if tv == "userdata" then
        local ok, mt = pcall(getmetatable, v)
        if ok and mt then
            extra = extra .. " mt=" .. tostring(mt)
            if type(mt) == "table" then
                local keys = {}
                for k, val in pairs(mt) do
                    table.insert(keys, tostring(k) .. "=" .. type(val))
                end
                extra = extra .. " {" .. table.concat(keys, ",") .. "}"
            end
        end
    elseif tv == "table" then
        local keys = {}
        for k, val in pairs(v) do
            table.insert(keys, tostring(k) .. "=" .. type(val) .. ":" .. tostring(val))
            if #keys >= 8 then break end
        end
        extra = extra .. " {" .. table.concat(keys, ",") .. "}"
    end
    return extra
end

local function FmtNum(v, spec)
    local n = AsNumber(v)
    if n == nil then return tostring(v) end
    local ok, r = pcall(string.format, spec or "%.1f", n)
    if ok then return r end
    return tostring(v)
end

local function Cd(p, id)
    local a, b, c
    local ok, err = pcall(function()
        a, b, c = p:GetSpellCooldownDelay(id)
    end)
    if not ok then
        print("[MyControl] GetSpellCooldownDelay error: " .. tostring(err))
        return 0
    end
    local n = AsNumber(a) or AsNumber(b) or AsNumber(c)
    if n == nil then
        local g = (p.GetGUIDLow and p:GetGUIDLow()) or 0
        local key = tostring(g) .. ":" .. tostring(id)
        if not lastCdDump[key] then
            lastCdDump[key] = true
            local msg = "CD(" .. tostring(id) .. ") " .. DumpVal(a) .. " | " .. DumpVal(b) .. " | " .. DumpVal(c)
            print("[MyControl] " .. msg)
            pcall(function() p:SendBroadcastMessage("|cffffaa00MyControl|r " .. msg) end)
        end
        -- Unknown shape: treat as ready so we still attempt the cast
        return 0
    end
    -- ForeverCore-midnight Eluna always returns milliseconds (int64 userdata).
    return n / 1000
end

-- Server time in ms. GetCurrTime() is Eluna's GameTime::GetGameTimeMS.
local function NowMs()
    local ok, t = pcall(GetCurrTime)
    if ok and t ~= nil then
        local n = AsNumber(t)
        if n then return n end
    end
    return os.clock() * 1000
end

local function MarkGcd(p)
    local g = p:GetGUIDLow()
    lastCastMs[g] = NowMs()
    gcdTicks[g] = 5  -- ~1.0s at a 200ms tick, in case the clock is unusable
end

-- Remaining GCD. 61304 is never more than a couple of seconds, so values > 3 are ms.
local function GcdLeft(p)
    local n
    pcall(function()
        local a = p:GetSpellCooldownDelay(GCD_SPELL)
        n = AsNumber(a)
        if n == nil then
            local ok, r = pcall(function() return a + 0 end)
            if ok and type(r) == "number" then n = r end
        end
    end)
    if type(n) ~= "number" or n <= 0 then return 0 end
    return n / 1000
end

-- True if we must not start another spell. reason is for Dbg / fail lines.
local function OnGcd(p)
    local ok, v = pcall(function() return p:IsCasting() end)
    if ok and v then return true, "casting" end
    for i = 0, 3 do
        local ok2, sp = pcall(function()
            return p.GetCurrentSpell and p:GetCurrentSpell(i)
        end)
        if ok2 and sp then return true, "casting" end
    end
    local left = GcdLeft(p)
    if left > 0.05 then return true, "gcd" end
    local g = p:GetGUIDLow()
    if lastCastMs[g] then
        local dt = NowMs() - lastCastMs[g]
        if dt >= 0 and dt < GCD_HOLD_MS then return true, "gcd-hold" end
    end
    if (gcdTicks[g] or 0) > 0 then return true, "gcd-hold" end
    return false
end

local function Known(p, id) return p:HasSpell(id) end
local function ReadyKnown(p, id)
    -- HasSpell is unreliable for spec spells on some TC builds; CD==0 is enough to try
    return id and Cd(p, id) <= 0.15
end
-- Choice talents: the server casts anything we ask for, so require the spell is learned.
local function ReadyTalent(p, id)
    return id and Known(p, id) and Cd(p, id) <= 0.15
end
local function Rage(p) return (AsNumber(p:GetPower(RAGE)) or 0) / RAGE_SCALE end
local function MaxRage(p) return (AsNumber(p:GetMaxPower(RAGE)) or 0) / RAGE_SCALE end
local function InReck(p) return p:HasAura(S.RECKLESSNESS) end

local function AuraLeft(p, id)
    local a = p:GetAura(id)
    if not a then return 0 end
    return a:GetDuration() or 0
end

local function HasAnyAura(p, ids)
    for _, id in ipairs(ids) do
        if p:HasAura(id) then return true end
    end
    return false
end

local function BladestormId(p)
    if Known(p, S.BLADESTORM) then return S.BLADESTORM end
    if Known(p, S.BLADESTORM_ALT) then return S.BLADESTORM_ALT end
end

local function ExecuteId(p)
    if Known(p, S.EXECUTE) then return S.EXECUTE end
    if Known(p, S.EXECUTE_ALT) then return S.EXECUTE_ALT end
    return S.EXECUTE
end

local function CanExecute(p, t)
    local id = ExecuteId(p)
    if Cd(p, id) > 0.15 then return nil end
    if HasAnyAura(p, SUDDEN_DEATH) then return id end
    if t:GetHealthPct() < 20 then return id end
end

local function RampageCost(p)
    return InReck(p) and RAMPAGE_COST_RECK or RAMPAGE_COST
end

local function CanRampage(p)
    return Cd(p, S.RAMPAGE) <= 0.15 and Rage(p) >= RampageCost(p)
end

-- "more than 100 Rage" when the bar can go that high; otherwise approaching the cap
local function RageHigh(p)
    local r, m = Rage(p), MaxRage(p)
    if m > 100 then return r > 100 end
    return r >= math.max(0, m - 10)
end

local function EnrageExpiring(p)
    if not p:HasAura(ENRAGE_AURA) then return true end
    return AuraLeft(p, ENRAGE_AURA) <= ENRAGE_EXPIRE_MS
end

local function HasHnS(p) return p:HasAura(HACK_AND_SLASH) end

local SPELL_NAME = {
    [100] = "Charge", [1719] = "Recklessness", [184367] = "Rampage",
    [5308] = "Execute", [280735] = "Execute",
    [227847] = "Bladestorm", [446035] = "Bladestorm",
    [85288] = "Raging Blow", [335097] = "Crushing Blow",
    [23881] = "Bloodthirst", [335096] = "Bloodbath",
    [385059] = "Odyn's Fury", [190411] = "Whirlwind",
}

local function SpellName(id)
    return SPELL_NAME[id] or ("spell " .. tostring(id))
end

-- Try several Eluna APIs; one of these should show even if system chat is hidden.
local CHAT_SYS = 0  -- CHAT_MSG_SYSTEM
local function ChatMsg(p, text)
    if not p then return end
    local line = tostring(text)
    local ok, err
    ok, err = pcall(function() p:SendBroadcastMessage(line) end)
end

local function Dbg(p, text, waitKey)
    local g = p:GetGUIDLow()
    if not debugOn[g] then return end
    if waitKey then
        waitTicks[g] = (waitTicks[g] or 0) + 1
        if lastWaitMsg[g] == waitKey and waitTicks[g] < 5 then return end -- ~1s at 200ms tick
        lastWaitMsg[g] = waitKey
        waitTicks[g] = 0
        text = text .. " (waiting)"
    else
        lastWaitMsg[g] = nil
        waitTicks[g] = 0
    end
    local r = FmtNum(Rage(p), "%.0f") .. "/" .. FmtNum(MaxRage(p), "%.0f")
    local flags = {}
    if InReck(p) then table.insert(flags, "Reck") end
    if p:HasAura(ENRAGE_AURA) then table.insert(flags, "Enrage") end
    if HasAnyAura(p, SUDDEN_DEATH) then table.insert(flags, "SD") end
    if HasHnS(p) then table.insert(flags, "HnS") end
    if p:HasAura(WW_BUFF) then table.insert(flags, "WW") end
    ChatMsg(p, string.format("|cff88ccffFury:|r %s  |cffaaaaaarange %s [%s]|r",
        text, r, table.concat(flags, ",")))
end

local function AnnounceOn(p)
    local g = p:GetGUIDLow()
    return announceOn[g] ~= false
end

local function SaySpell(p, text)
    if not AnnounceOn(p) then return end
    ChatMsg(p, "|cff00ff88MyControl|r " .. text)
end

local OPENER = {
    { id = "reck" },
    { id = "rampage" },
    { id = "bladestorm" },
    { id = "rampage" },
    { id = "execute" },
    { id = "rampage" },
    { id = "crushing" },
    { id = "rampage" },
    { id = "rampage" },
    { id = "crushing" },
}

local function OpenerLabel(step)
    if not step or step > #OPENER then return "priority" end
    return string.format("opener %d/%d %s", step, #OPENER, OPENER[step].id)
end


local function EnemyCount(p)
    local n = 0
    for _, u in ipairs(p:GetUnfriendlyUnitsInRange(AOE_RANGE) or {}) do
        if u:IsAlive() and u:IsInCombat() then n = n + 1 end
    end
    return n
end

local function UseAoE(p)
    local m = mode[p:GetGUIDLow()] or "auto"
    return (m == "aoe") or (m == "auto" and EnemyCount(p) >= AOE_COUNT)
end

-- Reckless Abandon replaces RB/BT during Recklessness. HasSpell/Cd can lie, so
-- during Reck we pick the override whenever either form looks ready. TryCast
-- then attempts the override first and falls back to the base spell if needed.
local function CrushingBlow(p)
    if InReck(p) then
        if Cd(p, S.CRUSHING_BLOW) <= 0.15 or Cd(p, S.RAGING_BLOW) <= 0.15 then
            return S.CRUSHING_BLOW
        end
        return nil
    end
    if ReadyKnown(p, S.RAGING_BLOW) then return S.RAGING_BLOW end
end

local function Bloodbath(p)
    if InReck(p) then
        if Cd(p, S.BLOODBATH) <= 0.15 or Cd(p, S.BLOODTHIRST) <= 0.15 then
            return S.BLOODBATH
        end
        return nil
    end
    if ReadyKnown(p, S.BLOODTHIRST) then return S.BLOODTHIRST end
end

local function RagingBlow(p)
    if InReck(p) then return CrushingBlow(p) end
    if ReadyKnown(p, S.RAGING_BLOW) then return S.RAGING_BLOW end
end

local function Bloodthirst(p)
    if InReck(p) then return Bloodbath(p) end
    if ReadyKnown(p, S.BLOODTHIRST) then return S.BLOODTHIRST end
end

-- Single target, during Recklessness
local function STReck(p, t)
    if (RageHigh(p) or not p:HasAura(ENRAGE_AURA)) and CanRampage(p) then return S.RAMPAGE end
    local bs = BladestormId(p)
    if bs and Cd(p, bs) <= 0.15 then
        if CanRampage(p) then return S.RAMPAGE end -- dump Rampage immediately before Bladestorm
        return bs
    end
    local ex = CanExecute(p, t)
    if ex and HasAnyAura(p, SUDDEN_DEATH) then return ex end
    if not HasHnS(p) and CanRampage(p) then return S.RAMPAGE end
    local cb = CrushingBlow(p)
    if cb then return cb end
    if ReadyTalent(p, S.ODYNS_FURY) then return S.ODYNS_FURY end
    if ex then return ex end
    local bb = Bloodbath(p)
    if bb then return bb end
end

-- Single target, outside cooldowns
local function STOut(p, t)
    if not InReck(p) and ReadyKnown(p, S.RECKLESSNESS) then return S.RECKLESSNESS end
    if (RageHigh(p) or EnrageExpiring(p)) and CanRampage(p) then return S.RAMPAGE end
    if ReadyTalent(p, S.ODYNS_FURY) then return S.ODYNS_FURY end
    local ex = CanExecute(p, t)
    if ex then return ex end
    local rb = RagingBlow(p)
    if rb then return rb end
    if CanRampage(p) then return S.RAMPAGE end
    local bt = Bloodthirst(p)
    if bt then return bt end
    if ReadyKnown(p, S.WHIRLWIND) then return S.WHIRLWIND end
end

-- AoE, during Recklessness
local function AoEReck(p, t)
    if not p:HasAura(WW_BUFF) and ReadyKnown(p, S.WHIRLWIND) then return S.WHIRLWIND end
    if CanRampage(p) then return S.RAMPAGE end
    local bs = BladestormId(p)
    if bs and Cd(p, bs) <= 0.15 then return bs end
    local ex = CanExecute(p, t)
    if ex and HasAnyAura(p, SUDDEN_DEATH) then return ex end
    if ReadyTalent(p, S.ODYNS_FURY) then return S.ODYNS_FURY end
    local cb = CrushingBlow(p)
    if cb then return cb end
    local bb = Bloodbath(p)
    if bb then return bb end
    if ex then return ex end
end

-- AoE, outside cooldowns
local function AoEOut(p, t)
    if not p:HasAura(WW_BUFF) and ReadyKnown(p, S.WHIRLWIND) then return S.WHIRLWIND end
    if CanRampage(p) then return S.RAMPAGE end
    local ex = CanExecute(p, t)
    if ex and HasAnyAura(p, SUDDEN_DEATH) then return ex end
    if ReadyTalent(p, S.ODYNS_FURY) then return S.ODYNS_FURY end
    if ex then return ex end
    local rb = RagingBlow(p)
    if rb then return rb end
    local bt = Bloodthirst(p)
    if bt then return bt end
    if ReadyKnown(p, S.WHIRLWIND) then return S.WHIRLWIND end
end

-- ST opener. Each step waits until that spell can actually be used, then moves on.
local function OpenerSpell(p, t, step)
    local k = OPENER[step].id
    if k == "reck" then
        local g = p:GetGUIDLow()
        if InReck(p) then return false end -- already applied this pull, move on
        local cd = Cd(p, S.RECKLESSNESS)
        if cd <= 0.15 then
            -- HasSpell is unreliable for spec spells: try the cast; only give up
            -- after repeated failures with HasSpell also false.
            if (reckFails[g] or 0) >= 10 and not Known(p, S.RECKLESSNESS) then return false end
            reckSeen[g] = true
            return S.RECKLESSNESS, p
        end
        -- On cooldown. Already on a long CD when the opener starts means we used it
        -- before this pull: skip instead of waiting out the whole CD.
        if not reckSeen[g] and cd > 10 then
            reckSeen[g] = true
            return false
        end
        reckSeen[g] = true
        return nil -- short wait for CD (even if HasSpell is false)
    elseif k == "rampage" then
        if CanRampage(p) then return S.RAMPAGE, t end
        return nil
    elseif k == "bladestorm" then
        local bs = BladestormId(p)
        if not bs then return false end
        if Cd(p, bs) <= 0.15 then return bs, t end
        return nil
    elseif k == "execute" then
        local ex = CanExecute(p, t)
        if ex then return ex, t end
        return nil
    elseif k == "crushing" then
        local cb = CrushingBlow(p)
        if cb then return cb, t end
        return nil
    end
end

local function CastOk(p, spell, r0)
    if p:IsCasting() then return true end
    if spell == S.RAMPAGE then return (AsNumber(p:GetPower(RAGE)) or 0) < (AsNumber(r0) or 0) end
    if spell == S.RECKLESSNESS then return p:HasAura(S.RECKLESSNESS) end
    -- Charge (and everything else): did it actually go on cooldown?
    return Cd(p, spell) > 0.15
end


-- Spell:Cast(skipCheck) only works on an existing Spell object. Official Eluna
-- has no Player:GetSpell / CreateSpell; we try them if this core added them,
-- then fall back to Unit:CastSpell / CastCustomSpell.
-- Face the target first. "not facing" is a very common silent CheckCast fail.
local function Face(p, tgt)
    if not tgt or tgt == p then return end
    pcall(function()
        if p.SetFacingToObject then p:SetFacingToObject(tgt)
        elseif p.SetFacing and tgt.GetAngle then p:SetFacing(p:GetAngle(tgt))
        end
    end)
end

local function MakeSpell(p, spell, tgt)
    local sp, how
    local tries = {
        function()
            if p.CreateSpell then return p:CreateSpell(spell), "p:CreateSpell" end
        end,
        function()
            if CreateSpell then return CreateSpell(p, spell), "CreateSpell" end
        end,
        function()
            if p.GetSpell then return p:GetSpell(spell), "p:GetSpell" end
        end,
    }
    for _, fn in ipairs(tries) do
        local ok, a, b = pcall(fn)
        if ok and a and type(a) == "userdata" and a.Cast then
            sp, how = a, b
            break
        elseif ok and a and type(a) == "userdata" and b and type(b) == "userdata" and b.Cast then
            sp, how = b, a  -- some APIs return caster, spell
            how = tostring(how)
            break
        end
    end
    if not sp then return nil, "no Spell object" end
    pcall(function()
        if sp.SetTarget then sp:SetTarget(tgt) end
    end)
    pcall(function()
        if sp.UpdatePointers then sp:UpdatePointers() end
    end)
    return sp, how
end

local function IsDummy(u)
    if not u then return false end
    local n = (u.GetName and u:GetName() or ""):lower()
    if n:find("dummy") or n:find("target dummy") then return true end
    local ok, ct = pcall(function() return u.GetCreatureType and u:GetCreatureType() end)
    -- Mechanical dummies sometimes aren't "dummy" in the name
    if ok and ct and tostring(ct):lower():find("mechan") then
        if n:find("target") or n:find("train") or n:find("practice") then return true end
    end
    return false
end

local function SafeName(u)
    if not u then return "none" end
    local ok, n = pcall(function() return u:GetName() end)
    if ok and n then return tostring(n) end
    return "?"
end

local function UnitKey(u)
    if not u then return nil end
    local ok, k = pcall(function()
        local low = u:GetGUIDLow()
        local entry = u.GetEntry and u:GetEntry() or 0
        return tostring(entry) .. ":" .. tostring(low)
    end)
    if ok then return k end
    return nil
end

local function SameUnit(a, b)
    if not a or not b then return false end
    if rawequal(a, b) then return true end
    local ka, kb = UnitKey(a), UnitKey(b)
    return ka ~= nil and ka == kb
end

local function IsValidEnemy(p, u)
    if not u then return false end
    local ok, alive = pcall(function() return u:IsAlive() end)
    if not ok or not alive then return false end
    if SameUnit(p, u) then return false end
    local okg, ug = pcall(function() return u:GetGUIDLow() end)
    if okg and ug == p:GetGUIDLow() then
        -- same low guid as the player and not clearly a creature: treat as self
        local okp, pl = pcall(function() return u.ToPlayer and u:ToPlayer() end)
        if okp and pl then return false end
    end
    local okd, dummy = pcall(IsDummy, u)
    if okd and dummy then return true end
    -- Eluna has no IsHostileTo/IsFriendlyTo; GetUnfriendlyUnitsInRange uses the
    -- core's hostility check, so membership means "attackable enemy".
    local key = UnitKey(u)
    if key then
        local okl, list = pcall(function() return p:GetUnfriendlyUnitsInRange(40) end)
        if okl and type(list) == "table" then
            for _, e in ipairs(list) do
                if UnitKey(e) == key then return true end
            end
        end
    end
    local oku, uc = pcall(function() return u:IsInCombat() end)
    local okc, pc = pcall(function() return p:IsInCombat() end)
    if oku and okc and uc and pc then return true end
    return false
end

local function SaveEnemy(g, u)
    local le = lastEnemy[g]
    local key = UnitKey(u)
    if le and key and le.key == key then
        le.unit = u
        le.seen = os.time()
        return
    end
    local guid, entry
    pcall(function() guid = u:GetGUID() end)
    pcall(function() entry = u:GetEntry() end)
    local okd, dummy = pcall(IsDummy, u)
    lastEnemy[g] = {
        key   = key,
        seen  = os.time(),
        unit  = u,
        guid  = guid,
        low   = UnitKey(u) and u:GetGUIDLow() or nil,
        entry = entry,
        name  = SafeName(u),
        dummy = okd and dummy or false,
    }
end

local LAST_ENEMY_RANGE = 40
local DUMMY_SEARCH_RANGE = 30

local function EnemyUsable(p, u, range)
    if not u then return false end
    local ok, alive = pcall(function() return u:IsAlive() end)
    if not ok or not alive then return false end
    if SameUnit(p, u) then return false end
    local okm, same = pcall(function() return u:GetMapId() == p:GetMapId() end)
    if okm and not same then return false end
    local okw, inw = pcall(function() return u.IsInWorld == nil or u:IsInWorld() end)
    if okw and not inw then return false end
    local okr, near = pcall(function() return p:IsWithinDistInMap(u, range) end)
    if okr and not near then return false end
    return true
end

-- Find the creature we were fighting without relying on GetSelection().
local function ResolveLast(p, le, lostSelection)
    if not le then return nil end
    -- 1) stored userdata: always try (pcall); it may be stale after the event ends
    if le.unit then
        local ok, good = pcall(function()
            return EnemyUsable(p, le.unit, LAST_ENEMY_RANGE) and le.unit or nil
        end)
        if ok and good then return good end
    end
    -- 2) by GUID through the map
    if le.guid then
        local okm, u = pcall(function() return p:GetMap():GetWorldObject(le.guid) end)
        if okm and u then
            local oku, good = pcall(function()
                return EnemyUsable(p, u, LAST_ENEMY_RANGE) and u or nil
            end)
            if oku and good then return good end
        end
    end
    -- 3) GetNearestCreature / GetCreaturesInRange by entry. Prefer the same spawn guid.
    -- Never pass entry 0 ("any creature") -- that can snap onto a nearby rat (4075).
    if le.entry and le.entry ~= 0 then
        local okn, near = pcall(function()
            return p:GetNearestCreature(LAST_ENEMY_RANGE, le.entry)
        end)
        if okn and near then
            local okl, low = pcall(function() return near:GetGUIDLow() end)
            local oku, good = pcall(function()
                return EnemyUsable(p, near, LAST_ENEMY_RANGE) and near or nil
            end)
            if oku and good and ((okl and le.low and low == le.low) or not le.low) then
                return good
            end
            -- guid mismatch: keep as a candidate after we scan the full list
            if not (oku and good) then near = nil end
        else
            near = nil
        end
        local ok, list = pcall(function() return p:GetCreaturesInRange(LAST_ENEMY_RANGE, le.entry) end)
        if ok and type(list) == "table" then
            local best, bestD
            for _, u in ipairs(list) do
                local okl, low = pcall(function() return u:GetGUIDLow() end)
                local oku, good = pcall(function()
                    return EnemyUsable(p, u, LAST_ENEMY_RANGE) and u or nil
                end)
                if oku and good then
                    if okl and le.low and low == le.low then return good end
                    local okd, d = pcall(function() return p:GetDistance(u) end)
                    d = okd and AsNumber(d) or 999
                    if not bestD or d < bestD then best, bestD = good, d end
                end
            end
            if best and (le.low == nil or le.dummy or lostSelection) then return best end
        end
        if near then
            local oku, good = pcall(function()
                return EnemyUsable(p, near, LAST_ENEMY_RANGE) and near or nil
            end)
            if oku and good then return good end
        end
    end
    -- 4) last resort for dummies: nearest unit whose name contains "dummy"
    if le.dummy then
        local best, bestD
        local ok, list = pcall(function() return p:GetUnfriendlyUnitsInRange(DUMMY_SEARCH_RANGE) end)
        local lists = { (ok and type(list) == "table") and list or {} }
        local ok2, list2 = pcall(function() return p:GetCreaturesInRange(DUMMY_SEARCH_RANGE) end)
        if ok2 and type(list2) == "table" then table.insert(lists, list2) end
        for _, l in ipairs(lists) do
            for _, u in ipairs(l) do
                local okd, dm = pcall(IsDummy, u)
                if okd and dm then
                    local oku, good = pcall(function()
                        return EnemyUsable(p, u, DUMMY_SEARCH_RANGE) and u or nil
                    end)
                    if oku and good then
                        local okx, d = pcall(function() return p:GetDistance(u) end)
                        d = okx and AsNumber(d) or 999
                        if not bestD or d < bestD then best, bestD = good, d end
                    end
                end
            end
        end
        if best then return best end
        if le.entry and le.entry ~= 0 then
            local okn, u = pcall(function()
                return p:GetNearestCreature(DUMMY_SEARCH_RANGE, le.entry)
            end)
            if okn and u then
                local oku, good = pcall(function()
                    return EnemyUsable(p, u, DUMMY_SEARCH_RANGE) and u or nil
                end)
                if oku and good then return good end
            end
        end
    end
    return nil
end

-- Returns enemy, usingLast. Never treats the player (or a friendly) as the target.
local function CurrentEnemy(p, g, sel)
    if IsValidEnemy(p, sel) then
        SaveEnemy(g, sel)
        return sel, false
    end
    local v
    pcall(function() v = p:GetVictim() end)
    if IsValidEnemy(p, v) then
        SaveEnemy(g, v)
        return v, false
    end
    local le = lastEnemy[g]
    -- Only lean on the remembered enemy while engaged, or briefly after we last had a
    -- real selection (so walking away and deselecting does not keep us charging a dummy)
    local engaged = inCombat[g] or dummyMelee[g]
    if not engaged then
        local okc, pc = pcall(function() return p:IsInCombat() end)
        engaged = okc and pc
    end
    if le and (engaged or (le.seen and os.time() - le.seen <= 10)) then
        local u = ResolveLast(p, le, true)
        if u and IsValidEnemy(p, u) then
            le.unit = u
            return u, true
        end
    end
    return nil, false
end

-- Eluna has no public SetSelection/SetTarget; try every spelling this core might expose.
local function RestoreTarget(p, want, g)
    if not want or not IsValidEnemy(p, want) then return false end
    g = g or p:GetGUIDLow()
    local sel
    pcall(function() sel = p:GetSelection() end)
    if sel and SameUnit(sel, want) then
        restoreFailed[g] = nil
        return true
    end
    local tries = {
        function() if p.SetTarget then p:SetTarget(want) end end,
        function() if p.SetSelection then p:SetSelection(want) end end,
        function() if p.SetSelectedUnit then p:SetSelectedUnit(want) end end,
        function() if p.Attack then p:Attack(want, true) elseif p.AttackStart then p:AttackStart(want) end end,
        function() if p.AttackStart then p:AttackStart(want) end end,
    }
    for _, fn in ipairs(tries) do pcall(fn) end
    local sel2
    pcall(function() sel2 = p:GetSelection() end)
    if sel2 and SameUnit(sel2, want) then
        restoreFailed[g] = nil
        return true
    end
    if not restoreFailed[g] then
        restoreFailed[g] = true
        local msg = "selection not restored: want=" .. SafeName(want) .. " now=" .. SafeName(sel2)
        print("[MyControl] " .. msg)
        pcall(function() Dbg(p, msg) end)
    end
    return false
end

local function DoCast(p, target, spell, skipCheck)
    if not spell then return false, "none" end
    local tgt = target or p
    local g = p:GetGUIDLow()
    -- Remember what we were fighting: casting on ourselves (Recklessness) can drop the selection.
    local sel0
    pcall(function() sel0 = p:GetSelection() end)
    local want
    if target and not SameUnit(p, target) and IsValidEnemy(p, target) then
        want = target
    elseif tickEnemy[g] and IsValidEnemy(p, tickEnemy[g]) then
        want = tickEnemy[g]
    elseif IsValidEnemy(p, sel0) then
        want = sel0
    else
        want = ResolveLast(p, lastEnemy[g], true)
    end
    Face(p, tgt)
    local used = "none"
    local ok, err = pcall(function()
        local sp, how = MakeSpell(p, spell, tgt)
        if sp then
            sp:Cast(skipCheck and true or false)
            used = "Spell:Cast via " .. tostring(how) .. (skipCheck and " skipCheck" or "")
            return
        end
        -- skipCheck has no equivalent on CastSpell; triggered=true skips cost/GCD/some checks
        if skipCheck and p.CastCustomSpell then
            p:CastCustomSpell(tgt, spell, true)
            used = "CastCustomSpell triggered"
            return
        end
        p:CastSpell(tgt, spell, skipCheck and true or false)
        used = skipCheck and "CastSpell triggered" or "CastSpell"
    end)
    -- Put the enemy (not ourselves) back as the selection after every cast.
    if want then pcall(RestoreTarget, p, want, g) end
    if not ok then
        print("[MyControl] DoCast error " .. tostring(spell) .. ": " .. tostring(err))
        pcall(function() ChatMsg(p, "|cffff5555MyControl cast error:|r " .. tostring(err)) end)
        return false, used
    end
    return true, used
end

local function DescribeCast(p, t, spell)
    local parts = {}
    table.insert(parts, "id=" .. tostring(spell))
    table.insert(parts, "known=" .. tostring(Known(p, spell)))
    table.insert(parts, "cd=" .. FmtNum(Cd(p, spell), "%.2f"))
    do
        local ok, a = pcall(function() return p:GetSpellCooldownDelay(spell) end)
        if ok and a ~= nil then
            local ok2, n = pcall(function() return a + 0 end)
            table.insert(parts, "cd+0=" .. (ok2 and tostring(n) or "fail"))
            local ok3, ts = pcall(function() return tostring(a) end)
            table.insert(parts, "cdstr=" .. (ok3 and ts or "?"))
        end
    end
    do
        local ok, a, b, c = pcall(function() return p:GetSpellCooldownDelay(spell) end)
        if ok then
            table.insert(parts, "cdraw=" .. DumpVal(a))
        else
            table.insert(parts, "cderr=" .. tostring(a))
        end
    end
    local ok, info = pcall(function()
        if GetSpellInfo then return GetSpellInfo(spell) end
    end)
    if ok and info then table.insert(parts, "info=" .. tostring(info)) end
    if t then
        table.insert(parts, "dist=" .. (function()
            local o, d = pcall(function() return p:GetDistance(t) end)
            if not o then return "err:" .. tostring(d) end
            local n = AsNumber(d)
            if n then return string.format("%.1f", n) end
            return DumpVal(d)
        end)())
        table.insert(parts, "alive=" .. tostring(t:IsAlive()))
    end
    return table.concat(parts, " ")
end

local function InMelee(p, t)
    if not t then return false end
    local r = IsDummy(t) and DUMMY_MELEE or MELEE
    return p:IsWithinDistInMap(t, r)
end

local function FailReason(p, t, spell, how, cdBefore)
    local gcd, why = OnGcd(p)
    local dist = "?"
    local melee = "n/a"
    if t then
        local ok, d = pcall(function() return p:GetDistance(t) end)
        if ok and AsNumber(d) then dist = string.format("%.1f", AsNumber(d)) end
        local okm, m = pcall(function() return InMelee(p, t) end)
        if okm then melee = tostring(m) end
    end
    local sel
    pcall(function() sel = p:GetSelection() end)
    return string.format("gcd=%s cd=%s->%s dist=%s melee=%s selName=%s inReck=%s how=%s",
        gcd and (why or "yes") or "no",
        FmtNum(cdBefore, "%.2f"), FmtNum(Cd(p, spell), "%.2f"),
        dist, melee, SafeName(sel), tostring(InReck(p)), tostring(how))
end

local function AnnounceFail(p, t, spell, how, cdBefore)
    if not AnnounceOn(p) then return end
    local g = p:GetGUIDLow()
    local now = NowMs()
    lastFailMs[g] = lastFailMs[g] or {}
    local prev = lastFailMs[g][spell]
    if prev and now - prev >= 0 and now - prev < FAIL_THROTTLE_MS then return end
    lastFailMs[g][spell] = now
    SaySpell(p, SpellName(spell) .. " (did not start) " .. FailReason(p, t, spell, how, cdBefore))
end

-- One normal CastSpell. Never uses triggered=true (that is only for .myc test).
local function TryCastOnce(p, target, spell)
    if not spell then return false end
    if spell == S.RECKLESSNESS and InReck(p) then return false end -- never recast while active
    if OnGcd(p) then
        Dbg(p, "GCD, holding " .. SpellName(spell), "gcd")
        return false
    end
    local r0 = p:GetPower(RAGE)
    local tgt = target or p
    local cdBefore = Cd(p, spell)
    local _, how = DoCast(p, tgt, spell, false)
    local ok = CastOk(p, spell, r0)
    local tag = ""
    if how and how ~= "Spell:Cast" then tag = " [" .. tostring(how) .. "]" end
    if ok then
        MarkGcd(p)
        SaySpell(p, SpellName(spell) .. tag)
        return true
    end
    -- If the GCD (ours or the server's) is why it did not start, stay quiet.
    if OnGcd(p) then
        Dbg(p, SpellName(spell) .. " did not start (GCD)", "gcd")
        return false
    end
    AnnounceFail(p, tgt, spell, how, cdBefore)
    return false
end

-- During Recklessness, prefer the Reckless Abandon override even if Cd/HasSpell look wrong.
-- If the override does not start (cd still ~0, GCD not the cause), try the base spell.
local function TryReplacePair(p, target, prefer, fallback)
    if TryCastOnce(p, target, prefer) then return true end
    -- Override did not start. If GCD is why, wait; otherwise try the base spell.
    if OnGcd(p) then return false end
    return TryCastOnce(p, target, fallback)
end

local function TryCast(p, target, spell)
    if not spell then return false end
    if InReck(p) and (spell == S.RAGING_BLOW or spell == S.CRUSHING_BLOW) then
        return TryReplacePair(p, target, S.CRUSHING_BLOW, S.RAGING_BLOW)
    end
    if InReck(p) and (spell == S.BLOODTHIRST or spell == S.BLOODBATH) then
        return TryReplacePair(p, target, S.BLOODBATH, S.BLOODTHIRST)
    end
    return TryCastOnce(p, target, spell)
end

local function PlayerIsAttacking(p, t)
    if not t then return false end
    local ok, v
    ok, v = pcall(function() return p.IsInCombat and p:IsInCombat() end)
    if ok and v then return true end
    -- Dummies often never put the player in combat. Treat swinging / being on them as fighting.
    ok, v = pcall(function() return p.GetVictim and p:GetVictim() end)
    if ok and v and v.GetGUIDLow and t.GetGUIDLow and v:GetGUIDLow() == t:GetGUIDLow() then return true end
    ok, v = pcall(function() return p.IsAttacking and p:IsAttacking() end)
    if ok and v then return true end
    if IsDummy(t) and InMelee(p, t) then
        -- last swing / any of our DoT-less check: if selection is dummy in melee, allow rotation
        -- only when we recently registered a combat-like state OR player has started auto via victim
        return dummyMelee[p:GetGUIDLow()] == true
    end
    return false
end

local statusEvery = 10 -- ~2s at 200ms

local function TickInner(eventId, delay, calls, p)

    local g = p:GetGUIDLow()
    local sel
    pcall(function() sel = p:GetSelection() end)
    -- Selection is only a hint: self-casts / Eluna can leave it nil or on the player.
    local t, usingLast = CurrentEnemy(p, g, sel)
    tickEnemy[g] = t
    if (gcdTicks[g] or 0) > 0 then gcdTicks[g] = gcdTicks[g] - 1 end

    -- Heartbeat status line, only with ".myc debug"
    lastStatus[g] = (lastStatus[g] or 0) + 1
    if debugOn[g] and lastStatus[g] >= statusEvery then
        lastStatus[g] = 0
        local tname = t and SafeName(t) or "none"
        local dist = "?"
        if t then
            local ok, d = pcall(function() return p:GetDistance(t) end)
            if ok and AsNumber(d) then
                dist = string.format("%.1f", AsNumber(d))
            elseif ok and d then
                dist = DumpVal(d)
            else
                dist = p:IsWithinDistInMap(t, MELEE) and "melee" or "not melee"
            end
        end
        ChatMsg(p, string.format(
            "|cff00ff88MyControl|r tick target=%s selName=%s usingLastEnemy=%s dummy=%s combat=%s inCombatFlag=%s attacking=%s melee=%s dist=%s rage=%s/%s opener=%s reckKnown=%s btCD=%s chargeCD=%s",
            tname,
            SafeName(sel),
            tostring(usingLast),
            tostring(t and IsDummy(t)),
            tostring(p:IsInCombat()),
            tostring(inCombat[g]),
            (function()
                local ok, v = pcall(function() return p.IsAttacking and p:IsAttacking() end)
                return ok and tostring(v) or "n/a"
            end)(),
            t and tostring(InMelee(p, t)) or "n/a",
            tostring(dist),
            FmtNum(Rage(p), "%.0f"), FmtNum(MaxRage(p), "%.0f"),
            tostring(opener[g]),
            tostring(Known(p, S.RECKLESSNESS)),
            FmtNum(Cd(p, S.BLOODTHIRST), "%.1f"),
            FmtNum(Cd(p, S.CHARGE), "%.1f")
        ))
    end

    if not t then
        Dbg(p, "no valid enemy", "notarget")
        -- Give it a few ticks before deciding the fight is over; a nil selection alone is not that.
        noEnemy[g] = (noEnemy[g] or 0) + 1
        if noEnemy[g] == 1 then
            local last = lastEnemy[g]
            ChatMsg(p, "|cff00ff88MyControl|r no enemy sel=" .. SafeName(sel)
                .. " last=" .. (last and (last.name or "?") or "none"))
        end
        if noEnemy[g] >= 3 then
            dummyMelee[g] = nil
            lastEnemy[g] = nil
            inCombat[g] = false
            ArmOpener(g)
        end
        return
    end
    noEnemy[g] = 0

    -- If you have a dummy in melee, allow the rotation once you are close
    -- (dummies frequently never set IsInCombat). Do not clear this just because the
    -- selection became nil/self: t is already the resolved enemy.
    if IsDummy(t) and InMelee(p, t) then
        dummyMelee[g] = true
    elseif not IsDummy(t) then
        dummyMelee[g] = nil
    end

    -- Put the enemy back as the selection if something knocked it off
    if not (sel and SameUnit(sel, t)) then
        pcall(RestoreTarget, p, t, g)
    end

    if p:IsCasting() then
        Dbg(p, "already casting", "casting")
        return
    end
    if HasAnyAura(p, BLADESTORM_AURA) then
        Dbg(p, "Bladestorm active, holding", "bs")
        return
    end
    if OnGcd(p) then
        Dbg(p, "GCD, holding", "gcd")
        return
    end

    -- Start auto-attack so rage actually generates on a dummy
    if dummyMelee[g] or p:IsInCombat() then
        pcall(function()
            if p.Attack then p:Attack(t, true)
            elseif p.AttackStart then p:AttackStart(t)
            end
        end)
    end

    local combat = p:IsInCombat() or PlayerIsAttacking(p, t) or dummyMelee[g]
    -- Same dummy still alive and nearby: the pull is not over just because combat flags dropped
    if not combat and inCombat[g] and IsDummy(t) then combat = true end
    if not combat then
        ArmOpener(g)
        inCombat[g] = false
        if not InMelee(p, t) and p:IsWithinDistInMap(t, CHARGE_MAX)
            and not p:IsWithinDistInMap(t, CHARGE_MIN) and ReadyKnown(p, S.CHARGE) then
            Dbg(p, "Charge (out of combat)")
            TryCast(p, t, S.CHARGE)
        else
            Dbg(p, "out of combat, opener armed", "ooc")
        end
        return
    end
    if not inCombat[g] then
        inCombat[g] = true
        ArmOpener(g)
        Dbg(p, "entered combat, opener 1/" .. #OPENER)
        if not InMelee(p, t) and ReadyKnown(p, S.CHARGE)
            and p:IsWithinDistInMap(t, CHARGE_MAX) then
            Dbg(p, "Charge (pull)")
            local okc = TryCast(p, t, S.CHARGE)
            -- Only keep going this tick if Charge really started and we are now in melee
            if not (okc and InMelee(p, t)) then return end
        end
    end

    if not InMelee(p, t) then
        if ReadyKnown(p, S.CHARGE) and p:IsWithinDistInMap(t, CHARGE_MAX)
            and not p:IsWithinDistInMap(t, CHARGE_MIN) then
            Dbg(p, "Charge (gap close)")
            local okc = TryCast(p, t, S.CHARGE)
            if not (okc and InMelee(p, t)) then return end
        else
            Dbg(p, "out of melee, not charging", "range")
            return
        end
    end

    local aoe = UseAoE(p)
    local step = opener[g]
    if not aoe and step and step <= #OPENER then
        local spell, tgt = OpenerSpell(p, t, step)
        if spell == false then
            Dbg(p, OpenerLabel(step) .. " skipped (not known)")
            opener[g] = step + 1
            return
        end
        if spell and TryCast(p, tgt, spell) then
            Dbg(p, OpenerLabel(step) .. " cast " .. SpellName(spell) .. " -> step " .. (step + 1))
            opener[g] = step + 1
            return
        end
        if spell == S.RECKLESSNESS and not Known(p, S.RECKLESSNESS) then
            reckFails[g] = (reckFails[g] or 0) + 1
        end

        local k = OPENER[step].id
        -- Don't freeze the rotation waiting on Rampage rage or Execute proc.
        -- Skip Execute if it isn't usable now; keep Rampage as the current step
        -- but still use the normal priority (Bloodthirst / Raging Blow / etc.).
        if k == "execute" and not spell then
            Dbg(p, OpenerLabel(step) .. " skipped (no Sudden Death, target not <20%)")
            opener[g] = step + 1
            -- fall through to try the next opener step this tick
            step = opener[g]
            if step <= #OPENER then
                spell, tgt = OpenerSpell(p, t, step)
                if spell == false then
                    opener[g] = step + 1
                elseif spell and TryCast(p, tgt, spell) then
                    opener[g] = step + 1
                    Dbg(p, OpenerLabel(step) .. " cast")
                    return
                end
            end
        elseif k == "rampage" and not spell then
            Dbg(p, OpenerLabel(step) .. " waiting for rage " .. FmtNum(Rage(p), "%.0f")
                .. "/" .. FmtNum(RampageCost(p), "%.0f") .. ", using priority meanwhile", "opener" .. step)
            -- fall through to priority below; stay on this opener step
        elseif spell then
            Dbg(p, OpenerLabel(step) .. " " .. SpellName(spell) .. " failed to start", "opener" .. step)
            -- fall through; GCD or facing may have blocked it
        else
            local why = "not usable yet"
            if k == "reck" then
                why = why .. " (CD " .. FmtNum(Cd(p, S.RECKLESSNESS), "%.1f") .. "s)"
            elseif k == "bladestorm" then
                why = why .. " (CD " .. FmtNum(Cd(p, BladestormId(p) or S.BLADESTORM), "%.1f") .. "s)"
            elseif k == "crushing" then
                why = why .. " (Raging Blow / Crushing Blow not ready)"
            end
            Dbg(p, OpenerLabel(step) .. " " .. why, "opener" .. step)
            -- Reck/BS/Crushing: still don't sit idle if something else is ready
        end
    else
        if step and step <= #OPENER then
            Dbg(p, "AoE on, skipping remaining opener")
        end
        opener[g] = #OPENER + 1
    end

    local list = aoe and (InReck(p) and "AoE/Reck" or "AoE") or (InReck(p) and "ST/Reck" or "ST")
    local spell
    if aoe then
        spell = InReck(p) and AoEReck(p, t) or AoEOut(p, t)
    else
        spell = InReck(p) and STReck(p, t) or STOut(p, t)
    end
    if spell == S.RECKLESSNESS and InReck(p) then spell = nil end -- never recast while active
    local tgt = (spell == S.RECKLESSNESS) and p or t
    if spell then
        -- TryCast handles GCD, Reckless Abandon replaces, and throttled fail lines.
        -- No triggered retry here: if it does not start, wait for the next tick.
        local ok = TryCast(p, tgt, spell)
        Dbg(p, list .. " " .. SpellName(spell) .. (ok and " cast" or " attempted, did not start"))
    else
        Dbg(p, list .. " nothing to cast", "idle")
    end
end

local function Tick(eventId, delay, calls, p)
    local ok, err = pcall(TickInner, eventId, delay, calls, p)
    pcall(function() tickEnemy[p:GetGUIDLow()] = nil end) -- userdata must not outlive the event
    if not ok then
        print("[MyControl] Tick error: " .. tostring(err))
        pcall(function()
            ChatMsg(p, "|cffff5555MyControl Tick error:|r " .. tostring(err))
        end)
    end
end

local function OnAddonMsg(event, sender, msgType, prefix, msg)
    if prefix ~= PREFIX then return end
    if not sender then
        print("[MyControl] addon msg with no sender: " .. tostring(msg))
        return
    end
    local g = sender:GetGUIDLow()
    if debugOn[g] then
        ChatMsg(sender, "|cff00ff88MyControl|r got: " .. tostring(msg))
    end

    if msg == "fury" then
        if active[g] then
            sender:RemoveEventById(active[g]); active[g] = nil
            ClearEnemyState(g)
            ChatMsg(sender, "Fury rotation OFF")
        else
            ClearEnemyState(g)
            ArmOpener(g)
            active[g] = sender:RegisterEvent(Tick, 200, 0)
            ChatMsg(sender, "Fury rotation ON (" .. (mode[g] or "auto") .. ")")
        end
    elseif msg == "aoe" then
        local nextMode = { auto = "aoe", aoe = "st", st = "auto" }
        mode[g] = nextMode[mode[g] or "auto"]
        ChatMsg(sender, "Fury mode: " .. mode[g])
    elseif msg == "opener" then
        ArmOpener(g)
        ChatMsg(sender, "Fury opener armed")
    elseif msg == "debug" then
        debugOn[g] = not debugOn[g]
        lastWaitMsg[g] = nil
        waitTicks[g] = 0
        ChatMsg(sender, "Fury debug " .. (debugOn[g] and "ON" or "OFF"))
    elseif msg == "spells" then
        announceOn[g] = true
        ChatMsg(sender, "Spell chat ON")
    elseif msg == "quiet" then
        announceOn[g] = false
        ChatMsg(sender, "Spell chat OFF")
    end
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, OnAddonMsg)
RegisterPlayerEvent(4, function(e, p)
    local g = p:GetGUIDLow()
    active[g] = nil; mode[g] = nil; opener[g] = nil; inCombat[g] = nil
    ClearEnemyState(g); reckFails[g] = nil; reckSeen[g] = nil
    debugOn[g] = nil; lastWaitMsg[g] = nil; waitTicks[g] = nil
end)

MYCTRL_MODULES = MYCTRL_MODULES or {}
MYCTRL_MODULES["fury"] = {
    on = function(p)
        local g = p:GetGUIDLow()
        if not active[g] then
            ClearEnemyState(g)
            ArmOpener(g)
            active[g] = p:RegisterEvent(Tick, 200, 0)
        end
    end,
    off = function(p)
        local g = p:GetGUIDLow()
        if active[g] then p:RemoveEventById(active[g]); active[g] = nil end
        ClearEnemyState(g)
    end,
    isOn = function(p) return active[p:GetGUIDLow()] ~= nil end,
}

print("[MyControl] fury_rotation.lua loaded")
RegisterPlayerEvent(3, function(event, player)
    ChatMsg(player, "|cff00ff88MyControl|r fury_rotation loaded. Type .mycping or /myc fury")
end)
-- Works even if addon messages never arrive. In-game: .myc fury  /  .mycping
RegisterPlayerEvent(42, function(event, player, command)
    if not command then return end
    local cmd = command:match("^(%S+)") or ""
    cmd = cmd:lower()
    if cmd == "mycping" then
        ChatMsg(player, "|cff00ff88MyControl|r server script is running. Rage=" .. FmtNum(Rage(player), "%.0f"))
        print("[MyControl] mycping from " .. player:GetName())
        return false
    end
    if cmd == "myc" then
        local rest = command:match("^%S+%s*(.*)$") or ""
        rest = rest:match("^%s*(.-)%s*$")
        if rest == "" then rest = "fury" end
        if rest:match("^test") then
            local id = tonumber(rest:match("test%s+(%d+)")) or 23881 -- Bloodthirst
            local t = player:GetSelection() or player
            local okd, desc = pcall(DescribeCast, player, t, id)
            ChatMsg(player, "|cff00ff88MyControl|r test " .. (okd and desc or ("describe error: " .. tostring(desc))))
            local function Snap(tag)
                local cur = {}
                for i = 0, 3 do
                    local ok, sp = pcall(function() return player.GetCurrentSpell and player:GetCurrentSpell(i) end)
                    if ok and sp then
                        local idc = "?"
                        pcall(function() idc = sp.GetEntry and sp:GetEntry() or tostring(sp) end)
                        table.insert(cur, i .. "=" .. tostring(idc))
                    end
                end
                local rage = FmtNum(Rage(player), "%.0f")
                local ht
                pcall(function() ht = t and t.GetHealth and t:GetHealth() end)
                ChatMsg(player, string.format(
                    "|cff00ff88MyControl|r test %s casting=%s current=[%s] rage=%s dummyHP=%s enrage=%s cd=%s",
                    tag,
                    tostring(player:IsCasting()),
                    table.concat(cur, ","),
                    rage,
                    tostring(ht),
                    tostring(player:HasAura(184362)),
                    FmtNum(Cd(player, id), "%.2f")
                ))
            end

            local r0 = player:GetPower(RAGE)
            local hp0
            pcall(function() hp0 = t and t.GetHealth and t:GetHealth() end)
            local tgt = t
            if id == 1719 or id == 18499 or id == 6673 or id == 97462 then tgt = player end
            Snap("before target=" .. tostring(t and t.GetName and t:GetName()))

            local okc, how = pcall(function()
                local _, h = DoCast(player, tgt, id, false)
                return h
            end)
            if not okc then
                ChatMsg(player, "|cffff5555MyControl test DoCast error:|r " .. tostring(how))
                return false
            end
            Snap("after CastSpell(" .. tostring(how) .. ")")
            SaySpell(player, SpellName(id) .. " test via " .. tostring(how))

            local ok = CastOk(player, id, r0)
            local hp1
            pcall(function() hp1 = t and t.GetHealth and t:GetHealth() end)
            ChatMsg(player, "|cff00ff88MyControl|r test CastOk=" .. tostring(ok)
                .. " dummyHP " .. tostring(hp0) .. " -> " .. tostring(hp1))
            if not ok then
                _, how = DoCast(player, tgt, id, true)
                ok = CastOk(player, id, r0)
                Snap("after triggered " .. tostring(how))
                ChatMsg(player, "|cff00ff88MyControl|r test CastOk after triggered=" .. tostring(ok))
            end
            return false
        end
        ChatMsg(player, "|cff00ff88MyControl|r command ." .. command)
        OnAddonMsg(ADDON_EVENT_ON_MESSAGE, player, 0, PREFIX, rest)
        return false
    end
end)
