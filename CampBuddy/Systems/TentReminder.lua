local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local TentReminder = {}
ns.TentReminder = TentReminder

local floor = math.floor
local ceil = math.ceil
local max = math.max
local min = math.min
local format = string.format
local find = string.find
local lower = string.lower
local tonumber = tonumber
local tostring = tostring
local ipairs = ipairs
local tinsert = table.insert
local tconcat = table.concat
local pcall = pcall

local REST_CD_IDS       = { 1227491, 1229451 }
local REST_CD_WORDS     = { "强化休息", "boosted rest" }
local SITTING_IDS       = { 1229739 }
local SITTING_WORDS     = { "温馨营火", "正在休息" }
local CAMP_BUFF_IDS     = { 1229741 }
local CAMP_BUFF_WORDS   = { "露营增益" }
local CAMPFIRE_IDS      = { 1283391, 7353 }
local CAMPFIRE_WORDS    = { "营火在附近", "舒适的火焰", "cozy fire" }
local SLEEPBAG_BUFF_IDS = { 429959 }
local SLEEPBAG_WORDS    = { "舒适睡袋", "非常舒适", "充分睡眠" }
local FOOD_BUFF_WORDS   = { "进食充分", "吃饱喝足", "well fed" }

local SENIOR_TENT_ITEM_ID  = 288185
local SENIOR_TENT_SPELL_ID = 1325145
local LW_TENT_ITEMS = {
    { id = 279978, name = "营地帐篷" },
    { id = 279941, name = "制革架" },
    { id = 279945, name = "缝纫机" },
}
local SLEEPING_BAG_ITEM_ID = 211527

-- Runtime state (non-persisted)
TentReminder.settledAfterMono = 0
TentReminder.worldEntered = false
TentReminder.lastState = "INIT"
TentReminder.alertedInCycle = false
TentReminder.pendingCombatAlert = false
TentReminder.snoozeUntilMono = 0
TentReminder.dismissedInCycle = false
TentReminder.previewUntilMono = 0
TentReminder.lastMissingExtrasCount = 0
TentReminder.lastSnapshot = nil

local function MatchesID(id, idList)
    if not id or id <= 0 then
        return false
    end
    for i = 1, #idList do
        if idList[i] == id then
            return true
        end
    end
    return false
end

local function MatchesWords(name, words)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local lc = lower(name)
    for i = 1, #words do
        if find(lc, lower(words[i]), 1, true) then
            return true
        end
    end
    return false
end

local function FormatShortCD(sec)
    if not sec or sec <= 0 then
        return "就绪"
    end
    local s = ceil(sec)
    if s >= 3600 then
        return format("%dh%02dm", floor(s / 3600), floor((s % 3600) / 60))
    end
    if s >= 60 then
        return format("%d分", ceil(s / 60))
    end
    return format("%d秒", s)
end

function TentReminder:FormatDetailedDuration(sec)
    if not sec or sec <= 0 then
        return "0秒"
    end
    local s = floor(sec + 0.5)
    local h = floor(s / 3600)
    local m = floor((s % 3600) / 60)
    local r = s % 60
    if h > 0 then
        return format("%d小时%02d分", h, m)
    end
    if m > 0 then
        return format("%d分%02d秒", m, r)
    end
    return format("%d秒", r)
end

local function EffectiveThresholdPct(tentCapPct, remindThreshold)
    if remindThreshold == "cap" then
        return tentCapPct
    end
    local num = tonumber(remindThreshold)
    if not num or num <= 0 then
        return 0.5
    end
    return min(num, tentCapPct)
end

local function ReadRestedXP()
    if type(_G.UnitXPMax) ~= "function" or type(_G.GetXPExhaustion) ~= "function" then
        return nil
    end
    local okMax, maxXP = pcall(_G.UnitXPMax, "player")
    maxXP = okMax and Compat.SafeNumber(maxXP)
    if not maxXP or maxXP <= 0 then
        return nil
    end
    local okEx, exhausted = pcall(_G.GetXPExhaustion)
    if not okEx or Compat.IsSecret(exhausted) then
        return nil
    end
    if exhausted == nil then
        exhausted = 0
    end
    exhausted = Compat.SafeNumber(exhausted)
    if not exhausted or exhausted < 0 then
        return nil
    end
    return {
        rested = exhausted,
        maxXP = maxXP,
        pct = (exhausted / maxXP) * 100,
    }
