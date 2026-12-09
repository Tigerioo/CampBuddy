local ADDON_NAME, ns = ...
ns = ns or {}
_G.CampBuddy = ns

local Compat = ns.Compat
local State = ns.State

local format = string.format
local lower = string.lower
local pcall = pcall

-- ---------------------------------------------------------------------------
-- Keybinding Display Labels (WoW Forever 16001 Bindings UI)
-- ---------------------------------------------------------------------------

_G.BINDING_HEADER_CAMPBUDDY = "CampBuddy · 露营管家"
_G["BINDING_NAME_CLICK CampBuddyCampfireButton:LeftButton"] = "一键放营火"
_G["BINDING_NAME_CLICK CampBuddySelfMarkButton:LeftButton"] = "一键自身标大饼"
_G.BINDING_NAME_CAMPBUDDY_TOGGLE_UI = "显示/隐藏主面板"
_G.BINDING_NAME_CAMPBUDDY_TOGGLE_HUD = "显示/隐藏迷你状态条"

-- ---------------------------------------------------------------------------
-- Public Addon Entry Points (also called by Bindings.xml)
-- ---------------------------------------------------------------------------

function ns:ShowMainUI(tabId)
    if ns.MainFrame then
        ns.MainFrame:Show(tabId)
    end
end

function ns:HideMainUI()
    if ns.MainFrame then
        ns.MainFrame:Hide()
    end
end

function ns:ToggleMainUI()
    if ns.MainFrame then
        ns.MainFrame:Toggle()
    end
end

function ns:ToggleMiniHud()
    if ns.MiniHud then
        ns.MiniHud:Toggle()
    end
end

-- ---------------------------------------------------------------------------
-- Dynamic Keybind Helper (/cb bindfire <KEY> / clear)
-- ---------------------------------------------------------------------------

function ns:BindCampfireKey(keyArg)
    if Compat.InCombat() then
        Compat.Print("|cFFF87171战斗中无法修改快捷键绑定，请脱战后再试。|r")
        return false
    end

    local cmd = "CLICK CampBuddyCampfireButton:LeftButton"
    local arg = Compat.Trim(keyArg or "")
    if arg == "" then
        local k1, k2
        if type(_G.GetBindingKey) == "function" then
            local ok, a, b = pcall(_G.GetBindingKey, cmd)
            if ok then k1, k2 = a, b end
        end
        Compat.Print("当前「一键放营火」快捷键：" .. (Compat.SafeString(k1) or "未绑定")
            .. (k2 and (" / " .. Compat.SafeString(k2, "")) or "")
            .. "（用法：/cb bindfire ALT-F 或 /cb bindfire clear）")
        return true
    end

    -- Clear old bindings for this command
    if type(_G.GetBindingKey) == "function" and type(_G.SetBinding) == "function" then
        local ok, k1, k2 = pcall(_G.GetBindingKey, cmd)
        if ok then
            if k1 then pcall(_G.SetBinding, k1) end
            if k2 then pcall(_G.SetBinding, k2) end
        end
    end

    local context = nil
    if type(_G.C_KeyBindings) == "table" and type(_G.C_KeyBindings.GetBindingContextForAction) == "function" then
        local okCtx, ctx = pcall(_G.C_KeyBindings.GetBindingContextForAction, cmd)
        if okCtx then
            context = ctx
        end
    end

    if lower(arg) == "clear" then
        if type(_G.SaveBindings) == "function" and type(_G.GetCurrentBindingSet) == "function" then
            local okSet, bset = pcall(_G.GetCurrentBindingSet)
            if okSet and bset then
                pcall(_G.SaveBindings, bset)
            end
        end
        Compat.Print("已清除「一键放营火」快捷键绑定。")
        return true
    end

    local upperKey = string.upper(arg)
    local bindOk = false
    if type(_G.SetBinding) == "function" then
        local ok, res
        if context ~= nil then
            ok, res = pcall(_G.SetBinding, upperKey, cmd, context)
        else
            ok, res = pcall(_G.SetBinding, upperKey, cmd)
        end
        bindOk = ok and (res ~= false)
    end

    if bindOk then
        if type(_G.SaveBindings) == "function" and type(_G.GetCurrentBindingSet) == "function" then
            local okSet, bset = pcall(_G.GetCurrentBindingSet)
            if okSet and bset then
                pcall(_G.SaveBindings, bset)
            end
        end
        Compat.Print("已将「一键放营火」绑定到按键：" .. upperKey .. "。")
        return true
    else
        Compat.Print("|cFFF87171快捷键绑定失败，请检查按键格式（例如 F6、ALT-F、SHIFT-C）。|r")
        return false
    end
