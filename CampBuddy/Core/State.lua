local _, ns = ...
local Compat = ns.Compat

local State = {}
ns.State = State

local pairs = pairs
local ipairs = ipairs
local type = type
local tinsert = table.insert
local pcall = pcall

local DEFAULT_SETTINGS = {
    -- 基础与界面
    tentDurationSec = 900,
    autoStartOnTent = true,
    autoShowUIOnTent = true,
    showMinimapButton = true,
    minimapAngle = 215,
    uiPoint = { "CENTER", "UIParent", "CENTER", 260, 40 },
    showMiniHud = false,
    miniHudPoint = { "CENTER", "UIParent", "CENTER", 0, -220 },
    miniHudLocked = false,
    soundAlert = true,

    -- 营火与自身标记
    requireCampfireForHost = true,
    campfireCustomAction = "",
    autoMarkSelf = true,
    selfMarkerIndex = 2,
    clearSelfMarkerOnStop = true,

    -- 公益接待规则（零收费）
    hostEnabled = true,
    allowGuild = true,
    allowFriends = true,
    allowPublic = false,
    channels = { GUILD = true, WHISPER = true, SAY = false },
    inviteKeywords = "求组帐篷,蹭帐篷,帐篷+1,求蹭",
    guildShortKeywords = "1,求组,拉,蹭",
    excludeKeywords = "支起了,开放中,免费蹭,自动进组,放帐篷",
    stopInviteRemainSec = 90,
    partyCountdownWarn = true,
    autoKickOnComplete = true,
    kickDelaySec = 3,
    whisperOnKick = true,
    kickWhisperText = "你已拿到本次帐篷休息经验与露营增益，马上为你腾出位置给下一位小伙伴，祝升级愉快！",
    protectFriendsAndGuild = false,
    dedupCooldownSec = 3600,

    -- 公会/好友同步与隐私
    shareWithGuild = true,
    shareWithFriends = true,
    autoAnnounceGuildOnTent = false,
    showCampToast = true,
    muteToastInInstance = true,
    muteToastInCombat = true,

    -- 吃帐篷智能提醒（悬浮条）
    reminderEnabled = true,
    reminderTentCapPct = 20,          -- 20 (资深探险帐篷) | 5 (制皮营地帐篷)
    reminderThreshold = 0,            -- 0 (耗尽<0.5%) | 5 | 10 | "cap"
    reminderDisplayMode = "remind",   -- "remind" (仅需吃/坐火显示) | "always" (常驻)
    reminderWatchSleepBag = false,    -- 附带监控舒适睡袋 (+3% 经验)
    reminderWatchFoodBuff = false,    -- 附带监控进食充分 (+5% 杀怪经验)
    reminderChatAlert = true,         -- 聊天框文字提醒
    reminderHideInCombat = true,      -- 战斗中隐藏，脱战后补弹
    reminderPoint = { "TOP", "UIParent", "TOP", 0, -138 },

    -- 光环实测 ID（内置无限服 1.60.1 默认值，支持面板一键采集扩展）
    campfireSpellIDs = { [1283391] = "营火在附近", [7353] = "舒适的火焰" },
    restBuffSpellIDs = { [1229739] = "温馨营火" },
    completeSpellIDs = { [1229741] = "露营增益", [1229451] = "强化休息", [1227491] = "强化休息" },
}

local function DeepCopy(src)
    if type(src) ~= "table" then
        return src
    end
    local dst = {}
    for k, v in pairs(src) do
        dst[k] = DeepCopy(v)
    end
    return dst
end

local function MergeDefaults(dst, defaults)
    if type(dst) ~= "table" then
        dst = {}
    end
    for k, v in pairs(defaults) do
        if dst[k] == nil then
            dst[k] = DeepCopy(v)
        elseif type(v) == "table" and type(dst[k]) == "table" then
            -- Do not merge array defaults element-by-element if already populated (e.g. uiPoint)
            if v[1] == nil then
                MergeDefaults(dst[k], v)
            end
        end
    end
    return dst
end

State.DEFAULT_SETTINGS = DEFAULT_SETTINGS
State.logoutLocked = false
State.callbacks = {}

