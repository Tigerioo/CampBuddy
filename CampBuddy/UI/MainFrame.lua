local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local MainFrame = {}
ns.MainFrame = MainFrame

local floor = math.floor
local max = math.max
local min = math.min
local ceil = math.ceil
local format = string.format
local tonumber = tonumber
local tostring = tostring
local ipairs = ipairs
local pairs = pairs
local tinsert = table.insert
local tconcat = table.concat
local pcall = pcall

local BG_DARK       = { 0.08, 0.08, 0.10, 0.95 }
local BG_CARD       = { 0.13, 0.13, 0.16, 0.94 }
local BG_BTN        = { 0.18, 0.18, 0.22, 0.95 }
local BG_BTN_ACTIVE = { 0.30, 0.23, 0.11, 0.98 }
local BORDER_GOLD   = { 0.83, 0.66, 0.33, 0.92 }
local BORDER_SUBTLE = { 0.32, 0.32, 0.38, 0.85 }

local FRAME_W = 436
local FRAME_H = 580
local ALTS_PER_PAGE = 5

MainFrame.activeTab = "camp"
MainFrame.altsPage = 1
MainFrame.frame = nil
MainFrame.tabs = {}
MainFrame.pages = {}
MainFrame.pendingShow = nil
MainFrame.pendingTab = nil

local function BackdropTemplate()
    return _G.BackdropTemplateMixin and "BackdropTemplate" or nil
end

local function SecureBackdropTemplate()
    return _G.BackdropTemplateMixin and "SecureActionButtonTemplate,BackdropTemplate" or "SecureActionButtonTemplate"
end

local function CreateLabel(parent, size, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if size and type(fs.SetFont) == "function" then
        local fontPath = _G.STANDARD_TEXT_FONT or "Fonts\\ARKai_T.ttf"
        pcall(fs.SetFont, fs, fontPath, size, "")
    end
    if color and type(fs.SetTextColor) == "function" then
        fs:SetTextColor(color[1], color[2], color[3], color[4] or 1)
    end
    if justify and type(fs.SetJustifyH) == "function" then
        fs:SetJustifyH(justify)
    end
    return fs
end

local function CreateActionButton(parent, name, width, height, text, isSecure)
    local tmpl = isSecure and SecureBackdropTemplate() or BackdropTemplate()
    local btn = _G.CreateFrame("Button", name, parent, tmpl)
    btn:SetSize(width, height)
    Compat.ApplyBackdrop(btn, BG_BTN, BORDER_SUBTLE)

    local label = CreateLabel(btn, width <= 26 and 11 or 12, { 0.95, 0.93, 0.86, 1 }, "CENTER")
    local pad = width <= 26 and 1 or 4
    label:SetPoint("LEFT", btn, "LEFT", pad, 0)
    label:SetPoint("RIGHT", btn, "RIGHT", -pad, 0)
    label:SetText(text or "")
    btn.label = label

    if type(btn.SetScript) == "function" then
        btn:SetScript("OnEnter", function(self)
            Compat.ApplyBackdrop(self, { 0.25, 0.22, 0.16, 0.98 }, BORDER_GOLD)
            if self._tooltipFn then
                self:_tooltipFn()
            end
        end)
        btn:SetScript("OnLeave", function(self)
            local bg = self._activeBg or BG_BTN
            local bd = self._activeBorder or BORDER_SUBTLE
            Compat.ApplyBackdrop(self, bg, bd)
            if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
                _G.GameTooltip:Hide()
            end
        end)
    end
    return btn
end

local function CreateCheckbox(parent, text, getFn, setFn)
    local btn = _G.CreateFrame("Button", nil, parent, BackdropTemplate())
    btn:SetSize(194, 20)

    local box = _G.CreateFrame("Frame", nil, btn, BackdropTemplate())
    box:SetSize(14, 14)
    box:SetPoint("LEFT", btn, "LEFT", 2, 0)
    Compat.ApplyBackdrop(box, { 0.10, 0.10, 0.12, 1 }, BORDER_SUBTLE)

    local mark = CreateLabel(box, 10, { 0.29, 0.87, 0.50, 1 }, "CENTER")
    mark:SetPoint("LEFT", box, "LEFT", 1, 0)
    mark:SetPoint("RIGHT", box, "RIGHT", -1, 0)
    mark:SetText("")

    local lbl = CreateLabel(btn, 11, { 0.90, 0.91, 0.93, 1 }, "LEFT")
    lbl:SetPoint("LEFT", box, "RIGHT", 6, 0)
    lbl:SetPoint("RIGHT", btn, "RIGHT", -2, 0)
    lbl:SetText(text)

    btn.box = box
    btn.mark = mark
    btn.lbl = lbl
    btn.getFn = getFn
    btn.setFn = setFn

    function btn:RefreshState()
        local checked = self.getFn() and true or false
        if checked then
            Compat.ApplyBackdrop(self.box, { 0.14, 0.34, 0.20, 1 }, { 0.29, 0.87, 0.50, 1 })
            self.mark:SetText("开")
        else
            Compat.ApplyBackdrop(self.box, { 0.10, 0.10, 0.12, 1 }, BORDER_SUBTLE)
            self.mark:SetText("")
        end
    end

    btn:SetScript("OnClick", function(self)
        local nextVal = not (self.getFn() and true or false)
        self.setFn(nextVal)
        self:RefreshState()
        State:Fire("SETTINGS_CHANGED")
    end)

    return btn
end

-- ---------------------------------------------------------------------------
-- Frame Construction
-- ---------------------------------------------------------------------------

function MainFrame:Init()
    if self.frame or type(_G.CreateFrame) ~= "function" then
        return self.frame
    end

    local f = _G.CreateFrame("Frame", "CampBuddyMainFrame", _G.UIParent, BackdropTemplate())
    f:SetSize(FRAME_W, FRAME_H)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    if type(f.RegisterForDrag) == "function" then
        f:RegisterForDrag("LeftButton")
    end
    f:SetScript("OnDragStart", function(self)
        if Compat.InCombat() then
            return
        end
        if type(self.StartMoving) == "function" then
            self:StartMoving()
        end
    end)
    f:SetScript("OnDragStop", function(self)
        if type(self.StopMovingOrSizing) == "function" then
            self:StopMovingOrSizing()
        end
        if type(self.GetPoint) == "function" then
            local p, _, rp, x, y = self:GetPoint()
            if p and rp then
                State.settings.uiPoint = { p, "UIParent", rp, floor((x or 0) + 0.5), floor((y or 0) + 0.5) }
            end
        end
    end)

    Compat.ApplyBackdrop(f, BG_DARK, BORDER_GOLD)
    self:RestorePosition(f)

    -- NOTE: Intentionally DO NOT insert CampBuddyMainFrame into global UISpecialFrames!
    -- On WoW 12.x / Forever 16001, mutating UISpecialFrames with a frame containing
    -- SecureActionButtonTemplate children taints Blizzard's CloseSpecialWindows() / ToggleGameMenu()
    -- and triggers ADDON_ACTION_FORBIDDEN. Use the close button, minimap button, or /cb instead.

    self.frame = f
    self:BuildHeader(f)
    self:BuildStatusStrip(f)
    self:BuildTabBar(f)
    self:BuildCampPage(f)
    self:BuildRadarPage(f)
    self:BuildBuffsPage(f)
    self:BuildSettingsPage(f)

    self:SelectTab("camp")

    -- Hidden by default on login (PRD Section 5)
    f:Hide()

    -- Subscribe to state updates
    local refresh = function()
        if self.frame and self.frame:IsShown() then
            self:Refresh()
        end
    end
    State:RegisterCallback("SESSION_CHANGED", refresh)
    State:RegisterCallback("STATUS_CHANGED", refresh)
    State:RegisterCallback("BUFFS_CHANGED", refresh)
    State:RegisterCallback("SYNC_CHANGED", refresh)
    State:RegisterCallback("HOST_CHANGED", refresh)
    State:RegisterCallback("ALTS_CHANGED", refresh)
    State:RegisterCallback("HONOR_CHANGED", refresh)
    State:RegisterCallback("SETTINGS_CHANGED", function()
        self:SyncSettingsInputs()
        refresh()
    end)
    State:RegisterCallback("TICK", refresh)

    return f
end

function MainFrame:RestorePosition(f)
    f = f or self.frame
    if not f then
        return
    end
    local pt = State.settings and State.settings.uiPoint
    f:ClearAllPoints()
    if type(pt) == "table" and pt[1] then
        f:SetPoint(pt[1], _G.UIParent, pt[3] or "CENTER", pt[4] or 260, pt[5] or 40)
    else
        f:SetPoint("CENTER", _G.UIParent, "CENTER", 260, 40)
    end
end

function MainFrame:BuildHeader(f)
    local header = _G.CreateFrame("Frame", nil, f, BackdropTemplate())
    header:SetHeight(42)
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -6)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    Compat.ApplyBackdrop(header, BG_CARD, BORDER_SUBTLE)

    local title = CreateLabel(header, 14, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    title:SetPoint("LEFT", header, "LEFT", 10, 0)
    title:SetWidth(155)
    title:SetText("CampBuddy · 露营管家")

    local badge = CreateLabel(header, 12, { 0.61, 0.64, 0.69, 1 }, "CENTER")
    badge:SetPoint("LEFT", title, "RIGHT", 4, 0)
    badge:SetWidth(104)
    badge:SetText("待命中")
    self.statusBadge = badge

    local ctrlBtn = CreateActionButton(header, nil, 96, 26, "开启接待", false)
    ctrlBtn:SetPoint("RIGHT", header, "RIGHT", -34, 0)
    if type(ctrlBtn.RegisterForClicks) == "function" then
        ctrlBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    ctrlBtn:SetScript("OnClick", function(_, mouseBtn)
        if mouseBtn == "RightButton" then
            ns.CampStatus:ResetSession(false)
        else
            ns.CampStatus:ToggleSessionControl()
        end
    end)
    ctrlBtn._tooltipFn = function(btn)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
            _G.GameTooltip:AddLine("营地接待控制", 0.83, 0.66, 0.33)
            _G.GameTooltip:AddLine("左键：开启 / 暂离暂停 / 续接原倒计时", 0.9, 0.9, 0.9)
            _G.GameTooltip:AddLine("右键：强制清空重置当前倒计时", 0.95, 0.55, 0.55)
            _G.GameTooltip:Show()
        end
    end
    self.ctrlBtn = ctrlBtn

    local closeBtn = CreateActionButton(header, nil, 24, 24, "×", false)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -6, 0)
    closeBtn:SetScript("OnClick", function()
        self:Hide()
    end)
    self.closeBtn = closeBtn
