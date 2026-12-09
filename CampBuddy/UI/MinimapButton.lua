local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local cos = math.cos
local sin = math.sin
local rad = math.rad
local deg = math.deg
local atan2 = math.atan2
local format = string.format

MinimapButton.ICON_TEXTURE = 4624631 -- WoW Forever Senior Tent icon FileID
MinimapButton.RADIUS = 80
MinimapButton.button = nil

function MinimapButton:Init()
    if self.button or type(_G.CreateFrame) ~= "function" then
        return self.button
    end
    local parent = _G.Minimap or _G.UIParent
    local btn = _G.CreateFrame("Button", "CampBuddyMinimapButton", parent)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    if type(btn.SetFrameLevel) == "function" then
        btn:SetFrameLevel(8)
    end
    if type(btn.RegisterForClicks) == "function" then
        btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    if type(btn.RegisterForDrag) == "function" then
        btn:RegisterForDrag("LeftButton")
    end

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(22, 22)
    bg:SetPoint("CENTER", btn, "CENTER", 0, 0)
    if type(bg.SetColorTexture) == "function" then
        bg:SetColorTexture(0.08, 0.08, 0.10, 0.92)
    end

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    if type(icon.SetTexture) == "function" then
        icon:SetTexture(self.ICON_TEXTURE)
    end
    if type(icon.SetTexCoord) == "function" then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    if type(border.SetTexture) == "function" then
        border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    end

    btn.icon = icon
    btn:SetScript("OnClick", function(_, mouseBtn)
        if mouseBtn == "RightButton" then
            ns.CampStatus:ToggleSessionControl()
        else
            if ns.ToggleMainUI then
                ns:ToggleMainUI()
            end
        end
    end)

    btn:SetScript("OnDragStart", function(selfBtn)
        selfBtn._dragging = true
        selfBtn:SetScript("OnUpdate", function()
            if not selfBtn._dragging or not _G.Minimap or type(_G.GetCursorPosition) ~= "function" then
                return
            end
            local cx, cy = _G.GetCursorPosition()
            local scale = (type(_G.Minimap.GetEffectiveScale) == "function" and _G.Minimap:GetEffectiveScale()) or 1
            local mx, my = 0, 0
            if type(_G.Minimap.GetCenter) == "function" then
                mx, my = _G.Minimap:GetCenter()
            end
            if mx and my then
                local angle = deg(atan2((cy / scale) - my, (cx / scale) - mx))
                State.settings.minimapAngle = angle
                self:UpdatePosition()
            end
        end)
    end)

    btn:SetScript("OnDragStop", function(selfBtn)
        selfBtn._dragging = false
        selfBtn:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnEnter", function(selfBtn)
        self:ShowTooltip(selfBtn)
    end)

    btn:SetScript("OnLeave", function()
        if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
            _G.GameTooltip:Hide()
        end
    end)

    self.button = btn
    self:UpdatePosition()
    self:ApplyVisibility()

    State:RegisterCallback("SETTINGS_CHANGED", function()
        self:ApplyVisibility()
    end)

    return btn
end

function MinimapButton:UpdatePosition()
    if not self.button then
        return
    end
    local angle = Compat.SafeNumber(State.settings and State.settings.minimapAngle, 215) or 215
    local r = rad(angle)
    local x = cos(r) * self.RADIUS
    local y = sin(r) * self.RADIUS
    self.button:ClearAllPoints()
    self.button:SetPoint("CENTER", _G.Minimap or _G.UIParent, "CENTER", x, y)
end

function MinimapButton:ApplyVisibility()
    if not self.button then
        return
    end
    if State.settings and State.settings.showMinimapButton then
        self.button:Show()
    else
        self.button:Hide()
    end
end

function MinimapButton:ShowTooltip(owner)
    local tip = _G.GameTooltip
    if not tip or type(tip.SetOwner) ~= "function" then
        return
    end
    tip:SetOwner(owner, "ANCHOR_LEFT")
    tip:AddLine("CampBuddy · 露营管家", 0.83, 0.66, 0.33)

    local statusLabel = ns.CampStatus:GetSessionStateLabel()
    tip:AddDoubleLine("营地状态", statusLabel, 0.78, 0.80, 0.85, 0.29, 0.87, 0.50)

    local rt = State.runtime
    local xpTxt = rt.atMaxLevel and "满级" or format("%.0f%% / 150%%", rt.restedPct or 0)
    tip:AddDoubleLine("双倍经验", xpTxt, 0.78, 0.80, 0.85, 0.38, 0.78, 0.98)

    local fireTxt = rt.hasCampfire and "正常燃烧" or "未点燃"
    tip:AddDoubleLine("营火状态", fireTxt, 0.78, 0.80, 0.85,
        rt.hasCampfire and 0.29 or 0.97, rt.hasCampfire and 0.87 or 0.44, rt.hasCampfire and 0.50 or 0.44)

    local activeCamps = ns.CampSync:GetSortedActiveCamps()
    tip:AddDoubleLine("公会/好友活跃营地", format("%d 个", #activeCamps), 0.78, 0.80, 0.85, 0.95, 0.85, 0.55)

    local honor = State:GetHonorSummary()
    tip:AddDoubleLine("今日公益帮助", format("%d 人（累计 %d 人）", honor.todayHelped, honor.totalHelped),
        0.78, 0.80, 0.85, 0.83, 0.66, 0.33)

    tip:AddLine(" ")
    tip:AddLine("左键：打开 / 隐藏主面板", 0.70, 0.72, 0.78)
    tip:AddLine("右键：开启 / 暂停 / 恢复公益接待", 0.70, 0.72, 0.78)
    tip:Show()
end
