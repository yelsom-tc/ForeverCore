BINDING_HEADER_MYCTRL = "MyControl"
BINDING_NAME_MYCTRL_FURY  = "Toggle Fury rotation"
BINDING_NAME_MYCTRL_AOE   = "Cycle AoE mode"
BINDING_NAME_MYCTRL_BUFFS = "Toggle auto-buffs"
BINDING_NAME_MYCTRL_CONS  = "Toggle consumables"
BINDING_NAME_MYCTRL_ALL   = "Toggle everything"
BINDING_NAME_MYCTRL_PANEL = "Show/hide panel"

local PREFIX = "MYCTRL"
C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

-- Local guess of whether the server Fury rotation is running. Corrected by the
-- server's "Fury rotation ON/OFF" and "MyControl: fury=ON/OFF" chat lines.
local furyOn = false

local function PlayerFullName()
    local name, realm = UnitFullName("player")
    if not name then return UnitName("player") end
    realm = realm or (GetRealmName() and GetRealmName():gsub("%s+", ""))
    if realm and realm ~= "" then return name .. "-" .. realm end
    return name
end

-- Talk to the server script over the MYCTRL addon channel (Eluna event 30).
-- Needs ForeverCore-midnight 76ecd76f or newer; older builds ignore addon messages,
-- in that case type .myc <cmd> in chat instead.
local function Send(cmd)
    cmd = strtrim(tostring(cmd or ""))
    if cmd == "" then cmd = "fury" end
    if cmd == "fury" then furyOn = not furyOn end -- optimistic; server chat lines correct it
    local ok = C_ChatInfo.SendAddonMessage(PREFIX, cmd, "WHISPER", UnitName("player"))
    if ok == false or (type(ok) == "number" and ok ~= 0) then
        print("MyControl: addon message failed (" .. tostring(ok) .. "), type .myc " .. cmd)
    end
end

SLASH_MYCTRL1 = "/myc"
SlashCmdList.MYCTRL = function(msg)
    if msg == "panel" then
        MyControlPanel:SetShown(not MyControlPanel:IsShown())
    else
        Send(msg)
    end
end

-- Panel
local panel = CreateFrame("Frame", "MyControlPanel", UIParent, "BackdropTemplate")
panel:SetSize(150, 150)
panel:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
panel:SetBackdropColor(0, 0, 0, 0.8)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetScript("OnDragStart", panel.StartMoving)
panel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    MyControlDB = MyControlDB or {}
    MyControlDB.pos = { point, relPoint, x, y }
end)

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOP", 0, -8)
title:SetText("MyControl")

local buttons = {}
local defs = {
    { key = "fury",  label = "Rotation" },
    { key = "buffs", label = "Buffs" },
    { key = "cons",  label = "Consumables" },
    { key = "all",   label = "All On/Off" },
}

for i, d in ipairs(defs) do
    local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    b:SetSize(130, 24)
    b:SetPoint("TOP", 0, -26 - (i - 1) * 28)
    b:SetText(d.label)
    b:SetScript("OnClick", function()
        Send(d.key)
        C_Timer.After(0.3, function() Send("status") end)
    end)
    buttons[d.key] = b
end

-- AoE mode button cycles auto / aoe / st
local aoeBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
aoeBtn:SetSize(130, 20)
aoeBtn:SetPoint("BOTTOM", 0, 6)
aoeBtn:SetText("AoE: auto")
aoeBtn:SetScript("OnClick", function() Send("aoe") end)
panel:SetHeight(26 + #defs * 28 + 32)

local function SetState(key, on)
    local b = buttons[key]
    if not b then return end
    local fs = b:GetFontString()
    if on then fs:SetTextColor(0.2, 1, 0.2) else fs:SetTextColor(1, 0.3, 0.3) end
end

-- Read server status and mode messages
local listener = CreateFrame("Frame")
listener:RegisterEvent("CHAT_MSG_SYSTEM")
listener:RegisterEvent("PLAYER_LOGIN")
listener:SetScript("OnEvent", function(_, event, msg)
    if event == "PLAYER_LOGIN" then
        MyControlDB = MyControlDB or {}
        if MyControlDB.pos then
            local p = MyControlDB.pos
            panel:ClearAllPoints()
            panel:SetPoint(p[1], UIParent, p[2], p[3], p[4])
        else
            panel:SetPoint("CENTER", 300, 0)
        end
        furyOn = false
        return
    end
    do
        local plain = tostring(msg):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if plain:find("Fury rotation ON", 1, true) then
            furyOn = true
        elseif plain:find("Fury rotation OFF", 1, true) then
            furyOn = false
        elseif plain:find("^MyControl:") then
            local v = plain:match("fury=(%a+)")
            if v then furyOn = (v == "ON") end
        end
    end
    if msg:find("^MyControl:") then
        for key in pairs(buttons) do
            if key ~= "all" then
                SetState(key, msg:find(key .. "=|cff00ff00ON") ~= nil)
            end
        end
    end
    local mode = msg:match("^Fury mode: (%a+)")
    if mode then aoeBtn:SetText("AoE: " .. mode) end
end)

function MyControl_Toggle(cmd)
    if cmd == "panel" then
        MyControlPanel:SetShown(not MyControlPanel:IsShown())
        return
    end
    Send(cmd)
    C_Timer.After(0.3, function() Send("status") end)
end