end

function MainFrame:BuildStatusStrip(f)
    local strip = _G.CreateFrame("Frame", nil, f, BackdropTemplate())
    strip:SetHeight(26)
    strip:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -52)
    strip:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -52)
    Compat.ApplyBackdrop(strip, { 0.11, 0.11, 0.14, 0.95 }, BORDER_SUBTLE)

    local xpText = CreateLabel(strip, 11, { 0.38, 0.78, 0.98, 1 }, "LEFT")
    xpText:SetPoint("LEFT", strip, "LEFT", 8, 0)
    xpText:SetWidth(178)
    xpText:SetText("双倍 0%/150%")
    self.xpText = xpText

    local fireText = CreateLabel(strip, 11, { 0.97, 0.44, 0.44, 1 }, "CENTER")
    fireText:SetPoint("LEFT", xpText, "RIGHT", 4, 0)
    fireText:SetWidth(86)
    fireText:SetText("无营火")
    self.fireText = fireText

    local honorText = CreateLabel(strip, 11, { 0.83, 0.66, 0.33, 1 }, "RIGHT")
    honorText:SetPoint("LEFT", fireText, "RIGHT", 4, 0)
    honorText:SetPoint("RIGHT", strip, "RIGHT", -8, 0)
    honorText:SetText("今日公益帮助 0 人")
    self.honorStripText = honorText
end

function MainFrame:BuildTabBar(f)
    local defs = {
        { id = "camp",     label = "我的营地" },
        { id = "radar",    label = "公会&好友" },
        { id = "buffs",    label = "营地Buff" },
        { id = "settings", label = "公益设置" },
    }
    local tabW = 102
    for i, d in ipairs(defs) do
        local btn = CreateActionButton(f, nil, tabW, 26, d.label, false)
        btn:SetPoint("TOPLEFT", f, "TOPLEFT", 6 + (i - 1) * (tabW + 5), -82)
        btn:SetScript("OnClick", function()
            self:SelectTab(d.id)
        end)
        self.tabs[d.id] = btn
    end
end

local function CreatePageFrame(parent)
    local p = _G.CreateFrame("Frame", nil, parent, BackdropTemplate())
    p:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, -112)
    p:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -6, 6)
    Compat.ApplyBackdrop(p, { 0.10, 0.10, 0.12, 0.92 }, BORDER_SUBTLE)
    p:Hide()
    return p
end

-- ---------------------------------------------------------------------------
-- Tab 1: 我的营地
-- ---------------------------------------------------------------------------

