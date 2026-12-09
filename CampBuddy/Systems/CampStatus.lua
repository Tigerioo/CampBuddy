local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local CampStatus = {}
ns.CampStatus = CampStatus

local floor = math.floor
local max = math.max
local min = math.min
local format = string.format
local find = string.find
local pairs = pairs
local ipairs = ipairs
local tonumber = tonumber
local tostring = tostring
local tinsert = table.insert
local tsort = table.sort
local pcall = pcall

-- Real-world WoW Forever 1.60.1 Item / Spell / Aura IDs
CampStatus.SENIOR_TENT_ITEM_ID = 288185
CampStatus.SENIOR_TENT_SPELL_ID = 1325145
CampStatus.LEATHER_TENT_ITEM_IDS = { 279978, 279941, 279945 } -- 营地帐篷 / 制革架 / 缝纫机
CampStatus.SLEEPING_BAG_ITEM_ID = 211527
CampStatus.SLEEPING_BAG_BUFF_ID = 429959
CampStatus.CAMPFIRE_KIT_IDS = { 279974, 279961, 279981 }      -- 专家 > 熟练 > 初级
CampStatus.CAMPFIRE_KIT_NAMES = {
    [279974] = "专家营火工具包",
    [279961] = "熟练营火工具包",
    [279981] = "初级营火工具包",
    [279982] = "铁烤炉",
}
CampStatus.BASIC_CAMPFIRE_SPELL_ID = 818
CampStatus.CAMPFIRE_TOY_IDS = {
    116758, -- 烤肉架/营火玩具
    134009,
    86592,
    64399,
    104309,
    200630,
}

CampStatus.CAMPFIRE_AURA_ID = 1283391          -- 营火在附近（唯一可靠：火燃即在，火灭即消）
CampStatus.CAMPFIRE_RESIDUE_AURA_ID = 1229739  -- 温馨营火（1m 残留，绝不可作营火存活依据！）
CampStatus.CAMP_GAIN_AURA_ID = 1229741         -- 露营增益
CampStatus.ENHANCED_REST_IDS = { [1229451] = true, [1227491] = true }

CampStatus.lastCooldowns = {}
CampStatus.lastDetectEpoch = 0
CampStatus.lastAltSyncMono = 0
CampStatus.secureCampfireButtons = {}
CampStatus.secureSelfMarkButtons = {}

local TENT_NAME_KEYWORDS = { "探险帐篷", "营地帐篷", "制革架", "缝纫机" }

local function MatchesAnyKeyword(text, keywords)
    if not text or text == "" then
        return false
    end
    for _, kw in ipairs(keywords) do
        if find(text, kw, 1, true) then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Tent Session Lifecycle
-- ---------------------------------------------------------------------------

function CampStatus:GetRemainingSec(nowEpoch)
    local s = State.session
    if not s or not s.active then
        return 0
    end
    local now = nowEpoch or Compat.NowEpoch()
    local exp = Compat.SafeNumber(s.expiresEpoch, 0) or 0
    return max(0, exp - now)
end

function CampStatus:GetSessionStateLabel(nowEpoch)
    local s = State.session
    if not s or not s.active then
        return "待命中", "IDLE"
    end
    local remain = self:GetRemainingSec(nowEpoch)
    local mmss = Compat.FormatMMSS(remain)
    if s.paused then
        return "已暂停 " .. mmss, "PAUSED"
    end
    local cutoff = Compat.SafeNumber(State.settings.stopInviteRemainSec, 90) or 90
    if remain <= cutoff then
        return "收尾停组 " .. mmss, "CUTOFF"
    end
    return "接待中 " .. mmss, "ACTIVE"
end