State.playerName = ""
State.playerShortName = ""
State.playerRealm = ""
State.playerClass = "WARRIOR"
State.playerKey = ""
State.charKey = ""

State.runtime = {
    hasCampfire = false,
    campfireAuraName = nil,
    campfireSpellId = nil,
    campfireAction = nil,
    pendingSecureUpdate = false,

    restedXP = 0,
    maxXP = 0,
    restedPct = 0,
    maxRestedPct = 150,
    restedOverflowRisk = false,
    atMaxLevel = false,

    sleepingBagRemainSec = 0,
    sleepingBagStacks = 0,
    campGainRemainSec = 0,
    foodRemainSec = 0,
    restCdRemainSec = 0,

    chatCircuitBroken = false,
    forbiddenCount = 0,
    lastForbiddenAction = nil,

    activeCamps = {},      -- [senderKey] = campInfo
    standbyPeers = {},     -- [senderKey] = peerInfo
    seenCampToasts = {},   -- [senderKey .. ":" .. expiresEpoch] = true

    buffSnapshot = nil,
    profMask = 0,

    partyMembers = {},     -- array of party member states
    queue = {},            -- FIFO array of { key, name, shortName, source, requestedAt }
    pendingInvites = {},   -- [playerKey] = invitedAtEpoch
    pendingKicks = {},     -- [playerKey] = { key, name, unit, kickAt, whispered }
    sessionHelped = {},    -- [playerKey] = true (dedup per session for honor counting)

    guildMembers = {},     -- [playerKey] = { name, shortName, classFile, online }
    friendMembers = {},    -- [playerKey] = { name, shortName, classFile, online, isBNet, gameAccountID, bnetAccountID }
}

function State:RegisterCallback(eventName, fn)
    if not eventName or type(fn) ~= "function" then
        return
    end
    if not self.callbacks[eventName] then
        self.callbacks[eventName] = {}
    end
    tinsert(self.callbacks[eventName], fn)
end

function State:Fire(eventName, ...)
    local list = self.callbacks[eventName]
    if not list then
        return
    end
    for _, fn in ipairs(list) do
        pcall(fn, ...)
    end
end

function State:InitDB()
    self.logoutLocked = false

    _G.CampBuddyDB = type(_G.CampBuddyDB) == "table" and _G.CampBuddyDB or {}
    local db = _G.CampBuddyDB
    db.settings = MergeDefaults(db.settings, DEFAULT_SETTINGS)
    -- Explicitly ensure 1229739 (1m residue) is never accidentally inside campfireSpellIDs
    if type(db.settings.campfireSpellIDs) == "table" then
        db.settings.campfireSpellIDs[1229739] = nil
    end

    db.alts = type(db.alts) == "table" and db.alts or {}
    db.protectedPlayers = type(db.protectedPlayers) == "table" and db.protectedPlayers or {}
    db.completedPlayers = type(db.completedPlayers) == "table" and db.completedPlayers or {}
    db.honor = type(db.honor) == "table" and db.honor or {}
    db.honor.totalSessions = Compat.SafeNumber(db.honor.totalSessions, 0) or 0
    db.honor.totalHelped = Compat.SafeNumber(db.honor.totalHelped, 0) or 0
    db.honor.daily = type(db.honor.daily) == "table" and db.honor.daily or {}

    _G.CampBuddyCharDB = type(_G.CampBuddyCharDB) == "table" and _G.CampBuddyCharDB or {}
    local charDB = _G.CampBuddyCharDB
    charDB.activeSession = type(charDB.activeSession) == "table" and charDB.activeSession or {
        active = false,
        paused = false,
        pausedByNoFire = false,
        tentName = "",
        tentType = "SENIOR",
        startedEpoch = 0,
        expiresEpoch = 0,
        sessionId = 0,
        partyWarned2m = false,
        partyWarned1m = false,
        cutoffNotified = false,
        guildAnnounced = false,
        helpedCount = 0,
    }

    self.db = db
    self.charDB = charDB
    self.settings = db.settings
    self.session = charDB.activeSession
end