function MainFrame:BuildCampPage(f)
    local page = CreatePageFrame(f)
    self.pages.camp = page

    -- Quick Action Bar (4 buttons)
    local fireBtn = CreateActionButton(page, nil, 96, 26, "放营火", true)
    fireBtn:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -8)
    Compat.ConfigureSecureClicks(fireBtn)
    fireBtn._tooltipFn = function(btn)
        if _G.GameTooltip then
            local act = State.runtime.campfireAction
            _G.GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
            _G.GameTooltip:AddLine("合规一键放营火", 0.83, 0.66, 0.33)
            _G.GameTooltip:AddLine("当前方案：" .. (act and act.label or "未就绪"), 0.9, 0.9, 0.9)
            _G.GameTooltip:AddLine("支持 /cb fire 自定义与 /cb bindfire 快捷键", 0.65, 0.68, 0.72)
            _G.GameTooltip:Show()
        end
    end
    ns.CampStatus:RegisterSecureCampfireButton(fireBtn)
    self.fireActionBtn = fireBtn

    local markBtn = CreateActionButton(page, nil, 86, 26, "标大饼", true)
    markBtn:SetPoint("LEFT", fireBtn, "RIGHT", 6, 0)
    Compat.ConfigureSecureClicks(markBtn)
    markBtn._tooltipFn = function(btn)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
            _G.GameTooltip:AddLine("合规自身标记", 0.83, 0.66, 0.33)
            _G.GameTooltip:AddLine("左键：自身标大饼 (/tm [@player] !2)", 0.9, 0.9, 0.9)
            _G.GameTooltip:AddLine("右键：清除自身标记 (/tm [@player] 0)", 0.9, 0.9, 0.9)
            _G.GameTooltip:Show()
        end
    end
    ns.CampStatus:RegisterSecureSelfMarkButton(markBtn)
    self.markActionBtn = markBtn

    local announceBtn = CreateActionButton(page, nil, 114, 26, "发公会公告", false)
    announceBtn:SetPoint("LEFT", markBtn, "RIGHT", 6, 0)
    if type(announceBtn.RegisterForClicks) == "function" then
        announceBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    announceBtn:SetScript("OnClick", function(_, mouseBtn)
        if mouseBtn == "RightButton" and State.settings.allowPublic then
            ns.FreeHost:SendHostAnnouncement("YELL")
        else
            ns.FreeHost:SendHostAnnouncement("GUILD")
        end
    end)
    announceBtn._tooltipFn = function(btn)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
            _G.GameTooltip:AddLine("发送公益营地公告", 0.83, 0.66, 0.33)
            _G.GameTooltip:AddLine("左键：发往公会频道", 0.9, 0.9, 0.9)
            _G.GameTooltip:AddLine("右键：发往大喊频道（需先开启全员公益）", 0.9, 0.9, 0.9)
            _G.GameTooltip:Show()
        end
    end
    self.announceBtn = announceBtn

    local learnBtn = CreateActionButton(page, nil, 86, 26, "采光环", false)
    learnBtn:SetPoint("LEFT", announceBtn, "RIGHT", 6, 0)
    learnBtn:SetScript("OnClick", function()
        ns.CampStatus:LearnPlayerAuras()
    end)

    -- Party Rotation Section (4 rows)
    local partyHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    partyHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -42)
    partyHdr:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -42)
    partyHdr:SetText("当前小队轮换（最多 4 名客人）")
    self.partyHdr = partyHdr

    self.partyRows = {}
    for i = 1, 4 do
        local row = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
        row:SetHeight(26)
        row:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -60 - (i - 1) * 28)
        row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -60 - (i - 1) * 28)
        Compat.ApplyBackdrop(row, BG_CARD, BORDER_SUBTLE)

        local nameLbl = CreateLabel(row, 11, { 0.92, 0.93, 0.95, 1 }, "LEFT")
        nameLbl:SetPoint("LEFT", row, "LEFT", 8, 0)
        nameLbl:SetWidth(160)

        local stLbl = CreateLabel(row, 11, { 0.61, 0.64, 0.69, 1 }, "LEFT")
        stLbl:SetPoint("LEFT", nameLbl, "RIGHT", 6, 0)
        stLbl:SetWidth(168)

        local protBtn = CreateActionButton(row, nil, 24, 20, "保", false)
        protBtn:SetPoint("RIGHT", row, "RIGHT", -32, 0)
        protBtn:SetScript("OnClick", function()
            if row._memberKey then
                State:ToggleProtected(row._memberKey, row._memberName)
            end
        end)

        local kickBtn = CreateActionButton(row, nil, 24, 20, "踢", false)
        kickBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        kickBtn:SetScript("OnClick", function()
            if row._memberKey then
                ns.FreeHost:ManualKick(row._memberKey)
            end
        end)

        row.nameLbl = nameLbl
        row.stLbl = stLbl
        row.protBtn = protBtn
        row.kickBtn = kickBtn
        self.partyRows[i] = row
    end

    -- Queue Section + Manual Re-invite ("补组")
    local queueHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    queueHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -178)
    queueHdr:SetWidth(116)
    queueHdr:SetText("排队等待 (0)")
    self.queueHdr = queueHdr

    local clearQBtn = CreateActionButton(page, nil, 58, 20, "清排队", false)
    clearQBtn:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -175)
    clearQBtn:SetScript("OnClick", function()
        ns.FreeHost:ClearQueue()
    end)

    local reinviteBtn = CreateActionButton(page, nil, 46, 20, "补组", false)
    reinviteBtn:SetPoint("RIGHT", clearQBtn, "LEFT", -6, 0)

    local reinviteBox = _G.CreateFrame("EditBox", nil, page, BackdropTemplate())
    reinviteBox:SetSize(128, 20)
    reinviteBox:SetPoint("RIGHT", reinviteBtn, "LEFT", -4, 0)
    reinviteBox:SetAutoFocus(false)
    if type(reinviteBox.SetFontObject) == "function" then
        reinviteBox:SetFontObject("ChatFontNormal")
    end
    if type(reinviteBox.SetScript) == "function" then
        reinviteBox:SetScript("OnEscapePressed", function(eb) if type(eb.ClearFocus) == "function" then eb:ClearFocus() end end)
        reinviteBox:SetScript("OnEnterPressed", function(eb)
            if type(eb.ClearFocus) == "function" then eb:ClearFocus() end
            reinviteBtn:Click("LeftButton")
        end)
    end
    Compat.ApplyBackdrop(reinviteBox, { 0.06, 0.06, 0.08, 1 }, BORDER_SUBTLE)
    self.reinviteBox = reinviteBox

    reinviteBtn:SetScript("OnClick", function()
        local target = Compat.Trim(reinviteBox:GetText())
        if target == "" and type(_G.UnitExists) == "function" and _G.UnitExists("target") then
            local isPlayer = true
            if type(_G.UnitIsPlayer) == "function" then
                local okP, res = pcall(_G.UnitIsPlayer, "target")
                isPlayer = okP and Compat.SafeBoolean(res, false) or false
            end
            if isPlayer then
                target = Compat.GetUnitFullName("target") or ""
            end
        end
        if target ~= "" then
            ns.FreeHost:ManualInvite(target)
            reinviteBox:SetText("")
        else
            Compat.Print("请输入玩家名或先选中玩家目标后再点击「补组」。")
        end
    end)
    self.reinviteBtn = reinviteBtn

    local queueBox = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
    queueBox:SetHeight(64)
    queueBox:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -198)
    queueBox:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -198)
    Compat.ApplyBackdrop(queueBox, BG_CARD, BORDER_SUBTLE)

    self.queueRows = {}
    for i = 1, 3 do
        local qr = _G.CreateFrame("Frame", nil, queueBox)
        qr:SetHeight(18)
        qr:SetPoint("TOPLEFT", queueBox, "TOPLEFT", 6, -4 - (i - 1) * 19)
        qr:SetPoint("TOPRIGHT", queueBox, "TOPRIGHT", -6, -4 - (i - 1) * 19)
        local txt = CreateLabel(qr, 11, { 0.88, 0.89, 0.92, 1 }, "LEFT")
        txt:SetPoint("LEFT", qr, "LEFT", 2, 0)
        txt:SetPoint("RIGHT", qr, "RIGHT", -30, 0)
        local delBtn = CreateActionButton(qr, nil, 24, 16, "删", false)
        delBtn:SetPoint("RIGHT", qr, "RIGHT", 0, 0)
        delBtn:SetScript("OnClick", function()
            if qr._qKey then
                ns.FreeHost:RemoveFromQueue(qr._qKey)
            end
        end)
        qr.txt = txt
        qr.delBtn = delBtn
        self.queueRows[i] = qr
    end

    -- Account Alts Cooldown Section
    local altHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    altHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -270)
    altHdr:SetWidth(240)
    altHdr:SetText("全账号小号冷却（就绪优先）")
    self.altHdr = altHdr

    local nextBtn = CreateActionButton(page, nil, 24, 20, ">", false)
    nextBtn:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -267)
    nextBtn:SetScript("OnClick", function()
        self.altsPage = self.altsPage + 1
        self:RefreshCampPage()
    end)
    self.altsNextBtn = nextBtn

    local pageLbl = CreateLabel(page, 11, { 0.78, 0.80, 0.84, 1 }, "CENTER")
    pageLbl:SetPoint("RIGHT", nextBtn, "LEFT", -4, 0)
    pageLbl:SetWidth(38)
    pageLbl:SetText("1/1")
    self.altsPageLbl = pageLbl

    local prevBtn = CreateActionButton(page, nil, 24, 20, "<", false)
    prevBtn:SetPoint("RIGHT", pageLbl, "LEFT", -4, 0)
    prevBtn:SetScript("OnClick", function()
        self.altsPage = max(1, self.altsPage - 1)
        self:RefreshCampPage()
    end)
    self.altsPrevBtn = prevBtn

    self.altRows = {}
    for i = 1, ALTS_PER_PAGE do
        local row = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
        row:SetHeight(28)
        row:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -292 - (i - 1) * 31)
        row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -292 - (i - 1) * 31)
        Compat.ApplyBackdrop(row, BG_CARD, BORDER_SUBTLE)

        local nameLbl = CreateLabel(row, 11, { 0.92, 0.93, 0.95, 1 }, "LEFT")
        nameLbl:SetPoint("LEFT", row, "LEFT", 6, 0)
        nameLbl:SetWidth(124)

        local infoLbl = CreateLabel(row, 10, { 0.80, 0.82, 0.86, 1 }, "LEFT")
        infoLbl:SetPoint("LEFT", nameLbl, "RIGHT", 4, 0)
        infoLbl:SetPoint("RIGHT", row, "RIGHT", -32, 0)

        local delBtn = CreateActionButton(row, nil, 24, 20, "删", false)
        delBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        delBtn:SetScript("OnClick", function()
            if row._charKey then
                ns.CampStatus:RemoveAlt(row._charKey)
            end
        end)

        row.nameLbl = nameLbl
        row.infoLbl = infoLbl
        row.delBtn = delBtn
        self.altRows[i] = row
    end
end

-- ---------------------------------------------------------------------------
-- Tab 2: 公会 & 好友雷达
-- ---------------------------------------------------------------------------