function CampStatus:StartTentSession(tentName, tentType, durationSec, isAutoDetect)
    local now = Compat.NowEpoch()
    if isAutoDetect and (now - self.lastDetectEpoch) < 5 and State.session.active then
        return false
    end
    if isAutoDetect then
        self.lastDetectEpoch = now
    end

    -- Refresh live campfire state before deciding whether to auto-pause for missing campfire
    self:ScanPlayerStatus()

    local dur = Compat.SafeNumber(durationSec) or Compat.SafeNumber(State.settings.tentDurationSec, 900) or 900
    local s = State.session
    s.active = true
    s.paused = false
    s.pausedByNoFire = false
    s.tentName = Compat.SafeString(tentName, "资深冒险者的探险帐篷")
    s.tentType = Compat.SafeString(tentType, "SENIOR")
    s.startedEpoch = now
    s.expiresEpoch = now + dur
    s.sessionId = now
    s.partyWarned2m = false
    s.partyWarned1m = false
    s.cutoffNotified = false
    s.guildAnnounced = false
    s.helpedCount = 0

    State:RecordSessionStart(now)
    Compat.PlaySoundSafe(8959)
    Compat.Print(format("已开启营地计时（%s，倒计时 %s）。", s.tentName, Compat.FormatMMSS(dur)))

    -- If campfire is required and currently absent, warn and pause hosting immediately (countdown still runs!)
    if State.settings.requireCampfireForHost and not State.runtime.hasCampfire then
        s.paused = true
        s.pausedByNoFire = true
        Compat.Print("|cFFFBBF24当前未检测到「营火在附近」，已暂缓自动接待，请点击「放营火」补火！|r")
    end

    State:Fire("SESSION_CHANGED")

    if isAutoDetect and State.settings.autoShowUIOnTent and ns.ShowMainUI then
        ns:ShowMainUI()
    end

    if ns.CampSync and ns.CampSync.BroadcastOpen then
        ns.CampSync:BroadcastOpen()
    end

    if ns.FreeHost and ns.FreeHost.TryAutoAnnounceGuild then
        ns.FreeHost:TryAutoAnnounceGuild()
    end

    return true
end

function CampStatus:PauseSession(reason)
    local s = State.session
    if not s or not s.active then
        return false
    end
    if s.paused then
        return false
    end
    -- CRITICAL: physical tent countdown (expiresEpoch) is NEVER modified on pause!
    s.paused = true
    s.pausedByNoFire = (reason == "NO_FIRE")

    local remain = self:GetRemainingSec()
    if reason == "NO_FIRE" then
        Compat.Print(format("|cFFFBBF24营火已熄灭，已自动暂停接待（帐篷剩余 %s 仍在递减），补火后可继续。|r", Compat.FormatMMSS(remain)))
    else
        Compat.Print(format("已暂停公益接待（原帐篷剩余 %s 继续递减，点击恢复即可无缝续接）。", Compat.FormatMMSS(remain)))
    end

    State:Fire("SESSION_CHANGED")
    if ns.CampSync and ns.CampSync.BroadcastUpdate then
        ns.CampSync:BroadcastUpdate(true)
    end
    return true
end

function CampStatus:ResumeSession()
    local s = State.session
    if not s or not s.active then
        return self:StartTentSession("公益营地", "SENIOR", State.settings.tentDurationSec, false)
    end
    local remain = self:GetRemainingSec()
    if remain <= 0 then
        self:FinishExpiredSession()
        return false
    end
    if not s.paused then
        return false
    end
    -- CRITICAL: keep original expiresEpoch untouched!
    s.paused = false
    s.pausedByNoFire = false
    Compat.Print(format("已恢复公益接待，继续原倒计时（剩余 %s）。", Compat.FormatMMSS(remain)))
    if State.settings.requireCampfireForHost and not State.runtime.hasCampfire then
        Compat.Print("|cFFFBBF24提示：当前仍未检测到「营火在附近」，在补火前将暂不自动拉人。|r")
    end

    State:Fire("SESSION_CHANGED")
    if ns.CampSync and ns.CampSync.BroadcastUpdate then
        ns.CampSync:BroadcastUpdate(true)
    end
    return true
end

function CampStatus:ToggleSessionControl()
    local s = State.session
    if not s or not s.active then
        return self:StartTentSession("公益营地", "SENIOR", State.settings.tentDurationSec, false)
    end
    if s.paused then
        return self:ResumeSession()
    else
        return self:PauseSession("MANUAL")
    end
end

function CampStatus:FinishExpiredSession()
    local s = State.session
    if not s or not s.active then
        return
    end
    local helped = Compat.SafeNumber(s.helpedCount, 0) or 0
    s.active = false
    s.paused = false
    s.pausedByNoFire = false
    s.expiresEpoch = 0
    s.startedEpoch = 0

    Compat.PlaySoundSafe(8454)
    Compat.Print(format("本次帐篷已到期结束，共帮助 |cFF4ADE80%d|r 位小伙伴。", helped))

    if ns.FreeHost and ns.FreeHost.ClearQueue then
        ns.FreeHost:ClearQueue()
    end
    if ns.CampSync and ns.CampSync.BroadcastClose then
        ns.CampSync:BroadcastClose()
    end
    State:Fire("SESSION_CHANGED")
