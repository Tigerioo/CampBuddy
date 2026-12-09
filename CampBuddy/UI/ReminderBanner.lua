local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local ReminderBanner = {}
ns.ReminderBanner = ReminderBanner

local floor = math.floor
local format = string.format
local pcall = pcall

ReminderBanner.ICON_TEXTURE = 4624631 -- WoW Forever Senior Tent icon FileID
ReminderBanner.WIDTH = 312
ReminderBanner.HEIGHT = 54
ReminderBanner.frame = nil

local function BackdropTemplate()
    return _G.BackdropTemplateMixin and "BackdropTemplate" or nil
end

local function CreateBannerButton(parent, rightOffset, width, text, onClick)
    local b = _G.CreateFrame("Button", nil, parent, BackdropTemplate())
    b:SetSize(width, 17)
    b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", rightOffset, -6)
    Compat.ApplyBackdrop(b, { 0.20, 0.16, 0.11, 0.94 }, { 0.45, 0.36, 0.22, 0.85 })

    local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local pad = width <= 26 and 1 or 2
    lbl:SetPoint("LEFT", b, "LEFT", pad, 0)
    lbl:SetPoint("RIGHT", b, "RIGHT", -pad, 0)
    lbl:SetJustifyH("CENTER")
    lbl:SetText(text)
    b.label = lbl

    b:SetScript("OnEnter", function(selfBtn)
        Compat.ApplyBackdrop(selfBtn, { 0.32, 0.24, 0.14, 0.98 }, { 0.95, 0.78, 0.28, 0.95 })
    end)
    b:SetScript("OnLeave", function(selfBtn)
        Compat.ApplyBackdrop(selfBtn, { 0.20, 0.16, 0.11, 0.94 }, { 0.45, 0.36, 0.22, 0.85 })
    end)
    b:SetScript("OnClick", onClick)
    return b
end