function MainFrame:BuildRadarPage(f)
    local page = CreatePageFrame(f)
    self.pages.radar = page

    local refreshBtn = CreateActionButton(page, nil, 90, 24, "刷新雷达", false)
    refreshBtn:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -8)
    refreshBtn:SetScript("OnClick", function()
        ns.CampSync:SendPing(true)
    end)

    local privGuildBtn = CreateActionButton(page, nil, 118, 24, "公会共享:开", false)
    privGuildBtn:SetPoint("LEFT", refreshBtn, "RIGHT", 8, 0)
    privGuildBtn:SetScript("OnClick", function()
        State.settings.shareWithGuild = not State.settings.shareWithGuild
        State:Fire("SETTINGS_CHANGED")
    end)
    self.privGuildBtn = privGuildBtn

    local privFriendBtn = CreateActionButton(page, nil, 118, 24, "好友共享:开", false)
    privFriendBtn:SetPoint("LEFT", privGuildBtn, "RIGHT", 8, 0)
    privFriendBtn:SetScript("OnClick", function()
        State.settings.shareWithFriends = not State.settings.shareWithFriends
        State:Fire("SETTINGS_CHANGED")
    end)
    self.privFriendBtn = privFriendBtn

    local activeHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    activeHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -40)
    activeHdr:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -40)
    activeHdr:SetText("正在开放的营地（有空位优先）")
    self.activeCampHdr = activeHdr

    self.campRows = {}
    for i = 1, 5 do
        local row = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
        row:SetHeight(42)
        row:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -58 - (i - 1) * 45)
        row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -58 - (i - 1) * 45)
        Compat.ApplyBackdrop(row, BG_CARD, BORDER_SUBTLE)

        local topLbl = CreateLabel(row, 11, { 0.94, 0.95, 0.97, 1 }, "LEFT")
        topLbl:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -5)
        topLbl:SetPoint("TOPRIGHT", row, "TOPRIGHT", -106, -5)

        local subLbl = CreateLabel(row, 10, { 0.68, 0.72, 0.78, 1 }, "LEFT")
        subLbl:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 5)
        subLbl:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -106, 5)

        local navBtn = CreateActionButton(row, nil, 46, 24, "导航", false)
        navBtn:SetPoint("RIGHT", row, "RIGHT", -54, 0)
        navBtn:SetScript("OnClick", function()
            if row._senderKey then
                ns.CampSync:NavigateToCamp(row._senderKey)
            end
        end)

        local reqBtn = CreateActionButton(row, nil, 46, 24, "求组", false)
        reqBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        reqBtn:SetScript("OnClick", function()
            if row._senderKey then
                ns.CampSync:RequestJoinCamp(row._senderKey)
            end
        end)

        row.topLbl = topLbl
        row.subLbl = subLbl
        row.navBtn = navBtn
        row.reqBtn = reqBtn
        self.campRows[i] = row
    end

    local standbyHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    standbyHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -288)
    standbyHdr:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -288)
    standbyHdr:SetText("在线待命互助成员（帐篷 / 睡袋 / 专业）")
    self.standbyHdr = standbyHdr

    self.peerRows = {}
    for i = 1, 6 do
        local row = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
        row:SetHeight(23)
        row:EnableMouse(true)
        row:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -306 - (i - 1) * 25)
        row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -306 - (i - 1) * 25)
        Compat.ApplyBackdrop(row, BG_CARD, BORDER_SUBTLE)

        local lbl = CreateLabel(row, 10, { 0.88, 0.90, 0.94, 1 }, "LEFT")
        lbl:SetPoint("LEFT", row, "LEFT", 6, 0)
        lbl:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.lbl = lbl
        row:SetScript("OnEnter", function(selfRow)
            local p = selfRow._peer
            if p and _G.GameTooltip then
                _G.GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
                _G.GameTooltip:AddLine(Compat.ColorizeName(p.shortName, p.classFile), 0.95, 0.95, 0.97)
                _G.GameTooltip:AddDoubleLine("资深帐篷", p.tentReady and "已就绪" or Compat.FormatDurationCN(p.tentRemainSec),
                    0.78, 0.80, 0.85, p.tentReady and 0.29 or 0.98, p.tentReady and 0.87 or 0.75, p.tentReady and 0.50 or 0.14)
                local bagStr = p.hasBag and (p.bagReady and "已就绪" or Compat.FormatDurationCN(p.bagRemainSec)) or "未拥有"
                _G.GameTooltip:AddDoubleLine("舒适睡袋", bagStr, 0.78, 0.80, 0.85, 0.9, 0.9, 0.9)
                local profs = ns.BuffAdvisor:DecodeProfMask(p.profMask)
                _G.GameTooltip:AddLine("可提供专业：" .. (#profs > 0 and tconcat(profs, "、") or "暂无"), 0.38, 0.78, 0.98, true)
                _G.GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function()
            if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
                _G.GameTooltip:Hide()
            end
        end)
        self.peerRows[i] = row
    end
end

-- ---------------------------------------------------------------------------
-- Tab 3: 营地 Buff 图鉴 (14 项)
-- ---------------------------------------------------------------------------

function MainFrame:BuildBuffsPage(f)
    local page = CreatePageFrame(f)
    self.pages.buffs = page

    local expHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    expHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -8)
    expHdr:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -8)
    expHdr:SetText("经验核心 4 件套")

    self.buffCards = {}
    local expIdx = 0
    local profIdx = 0
    local cardW = 200

    for _, entry in ipairs(ns.BuffAdvisor.CATALOG) do
        local card = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
        card:EnableMouse(true)
        Compat.ApplyBackdrop(card, BG_CARD, BORDER_SUBTLE)

        if entry.group == "EXP" then
            local col = expIdx % 2
            local r = floor(expIdx / 2)
            card:SetSize(cardW, 42)
            card:SetPoint("TOPLEFT", page, "TOPLEFT", 8 + col * (cardW + 8), -26 - r * 46)
            expIdx = expIdx + 1
        else
            local col = profIdx % 2
            local r = floor(profIdx / 2)
            card:SetSize(cardW, 42)
            card:SetPoint("TOPLEFT", page, "TOPLEFT", 8 + col * (cardW + 8), -142 - r * 46)
            profIdx = profIdx + 1
        end

        local nameLbl = CreateLabel(card, 11, { 0.95, 0.95, 0.97, 1 }, "LEFT")
        nameLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 6, -5)
        nameLbl:SetWidth(116)
        nameLbl:SetText(entry.name)

        local stLbl = CreateLabel(card, 10, { 0.61, 0.64, 0.69, 1 }, "RIGHT")
        stLbl:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -5)
        stLbl:SetWidth(72)
        stLbl:SetText("[未获]")

        local effLbl = CreateLabel(card, 10, { 0.72, 0.75, 0.80, 1 }, "LEFT")
        effLbl:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 6, 5)
        effLbl:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -6, 5)
        effLbl:SetText(entry.shortEffect)

        card._entry = entry
        card:SetScript("OnEnter", function(selfCard)
            if _G.GameTooltip then
                local e = selfCard._entry
                _G.GameTooltip:SetOwner(selfCard, "ANCHOR_RIGHT")
                _G.GameTooltip:AddLine(e.name, 0.83, 0.66, 0.33)
                _G.GameTooltip:AddLine("物件：" .. e.tiers, 0.9, 0.9, 0.9, true)
                _G.GameTooltip:AddLine("效果：" .. e.effect, 0.29, 0.87, 0.50, true)
                _G.GameTooltip:AddLine("规则：" .. e.rule, 0.22, 0.74, 0.97, true)
                _G.GameTooltip:Show()
            end
        end)
        card:SetScript("OnLeave", function()
            if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
                _G.GameTooltip:Hide()
            end
        end)

        card.nameLbl = nameLbl
        card.stLbl = stLbl
        card.effLbl = effLbl
        self.buffCards[entry.key] = card
    end

    local profHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    profHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -124)
    profHdr:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -124)
    profHdr:SetText("9 大专业属性 Buff & 工程设施（悬停看 1/2/3 阶详情）")

    -- Bottom gap callout bar
    local summaryLbl = CreateLabel(page, 11, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    summaryLbl:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 10, 14)
    summaryLbl:SetWidth(160)
    summaryLbl:SetText("专业 Buff：0/9")
    self.buffSummaryLbl = summaryLbl

    local partyCallBtn = CreateActionButton(page, nil, 112, 26, "发缺口到小队", false)
    partyCallBtn:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -126, 8)
    partyCallBtn:SetScript("OnClick", function()
        ns.BuffAdvisor:AnnounceMissingBuffs("PARTY")
    end)

    local guildCallBtn = CreateActionButton(page, nil, 112, 26, "发缺口到公会", false)
    guildCallBtn:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -8, 8)
    guildCallBtn:SetScript("OnClick", function()
        ns.BuffAdvisor:AnnounceMissingBuffs("GUILD")
    end)