end

function CampStatus:ResetSession(silent)
    local s = State.session
    local wasActive = s and s.active
    if s then
        s.active = false
        s.paused = false
        s.pausedByNoFire = false
        s.tentName = ""
        s.startedEpoch = 0
        s.expiresEpoch = 0
        s.sessionId = 0
        s.partyWarned2m = false
        s.partyWarned1m = false
        s.cutoffNotified = false
        s.guildAnnounced = false
        s.helpedCount = 0
    end
    if ns.FreeHost and ns.FreeHost.ClearQueue then
        ns.FreeHost:ClearQueue()
    end
    if wasActive and ns.CampSync and ns.CampSync.BroadcastClose then
        ns.CampSync:BroadcastClose()
    end
    if not silent then
        Compat.Print("已强制重置当前帐篷倒计时与接待状态。")
    end
    State:Fire("SESSION_CHANGED")
end

function CampStatus:RestoreSessionOnLoad()
    local s = State.session
    if not s or not s.active then
        return false
    end
    local remain = self:GetRemainingSec()
    if remain > 0 then
        local statusTxt = s.paused and "（暂停中）" or ""
        Compat.Print(format("已恢复重载前的帐篷倒计时：剩余 %s%s。", Compat.FormatMMSS(remain), statusTxt))
        State:Fire("SESSION_CHANGED")
        return true
    else
        self:FinishExpiredSession()
        return false
    end
end

-- ---------------------------------------------------------------------------
-- Dual-Channel Tent Detection
-- ---------------------------------------------------------------------------

function CampStatus:OnSpellCastSucceeded(unit, _, spellID)
    local safeUnit = Compat.SafeString(unit)
    if safeUnit ~= "player" then
        return
    end
    if not State.settings.autoStartOnTent then
        return
    end

    local safeSpellId = Compat.SafeNumber(spellID)
    if safeSpellId == self.SENIOR_TENT_SPELL_ID then
        self:StartTentSession("资深冒险者的探险帐篷", "SENIOR", State.settings.tentDurationSec, true)
        self:UpdateAltSnapshot(true)
        return
    end

    if safeSpellId then
        local spellName = Compat.GetSpellName(safeSpellId)
        if spellName and MatchesAnyKeyword(spellName, TENT_NAME_KEYWORDS) then
            local tentType = find(spellName, "探险帐篷", 1, true) and "SENIOR" or "LEATHER"
            self:StartTentSession(spellName, tentType, State.settings.tentDurationSec, true)
            self:UpdateAltSnapshot(true)
        end
    end
end

function CampStatus:PollTentCooldowns()
    local tracked = {
        { id = self.SENIOR_TENT_ITEM_ID, name = "资深冒险者的探险帐篷", tentType = "SENIOR" },
        { id = 279978, name = "制皮·营地帐篷", tentType = "LEATHER" },
        { id = 279941, name = "制皮·制革架", tentType = "LEATHER" },
        { id = 279945, name = "制皮·缝纫机", tentType = "LEATHER" },
    }
    for _, item in ipairs(tracked) do
        local rem = Compat.GetItemCooldownRemaining(item.id)
        local prev = self.lastCooldowns[item.id]
        self.lastCooldowns[item.id] = rem
        if prev ~= nil and prev <= 2 and rem >= 60 then
            if State.settings.autoStartOnTent then
                self:StartTentSession(item.name, item.tentType, State.settings.tentDurationSec, true)
            end
            self:UpdateAltSnapshot(true)
        end
    end
end

function CampStatus:PrimeCooldownBaseline()
    local ids = { self.SENIOR_TENT_ITEM_ID, 279978, 279941, 279945 }
    for _, id in ipairs(ids) do
        self.lastCooldowns[id] = Compat.GetItemCooldownRemaining(id)
    end
end

-- ---------------------------------------------------------------------------
-- Campfire Detection & Compliant 5-Tier Secure Action Button
-- ---------------------------------------------------------------------------