function State:InitCharacterIdentity()
    if self.logoutLocked then
        return false
    end
    local name = nil
    if type(_G.UnitName) == "function" then
        local ok, n = pcall(_G.UnitName, "player")
        name = ok and Compat.SafeString(n)
    end
    local realm = Compat.GetOwnRealm()
    local classFile = Compat.GetUnitClassFile("player")

    if name and name ~= "" and name ~= "Unknown" and name ~= "未知目标" then
        -- UnitName("player") already returns the pure character name without realm suffix
        -- (preserving WoW Forever dual-names such as "陌上猛虎-爱冲锋" or "张 三")
        self.playerShortName = Compat.Trim(name)
        self.playerRealm = (realm and realm ~= "") and realm or self.playerRealm
        if self.playerRealm ~= "" then
            self.playerName = self.playerShortName .. "-" .. self.playerRealm
            self.charKey = self.playerShortName .. "-" .. self.playerRealm
        else
            self.playerName = self.playerShortName
            self.charKey = self.playerShortName
        end
        self.playerKey = string.lower(self.playerShortName)
        if classFile and classFile ~= "" then
            self.playerClass = classFile
        end
        return true
    end
    return false
end

function State:LockForLogout()
    self.logoutLocked = true
end

function State:IsLogoutLocked()
    return self.logoutLocked == true
end

-- ---------------------------------------------------------------------------
-- Honor Tracking
-- ---------------------------------------------------------------------------

function State:EnsureDailyHonor(dateKey)
    dateKey = dateKey or Compat.DateString()
    local daily = self.db.honor.daily
    if type(daily[dateKey]) ~= "table" then
        daily[dateKey] = { sessions = 0, helped = 0 }
    end
    return daily[dateKey], dateKey
end

function State:RecordSessionStart(nowEpoch)
    if self.logoutLocked then
        return
    end
    local today = Compat.DateString(nowEpoch)
    local row = self:EnsureDailyHonor(today)
    row.sessions = (Compat.SafeNumber(row.sessions, 0) or 0) + 1
    self.db.honor.totalSessions = (Compat.SafeNumber(self.db.honor.totalSessions, 0) or 0) + 1
    self.runtime.sessionHelped = {}
    self:Fire("HONOR_CHANGED")
end

function State:RecordHelped(playerKey, nowEpoch)
    if self.logoutLocked or not playerKey or playerKey == "" then
        return false
    end
    if self.runtime.sessionHelped[playerKey] then
        return false
    end
    self.runtime.sessionHelped[playerKey] = true

    local today = Compat.DateString(nowEpoch)
    local row = self:EnsureDailyHonor(today)
    row.helped = (Compat.SafeNumber(row.helped, 0) or 0) + 1
    self.db.honor.totalHelped = (Compat.SafeNumber(self.db.honor.totalHelped, 0) or 0) + 1

    if self.session and self.session.active then
        self.session.helpedCount = (Compat.SafeNumber(self.session.helpedCount, 0) or 0) + 1
    end
    self:Fire("HONOR_CHANGED")
    return true
end

function State:GetHonorSummary(nowEpoch)
    local today = Compat.DateString(nowEpoch)
    local weekStart = Compat.WeekStartDayIndex(today)
    local todayRow = self.db.honor.daily[today]
    local todayHelped = (todayRow and Compat.SafeNumber(todayRow.helped, 0)) or 0
    local todaySessions = (todayRow and Compat.SafeNumber(todayRow.sessions, 0)) or 0
    local weekHelped = 0

    if weekStart then
        for dateKey, row in pairs(self.db.honor.daily) do
            local y, m, d = Compat.ParseDateKey(dateKey)
            if y and type(row) == "table" then
                local dayIdx = Compat.DaysFromCivil(y, m, d)
                if dayIdx >= weekStart and dayIdx < weekStart + 7 then
                    weekHelped = weekHelped + (Compat.SafeNumber(row.helped, 0) or 0)
                end
            end
        end
    else
        weekHelped = todayHelped
    end

    return {
        todayHelped = todayHelped,
        todaySessions = todaySessions,
        weekHelped = weekHelped,
        totalHelped = Compat.SafeNumber(self.db.honor.totalHelped, 0) or 0,
        totalSessions = Compat.SafeNumber(self.db.honor.totalSessions, 0) or 0,
    }
end

-- ---------------------------------------------------------------------------
-- Protected & Completed Dedup Lists
-- ---------------------------------------------------------------------------