function ReminderBanner:Init()
    if self.frame or type(_G.CreateFrame) ~= "function" then
        return self.frame
    end

    local f = _G.CreateFrame("Frame", "CampBuddyReminderBanner", _G.UIParent, BackdropTemplate())
    f:SetSize(self.WIDTH, self.HEIGHT)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    if type(f.RegisterForDrag) == "function" then
        f:RegisterForDrag("LeftButton")
    end

    Compat.ApplyBackdrop(f, { 0.09, 0.08, 0.07, 0.95 }, { 0.76, 0.58, 0.26, 0.92 })

    -- Bright 2px dynamic top accent bar (matches classic camp reminder aesthetic)
    local topAccent = f:CreateTexture(nil, "OVERLAY")
    topAccent:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    topAccent:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    topAccent:SetHeight(2)
    if type(topAccent.SetColorTexture) == "function" then
        topAccent:SetColorTexture(1.0, 0.78, 0.20, 0.98)
    end
    f.topAccent = topAccent

    -- Left tent icon (4624631)
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(34, 34)
    icon:SetPoint("LEFT", f, "LEFT", 9, -1)
    if type(icon.SetTexture) == "function" then
        icon:SetTexture(self.ICON_TEXTURE)
    end
    if type(icon.SetTexCoord) == "function" then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    f.icon = icon

    -- Title (strict paired TOPLEFT + TOPRIGHT anchor, never collides with 10m/x buttons)
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 50, -8)
    title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -66, -8)
    title:SetJustifyH("LEFT")
    if type(title.SetWordWrap) == "function" then
        title:SetWordWrap(false)
    end
    title:SetText("该吃帐篷了！")
    f.title = title

    -- Subtitle (strict paired BOTTOMLEFT + BOTTOMRIGHT anchor, single-line no spillover!)
    local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 50, 8)
    sub:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 8)
    sub:SetJustifyH("LEFT")
    if type(sub.SetWordWrap) == "function" then
        sub:SetWordWrap(false)
    end
    sub:SetTextColor(0.86, 0.83, 0.76, 1)
    sub:SetText("")
    f.sub = sub

    -- Quick snooze (10m) & dismiss (x) controls
    f.closeBtn = CreateBannerButton(f, -6, 20, "×", function()
        if ns.TentReminder then
            ns.TentReminder:Dismiss()
        end
    end)
    f.snoozeBtn = CreateBannerButton(f, -30, 32, "10m", function()
        if ns.TentReminder then
            ns.TentReminder:Snooze(600)
        end
    end)

    -- Left-drag move (out of combat only)
    f:SetScript("OnDragStart", function(selfFrame)
        if not Compat.InCombat() and type(selfFrame.StartMoving) == "function" then
            selfFrame:StartMoving()
            selfFrame._dragging = true
        end
    end)
    f:SetScript("OnDragStop", function(selfFrame)
        if selfFrame._dragging then
            selfFrame._dragging = false
            if type(selfFrame.StopMovingOrSizing) == "function" then
                selfFrame:StopMovingOrSizing()
            end
            if type(selfFrame.GetPoint) == "function" then
                local p, _, rp, x, y = selfFrame:GetPoint()
                if p and rp then
                    State.settings.reminderPoint = { p, "UIParent", rp, floor((x or 0) + 0.5), floor((y or 0) + 0.5) }
                end
            end
        end
    end)

    -- Right-click opens MainFrame (straight to radar if peer camps exist, else settings)
    f:SetScript("OnMouseUp", function(_, mouseBtn)
        if mouseBtn == "RightButton" and ns.ShowMainUI then
            local snap = ns.TentReminder and ns.TentReminder:GetSnapshot()
            if snap and snap.state == "READY_TO_EAT" and (snap.peerFreeCamps or 0) > 0 then
                ns:ShowMainUI("radar")
            else
                ns:ShowMainUI("settings")
            end
        end
    end)

    -- Detailed hover tooltip
    f:SetScript("OnEnter", function(selfFrame)
        self:ShowTooltip(selfFrame)
    end)
    f:SetScript("OnLeave", function()
        if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
            _G.GameTooltip:Hide()
        end
    end)

    self.frame = f
    self:RestorePosition()
    f:Hide()

    State:RegisterCallback("REMINDER_CHANGED", function(snap)
        self:Update(snap)
    end)

    return f
end

function ReminderBanner:RestorePosition()
    if not self.frame or Compat.InCombat() then
        return
    end
    local pt = State.settings and State.settings.reminderPoint
    self.frame:ClearAllPoints()
    if type(pt) == "table" and pt[1] then
        self.frame:SetPoint(pt[1], _G.UIParent, pt[3] or "TOP", pt[4] or 0, pt[5] or -138)
    else
        self.frame:SetPoint("TOP", _G.UIParent, "TOP", 0, -138)
    end
end