function CampStatus:ResolveCampfireAction()
    local custom = Compat.Trim(State.settings.campfireCustomAction or "")

    -- Priority 1: User custom action (/cb fire <ID或名称>)
    if custom ~= "" and string.lower(custom) ~= "auto" then
        local spellPrefixId = custom:match("^spell:(%d+)$")
        if spellPrefixId then
            local sid = tonumber(spellPrefixId)
            local sname = Compat.GetSpellName(sid) or tostring(sid)
            return {
                tier = 1,
                kind = "custom_spell",
                label = "自定义:" .. sname,
                macro = "/cast " .. sname,
            }
        end
        local itemPrefixId = custom:match("^item:(%d+)$")
        if itemPrefixId then
            local iid = tonumber(itemPrefixId)
            local iname = Compat.GetItemName(iid) or ("物品#" .. iid)
            return {
                tier = 1,
                kind = "custom_item",
                label = "自定义:" .. iname,
                macro = "/use item:" .. iid,
            }
        end
        local numericId = custom:match("^(%d+)$")
        if numericId then
            local id = tonumber(numericId)
            if Compat.GetItemCount(id) > 0 or Compat.HasToy(id) then
                local iname = Compat.GetItemName(id) or ("物品#" .. id)
                return { tier = 1, kind = "custom_item", label = "自定义:" .. iname, macro = "/use item:" .. id }
            elseif Compat.IsSpellKnown(id) then
                local sname = Compat.GetSpellName(id) or tostring(id)
                return { tier = 1, kind = "custom_spell", label = "自定义:" .. sname, macro = "/cast " .. sname }
            else
                return { tier = 1, kind = "custom_item", label = "自定义#" .. id, macro = "/use item:" .. id }
            end
        end
        -- Custom text name
        return {
            tier = 1,
            kind = "custom_name",
            label = "自定义:" .. custom,
            macro = "/use " .. custom,
        }
    end

    -- Priority 2: WoW Forever High-Tier Campfire Kits (279974 > 279961 > 279981)
    for _, kitId in ipairs(self.CAMPFIRE_KIT_IDS) do
        if Compat.GetItemCount(kitId) > 0 then
            local label = Compat.GetItemName(kitId) or self.CAMPFIRE_KIT_NAMES[kitId] or ("营火包#" .. kitId)
            return {
                tier = 2,
                kind = "kit",
                itemID = kitId,
                label = label,
                macro = "/use item:" .. kitId,
            }
        end
    end

    -- Priority 3: Other usable campfire items in bags (including 铁烤炉 279982)
    for bag = 0, 4 do
        local slots = Compat.GetContainerNumSlots(bag)
        for slot = 1, slots do
            local itemID = Compat.GetContainerItemID(bag, slot)
            if itemID then
                local name = Compat.GetItemName(itemID) or self.CAMPFIRE_KIT_NAMES[itemID]
                if name and (find(name, "营火", 1, true) or find(name, "篝火", 1, true) or find(name, "烤炉", 1, true)) then
                    local useSpell = Compat.GetItemSpell(itemID)
                    if useSpell then
                        return {
                            tier = 3,
                            kind = "bag_item",
                            itemID = itemID,
                            label = name,
                            macro = "/use item:" .. itemID,
                        }
                    end
                end
            end
        end
    end

    -- Priority 4: Classic Cooking Spell Basic Campfire (818)
    if Compat.IsSpellKnown(self.BASIC_CAMPFIRE_SPELL_ID) then
        local sname = Compat.GetSpellName(self.BASIC_CAMPFIRE_SPELL_ID) or "基础营火"
        return {
            tier = 4,
            kind = "spell",
            spellID = self.BASIC_CAMPFIRE_SPELL_ID,
            label = sname,
            macro = "/cast " .. sname,
        }
    end

    -- Priority 5: Known Campfire Toys
    for _, toyID in ipairs(self.CAMPFIRE_TOY_IDS) do
        if Compat.HasToy(toyID) then
            local tname = Compat.GetItemName(toyID) or ("营火玩具#" .. toyID)
            return {
                tier = 5,
                kind = "toy",
                itemID = toyID,
                label = tname,
                macro = "/use item:" .. toyID,
            }
        end
    end

    return {
        tier = 0,
        kind = "none",
        label = "未找到可用营火",
        macro = "",
    }
end

function CampStatus:RegisterSecureCampfireButton(btn)
    if not btn then
        return
    end
    tinsert(self.secureCampfireButtons, btn)
    self:SyncSecureButtons()
end

function CampStatus:RegisterSecureSelfMarkButton(btn)
    if not btn then
        return
    end
    tinsert(self.secureSelfMarkButtons, btn)
    self:SyncSecureButtons()
