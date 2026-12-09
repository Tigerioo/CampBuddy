local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local MiniHud = {}
ns.MiniHud = MiniHud

local floor = math.floor
local ceil = math.ceil
local format = string.format

local BG_HUD = { 0.08, 0.08, 0.10, 0.88 }
local BORDER_GOLD = { 0.83, 0.66, 0.33, 0.85 }
local BORDER_CELL = { 0.28, 0.28, 0.34, 0.8 }

MiniHud.frame = nil
MiniHud.cells = {}

local function BackdropTemplate()
    return _G.BackdropTemplateMixin and "BackdropTemplate" or nil
end

function MiniHud:Init()
    if self.frame or type(_G.CreateFrame) ~= "function" then
        return self.frame
    end

    local f = _G.CreateFrame("Button", "CampBuddyMiniHud", _G.UIParent, BackdropTemplate())
    f:SetSize(276, 36)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    if type(f.RegisterForDrag) == "function" then
        f:RegisterForDrag("LeftButton")
    end
    f:SetScript("OnDragStart", function(selfFrame)
        if not State.settings.miniHudLocked and type(selfFrame.StartMoving) == "function" then
            selfFrame:StartMoving()
        end
    end)
    f:SetScript("OnDragStop", function(selfFrame)
        if type(selfFrame.StopMovingOrSizing) == "function" then
            selfFrame:StopMovingOrSizing()
        end
        if type(selfFrame.GetPoint) == "function" then
            local p, _, rp, x, y = selfFrame:GetPoint()
            if p and rp then
                State.settings.miniHudPoint = { p, "UIParent", rp, floor((x or 0) + 0.5), floor((y or 0) + 0.5) }
            end
        end
    end)
    f:SetScript("OnClick", function()
        if ns.ToggleMainUI then
            ns:ToggleMainUI()
        end
    end)

    Compat.ApplyBackdrop(f, BG_HUD, BORDER_GOLD)
    self.frame = f
    self:RestorePosition()

    -- 4 compact cells: 双倍% | 睡袋 | 露营 | 食物 + campfire dot label
    local defs = {
        { key = "xp",   title = "双倍", w = 64 },
        { key = "bag",  title = "睡袋", w = 54 },
        { key = "gain", title = "露营", w = 54 },
        { key = "food", title = "食物", w = 54 },
    }
    local xOff = 4
    for _, d in ipairs(defs) do
        local cell = _G.CreateFrame("Frame", nil, f, BackdropTemplate())
        cell:SetSize(d.w, 28)
        cell:SetPoint("LEFT", f, "LEFT", xOff, 0)
        Compat.ApplyBackdrop(cell, { 0.13, 0.13, 0.16, 0.92 }, BORDER_CELL)

        local topLbl = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        topLbl:SetPoint("TOPLEFT", cell, "TOPLEFT", 2, -2)
        topLbl:SetPoint("TOPRIGHT", cell, "TOPRIGHT", -2, -2)
        topLbl:SetJustifyH("CENTER")
        topLbl:SetText(d.title)
        topLbl:SetTextColor(0.74, 0.76, 0.80, 1)

        local valLbl = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        valLbl:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", 2, 2)
        valLbl:SetPoint("BOTTOMRIGHT", cell, "BOTTOMRIGHT", -2, 2)
        valLbl:SetJustifyH("CENTER")
        valLbl:SetText("--")

        cell.topLbl = topLbl
        cell.valLbl = valLbl
        self.cells[d.key] = cell
        xOff = xOff + d.w + 3
    end

    -- Campfire compact indicator
    local fireBox = _G.CreateFrame("Frame", nil, f, BackdropTemplate())
    fireBox:SetSize(34, 28)
    fireBox:SetPoint("RIGHT", f, "RIGHT", -4, 0)
    Compat.ApplyBackdrop(fireBox, { 0.16, 0.10, 0.10, 0.95 }, BORDER_CELL)
    local fireLbl = fireBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fireLbl:SetPoint("LEFT", fireBox, "LEFT", 1, 0)
    fireLbl:SetPoint("RIGHT", fireBox, "RIGHT", -1, 0)
    fireLbl:SetJustifyH("CENTER")
    fireLbl:SetText("无火")
    self.fireBox = fireBox
    self.fireLbl = fireLbl

    local refresh = function()
        if self.frame and self.frame:IsShown() then
            self:Refresh()
        end
    end
    State:RegisterCallback("STATUS_CHANGED", refresh)
    State:RegisterCallback("TICK", refresh)
    State:RegisterCallback("SETTINGS_CHANGED", function() self:ApplyVisibility() end)

    self:ApplyVisibility()
    return f