function ReminderBanner:Update(snap)
    if not self.frame then
        self:Init()
    end
    if not self.frame then
        return
    end
    snap = snap or (ns.TentReminder and ns.TentReminder:GetSnapshot())
    if not snap then
        return
    end

    local st = State.settings or {}
    local hideInCombat = st.reminderHideInCombat ~= false
    local inCombat = Compat.InCombat()
    local shouldShow = false

    if snap.previewing then
        shouldShow = true
    elseif snap.enabled and snap.state ~= "MAX_LEVEL" and snap.state ~= "DISABLED" then
        if hideInCombat and inCombat then
            shouldShow = false
        elseif snap.state == "SITTING" then
            shouldShow = true
        elseif snap.state == "READY_TO_EAT" or (snap.missingExtras and #snap.missingExtras > 0) then
            shouldShow = (not snap.snoozed) and (not snap.dismissed)
        elseif snap.displayMode == "always" then
            shouldShow = true
        end
    end

    if not shouldShow then
        self.frame:Hide()
        return
    end

    local showHeadline = snap.headline
    local showSubline = snap.subline
    local accent = snap.accent or { 1.0, 0.78, 0.20 }
    local isAlerting = (snap.state == "READY_TO_EAT" or (snap.missingExtras and #snap.missingExtras > 0))
    local showControls = (isAlerting and not snap.snoozed and not snap.dismissed)

    if snap.previewing and snap.state ~= "READY_TO_EAT" then
        showHeadline = "该吃帐篷了！（预览）"
        showSubline = format("双倍仅剩 0.0%% · 目标上限 %d%% · 左键可拖动", snap.tentCapPct)
        accent = { 1.0, 0.78, 0.20 }
        showControls = true
    end

    if type(self.frame.topAccent.SetColorTexture) == "function" then
        self.frame.topAccent:SetColorTexture(accent[1], accent[2], accent[3], 0.98)
    end
    self.frame.title:SetTextColor(accent[1], accent[2], accent[3], 1)
    self.frame.title:SetText(showHeadline)
    self.frame.sub:SetText(showSubline)

    if showControls then
        self.frame.snoozeBtn:Show()
        self.frame.closeBtn:Show()
    else
        self.frame.snoozeBtn:Hide()
        self.frame.closeBtn:Hide()
    end

    self.frame:Show()
end

function ReminderBanner:ShowTooltip(owner)
    local tip = _G.GameTooltip
    local snap = ns.TentReminder and ns.TentReminder:GetSnapshot()
    if not tip or not snap or type(tip.SetOwner) ~= "function" then
        return
    end

    tip:SetOwner(owner, "ANCHOR_BOTTOM")
    tip:AddLine("CampBuddy · 吃帐篷提醒", 1.0, 0.82, 0.20)
    if snap.xp then
        tip:AddDoubleLine("双倍休息经验", format("%.1f%% (%d/%d)", snap.xp.pct, floor(snap.xp.rested), floor(snap.xp.maxXP)),
            0.78, 0.80, 0.85, 0.38, 0.78, 1.0)
    else
        tip:AddDoubleLine("双倍休息经验", "未知", 0.78, 0.80, 0.85, 0.65, 0.65, 0.65)
    end

    if snap.auras.restCD then
        local rem = snap.auras.restCD.remaining > 0 and ns.TentReminder:FormatDetailedDuration(snap.auras.restCD.remaining) or "冷却中"
        tip:AddDoubleLine("强化休息冷却", rem, 0.78, 0.80, 0.85, 1.0, 0.78, 0.30)
    else
        tip:AddDoubleLine("强化休息冷却", "已就绪（可吃帐篷）", 0.78, 0.80, 0.85, 0.29, 0.87, 0.50)
    end

    if snap.auras.campBuff then
        local rem = snap.auras.campBuff.remaining > 0 and ns.TentReminder:FormatDetailedDuration(snap.auras.campBuff.remaining) or "生效中"
        tip:AddDoubleLine("露营增益", rem, 0.78, 0.80, 0.85, 0.29, 0.87, 0.50)
    end

    if snap.items.hasSenior then
        local sTxt = snap.items.seniorRem <= 0 and "已就绪" or ("冷却 " .. ns.TentReminder:FormatDetailedDuration(snap.items.seniorRem))
        tip:AddDoubleLine("资深探险帐篷", sTxt, 0.78, 0.80, 0.85, 0.92, 0.88, 0.76)
    elseif snap.items.lwName then
        local lTxt = snap.items.lwRem <= 0 and "已就绪" or ("冷却 " .. ns.TentReminder:FormatDetailedDuration(snap.items.lwRem))
        tip:AddDoubleLine(snap.items.lwName, lTxt, 0.78, 0.80, 0.85, 0.92, 0.88, 0.76)
    end

    if (snap.peerFreeCamps or 0) > 0 then
        tip:AddDoubleLine("公会/好友活跃营地", format("%d 个有空位（右键直达）", snap.peerFreeCamps),
            0.78, 0.80, 0.85, 0.29, 0.87, 0.50)
    end

    tip:AddLine(" ")
    tip:AddLine("左键拖动保存位置 · 右键打开 CampBuddy 面板", 0.68, 0.65, 0.58)
    tip:Show()
end
