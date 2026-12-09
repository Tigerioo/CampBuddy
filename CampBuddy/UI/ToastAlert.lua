local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local ToastAlert = {}
ns.ToastAlert = ToastAlert

local format = string.format

ToastAlert.frame = nil
ToastAlert.currentCamp = nil
ToastAlert.token = 0
ToastAlert.hovered = false
ToastAlert.TOAST_DURATION_SEC = 6

local function BackdropTemplate()
    return _G.BackdropTemplateMixin and "BackdropTemplate" or nil
end

local function CreateBtn(parent, w, h, text)
    local b = _G.CreateFrame("Button", nil, parent, BackdropTemplate())
    b:SetSize(w, h)
    Compat.ApplyBackdrop(b, { 0.18, 0.18, 0.22, 0.95 }, { 0.40, 0.36, 0.25, 0.9 })
    local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local pad = w <= 26 and 1 or 4
    lbl:SetPoint("LEFT", b, "LEFT", pad, 0)
    lbl:SetPoint("RIGHT", b, "RIGHT", -pad, 0)
    lbl:SetJustifyH("CENTER")
    lbl:SetText(text)
    b.label = lbl
    return b
end

function ToastAlert:Init()
    if self.frame or type(_G.CreateFrame) ~= "function" then
        return self.frame
    end

    local f = _G.CreateFrame("Frame", "CampBuddyToastAlert", _G.UIParent, BackdropTemplate())
    f:SetSize(316, 74)
    f:SetFrameStrata("HIGH")
    f:EnableMouse(true)
    f:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -24, -120)
    Compat.ApplyBackdrop(f, { 0.08, 0.08, 0.10, 0.95 }, { 0.83, 0.66, 0.33, 0.95 })
    local function ScheduleLeaveCheck()
        local leaveToken = self.token
        Compat.After(2, function()
            local over = self.frame and type(self.frame.IsMouseOver) == "function" and self.frame:IsMouseOver()
            if self.token == leaveToken and not self.hovered and not over and self.frame then
                self.frame:Hide()
            end
        end)
    end

    f:SetScript("OnEnter", function()
        self.hovered = true
    end)
    f:SetScript("OnLeave", function()
        if type(f.IsMouseOver) == "function" and f:IsMouseOver() then
            return
        end
        self.hovered = false
        ScheduleLeaveCheck()
    end)

    local function WireChildHover(child)
        child:SetScript("OnEnter", function()
            self.hovered = true
        end)
        child:SetScript("OnLeave", function()
            if type(f.IsMouseOver) == "function" and f:IsMouseOver() then
                return
            end
            self.hovered = false
            ScheduleLeaveCheck()
        end)
    end

    local titleLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -8)
    titleLbl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -8)
    titleLbl:SetJustifyH("LEFT")
    titleLbl:SetText("发现新公益营地")

    local subLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -24)
    subLbl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -24)
    subLbl:SetJustifyH("LEFT")
    subLbl:SetTextColor(0.75, 0.78, 0.84, 1)

    local navBtn = CreateBtn(f, 82, 22, "导航")
    navBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 8)
    navBtn:SetScript("OnClick", function()
        if self.currentCamp then
            ns.CampSync:NavigateToCamp(self.currentCamp.senderKey)
        end
        self:Dismiss()
    end)

    local reqBtn = CreateBtn(f, 82, 22, "求组")
    reqBtn:SetPoint("LEFT", navBtn, "RIGHT", 8, 0)
    reqBtn:SetScript("OnClick", function()
        if self.currentCamp then
            ns.CampSync:RequestJoinCamp(self.currentCamp.senderKey)
        end
        self:Dismiss()
    end)

    local ignoreBtn = CreateBtn(f, 68, 22, "忽略")
    ignoreBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 8)
    ignoreBtn:SetScript("OnClick", function()
        self:Dismiss()
    end)

    WireChildHover(navBtn)
    WireChildHover(reqBtn)
    WireChildHover(ignoreBtn)

    f.titleLbl = titleLbl
    f.subLbl = subLbl
    f.navBtn = navBtn
    f.reqBtn = reqBtn
    f.ignoreBtn = ignoreBtn
    f:Hide()
    self.frame = f

    State:RegisterCallback("TOAST_CAMP_OPEN", function(camp)
        self:ShowCamp(camp)
    end)

    return f
end

function ToastAlert:ShouldSuppress()
    local st = State.settings
    if not st or not st.showCampToast then
        return true, "DISABLED"
    end
    if st.muteToastInCombat and Compat.InCombat() then
        return true, "COMBAT"
    end
    if st.muteToastInInstance and Compat.IsInInstance() then
        return true, "INSTANCE"
    end
    return false, nil
end

function ToastAlert:ShowCamp(camp)
    if not camp then
        return false
    end
    local suppress, reason = self:ShouldSuppress()
    if suppress then
        return false, reason
    end
    if not self.frame then
        self:Init()
    end
    if not self.frame then
        return false
    end

    self.currentCamp = camp
    self.token = self.token + 1
    local myToken = self.token

    local src = (camp.source == "GUILD") and "|cFF4ADE80[公会]|r" or "|cFF38BDF8[好友]|r"
    local rem = math.max(0, (camp.expiresEpoch or 0) - Compat.NowEpoch())
    self.frame.titleLbl:SetText(format("%s %s 支起了营地（剩 %s）",
        src, Compat.ColorizeName(camp.shortName, camp.classFile), Compat.FormatMMSS(rem)))
    self.frame.subLbl:SetText(format("%s (%.1f, %.1f) | 空位 %d/%d",
        camp.zoneName or "未知区域", (camp.x or 0) * 100, (camp.y or 0) * 100,
        camp.partyCnt or 1, camp.maxCnt or 5))

    self.frame:Show()
    Compat.PlaySoundSafe(3081)

    Compat.After(self.TOAST_DURATION_SEC, function()
        if self.token == myToken and not self.hovered and self.frame then
            self.frame:Hide()
        end
    end)
    return true
end

function ToastAlert:Dismiss()
    self.token = self.token + 1
    self.currentCamp = nil
    if self.frame then
        self.frame:Hide()
    end
end