end

function MiniHud:RestorePosition()
    if not self.frame then
        return
    end
    local pt = State.settings and State.settings.miniHudPoint
    self.frame:ClearAllPoints()
    if type(pt) == "table" and pt[1] then
        self.frame:SetPoint(pt[1], _G.UIParent, pt[3] or "CENTER", pt[4] or 0, pt[5] or -220)
    else
        self.frame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -220)
    end
end

function MiniHud:ApplyVisibility()
    if not self.frame then
        return
    end
    if State.settings and State.settings.showMiniHud then
        self.frame:Show()
        self:Refresh()
    else
        self.frame:Hide()
    end
end

function MiniHud:Toggle()
    State.settings.showMiniHud = not State.settings.showMiniHud
    self:ApplyVisibility()
    Compat.Print("桌面迷你状态条已" .. (State.settings.showMiniHud and "开启。" or "隐藏。"))
end

local function FormatShortMin(sec)
    if not sec or sec <= 0 then
        return "无"
    end
    if sec < 60 then
        return format("%ds", floor(sec))
    end
    return format("%dm", ceil(sec / 60))
end

function MiniHud:Refresh()
    if not self.frame then
        return
    end
    local rt = State.runtime

    local xpCell = self.cells.xp
    if rt.atMaxLevel then
        xpCell.valLbl:SetText("满级")
        xpCell.valLbl:SetTextColor(0.61, 0.64, 0.69, 1)
    elseif rt.restedOverflowRisk then
        xpCell.valLbl:SetText(format("%.0f%%!", rt.restedPct))
        xpCell.valLbl:SetTextColor(0.98, 0.75, 0.14, 1)
    else
        xpCell.valLbl:SetText(format("%.0f%%", rt.restedPct))
        xpCell.valLbl:SetTextColor(0.38, 0.78, 0.98, 1)
    end

    local bagCell = self.cells.bag
    bagCell.valLbl:SetText(FormatShortMin(rt.sleepingBagRemainSec))
    if rt.sleepingBagRemainSec > 0 then
        bagCell.valLbl:SetTextColor(0.29, 0.87, 0.50, 1)
    else
        bagCell.valLbl:SetTextColor(0.55, 0.58, 0.64, 1)
    end

    local gainCell = self.cells.gain
    gainCell.valLbl:SetText(FormatShortMin(rt.campGainRemainSec))
    if rt.campGainRemainSec > 0 then
        gainCell.valLbl:SetTextColor(0.29, 0.87, 0.50, 1)
    else
        gainCell.valLbl:SetTextColor(0.55, 0.58, 0.64, 1)
    end

    local foodCell = self.cells.food
    foodCell.valLbl:SetText(FormatShortMin(rt.foodRemainSec))
    if rt.foodRemainSec > 0 then
        foodCell.valLbl:SetTextColor(0.29, 0.87, 0.50, 1)
    else
        foodCell.valLbl:SetTextColor(0.55, 0.58, 0.64, 1)
    end

    if rt.hasCampfire then
        self.fireLbl:SetText("火开")
        self.fireLbl:SetTextColor(0.29, 0.87, 0.50, 1)
        Compat.ApplyBackdrop(self.fireBox, { 0.10, 0.22, 0.13, 0.95 }, { 0.29, 0.87, 0.50, 0.85 })
    else
        self.fireLbl:SetText("无火")
        self.fireLbl:SetTextColor(0.97, 0.44, 0.44, 1)
        Compat.ApplyBackdrop(self.fireBox, { 0.22, 0.10, 0.10, 0.95 }, { 0.97, 0.44, 0.44, 0.8 })
    end
end