end

-- ---------------------------------------------------------------------------
-- Tab 4: 公益设置
-- ---------------------------------------------------------------------------

function MainFrame:BuildSettingsPage(f)
    local page = CreatePageFrame(f)
    self.pages.settings = page

    local leftHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    leftHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -6)
    leftHdr:SetWidth(190)
    leftHdr:SetText("免费公益接待规则")

    local rightHdr = CreateLabel(page, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    rightHdr:SetPoint("TOPLEFT", page, "TOPLEFT", 214, -6)
    rightHdr:SetWidth(190)
    rightHdr:SetText("同步隐私与界面选项")

    local leftDefs = {
        { "允许公会成员",          function() return State.settings.allowGuild end,             function(v) State.settings.allowGuild = v end },
        { "允许好友与战网好友",    function() return State.settings.allowFriends end,           function(v) State.settings.allowFriends = v end },
        { "允许所有人公益参与",    function() return State.settings.allowPublic end,            function(v) State.settings.allowPublic = v end },
        { "监听公会口令",          function() return State.settings.channels.GUILD end,         function(v) State.settings.channels.GUILD = v end },
        { "监听密语口令",          function() return State.settings.channels.WHISPER end,       function(v) State.settings.channels.WHISPER = v end },
        { "监听说频道口令",        function() return State.settings.channels.SAY end,           function(v) State.settings.channels.SAY = v end },
        { "无营火自动暂停接待",    function() return State.settings.requireCampfireForHost end, function(v) State.settings.requireCampfireForHost = v end },
        { "完结后延迟自动腾位",    function() return State.settings.autoKickOnComplete end,     function(v) State.settings.autoKickOnComplete = v end },
        { "腾位前发送友好密语",    function() return State.settings.whisperOnKick end,          function(v) State.settings.whisperOnKick = v end },
        { "保护好友公会不自动踢",  function() return State.settings.protectFriendsAndGuild end, function(v) State.settings.protectFriendsAndGuild = v end },
        { "放帐篷自动发公会公告",  function() return State.settings.autoAnnounceGuildOnTent end, function(v) State.settings.autoAnnounceGuildOnTent = v end },
    }

    local rightDefs = {
        { "向公会共享营地冷却",    function() return State.settings.shareWithGuild end,         function(v) State.settings.shareWithGuild = v end },
        { "向好友共享营地冷却",    function() return State.settings.shareWithFriends end,       function(v) State.settings.shareWithFriends = v end },
        { "显示新营地轻提醒",      function() return State.settings.showCampToast end,          function(v) State.settings.showCampToast = v end },
        { "战斗中屏蔽新营地提醒",  function() return State.settings.muteToastInCombat end,      function(v) State.settings.muteToastInCombat = v end },
        { "副本中屏蔽新营地提醒",  function() return State.settings.muteToastInInstance end,    function(v) State.settings.muteToastInInstance = v end },
        { "显示桌面迷你状态条",    function() return State.settings.showMiniHud end,            function(v) State.settings.showMiniHud = v; if ns.MiniHud then ns.MiniHud:ApplyVisibility() end end },
        { "锁定迷你状态条位置",    function() return State.settings.miniHudLocked end,          function(v) State.settings.miniHudLocked = v end },
        { "2分/1分自动队内提醒",   function() return State.settings.partyCountdownWarn end,     function(v) State.settings.partyCountdownWarn = v end },
        { "提示音效",              function() return State.settings.soundAlert end,             function(v) State.settings.soundAlert = v end },
        { "放帐篷自动弹出主面板",  function() return State.settings.autoShowUIOnTent end,       function(v) State.settings.autoShowUIOnTent = v end },
        { "自动识别放置帐篷",      function() return State.settings.autoStartOnTent end,        function(v) State.settings.autoStartOnTent = v end },
    }

    self.settingChecks = {}
    for i, def in ipairs(leftDefs) do
        local cb = CreateCheckbox(page, def[1], def[2], def[3])
        cb:SetSize(194, 19)
        cb:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -22 - (i - 1) * 20)
        tinsert(self.settingChecks, cb)
    end
    for i, def in ipairs(rightDefs) do
        local cb = CreateCheckbox(page, def[1], def[2], def[3])
        cb:SetSize(194, 19)
        cb:SetPoint("TOPLEFT", page, "TOPLEFT", 214, -22 - (i - 1) * 20)
        tinsert(self.settingChecks, cb)
    end

    -- Smart Tent Reminder Controls Box (y = 246..300)
    local remBox = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
    remBox:SetHeight(54)
    remBox:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -246)
    remBox:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -246)
    Compat.ApplyBackdrop(remBox, BG_CARD, BORDER_GOLD)

    local remEnableCb = CreateCheckbox(remBox, "吃帐篷提醒",
        function() return State.settings.reminderEnabled ~= false end,
        function(v)
            State.settings.reminderEnabled = v
            if ns.TentReminder then
                if v then ns.TentReminder:ClearMute() else ns.TentReminder:Evaluate() end
            end
        end)
    remEnableCb:SetSize(96, 20)
    remEnableCb:SetPoint("TOPLEFT", remBox, "TOPLEFT", 6, -5)
    tinsert(self.settingChecks, remEnableCb)

    local remCapBtn = CreateActionButton(remBox, nil, 72, 20, "上限:20%", false)
    remCapBtn:SetPoint("LEFT", remEnableCb, "RIGHT", 4, 0)
    remCapBtn:SetScript("OnClick", function()
        local nextCap = (State.settings.reminderTentCapPct == 5) and 20 or 5
        if ns.TentReminder then ns.TentReminder:SetTentCapPct(nextCap) end
    end)
    self.remCapBtn = remCapBtn

    local remThrBtn = CreateActionButton(remBox, nil, 86, 20, "阈值:耗尽0%", false)
    remThrBtn:SetPoint("LEFT", remCapBtn, "RIGHT", 4, 0)
    remThrBtn:SetScript("OnClick", function()
        if ns.TentReminder then ns.TentReminder:CycleThreshold() end
    end)
    self.remThrBtn = remThrBtn

    local remPrevBtn = CreateActionButton(remBox, nil, 56, 20, "预览12s", false)
    remPrevBtn:SetPoint("LEFT", remThrBtn, "RIGHT", 4, 0)
    remPrevBtn:SetScript("OnClick", function()
        if ns.TentReminder then ns.TentReminder:Preview(12) end
    end)

    local remClearBtn = CreateActionButton(remBox, nil, 56, 20, "清静默", false)
    remClearBtn:SetPoint("LEFT", remPrevBtn, "RIGHT", 4, 0)
    remClearBtn:SetScript("OnClick", function()
        if ns.TentReminder then ns.TentReminder:ClearMute() end
    end)

    local remBagCb = CreateCheckbox(remBox, "监控睡袋(+3%)",
        function() return State.settings.reminderWatchSleepBag == true end,
        function(v) State.settings.reminderWatchSleepBag = v; if ns.TentReminder then ns.TentReminder:Evaluate() end end)
    remBagCb:SetSize(112, 20)
    remBagCb:SetPoint("BOTTOMLEFT", remBox, "BOTTOMLEFT", 6, 5)
    tinsert(self.settingChecks, remBagCb)

    local remFoodCb = CreateCheckbox(remBox, "监控食物(+5%)",
        function() return State.settings.reminderWatchFoodBuff == true end,
        function(v) State.settings.reminderWatchFoodBuff = v; if ns.TentReminder then ns.TentReminder:Evaluate() end end)
    remFoodCb:SetSize(112, 20)
    remFoodCb:SetPoint("LEFT", remBagCb, "RIGHT", 4, 0)
    tinsert(self.settingChecks, remFoodCb)

    local remModeBtn = CreateActionButton(remBox, nil, 76, 20, "模式:提醒", false)
    remModeBtn:SetPoint("LEFT", remFoodCb, "RIGHT", 4, 0)
    remModeBtn:SetScript("OnClick", function()
        State.settings.reminderDisplayMode = (State.settings.reminderDisplayMode == "always") and "remind" or "always"
        if ns.TentReminder then ns.TentReminder:Evaluate() end
        State:Fire("SETTINGS_CHANGED")
    end)
    self.remModeBtn = remModeBtn

    local remCombatBtn = CreateActionButton(remBox, nil, 76, 20, "战中隐:开", false)
    remCombatBtn:SetPoint("LEFT", remModeBtn, "RIGHT", 4, 0)
    remCombatBtn:SetScript("OnClick", function()
        State.settings.reminderHideInCombat = not (State.settings.reminderHideInCombat ~= false)
        if ns.TentReminder then ns.TentReminder:Evaluate() end
        State:Fire("SETTINGS_CHANGED")
    end)
    self.remCombatBtn = remCombatBtn

    -- Keyword & numeric settings
    local kwLbl = CreateLabel(page, 11, { 0.85, 0.87, 0.90, 1 }, "LEFT")
    kwLbl:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -308)
    kwLbl:SetWidth(70)
    kwLbl:SetText("免费口令:")

    local function WireEditBoxKeys(eb)
        if type(eb.SetScript) == "function" then
            eb:SetScript("OnEscapePressed", function(b) if type(b.ClearFocus) == "function" then b:ClearFocus() end end)
            eb:SetScript("OnEnterPressed", function(b) if type(b.ClearFocus) == "function" then b:ClearFocus() end end)
        end
    end

    local kwBox = _G.CreateFrame("EditBox", nil, page, BackdropTemplate())
    kwBox:SetSize(324, 22)
    kwBox:SetPoint("LEFT", kwLbl, "RIGHT", 4, 0)
    kwBox:SetAutoFocus(false)
    if type(kwBox.SetFontObject) == "function" then
        kwBox:SetFontObject("ChatFontNormal")
    end
    WireEditBoxKeys(kwBox)
    Compat.ApplyBackdrop(kwBox, { 0.06, 0.06, 0.08, 1 }, BORDER_SUBTLE)
    self.kwBox = kwBox

    local numLbl = CreateLabel(page, 11, { 0.85, 0.87, 0.90, 1 }, "LEFT")
    numLbl:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -336)
    numLbl:SetWidth(94)
    numLbl:SetText("停组秒 / 腾位秒:")

    local cutoffBox = _G.CreateFrame("EditBox", nil, page, BackdropTemplate())
    cutoffBox:SetSize(52, 22)
    cutoffBox:SetPoint("LEFT", numLbl, "RIGHT", 4, 0)
    cutoffBox:SetAutoFocus(false)
    if type(cutoffBox.SetFontObject) == "function" then cutoffBox:SetFontObject("ChatFontNormal") end
    WireEditBoxKeys(cutoffBox)
    Compat.ApplyBackdrop(cutoffBox, { 0.06, 0.06, 0.08, 1 }, BORDER_SUBTLE)
    self.cutoffBox = cutoffBox

    local kickBox = _G.CreateFrame("EditBox", nil, page, BackdropTemplate())
    kickBox:SetSize(52, 22)
    kickBox:SetPoint("LEFT", cutoffBox, "RIGHT", 8, 0)
    kickBox:SetAutoFocus(false)
    if type(kickBox.SetFontObject) == "function" then kickBox:SetFontObject("ChatFontNormal") end
    WireEditBoxKeys(kickBox)
    Compat.ApplyBackdrop(kickBox, { 0.06, 0.06, 0.08, 1 }, BORDER_SUBTLE)
    self.kickBox = kickBox

    local saveBtn = CreateActionButton(page, nil, 84, 22, "保存参数", false)
    saveBtn:SetPoint("LEFT", kickBox, "RIGHT", 12, 0)
    saveBtn:SetScript("OnClick", function()
        local kw = Compat.Trim(kwBox:GetText())
        if kw ~= "" then
            State.settings.inviteKeywords = kw
        end
        local cut = tonumber(cutoffBox:GetText())
        if cut and cut >= 0 and cut <= 600 then
            State.settings.stopInviteRemainSec = floor(cut)
        end
        local kd = tonumber(kickBox:GetText())
        if kd and kd >= 0 and kd <= 30 then
            State.settings.kickDelaySec = floor(kd)
        end
        Compat.Print("已保存公益接待参数设置。")
        State:Fire("SETTINGS_CHANGED")
    end)

    local resetPosBtn = CreateActionButton(page, nil, 90, 22, "重置位置", false)
    resetPosBtn:SetPoint("LEFT", saveBtn, "RIGHT", 6, 0)
    resetPosBtn:SetScript("OnClick", function()
        State.settings.uiPoint = { "CENTER", "UIParent", "CENTER", 260, 40 }
        State.settings.miniHudPoint = { "CENTER", "UIParent", "CENTER", 0, -220 }
        State.settings.reminderPoint = { "TOP", "UIParent", "TOP", 0, -138 }
        self:RestorePosition()
        if ns.MiniHud then
            ns.MiniHud:RestorePosition()
        end
        if ns.ReminderBanner then
            ns.ReminderBanner:RestorePosition()
        end
        Compat.Print("已重置主面板、迷你浮条与吃帐篷提醒条默认位置。")
    end)

    -- Honor Card
    local honorBox = _G.CreateFrame("Frame", nil, page, BackdropTemplate())
    honorBox:SetHeight(52)
    honorBox:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -366)
    honorBox:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -366)
    Compat.ApplyBackdrop(honorBox, BG_CARD, BORDER_GOLD)

    local honorTitle = CreateLabel(honorBox, 12, { 0.83, 0.66, 0.33, 1 }, "LEFT")
    honorTitle:SetPoint("TOPLEFT", honorBox, "TOPLEFT", 10, -7)
    honorTitle:SetPoint("TOPRIGHT", honorBox, "TOPRIGHT", -10, -7)
    honorTitle:SetText("公益驿站荣誉统计（100% 免费互助）")

    local honorDetail = CreateLabel(honorBox, 11, { 0.92, 0.94, 0.96, 1 }, "LEFT")
    honorDetail:SetPoint("BOTTOMLEFT", honorBox, "BOTTOMLEFT", 10, 8)
    honorDetail:SetPoint("BOTTOMRIGHT", honorBox, "BOTTOMRIGHT", -10, 8)
    self.honorDetailLbl = honorDetail

    local bindHint = CreateLabel(page, 10, { 0.65, 0.68, 0.74, 1 }, "LEFT")
    bindHint:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 10, 12)
    bindHint:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -10, 12)
    bindHint:SetText("快捷：/cb bindfire <按键> | /cb fire <物品> | /cb remind 预览吃帐篷提醒")