end

function CampStatus:EnsureGlobalSecureButtons()
    if type(_G.CreateFrame) ~= "function" then
        return
    end
    if not _G.CampBuddyCampfireButton then
        local btn = _G.CreateFrame("Button", "CampBuddyCampfireButton", _G.UIParent, "SecureActionButtonTemplate")
        if btn then
            if type(btn.SetSize) == "function" then btn:SetSize(1, 1) end
            Compat.ConfigureSecureClicks(btn)
            if type(btn.EnableMouse) == "function" then btn:EnableMouse(false) end
            self:RegisterSecureCampfireButton(btn)
        end
    end
    if not _G.CampBuddySelfMarkButton then
        local btn = _G.CreateFrame("Button", "CampBuddySelfMarkButton", _G.UIParent, "SecureActionButtonTemplate")
        if btn then
            if type(btn.SetSize) == "function" then btn:SetSize(1, 1) end
            Compat.ConfigureSecureClicks(btn)
            if type(btn.EnableMouse) == "function" then btn:EnableMouse(false) end
            self:RegisterSecureSelfMarkButton(btn)
        end
    end
end

function CampStatus:SyncSecureButtons()
    local resolved = self:ResolveCampfireAction()
    State.runtime.campfireAction = resolved

    if Compat.InCombat() then
        State.runtime.pendingSecureUpdate = true
        return false
    end

    State.runtime.pendingSecureUpdate = false
    for _, btn in ipairs(self.secureCampfireButtons) do
        if type(btn.SetAttribute) == "function" then
            pcall(btn.SetAttribute, btn, "type", "macro")
            pcall(btn.SetAttribute, btn, "type1", "macro")
            pcall(btn.SetAttribute, btn, "macrotext", resolved.macro)
            pcall(btn.SetAttribute, btn, "macrotext1", resolved.macro)
        end
    end

    local markerIdx = Compat.SafeNumber(State.settings.selfMarkerIndex, 2) or 2
    if markerIdx < 1 or markerIdx > 8 then
        markerIdx = 2
    end
    local markMacro = format("/tm [@player] !%d", markerIdx)
    local clearMacro = "/tm [@player] 0"
    for _, btn in ipairs(self.secureSelfMarkButtons) do
        if type(btn.SetAttribute) == "function" then
            pcall(btn.SetAttribute, btn, "type1", "macro")
            pcall(btn.SetAttribute, btn, "macrotext1", markMacro)
            pcall(btn.SetAttribute, btn, "type2", "macro")
            pcall(btn.SetAttribute, btn, "macrotext2", clearMacro)
        end
    end

    return true
end

function CampStatus:OnCombatEnd()
    if State.runtime.pendingSecureUpdate then
        self:SyncSecureButtons()
    end
end

-- ---------------------------------------------------------------------------
-- Player Aura & Rested XP Scanning
-- ---------------------------------------------------------------------------