function State:IsProtected(playerKey)
    if not playerKey or playerKey == "" then
        return false
    end
    return self.db.protectedPlayers[playerKey] ~= nil
end

function State:ToggleProtected(playerKey, displayName)
    if not playerKey or playerKey == "" then
        return false
    end
    if self.db.protectedPlayers[playerKey] then
        self.db.protectedPlayers[playerKey] = nil
        self:Fire("HOST_CHANGED")
        return false
    else
        self.db.protectedPlayers[playerKey] = Compat.ShortName(displayName) ~= "" and Compat.ShortName(displayName) or playerKey
        self:Fire("HOST_CHANGED")
        return true
    end
end

function State:MarkCompleted(playerKey, nowEpoch)
    if not playerKey or playerKey == "" then
        return
    end
    self.db.completedPlayers[playerKey] = nowEpoch or Compat.NowEpoch()
end

function State:IsRecentlyCompleted(playerKey, nowEpoch)
    if not playerKey or playerKey == "" then
        return false
    end
    local ts = Compat.SafeNumber(self.db.completedPlayers[playerKey])
    if not ts then
        return false
    end
    local now = nowEpoch or Compat.NowEpoch()
    local cd = Compat.SafeNumber(self.settings.dedupCooldownSec, 3600) or 3600
    if (now - ts) < cd then
        return true
    end
    self.db.completedPlayers[playerKey] = nil
    return false
end

function State:PruneExpiredCompleted(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local cd = Compat.SafeNumber(self.settings.dedupCooldownSec, 3600) or 3600
    for k, ts in pairs(self.db.completedPlayers) do
        local n = Compat.SafeNumber(ts)
        if not n or (now - n) >= cd then
            self.db.completedPlayers[k] = nil
        end
    end
end

-- ---------------------------------------------------------------------------
-- Guild / Friend Membership Helpers
-- ---------------------------------------------------------------------------

function State:IsGuildMember(nameOrKey)
    local key = Compat.PlayerKey(nameOrKey)
    if not key then
        return false
    end
    return self.runtime.guildMembers[key] ~= nil
end

function State:IsFriend(nameOrKey)
    local key = Compat.PlayerKey(nameOrKey)
    if not key then
        return false
    end
    return self.runtime.friendMembers[key] ~= nil
end

function State:GetMemberClass(nameOrKey)
    local key = Compat.PlayerKey(nameOrKey)
    if not key then
        return nil
    end
    local g = self.runtime.guildMembers[key]
    if g and g.classFile then
        return g.classFile
    end
    local f = self.runtime.friendMembers[key]
    if f and f.classFile then
        return f.classFile
    end
    return nil
end

function State:RecordActionForbidden(actionName, isBlocked)
    local rt = self.runtime
    rt.forbiddenCount = (rt.forbiddenCount or 0) + 1
    rt.lastForbiddenAction = Compat.SafeString(actionName, "unknown")
    if not isBlocked then
        rt.chatCircuitBroken = true
    end
    -- Persist lightweight diagnostic trace to CampBuddyDB for exact root-cause inspection
    if self.db and not self.logoutLocked then
        self.db.debugForbidden = type(self.db.debugForbidden) == "table" and self.db.debugForbidden or {}
        local stack = ""
        if type(_G.debugstack) == "function" then
            local okS, st = pcall(_G.debugstack, 2, 6, 0)
            stack = okS and Compat.SafeString(st, "") or ""
        end
        tinsert(self.db.debugForbidden, {
            epoch = Compat.NowEpoch(),
            func = rt.lastForbiddenAction,
            blocked = isBlocked == true,
            inCombat = Compat.InCombat(),
            stack = stack,
        })
        while #self.db.debugForbidden > 15 do
            table.remove(self.db.debugForbidden, 1)
        end
    end
    Compat.Print("|cFFF87171检测到暴雪受保护动作限制 (" .. rt.lastForbiddenAction .. ")，已自动触发安全降级保护。|r")
    self:Fire("STATUS_CHANGED")
end

function State:ResetCircuitBreaker()
    self.runtime.chatCircuitBroken = false
    self:Fire("STATUS_CHANGED")
end