end

-- ---------------------------------------------------------------------------
-- Tab Switching & Refresh
-- ---------------------------------------------------------------------------

function MainFrame:SelectTab(tabId)
    if not self.pages[tabId] then
        tabId = "camp"
    end
    -- pages.camp contains SecureActionButtonTemplate buttons; hiding/showing it during combat is protected
    if Compat.InCombat() and (self.activeTab == "camp" or tabId == "camp") and tabId ~= self.activeTab then
        Compat.Print("战斗中暂不可切出/切回含安全按钮的「我的营地」页，脱战后即可切换。")
        return
    end
    self.activeTab = tabId
    for id, page in pairs(self.pages) do
        if id == tabId then
            page:Show()
        else
            page:Hide()
        end
    end
    for id, btn in pairs(self.tabs) do
        if id == tabId then
            btn._activeBg = BG_BTN_ACTIVE
            btn._activeBorder = BORDER_GOLD
            Compat.ApplyBackdrop(btn, BG_BTN_ACTIVE, BORDER_GOLD)
            btn.label:SetTextColor(1, 0.88, 0.55, 1)
        else
            btn._activeBg = BG_BTN
            btn._activeBorder = BORDER_SUBTLE
            Compat.ApplyBackdrop(btn, BG_BTN, BORDER_SUBTLE)
            btn.label:SetTextColor(0.85, 0.86, 0.89, 1)
        end
    end
    if tabId == "settings" then
        self:SyncSettingsInputs()
    end
    self:Refresh()