function CampStatus:ScanPlayerStatus()
    local rt = State.runtime
    local nowMono = Compat.NowMono()
    local prevFire = rt.hasCampfire

    local hasFire = false
    local fireName = nil
    local fireSpellId = nil
    local bagRemain = 0
    local bagStacks = 0
    local gainRemain = 0
    local foodRemain = 0
    local restCdRemain = 0

    local campfireIDs = State.settings.campfireSpellIDs or {}
    local restBuffIDs = State.settings.restBuffSpellIDs or {}

    local helpful = Compat.GetUnitAuras("player", "HELPFUL")
    for _, aura in ipairs(helpful) do
        local sid = aura.spellId
        local name = aura.name or ""
        local remain = 0
        if aura.expirationTime and aura.expirationTime > 0 then
            remain = max(0, aura.expirationTime - nowMono)
        end

        -- 1. Campfire detection: explicitly exclude 1229739 (温馨营火, 1m residue)
        local isResidue = (sid == self.CAMPFIRE_RESIDUE_AURA_ID) or (sid and restBuffIDs[sid] ~= nil) or (name == "温馨营火")
        if not isResidue then
            if (sid and campfireIDs[sid]) or sid == self.CAMPFIRE_AURA_ID or sid == 7353
                or name == "营火在附近" or name == "舒适的火焰" then
                hasFire = true
                fireName = name ~= "" and name or (sid and campfireIDs[sid]) or "营火在附近"
                fireSpellId = sid
            end
        end

        -- 2. Sleeping Bag (429959)
        if sid == self.SLEEPING_BAG_BUFF_ID or find(name, "睡袋", 1, true) or name == "非常舒适" then
            bagRemain = max(bagRemain, remain)
            bagStacks = max(bagStacks, aura.applications or 1)
        end

        -- 3. Camp Gain (1229741 露营增益)
        if sid == self.CAMP_GAIN_AURA_ID or name == "露营增益" then
            gainRemain = max(gainRemain, remain)
        end

        -- 4. Well Fed Food (+5% kill XP)
        if find(name, "进食充分", 1, true) or find(name, "吃饱喝足", 1, true) or find(name, "Well Fed", 1, true) then
            foodRemain = max(foodRemain, remain)
        end
    end

    local harmful = Compat.GetUnitAuras("player", "HARMFUL")
    for _, aura in ipairs(harmful) do
        local sid = aura.spellId
        local name = aura.name or ""
        local remain = 0
        if aura.expirationTime and aura.expirationTime > 0 then
            remain = max(0, aura.expirationTime - nowMono)
        end
        if (sid and self.ENHANCED_REST_IDS[sid]) or name == "强化休息" then
            restCdRemain = max(restCdRemain, remain)
        end
    end

    rt.hasCampfire = hasFire
    rt.campfireAuraName = fireName
    rt.campfireSpellId = fireSpellId
    rt.sleepingBagRemainSec = floor(bagRemain)
    rt.sleepingBagStacks = bagStacks
    rt.campGainRemainSec = floor(gainRemain)
    rt.foodRemainSec = floor(foodRemain)
    rt.restCdRemainSec = floor(restCdRemain)

    -- Handle campfire state transitions
    if prevFire and not hasFire then
        Compat.PlaySoundSafe(8959)
        Compat.Print("|cFFF87171警告：营火已熄灭（未检测到「营火在附近」）！|r")
        if State.session.active and not State.session.paused and State.settings.requireCampfireForHost then
            self:PauseSession("NO_FIRE")
        end
    elseif (not prevFire) and hasFire then
        if State.session.active and State.session.paused and State.session.pausedByNoFire then
            Compat.Print("|cFF4ADE80检测到营火已重新点燃，已自动恢复公益接待！|r")
            self:ResumeSession()
        end
    end

    self:UpdateRestedXP()
    State:Fire("STATUS_CHANGED")
end

function CampStatus:UpdateRestedXP()
    local rt = State.runtime
    local atMax = false
    if type(_G.IsPlayerAtEffectiveMaxLevel) == "function" then
        local ok, m = pcall(_G.IsPlayerAtEffectiveMaxLevel)
        atMax = ok and Compat.SafeBoolean(m, false) or false
    end
    local maxXP = 0
    if type(_G.UnitXPMax) == "function" then
        local ok, m = pcall(_G.UnitXPMax, "player")
        maxXP = ok and Compat.SafeNumber(m, 0) or 0
    end
    local exhaustion = 0
    if type(_G.GetXPExhaustion) == "function" then
        local ok, e = pcall(_G.GetXPExhaustion)
        exhaustion = ok and Compat.SafeNumber(e, 0) or 0
    end

    rt.atMaxLevel = atMax
    rt.maxXP = maxXP
    rt.restedXP = exhaustion

    if atMax or maxXP <= 0 then
        rt.restedPct = 0
        rt.restedOverflowRisk = false
    else
        local pct = (exhaustion / maxXP) * 100
        rt.restedPct = floor(pct * 10 + 0.5) / 10
        local remainSpace = max(0, rt.maxRestedPct - rt.restedPct)
        rt.restedOverflowRisk = (remainSpace < 20)
    end
end

-- ---------------------------------------------------------------------------
-- Account-Wide Alt Cooldown Snapshot
-- ---------------------------------------------------------------------------

function CampStatus:GetBestLeatherTentCooldown()
    local bestRemain = nil
    for _, id in ipairs(self.LEATHER_TENT_ITEM_IDS) do
        if Compat.GetItemCount(id) > 0 then
            local rem = Compat.GetItemCooldownRemaining(id)
            if bestRemain == nil or rem < bestRemain then
                bestRemain = rem
            end
        end
    end
    return bestRemain
end