end

local function ScanTentAuras()
    local nowMono = Compat.NowMono()
    local restricted = Compat.AreAurasSecretRestricted()
    local result = {
        restCD = nil,
        sitting = nil,
        campBuff = nil,
        campfire = nil,
        sleepBag = nil,
        foodBuff = nil,
        restricted = false,
    }

    local function Classify(aura)
        if not aura then
            return
        end
        local sid = aura.spellId
        local name = aura.name or ""
        local rem = 0
        if aura.expirationTime and aura.expirationTime > nowMono then
            rem = aura.expirationTime - nowMono
        end
        local info = {
            name = name,
            spellId = sid or 0,
            remaining = rem,
        }

        if not result.restCD and (MatchesID(sid, REST_CD_IDS) or MatchesWords(name, REST_CD_WORDS)) then
            result.restCD = info
        end
        if not result.sitting and (MatchesID(sid, SITTING_IDS) or MatchesWords(name, SITTING_WORDS)) then
            result.sitting = info
        end
        if not result.campBuff and (MatchesID(sid, CAMP_BUFF_IDS) or MatchesWords(name, CAMP_BUFF_WORDS)) then
            result.campBuff = info
        end
        -- Strictly exclude 1229739 ("温馨营火") 1m residue from live campfire detection
        if not result.campfire and sid ~= 1229739 and not MatchesWords(name, SITTING_WORDS)
            and (MatchesID(sid, CAMPFIRE_IDS) or MatchesWords(name, CAMPFIRE_WORDS)) then
            result.campfire = info
        end
        if not result.sleepBag and (MatchesID(sid, SLEEPBAG_BUFF_IDS) or MatchesWords(name, SLEEPBAG_WORDS)) then
            result.sleepBag = info
        end
        if not result.foodBuff and MatchesWords(name, FOOD_BUFF_WORDS) then
            result.foodBuff = info
        end
    end

    if not restricted then
        for _, a in ipairs(Compat.GetUnitAuras("player", "HELPFUL")) do
            Classify(a)
        end
        for _, a in ipairs(Compat.GetUnitAuras("player", "HARMFUL")) do
            Classify(a)
        end
    elseif type(_G.C_UnitAuras) == "table" and type(_G.C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
        local function QueryIDs(ids, key, critical)
            if result[key] then
                return
            end
            for _, id in ipairs(ids) do
                local ok, raw = pcall(_G.C_UnitAuras.GetPlayerAuraBySpellID, id)
                if not ok or Compat.IsSecret(raw) then
                    if critical then
                        result.restricted = true
                    end
                elseif type(raw) == "table" then
                    local exp = Compat.SafeNumber(raw.expirationTime, 0) or 0
                    result[key] = {
                        name = Compat.SafeString(raw.name, ""),
                        spellId = Compat.SafeNumber(raw.spellId, id) or id,
                        remaining = exp > nowMono and (exp - nowMono) or 0,
                    }
                    return
                end
            end
        end
        QueryIDs(REST_CD_IDS, "restCD", true)
        QueryIDs(SITTING_IDS, "sitting", false)
        QueryIDs(CAMP_BUFF_IDS, "campBuff", false)
        QueryIDs(CAMPFIRE_IDS, "campfire", false)
        QueryIDs(SLEEPBAG_BUFF_IDS, "sleepBag", false)
    else
        result.restricted = true
    end

    return result
end

local function ScanSelfTentItems()
    local info = {
        hasSenior = false,
        seniorRem = 0,
        lwName = nil,
        lwCount = 0,
        lwRem = 0,
        hasBag = false,
        bagRem = 0,
    }

    if Compat.HasToy(SENIOR_TENT_ITEM_ID) then
        info.hasSenior = true
    end
    local r1 = Compat.GetItemCooldownRemaining(SENIOR_TENT_ITEM_ID)
    local r2 = Compat.GetSpellCooldownRemaining(SENIOR_TENT_SPELL_ID)
    info.seniorRem = max(r1, r2)
    if info.seniorRem > 0 then
        info.hasSenior = true
    end

    for _, item in ipairs(LW_TENT_ITEMS) do
        local cnt = Compat.GetItemCount(item.id)
        local rem = Compat.GetItemCooldownRemaining(item.id)
        if cnt > 0 or rem > 0 then
            info.lwName = item.name
            info.lwCount = cnt
            info.lwRem = max(info.lwRem, rem)
            break
        end
    end

    local bagCnt = Compat.GetItemCount(SLEEPING_BAG_ITEM_ID)
    local bagRem = Compat.GetItemCooldownRemaining(SLEEPING_BAG_ITEM_ID)
    if bagCnt > 0 or bagRem > 0 then
        info.hasBag = true
        info.bagRem = bagRem
    end

    return info
end

local function CountFreePeerCamps()
    if not ns.CampSync or not ns.CampSync.GetSortedActiveCamps then
        return 0
    end
    local camps = ns.CampSync:GetSortedActiveCamps()
    local free = 0
    for _, c in ipairs(camps) do
        if c.hasFreeSlot then
            free = free + 1
        end
    end
    return free
end

-- ---------------------------------------------------------------------------
-- Core State Evaluation
-- ---------------------------------------------------------------------------

function TentReminder:ComputeSnapshot()
    local st = State.settings or {}
    local enabled = st.reminderEnabled ~= false
    local tentCapPct = st.reminderTentCapPct == 5 and 5 or 20
    local remindThreshold = st.reminderThreshold
    if remindThreshold == nil then
        remindThreshold = 0
    end
    local displayMode = (st.reminderDisplayMode == "always") and "always" or "remind"
    local thresholdPct = EffectiveThresholdPct(tentCapPct, remindThreshold)

    local xp = ReadRestedXP()
    local auras = ScanTentAuras()
    local items = ScanSelfTentItems()
    local maxLvl, maxReason = Compat.IsMaxOrLockedLevel()
    local nowMono = Compat.NowMono()
    local snoozed = self.snoozeUntilMono > nowMono
    local previewing = self.previewUntilMono > nowMono
    local peerFreeCamps = CountFreePeerCamps()

    local state, headline, subline, accent

    if not enabled then
        state = "DISABLED"
        headline = "吃帐篷提醒已关闭"
        subline = "可在「公益设置」中重新启用"
        accent = { 0.65, 0.62, 0.56 }
    elseif maxLvl then
        state = "MAX_LEVEL"
        headline = maxReason or "已满级"
        subline = "当前角色无需吃帐篷"
        accent = { 0.65, 0.62, 0.56 }
    elseif auras.sitting then
        state = "SITTING"
        local pctText = xp and format("%.1f%%", xp.pct) or "--"
        headline = format("正在吃帐篷 · 双倍 %s / %d%%", pctText, tentCapPct)
        subline = auras.sitting.remaining > 0
            and ("温馨营火剩 " .. self:FormatDetailedDuration(auras.sitting.remaining) .. " · 保持坐下")
            or "保持坐下等待补满双倍经验"
        accent = { 0.28, 0.85, 0.48 }
    elseif auras.restCD then
        state = "COOLDOWN"
        local remStr = auras.restCD.remaining > 0 and FormatShortCD(auras.restCD.remaining) or "冷却中"
        headline = "强化休息冷却 · " .. remStr
        local pctText = xp and format("双倍 %.1f%%", xp.pct) or "双倍未知"
        subline = pctText .. (auras.campBuff and " · 已享露营增益" or " · 冷却结束自动提醒")
        accent = { 0.72, 0.68, 0.58 }
    elseif auras.restricted or not xp then
        state = "UNKNOWN"
        headline = "帐篷状态暂不可读"
        subline = Compat.InCombat() and "战斗中光环受限，脱战后自动刷新" or "等待客户端返回经验数据"
        accent = { 0.68, 0.66, 0.60 }
    elseif xp.pct >= tentCapPct then
        state = "RESTED_ENOUGH"
        headline = format("双倍充足 · %.1f%%", xp.pct)
        subline = format("已达 %d%% 帐篷上限，暂无需吃帐篷", tentCapPct)
        accent = { 0.38, 0.78, 1.0 }
    elseif xp.pct < thresholdPct then
        state = "READY_TO_EAT"
        if auras.campfire then
            headline = "营火已就绪 · 坐下吃帐篷！"
        else
            headline = "该吃帐篷了！"
        end
        local selfHint
        if items.hasSenior then
            selfHint = items.seniorRem <= 0 and "自有资深帐篷就绪" or ("自有玩具冷 " .. FormatShortCD(items.seniorRem))
        elseif items.lwName then
            selfHint = items.lwRem <= 0 and ("自有" .. items.lwName .. "就绪") or ("自有帐篷冷 " .. FormatShortCD(items.lwRem))
        elseif peerFreeCamps > 0 then
            selfHint = format("公会/好友有 %d 个空位营地", peerFreeCamps)
        else
            selfHint = "可寻营地蹭帐篷"
        end
        subline = format("双倍仅剩 %.1f%% · %s", xp.pct, selfHint)
        accent = { 1.0, 0.78, 0.20 }
    else
        state = "RESTED_ENOUGH"
        headline = format("双倍剩余 %.1f%%", xp.pct)
        subline = format("低于 %s%% 时提醒吃帐篷", tostring(remindThreshold == 0 and 0 or thresholdPct))
        accent = { 0.48, 0.80, 0.96 }
    end

    local watchSleepBag = st.reminderWatchSleepBag == true
    local watchFoodBuff = st.reminderWatchFoodBuff == true
    local missingExtras = {}
    if enabled and not maxLvl and not auras.restricted then
        if watchSleepBag and not auras.sleepBag then
            tinsert(missingExtras, "睡袋(+3%)")
        end
        if watchFoodBuff and not auras.foodBuff then
            tinsert(missingExtras, "食物(+5%)")
        end
    end

    if #missingExtras > 0 and state ~= "DISABLED" and state ~= "MAX_LEVEL" and state ~= "SITTING" then
        subline = subline .. " · 缺:" .. tconcat(missingExtras, "/")
    end

    return {
        enabled = enabled,
        state = state,
        headline = headline,
        subline = subline,
        accent = accent,
        tentCapPct = tentCapPct,
        remindThreshold = remindThreshold,
        thresholdPct = thresholdPct,
        displayMode = displayMode,
        watchSleepBag = watchSleepBag,
        watchFoodBuff = watchFoodBuff,
        missingExtras = missingExtras,
        peerFreeCamps = peerFreeCamps,
        xp = xp,
        auras = auras,
        items = items,
        snoozed = snoozed,
        snoozeRemaining = snoozed and max(0, self.snoozeUntilMono - nowMono) or 0,
        dismissed = self.dismissedInCycle,
        previewing = previewing,
    }
end

function TentReminder:EmitChatAlert(msg)
    if State.settings and State.settings.reminderChatAlert == false then
        return
    end
    Compat.Print(msg)
end

function TentReminder:TriggerReadyAlert(snap)
    if snap.snoozed or snap.dismissed then
        return false
    end
    if State.settings and State.settings.reminderHideInCombat ~= false and Compat.InCombat() then
        self.pendingCombatAlert = true
        return false
    end
    self.alertedInCycle = true
    self.pendingCombatAlert = false
    Compat.PlaySoundSafe(8959)
    local pctText = snap.xp and format("%.1f%%", snap.xp.pct) or "较低"
    self:EmitChatAlert(format("双倍休息经验仅剩 |cFF5ED0FF%s|r 且「强化休息」已就绪，|cFFFFD100该吃帐篷了！|r（输入 /cb 打开面板）", pctText))
    return true
end

function TentReminder:Evaluate()
    local snap = self:ComputeSnapshot()
    local prev = self.lastState
    self.lastSnapshot = snap

    local missingCount = snap.missingExtras and #snap.missingExtras or 0
    if snap.state == "SITTING" then
        self.snoozeUntilMono = 0
        self.dismissedInCycle = false
        self.alertedInCycle = false
        self.pendingCombatAlert = false
    elseif snap.state == "COOLDOWN" or snap.state == "RESTED_ENOUGH" then
        if prev == "SITTING" then
            local pctText = snap.xp and format("%.1f%%", snap.xp.pct) or ""
            self:EmitChatAlert("|cFF4ADE80吃帐篷完成！|r" .. (pctText ~= "" and ("当前双倍休息经验 " .. pctText) or ""))
        end
        if prev ~= snap.state then
            self.alertedInCycle = false
            self.dismissedInCycle = false
            self.pendingCombatAlert = false
        elseif self.lastMissingExtrasCount > 0 and missingCount == 0 then
            self.dismissedInCycle = false
        end
    elseif snap.state == "READY_TO_EAT" then
        local settled = self.worldEntered and Compat.NowMono() >= self.settledAfterMono
        if settled and not self.alertedInCycle and not snap.snoozed and not snap.dismissed then
            self:TriggerReadyAlert(snap)
        elseif settled and self.pendingCombatAlert and not Compat.InCombat() then
            self:TriggerReadyAlert(snap)
        end
    end

    if snap.state ~= "UNKNOWN" then
        self.lastState = snap.state
        self.lastMissingExtrasCount = missingCount
    end

    State:Fire("REMINDER_CHANGED", snap)
    return snap
end

function TentReminder:GetSnapshot()
    return self.lastSnapshot or self:ComputeSnapshot()
end

-- ---------------------------------------------------------------------------
-- Lifecycle & User Controls
-- ---------------------------------------------------------------------------

function TentReminder:MarkWorldEntered(settleSec)
    self.worldEntered = true
    self.settledAfterMono = Compat.NowMono() + (Compat.SafeNumber(settleSec, 3) or 3)
end

function TentReminder:OnCombatEnd()
    self:Evaluate()
end

function TentReminder:OnTick()
    self:Evaluate()
end

function TentReminder:Snooze(seconds)
    local sec = Compat.SafeNumber(seconds, 600) or 600
    if sec <= 0 then
        sec = 600
    end
    self.snoozeUntilMono = Compat.NowMono() + sec
    self.alertedInCycle = false
    self.previewUntilMono = 0
    self:Evaluate()
    Compat.Print(format("已稍后提醒（%d 分钟后再次提示吃帐篷）。", floor(sec / 60 + 0.5)))
    return true
end

function TentReminder:Dismiss()
    self.dismissedInCycle = true
    self.previewUntilMono = 0
    self:Evaluate()
    Compat.Print("本轮已隐藏吃帐篷提醒（下次坐火吃帐篷或冷却刷新后自动恢复）。")
    return true
end

function TentReminder:ClearMute()
    self.snoozeUntilMono = 0
    self.dismissedInCycle = false
    self.alertedInCycle = false
    self:Evaluate()
    Compat.Print("已清除吃帐篷提醒的稍后/隐藏静默状态。")
    return true
end

function TentReminder:Preview(seconds)
    local sec = Compat.SafeNumber(seconds, 12) or 12
    self.previewUntilMono = Compat.NowMono() + max(3, sec)
    self:Evaluate()
    Compat.Print(format("已开启 %d 秒吃帐篷悬浮提醒预览（脱战下可左键拖动位置）。", floor(sec)))
    return true
end

function TentReminder:SetTentCapPct(val)
    if val ~= 5 and val ~= 20 then
        return false
    end
    State.settings.reminderTentCapPct = val
    self:Evaluate()
    State:Fire("SETTINGS_CHANGED")
    return true
end

function TentReminder:SetThreshold(val)
    if val ~= 0 and val ~= 5 and val ~= 10 and val ~= "cap" then
        return false
    end
    State.settings.reminderThreshold = val
    self:Evaluate()
    State:Fire("SETTINGS_CHANGED")
    return true
end

function TentReminder:CycleThreshold()
    local order = { 0, 5, 10, "cap" }
    local cur = State.settings.reminderThreshold
    local nextVal = order[1]
    for i, v in ipairs(order) do
        if v == cur then
            nextVal = order[(i % #order) + 1]
            break
        end
    end
    return self:SetThreshold(nextVal)
end

function TentReminder:GetThresholdLabel(val)
    if val == nil then
        val = State.settings and State.settings.reminderThreshold or 0
    end
    if val == "cap" then
        return "未满即提"
    end
    if val == 0 then
        return "耗尽0%"
    end
    return format("<%d%%", tonumber(val) or 0)
end