end

function MainFrame:Refresh()
    if not self.frame then
        return
    end
    self:RefreshHeaderAndStrip()
    if self.activeTab == "camp" then
        self:RefreshCampPage()
    elseif self.activeTab == "radar" then
        self:RefreshRadarPage()
    elseif self.activeTab == "buffs" then
        self:RefreshBuffsPage()
    elseif self.activeTab == "settings" then
        self:RefreshSettingsPage()
    end
end

function MainFrame:RefreshHeaderAndStrip()
    local label, stateCode = ns.CampStatus:GetSessionStateLabel()
    self.statusBadge:SetText(label)
    if stateCode == "ACTIVE" then
        self.statusBadge:SetTextColor(0.29, 0.87, 0.50, 1)
        self.ctrlBtn.label:SetText("暂停接待")
    elseif stateCode == "PAUSED" then
        self.statusBadge:SetTextColor(0.98, 0.75, 0.14, 1)
        self.ctrlBtn.label:SetText("恢复接待")
    elseif stateCode == "CUTOFF" then
        self.statusBadge:SetTextColor(0.98, 0.57, 0.24, 1)
        self.ctrlBtn.label:SetText("暂停接待")
    else
        self.statusBadge:SetTextColor(0.61, 0.64, 0.69, 1)
        self.ctrlBtn.label:SetText("开启接待")
    end

    local rt = State.runtime
    if rt.atMaxLevel then
        self.xpText:SetText("双倍 满级无需")
        self.xpText:SetTextColor(0.61, 0.64, 0.69, 1)
    elseif rt.restedOverflowRisk then
        self.xpText:SetText(format("双倍 %.0f%%/150%% [接近上限]", rt.restedPct))
        self.xpText:SetTextColor(0.98, 0.75, 0.14, 1)
    else
        self.xpText:SetText(format("双倍 %.0f%%/150%%", rt.restedPct))
        self.xpText:SetTextColor(0.38, 0.78, 0.98, 1)
    end

    if rt.hasCampfire then
        self.fireText:SetText("营火正常")
        self.fireText:SetTextColor(0.29, 0.87, 0.50, 1)
    else
        self.fireText:SetText("无营火")
        self.fireText:SetTextColor(0.97, 0.44, 0.44, 1)
    end

    local honor = State:GetHonorSummary()
    self.honorStripText:SetText(format("今日公益帮助 %d 人", honor.todayHelped))
end