function CampStatus:UpdateAltSnapshot(force)
    -- CRITICAL: Never write snapshot during PLAYER_LOGOUT!
    if State:IsLogoutLocked() then
        return false
    end
    if not State.charKey or State.charKey == "" then
        if not State:InitCharacterIdentity() then
            return false
        end
    end

    local nowMono = Compat.NowMono()
    if not force and (nowMono - self.lastAltSyncMono) < 5 then
        return false
    end
    self.lastAltSyncMono = nowMono

    local nowEpoch = Compat.NowEpoch()
    local level = 1
    if type(_G.UnitLevel) == "function" then
        local ok, lv = pcall(_G.UnitLevel, "player")
        level = (ok and Compat.SafeNumber(lv, 0)) or 0
    end
    -- Sanity guard against partially unloaded character state
    if level <= 0 then
        return false
    end

    local seniorRemain = Compat.GetItemCooldownRemaining(self.SENIOR_TENT_ITEM_ID)
    local leatherRemain = self:GetBestLeatherTentCooldown()
    local hasBag = Compat.GetItemCount(self.SLEEPING_BAG_ITEM_ID) > 0
    local bagRemain = hasBag and Compat.GetItemCooldownRemaining(self.SLEEPING_BAG_ITEM_ID) or nil

    local profMask = State.runtime.profMask or 0
    if ns.BuffAdvisor and ns.BuffAdvisor.ScanPlayerProfessions then
        profMask = ns.BuffAdvisor:ScanPlayerProfessions()
    end

    local restCdRemain = State.runtime.restCdRemainSec or 0
    local prev = State.db.alts[State.charKey] or {}

    State.db.alts[State.charKey] = {
        charKey = State.charKey,
        name = State.playerName,
        shortName = State.playerShortName,
        classFile = State.playerClass,
        level = level,
        tentReadyAt = seniorRemain > 0 and (nowEpoch + floor(seniorRemain)) or 0,
        leatherTentReadyAt = leatherRemain and (leatherRemain > 0 and (nowEpoch + floor(leatherRemain)) or 0) or prev.leatherTentReadyAt,
        hasBag = hasBag or prev.hasBag or false,
        bagReadyAt = bagRemain and (bagRemain > 0 and (nowEpoch + floor(bagRemain)) or 0) or (hasBag and 0 or prev.bagReadyAt),
        restCdAt = restCdRemain > 0 and (nowEpoch + floor(restCdRemain)) or 0,
        restedPct = State.runtime.restedPct or 0,
        profMask = profMask,
        updatedAt = nowEpoch,
    }

    State:Fire("ALTS_CHANGED")
    return true
end