end

-- ---------------------------------------------------------------------------
-- Slash Command Handler (/cb and /campbuddy)
-- ---------------------------------------------------------------------------

function ns:HandleSlashCommand(rawMsg)
    local msg = Compat.Trim(rawMsg or "")
    local cmd, rest = msg:match("^(%S+)%s*(.-)$")
    cmd = lower(cmd or "")
    rest = Compat.Trim(rest or "")

    if cmd == "" then
        self:ToggleMainUI()
        return
    end

    if cmd == "start" then
        ns.CampStatus:ResumeSession()
    elseif cmd == "pause" then
        ns.CampStatus:PauseSession("MANUAL")
    elseif cmd == "reset" then
        ns.CampStatus:ResetSession(false)
    elseif cmd == "radar" then
        self:ShowMainUI("radar")
        ns.CampSync:SendPing(true)
    elseif cmd == "buffs" then
        self:ShowMainUI("buffs")
        ns.BuffAdvisor:ScanPlayerBuffs()
    elseif cmd == "hud" then
        self:ToggleMiniHud()
    elseif cmd == "fire" then
        if rest == "" then
            local act = ns.CampStatus:ResolveCampfireAction()
            Compat.Print(format("当前放营火方案：[%s] 宏：%s（用法：/cb fire <物品ID或名称> | /cb fire auto）",
                act.label, act.macro ~= "" and act.macro or "无"))
        elseif lower(rest) == "auto" then
            State.settings.campfireCustomAction = ""
            ns.CampStatus:SyncSecureButtons()
            local act = ns.CampStatus:ResolveCampfireAction()
            Compat.Print("已恢复自动优先级选择营火：" .. act.label)
        else
            State.settings.campfireCustomAction = rest
            ns.CampStatus:SyncSecureButtons()
            local act = ns.CampStatus:ResolveCampfireAction()
            Compat.Print("已自定义放营火为：" .. act.label .. "（宏：" .. act.macro .. "）")
        end
    elseif cmd == "bindfire" then
        self:BindCampfireKey(rest)
    elseif cmd == "alts" then
        ns.CampStatus:PrintAltsToChat()
    elseif cmd == "privacy" then
        local sub = lower(rest)
        if sub == "guild" then
            State.settings.shareWithGuild = not State.settings.shareWithGuild
            State:Fire("SETTINGS_CHANGED")
            Compat.Print("向公会共享营地与冷却：" .. (State.settings.shareWithGuild and "已开启" or "已关闭"))
        elseif sub == "friends" or sub == "friend" then
            State.settings.shareWithFriends = not State.settings.shareWithFriends
            State:Fire("SETTINGS_CHANGED")
            Compat.Print("向好友共享营地与冷却：" .. (State.settings.shareWithFriends and "已开启" or "已关闭"))
        else
            Compat.Print(format("隐私共享状态 — 公会共享：%s | 好友共享：%s（可用 /cb privacy guild 或 /cb privacy friends 快速切换）",
                State.settings.shareWithGuild and "开" or "关",
                State.settings.shareWithFriends and "开" or "关"))
        end
    elseif cmd == "learn" then
        ns.CampStatus:LearnPlayerAuras()
    elseif cmd == "auras" then
        ns.CampStatus:DumpGroupAuras()
    elseif cmd == "remind" then
        local sub, arg2 = rest:match("^(%S*)%s*(.-)$")
        sub = lower(sub or "")
        arg2 = lower(Compat.Trim(arg2 or ""))
        if sub == "" or sub == "preview" then
            ns.TentReminder:Preview(12)
        elseif sub == "on" then
            State.settings.reminderEnabled = true
            ns.TentReminder:ClearMute()
            State:Fire("SETTINGS_CHANGED")
            Compat.Print("吃帐篷智能提醒已开启。")
        elseif sub == "off" then
            State.settings.reminderEnabled = false
            ns.TentReminder:Evaluate()
            State:Fire("SETTINGS_CHANGED")
            Compat.Print("吃帐篷智能提醒已关闭。")
        elseif sub == "snooze" then
            ns.TentReminder:Snooze((tonumber(arg2) or 10) * 60)
        elseif sub == "dismiss" or sub == "hide" then
            ns.TentReminder:Dismiss()
        elseif sub == "clear" then
            ns.TentReminder:ClearMute()
        elseif sub == "reset" then
            State.settings.reminderPoint = { "TOP", "UIParent", "TOP", 0, -138 }
            if ns.ReminderBanner then ns.ReminderBanner:RestorePosition() end
            Compat.Print("已重置吃帐篷悬浮提醒条默认位置。")
        elseif sub == "cap" then
            local v = tonumber(arg2)
            if ns.TentReminder:SetTentCapPct(v) then
                Compat.Print(format("已设置目标帐篷上限为 %d%%。", v))
            else
                Compat.Print("用法：/cb remind cap 20 或 /cb remind cap 5")
            end
        elseif sub == "threshold" then
            local v = (arg2 == "cap") and "cap" or tonumber(arg2)
            if ns.TentReminder:SetThreshold(v) then
                Compat.Print("已设置吃帐篷提醒阈值为：" .. ns.TentReminder:GetThresholdLabel(v))
            else
                Compat.Print("用法：/cb remind threshold 0|5|10|cap")
            end
        else
            Compat.Print("用法：/cb remind [preview|on|off|snooze|clear|reset|cap 20|5|threshold 0|5|10|cap]")
        end
    elseif cmd == "diag" then
        local logs = State.db and State.db.debugForbidden or {}
        if #logs == 0 then
            Compat.Print("诊断记录：目前无任何 ADDON_ACTION_FORBIDDEN / BLOCKED 记录。")
        else
            Compat.Print(format("最近 %d 条受保护动作诊断记录：", #logs))
            for i, entry in ipairs(logs) do
                Compat.Print(format("  #%d [%s] func=%s combat=%s",
                    i, entry.blocked and "BLOCKED" or "FORBIDDEN",
                    tostring(entry.func), tostring(entry.inCombat)))
            end
        end
    else
        Compat.Print("可用命令：")
        Compat.Print("  /cb — 打开/隐藏主面板 | /cb start|pause|reset — 控制公益接待")
        Compat.Print("  /cb radar — 打开公会&好友雷达并刷新 | /cb buffs — 打开 14 项营地 Buff 图鉴")
        Compat.Print("  /cb hud — 开关迷你浮条 | /cb alts — 打印全账号小号冷却")
        Compat.Print("  /cb fire [ID/名称/auto] — 自定义放营火 | /cb bindfire [按键/clear] — 绑定放营火快捷键")
        Compat.Print("  /cb privacy [guild|friends] — 查看或切换共享开关 | /cb learn / /cb auras — 采集或打印光环")
        Compat.Print("  /cb remind [preview|on|off|snooze|clear|reset] — 吃帐篷智能提醒条控制 | /cb diag — 查看诊断日志")
    end
end

-- ---------------------------------------------------------------------------
-- Heartbeat & Event Frame Wiring
-- ---------------------------------------------------------------------------

function ns:OnHeartbeat()
    if State:IsLogoutLocked() then
        return
    end
    ns.CampStatus:OnTick()
    ns.CampSync:OnTick()
    ns.FreeHost:OnTick()
    if ns.TentReminder then
        ns.TentReminder:OnTick()
    end
end

function ns:StartHeartbeat()
    if self._tickerStarted then
        return
    end
    self._tickerStarted = true
    if type(_G.C_Timer) == "table" and type(_G.C_Timer.NewTicker) == "function" then
        self._ticker = _G.C_Timer.NewTicker(1, function()
            ns:OnHeartbeat()
        end)
    elseif self.eventFrame and type(self.eventFrame.SetScript) == "function" then
        local elapsedAcc = 0
        self.eventFrame:SetScript("OnUpdate", function(_, elapsed)
            elapsedAcc = elapsedAcc + (elapsed or 0)
            if elapsedAcc >= 1 then
                elapsedAcc = elapsedAcc - 1
                ns:OnHeartbeat()
            end
        end)
    end
end

function ns:OnEvent(event, ...)
    if event == "ADDON_LOADED" then
        local loadedName = Compat.SafeString((...))
        if loadedName == (ADDON_NAME or "CampBuddy") or loadedName == "CampBuddy" then
            State:InitDB()
            ns.CampStatus:EnsureGlobalSecureButtons()
            ns.CampSync:Init()
            ns.MainFrame:Init()
            ns.MiniHud:Init()
            ns.ToastAlert:Init()
            ns.ReminderBanner:Init()
            ns.MinimapButton:Init()
        end
        return
    end

    if event == "PLAYER_LOGOUT" then
        -- CRITICAL: Lock state read-only immediately; never write snapshots during logout!
        State:LockForLogout()
        return
    end

    if not State.db then
        State:InitDB()
    end

    if event == "PLAYER_LOGIN" then
        State:InitCharacterIdentity()
        ns.CampStatus:PrimeCooldownBaseline()
        ns.CampStatus:SyncSecureButtons()
        ns.CampStatus:RestoreSessionOnLoad()
        ns.CampStatus:ScanPlayerStatus()
        ns.BuffAdvisor:ScanPlayerProfessions()
        ns.BuffAdvisor:ScanPlayerBuffs()
        ns:StartHeartbeat()
        return
    end

    if event == "PLAYER_ENTERING_WORLD" then
        State:InitCharacterIdentity()
        ns.CampSync:RequestRosterUpdate()
        ns.CampSync:RefreshGuildRoster()
        ns.CampSync:RefreshFriendsRoster()
        ns.CampStatus:SyncSecureButtons()
        ns.CampStatus:ScanPlayerStatus()
        ns.BuffAdvisor:ScanPlayerProfessions()
        ns.BuffAdvisor:ScanPlayerBuffs()
        ns.CampStatus:UpdateAltSnapshot(true)
        if ns.TentReminder then
            ns.TentReminder:MarkWorldEntered(3)
            ns.TentReminder:Evaluate()
        end

        -- Delayed 1.5s sync after world load (per WOW_FOREVER_16001_NOTES #6)
        Compat.After(1.5, function()
            if State:IsLogoutLocked() then
                return
            end
            State:InitCharacterIdentity()
            ns.CampSync:RefreshGuildRoster()
            ns.CampSync:RefreshFriendsRoster()
            ns.CampStatus:SyncSecureButtons()
            ns.BuffAdvisor:ScanPlayerProfessions()
            ns.BuffAdvisor:ScanPlayerBuffs()
            ns.CampStatus:UpdateAltSnapshot(true)
            ns.CampSync:SendPing(false)
            if ns.TentReminder then
                ns.TentReminder:Evaluate()
            end
        end)
        return
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        ns.CampStatus:OnSpellCastSucceeded(...)
    elseif event == "UNIT_AURA" then
        local unit = Compat.SafeString((...))
        if unit == "player" then
            ns.CampStatus:ScanPlayerStatus()
            ns.BuffAdvisor:ScanPlayerBuffs()
            if ns.TentReminder then ns.TentReminder:Evaluate() end
        elseif unit and string.sub(unit, 1, 5) == "party" then
            ns.FreeHost:ScanPartyMembers()
        end
    elseif event == "BAG_UPDATE_DELAYED" or event == "SPELL_UPDATE_COOLDOWN" then
        ns.CampStatus:SyncSecureButtons()
        ns.CampStatus:PollTentCooldowns()
        if ns.TentReminder then ns.TentReminder:Evaluate() end
    elseif event == "PLAYER_XP_UPDATE" or event == "UPDATE_EXHAUSTION" or event == "PLAYER_LEVEL_UP" then
        ns.CampStatus:UpdateRestedXP()
        State:Fire("STATUS_CHANGED")
        if ns.TentReminder then ns.TentReminder:Evaluate() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        if ns.TentReminder then ns.TentReminder:Evaluate() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        ns.CampStatus:OnCombatEnd()
        if ns.MainFrame and ns.MainFrame.OnCombatEnd then
            ns.MainFrame:OnCombatEnd()
        end
        if ns.TentReminder then
            ns.TentReminder:OnCombatEnd()
        end
    elseif event == "GROUP_ROSTER_UPDATE" then
        ns.FreeHost:ScanPartyMembers()
        ns.FreeHost:AdvanceQueue()
        if State.session and State.session.active then
            ns.CampSync:BroadcastUpdate(false)
        end
    elseif event == "GUILD_ROSTER_UPDATE" then
        ns.CampSync:RefreshGuildRoster()
    elseif event == "FRIENDLIST_UPDATE" or event == "BN_FRIEND_INFO_CHANGED" then
        ns.CampSync:RefreshFriendsRoster()
    elseif event == "CHAT_MSG_GUILD" or event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_SAY" then
        local text, sender = ...
        ns.FreeHost:HandleChatMessage(event, text, sender)
    elseif event == "CHAT_MSG_ADDON" then
        local prefix, message, distribution, sender = ...
        ns.CampSync:OnAddonMessage(prefix, message, distribution, sender)
    elseif event == "BN_CHAT_MSG_ADDON" then
        local prefix, message, distribution, senderBNetID = ...
        ns.CampSync:OnBNetAddonMessage(prefix, message, distribution, senderBNetID)
    elseif event == "ADDON_ACTION_BLOCKED" then
        local addon, func = ...
        if Compat.SafeString(addon) == "CampBuddy" then
            State:RecordActionForbidden(func, true)
        end
    elseif event == "ADDON_ACTION_FORBIDDEN" then
        local addon, func = ...
        if Compat.SafeString(addon) == "CampBuddy" then
            State:RecordActionForbidden(func, false)
        end
    end
end

-- Bootstrap event frame and slash commands
local EVENTS = {
    "ADDON_LOADED",
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_LOGOUT",
    "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_AURA",
    "BAG_UPDATE_DELAYED",
    "SPELL_UPDATE_COOLDOWN",
    "PLAYER_XP_UPDATE",
    "UPDATE_EXHAUSTION",
    "PLAYER_LEVEL_UP",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "GROUP_ROSTER_UPDATE",
    "GUILD_ROSTER_UPDATE",
    "FRIENDLIST_UPDATE",
    "BN_FRIEND_INFO_CHANGED",
    "CHAT_MSG_GUILD",
    "CHAT_MSG_WHISPER",
    "CHAT_MSG_SAY",
    "CHAT_MSG_ADDON",
    "BN_CHAT_MSG_ADDON",
    "ADDON_ACTION_BLOCKED",
    "ADDON_ACTION_FORBIDDEN",
}

if type(_G.CreateFrame) == "function" then
    local ef = _G.CreateFrame("Frame", "CampBuddyEventFrame")
    ns.eventFrame = ef
    for _, ev in ipairs(EVENTS) do
        pcall(ef.RegisterEvent, ef, ev)
    end
    ef:SetScript("OnEvent", function(_, event, ...)
        ns:OnEvent(event, ...)
    end)
end

_G.SLASH_CAMPBUDDY1 = "/cb"
_G.SLASH_CAMPBUDDY2 = "/campbuddy"
-- CRITICAL: NEVER re-assign `_G.SlashCmdList = _G.SlashCmdList or {}`!
-- Re-assigning the global SlashCmdList reference taints Blizzard's secure SlashCmdList lookup,
-- causing ANY secure slash command (such as /tm -> SetRaidTarget from Polestar or macros)
-- to fail with ADDON_ACTION_FORBIDDEN blaming CampBuddy!
if type(_G.SlashCmdList) == "table" then
    _G.SlashCmdList["CAMPBUDDY"] = function(msg)
        ns:HandleSlashCommand(msg)
    end
end