function MainFrame:RefreshCampPage()
    -- Party rows
    local members = State.runtime.partyMembers or {}
    self.partyHdr:SetText(format("当前小队轮换（%d/4 名客人）", #members))
    for i = 1, 4 do
        local row = self.partyRows[i]
        local m = members[i]
        if m then
            row._memberKey = m.key
            row._memberName = m.name
            row.nameLbl:SetText(Compat.ColorizeName(m.shortName, m.classFile))
            if m.isProtected then
                row.stLbl:SetText(m.isComplete and "|cFF38BDF8已完成 [已保护]|r" or "|cFF38BDF8[已保护]|r")
                row.protBtn.label:SetText("保")
                row.protBtn._activeBg = BG_BTN_ACTIVE
                row.protBtn._activeBorder = BORDER_GOLD
                Compat.ApplyBackdrop(row.protBtn, BG_BTN_ACTIVE, BORDER_GOLD)
            else
                row.protBtn._activeBg = BG_BTN
                row.protBtn._activeBorder = BORDER_SUBTLE
                Compat.ApplyBackdrop(row.protBtn, BG_BTN, BORDER_SUBTLE)
                if m.pendingKick then
                    row.stLbl:SetText("|cFFFBBF24已完成 - 即将腾位|r")
                elseif m.isComplete then
                    row.stLbl:SetText("|cFF4ADE80已完成|r")
                elseif m.isResting then
                    row.stLbl:SetText("|cFFFBBF24烤火坐下中|r")
                else
                    row.stLbl:SetText("|cFF9CA3AF等待入座|r")
                end
            end
            row.protBtn:Show()
            row.kickBtn:Show()
        else
            row._memberKey = nil
            row._memberName = nil
            row.nameLbl:SetText("|cFF6B7280空位 #" .. i .. "|r")
            row.stLbl:SetText("")
            row.protBtn:Hide()
            row.kickBtn:Hide()
        end
    end

    -- Queue rows
    local q = State.runtime.queue or {}
    self.queueHdr:SetText(format("排队等待 (%d)", #q))
    for i = 1, 3 do
        local qr = self.queueRows[i]
        local entry = q[i]
        if entry then
            qr._qKey = entry.key
            qr.txt:SetText(format("%d. %s [%s]", i, entry.shortName, entry.source or "公益"))
            qr.delBtn:Show()
        else
            qr._qKey = nil
            qr.txt:SetText(i == 1 and "|cFF6B7280当前无人排队|r" or "")
            qr.delBtn:Hide()
        end
    end

    -- Account alts board (paginated)
    local alts = ns.CampStatus:GetSortedAlts()
    local totalPages = max(1, ceil(#alts / ALTS_PER_PAGE))
    if self.altsPage > totalPages then
        self.altsPage = totalPages
    end
    self.altsPageLbl:SetText(format("%d/%d", self.altsPage, totalPages))

    local startIdx = (self.altsPage - 1) * ALTS_PER_PAGE
    for i = 1, ALTS_PER_PAGE do
        local row = self.altRows[i]
        local alt = alts[startIdx + i]
        if alt then
            row._charKey = alt.charKey
            row.nameLbl:SetText(format("%s |cFF9CA3AF%d|r", Compat.ColorizeName(alt.shortName, alt.classFile), alt.level))
            local tentTxt = alt.tentReady and "|cFF4ADE80帐篷好|r" or ("帐篷:" .. Compat.FormatDurationCN(alt.tentRemainSec))
            local bagTxt = alt.hasBag
                and (alt.bagRemainSec <= 0 and "|cFF4ADE80睡袋好|r" or ("睡袋:" .. Compat.FormatDurationCN(alt.bagRemainSec)))
                or "|cFF6B7280无睡袋|r"
            row.infoLbl:SetText(format("%s | %s | 双倍%.0f%%", tentTxt, bagTxt, alt.restedPct))
            row.delBtn:Show()
            row:Show()
        else
            row._charKey = nil
            if i == 1 and #alts == 0 then
                row.nameLbl:SetText("|cFF6B7280暂无小号记录|r")
                row.infoLbl:SetText("")
                row.delBtn:Hide()
                row:Show()
            else
                row:Hide()
            end
        end
    end
end

function MainFrame:RefreshRadarPage()
    local gOn = State.settings.shareWithGuild == true
    local fOn = State.settings.shareWithFriends == true
    self.privGuildBtn.label:SetText("公会共享:" .. (gOn and "开" or "关"))
    self.privGuildBtn._activeBg = gOn and BG_BTN_ACTIVE or BG_BTN
    self.privGuildBtn._activeBorder = gOn and BORDER_GOLD or BORDER_SUBTLE
    Compat.ApplyBackdrop(self.privGuildBtn, self.privGuildBtn._activeBg, self.privGuildBtn._activeBorder)

    self.privFriendBtn.label:SetText("好友共享:" .. (fOn and "开" or "关"))
    self.privFriendBtn._activeBg = fOn and BG_BTN_ACTIVE or BG_BTN
    self.privFriendBtn._activeBorder = fOn and BORDER_GOLD or BORDER_SUBTLE
    Compat.ApplyBackdrop(self.privFriendBtn, self.privFriendBtn._activeBg, self.privFriendBtn._activeBorder)

    local camps = ns.CampSync:GetSortedActiveCamps()
    self.activeCampHdr:SetText(format("正在开放的营地（%d 个）", #camps))
    for i = 1, 5 do
        local row = self.campRows[i]
        local c = camps[i]
        if c then
            row._senderKey = c.senderKey
            local srcBadge = (c.source == "GUILD") and "|cFF4ADE80[公会]|r" or "|cFF38BDF8[好友]|r"
            local modeTxt = (c.hostMode == "OPEN") and "|cFF4ADE80开放|r"
                or ((c.hostMode == "PAUSED") and "|cFFFBBF24暂停|r" or "|cFF9CA3AF仅展示|r")
            row.topLbl:SetText(format("%s %s %s %s %d/%d",
                srcBadge, Compat.ColorizeName(c.shortName, c.classFile), modeTxt,
                Compat.FormatMMSS(c.remainSec), c.partyCnt or 1, c.maxCnt or 5))
            local tags = ns.BuffAdvisor:DecodeBuffMask(c.buffMask)
            local tagStr = #tags > 0 and (" | " .. tconcat(tags, "/")) or ""
            row.subLbl:SetText(format("%s (%.1f, %.1f)%s", c.zoneName, (c.x or 0) * 100, (c.y or 0) * 100, tagStr))
            row.navBtn:Show()
            row.reqBtn:Show()
            row:Show()
        else
            row._senderKey = nil
            if i == 1 and #camps == 0 then
                row.topLbl:SetText("|cFF6B7280当前公会和好友暂无活跃营地，点击「刷新雷达」探查|r")
                row.subLbl:SetText("")
                row.navBtn:Hide()
                row.reqBtn:Hide()
                row:Show()
            else
                row:Hide()
            end
        end
    end

    local peers = ns.CampSync:GetSortedStandbyPeers()
    self.standbyHdr:SetText(format("在线待命互助成员（%d 人）", #peers))
    for i = 1, 6 do
        local row = self.peerRows[i]
        local p = peers[i]
        if p then
            row._peer = p
            local src = (p.source == "GUILD") and "|cFF4ADE80[会]|r" or "|cFF38BDF8[友]|r"
            local tentTxt = p.tentReady and "|cFF4ADE80帐篷好|r" or ("帐篷:" .. Compat.FormatDurationCN(p.tentRemainSec))
            local bagTxt = p.hasBag and (p.bagReady and "|cFF4ADE80睡袋好|r" or ("睡袋:" .. Compat.FormatDurationCN(p.bagRemainSec))) or ""
            local profs = ns.BuffAdvisor:DecodeProfMask(p.profMask)
            local profStr = #profs > 0 and (" | " .. tconcat(profs, "/")) or ""
            row.lbl:SetText(format("%s %s %s %s%s", src, Compat.ColorizeName(p.shortName, p.classFile), tentTxt, bagTxt, profStr))
            row:Show()
        else
            row._peer = nil
            if i == 1 and #peers == 0 then
                row.lbl:SetText("|cFF6B7280暂无待命成员数据|r")
                row:Show()
            else
                row:Hide()
            end
        end
    end
end

function MainFrame:RefreshBuffsPage()
    local snap = State.runtime.buffSnapshot or ns.BuffAdvisor:ScanPlayerBuffs()
    for _, item in ipairs(snap.items) do
        local card = self.buffCards[item.key]
        if card then
            if item.status == "ACTIVE" then
                local remMin = item.remainSec > 0 and format(" %dm", ceil(item.remainSec / 60)) or ""
                card.stLbl:SetText("[已获]" .. remMin)
                card.stLbl:SetTextColor(0.29, 0.87, 0.50, 1)
                Compat.ApplyBackdrop(card, { 0.10, 0.20, 0.14, 0.94 }, { 0.29, 0.87, 0.50, 0.8 })
            elseif item.status == "CLASS_ALT" then
                card.stLbl:SetText("[职业替代]")
                card.stLbl:SetTextColor(0.22, 0.74, 0.97, 1)
                Compat.ApplyBackdrop(card, { 0.10, 0.17, 0.22, 0.94 }, { 0.22, 0.74, 0.97, 0.8 })
            elseif item.status == "FACILITY_OWNED" then
                card.stLbl:SetText("[可放置]")
                card.stLbl:SetTextColor(0.83, 0.66, 0.33, 1)
                Compat.ApplyBackdrop(card, BG_CARD, BORDER_GOLD)
            elseif item.status == "FACILITY" then
                card.stLbl:SetText("[设施]")
                card.stLbl:SetTextColor(0.68, 0.71, 0.76, 1)
                Compat.ApplyBackdrop(card, BG_CARD, BORDER_SUBTLE)
            else
                card.stLbl:SetText("[未获]")
                card.stLbl:SetTextColor(0.55, 0.58, 0.64, 1)
                Compat.ApplyBackdrop(card, BG_CARD, BORDER_SUBTLE)
            end
        end
    end
    self.buffSummaryLbl:SetText(format("专业 Buff：%d/%d（缺 %d 项）",
        snap.profCovered, snap.profTotal, #snap.missingProfEntries))
end

function MainFrame:SyncSettingsInputs()
    if self.kwBox and type(self.kwBox.HasFocus) == "function" and not self.kwBox:HasFocus() then
        self.kwBox:SetText(State.settings.inviteKeywords or "")
    end
    if self.cutoffBox and type(self.cutoffBox.HasFocus) == "function" and not self.cutoffBox:HasFocus() then
        self.cutoffBox:SetText(tostring(State.settings.stopInviteRemainSec or 90))
    end
    if self.kickBox and type(self.kickBox.HasFocus) == "function" and not self.kickBox:HasFocus() then
        self.kickBox:SetText(tostring(State.settings.kickDelaySec or 3))
    end
end

function MainFrame:RefreshSettingsPage()
    for _, cb in ipairs(self.settingChecks) do
        cb:RefreshState()
    end

    if self.remCapBtn then
        local cap = (State.settings.reminderTentCapPct == 5) and 5 or 20
        self.remCapBtn.label:SetText(format("上限:%d%%", cap))
    end
    if self.remThrBtn and ns.TentReminder then
        self.remThrBtn.label:SetText("阈值:" .. ns.TentReminder:GetThresholdLabel())
    end
    if self.remModeBtn then
        local always = State.settings.reminderDisplayMode == "always"
        self.remModeBtn.label:SetText(always and "模式:常驻" or "模式:提醒")
    end
    if self.remCombatBtn then
        local hideC = State.settings.reminderHideInCombat ~= false
        self.remCombatBtn.label:SetText(hideC and "战中隐:开" or "战中隐:关")
    end

    local h = State:GetHonorSummary()
    self.honorDetailLbl:SetText(format("今日帮助 %d 人 | 本周 %d 人 | 累计 %d 人 | 累计开摊 %d 场",
        h.todayHelped, h.weekHelped, h.totalHelped, h.totalSessions))
end

-- ---------------------------------------------------------------------------
-- Public Show / Hide / Toggle
-- ---------------------------------------------------------------------------

function MainFrame:Show(tabId)
    if Compat.InCombat() then
        self.pendingShow = true
        self.pendingTab = tabId
        Compat.Print("战斗中无法打开含安全按钮的主面板，脱战后将自动显示。")
        return
    end
    if not self.frame then
        self:Init()
    end
    if not self.frame then
        return
    end
    if tabId then
        self:SelectTab(tabId)
    else
        self:Refresh()
    end
    self.frame:Show()
end

function MainFrame:Hide()
    if not self.frame then
        return
    end
    if Compat.InCombat() then
        self.pendingShow = false
        Compat.Print("战斗中无法隐藏含安全按钮的主面板，脱战后将自动关闭。")
        return
    end
    self.frame:Hide()
end

function MainFrame:OnCombatEnd()
    if self.pendingShow == true then
        local tab = self.pendingTab
        self.pendingShow = nil
        self.pendingTab = nil
        self:Show(tab)
    elseif self.pendingShow == false then
        self.pendingShow = nil
        self.pendingTab = nil
        self:Hide()
    end
end

function MainFrame:Toggle()
    if not self.frame then
        if Compat.InCombat() then
            self.pendingShow = true
            Compat.Print("战斗中无法打开含安全按钮的主面板，脱战后将自动显示。")
            return
        end
        self:Init()
    end
    if not self.frame then
        return
    end
    if self.frame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end