function CampStatus:GetSortedAlts(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local list = {}
    for charKey, data in pairs(State.db.alts) do
        if type(data) == "table" then
            local tentRem = max(0, (Compat.SafeNumber(data.tentReadyAt, 0) or 0) - now)
            local bagRem = data.bagReadyAt and max(0, (Compat.SafeNumber(data.bagReadyAt, 0) or 0) - now) or nil
            local restRem = max(0, (Compat.SafeNumber(data.restCdAt, 0) or 0) - now)
            tinsert(list, {
                charKey = charKey,
                name = data.name or charKey,
                shortName = data.shortName or Compat.ShortName(charKey),
                classFile = data.classFile or "WARRIOR",
                level = Compat.SafeNumber(data.level, 1) or 1,
                tentReady = (tentRem <= 0),
                tentRemainSec = tentRem,
                tentReadyAt = Compat.SafeNumber(data.tentReadyAt, 0) or 0,
                hasBag = data.hasBag == true or data.bagReadyAt ~= nil,
                bagRemainSec = bagRem or 0,
                restRemainSec = restRem,
                restedPct = Compat.SafeNumber(data.restedPct, 0) or 0,
                profMask = Compat.SafeNumber(data.profMask, 0) or 0,
                updatedAt = Compat.SafeNumber(data.updatedAt, 0) or 0,
            })
        end
    end

    tsort(list, function(a, b)
        if a.tentReady ~= b.tentReady then
            return a.tentReady
        end
        if a.tentRemainSec ~= b.tentRemainSec then
            return a.tentRemainSec < b.tentRemainSec
        end
        if a.level ~= b.level then
            return a.level > b.level
        end
        return a.shortName < b.shortName
    end)

    return list
end

function CampStatus:RemoveAlt(charKey)
    if not charKey or not State.db.alts[charKey] then
        return false
    end
    State.db.alts[charKey] = nil
    State:Fire("ALTS_CHANGED")
    return true
end

function CampStatus:PrintAltsToChat()
    local list = self:GetSortedAlts()
    if #list == 0 then
        Compat.Print("暂无已记录的小号冷却信息。")
        return
    end
    Compat.Print(format("全账号小号露营冷却（共 %d 个角色）：", #list))
    for _, alt in ipairs(list) do
        local tentTxt = alt.tentReady and "|cFF4ADE80帐篷就绪|r" or ("帐篷:" .. Compat.FormatDurationCN(alt.tentRemainSec))
        local bagTxt = alt.hasBag
            and ((alt.bagRemainSec <= 0) and "|cFF4ADE80睡袋就绪|r" or ("睡袋:" .. Compat.FormatDurationCN(alt.bagRemainSec)))
            or "无睡袋"
        local restTxt = alt.restRemainSec > 0 and (" | 强化休息:" .. Compat.FormatDurationCN(alt.restRemainSec)) or ""
        Compat.Print(format("  %s (Lv%d) - %s | %s | 双倍 %.0f%%%s",
            Compat.ColorizeName(alt.shortName, alt.classFile), alt.level, tentTxt, bagTxt, alt.restedPct, restTxt))
    end
end

-- ---------------------------------------------------------------------------
-- Aura Learning & Inspection (/cb learn, /cb auras)
-- ---------------------------------------------------------------------------

function CampStatus:LearnPlayerAuras()
    local learned = 0
    local helpful = Compat.GetUnitAuras("player", "HELPFUL")
    for _, aura in ipairs(helpful) do
        local sid = aura.spellId
        local name = aura.name or ""
        if sid then
            if name == "温馨营火" then
                if not State.settings.restBuffSpellIDs[sid] then
                    State.settings.restBuffSpellIDs[sid] = name
                    learned = learned + 1
                end
            elseif (find(name, "营火在附近", 1, true) or find(name, "舒适的火焰", 1, true)) and sid ~= self.CAMPFIRE_RESIDUE_AURA_ID then
                if not State.settings.campfireSpellIDs[sid] then
                    State.settings.campfireSpellIDs[sid] = name
                    learned = learned + 1
                end
            elseif find(name, "露营增益", 1, true) then
                if not State.settings.completeSpellIDs[sid] then
                    State.settings.completeSpellIDs[sid] = name
                    learned = learned + 1
                end
            end
        end
    end

    local harmful = Compat.GetUnitAuras("player", "HARMFUL")
    for _, aura in ipairs(harmful) do
        local sid = aura.spellId
        local name = aura.name or ""
        if sid and find(name, "强化休息", 1, true) then
            if not State.settings.completeSpellIDs[sid] then
                State.settings.completeSpellIDs[sid] = name
                learned = learned + 1
            end
        end
    end

    self:ScanPlayerStatus()
    Compat.Print(format("光环采集完成，本次新增锁定 %d 个法术 ID。", learned))
    return learned
end

function CampStatus:DumpGroupAuras()
    local units = { "player", "party1", "party2", "party3", "party4" }
    local printed = 0
    for _, unit in ipairs(units) do
        local name = Compat.GetUnitFullName(unit)
        if name then
            local entries = {}
            for _, a in ipairs(Compat.GetUnitAuras(unit, "HELPFUL")) do
                tinsert(entries, format("[+]%s(%s)", a.name or "?", tostring(a.spellId or "?")))
            end
            for _, a in ipairs(Compat.GetUnitAuras(unit, "HARMFUL")) do
                tinsert(entries, format("[-]%s(%s)", a.name or "?", tostring(a.spellId or "?")))
            end
            Compat.Print(format("%s 光环(%d): %s",
                Compat.ShortName(name), #entries, (#entries > 0) and table.concat(entries, ", ") or "无"))
            printed = printed + 1
        end
    end
    return printed
end

-- ---------------------------------------------------------------------------
-- 1-Second Heartbeat
-- ---------------------------------------------------------------------------

function CampStatus:OnTick()
    if State.session and State.session.active then
        local remain = self:GetRemainingSec()
        if remain <= 0 then
            self:FinishExpiredSession()
        else
            State:Fire("TICK")
        end
    end

    self:PollTentCooldowns()
    self:ScanPlayerStatus()
    self:UpdateAltSnapshot(false)
end
