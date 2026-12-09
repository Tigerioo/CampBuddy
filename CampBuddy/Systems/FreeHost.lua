local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local FreeHost = {}
ns.FreeHost = FreeHost

local lower = string.lower
local find = string.find
local format = string.format
local max = math.max
local pairs = pairs
local ipairs = ipairs
local tinsert = table.insert
local tremove = table.remove

FreeHost.INVITE_TIMEOUT_SEC = 65
FreeHost.remindedComplete = {} -- [sessionId .. ":" .. playerKey] = true

-- ---------------------------------------------------------------------------
-- Whitelist & Eligibility Checks (100% Free Community Hosting, Zero Trade)
-- ---------------------------------------------------------------------------

function FreeHost:IsAllowedGuest(senderName, distribution, isBNetFriend)
    local st = State.settings
    if st.allowPublic then
        return true, "PUBLIC"
    end
    if st.allowGuild and (distribution == "GUILD" or State:IsGuildMember(senderName)) then
        return true, "GUILD"
    end
    if st.allowFriends and (isBNetFriend or State:IsFriend(senderName)) then
        return true, "FRIEND"
    end
    return false, "NOT_WHITELISTED"
end

function FreeHost:IsMemberProtected(playerKey, playerName)
    if State:IsProtected(playerKey) then
        return true
    end
    if State.settings.protectFriendsAndGuild then
        if State:IsFriend(playerName or playerKey) or State:IsGuildMember(playerName or playerKey) then
            return true
        end
    end
    return false
end

function FreeHost:CanAcceptGuests(nowEpoch)
    local s = State.session
    local st = State.settings
    if not st.hostEnabled then
        return false, "HOST_DISABLED"
    end
    if not s or not s.active then
        return false, "NOT_ACTIVE"
    end
    if s.paused then
        return false, "PAUSED"
    end
    if st.requireCampfireForHost and not State.runtime.hasCampfire then
        return false, "NO_CAMPFIRE"
    end
    if Compat.IsInRaid() then
        return false, "IN_RAID"
    end
    if Compat.IsInGroup() and not Compat.IsGroupLeader() then
        return false, "NOT_LEADER"
    end
    local remain = ns.CampStatus and ns.CampStatus:GetRemainingSec(nowEpoch) or 0
    local cutoff = Compat.SafeNumber(st.stopInviteRemainSec, 90) or 90
    if remain <= cutoff then
        return false, "CUTOFF"
    end
    return true, "OK"
end

function FreeHost:IsInCurrentParty(playerKey)
    if not playerKey then
        return false
    end
    for _, m in ipairs(State.runtime.partyMembers) do
        if m.key == playerKey then
            return true
        end
    end
    return false
end

function FreeHost:IsQueued(playerKey)
    if not playerKey then
        return false
    end
    for idx, q in ipairs(State.runtime.queue) do
        if q.key == playerKey then
            return true, idx
        end
    end
    return false, nil
end

function FreeHost:CountActivePendingInvites(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local count = 0
    for k, ts in pairs(State.runtime.pendingInvites) do
        if (now - ts) >= self.INVITE_TIMEOUT_SEC then
            State.runtime.pendingInvites[k] = nil
        else
            count = count + 1
        end
    end
    return count
end

function FreeHost:GetAvailableSlots(nowEpoch)
    local maxSlots = Compat.GetMaxGroupSize()
    local current = Compat.GetGroupSize()
    local pending = self:CountActivePendingInvites(nowEpoch)
    return max(0, maxSlots - current - pending)
end

-- ---------------------------------------------------------------------------
-- Core Invite / Queue Pipeline
-- ---------------------------------------------------------------------------

function FreeHost:EnqueueOrInvite(rawTarget, sourceTag, bypassDedup, nowEpoch)
    local normName = Compat.NormalizeName(rawTarget)
    local key = Compat.PlayerKey(normName)
    if not normName or not key then
        return false, "INVALID_NAME"
    end
    if State.playerKey ~= "" and key == State.playerKey then
        return false, "SELF"
    end

    local now = nowEpoch or Compat.NowEpoch()
    if self:IsInCurrentParty(key) then
        return false, "IN_PARTY"
    end
    if not bypassDedup then
        if self:IsQueued(key) then
            return false, "QUEUED"
        end
        if State.runtime.pendingInvites[key] and (now - State.runtime.pendingInvites[key]) < self.INVITE_TIMEOUT_SEC then
            return false, "PENDING_INVITE"
        end
        if State:IsRecentlyCompleted(key, now) then
            return false, "DEDUP_COOLDOWN"
        end
    end

    if self:GetAvailableSlots(now) > 0 then
        local ok = Compat.InviteUnit(normName)
        if ok then
            State.runtime.pendingInvites[key] = now
            Compat.Print(format("已免费邀请 %s 加入营地小队（来源：%s）。", Compat.ShortName(normName), sourceTag or "公益"))
            State:Fire("HOST_CHANGED")
            return true, "INVITED"
        end
        return false, "INVITE_FAILED"
    else
        if self:IsQueued(key) then
            return false, "QUEUED"
        end
        tinsert(State.runtime.queue, {
            key = key,
            name = normName,
            shortName = Compat.ShortName(normName),
            source = sourceTag or "公益",
            requestedAt = now,
        })
        Compat.Print(format("小队已满，已将 %s 加入排队（当前第 %d 位）。",
            Compat.ShortName(normName), #State.runtime.queue))
        State:Fire("HOST_CHANGED")
        return true, "QUEUED"
    end
end

-- Entry A: Silent Addon Request (V1|REQ from CampSync)
function FreeHost:HandleAddonRequest(senderName, distribution, charLevel, hasRestDebuff, isBNetFriend)
    local canAccept, reason = self:CanAcceptGuests()
    if not canAccept then
        return false, reason
    end
    local allowed, wlSource = self:IsAllowedGuest(senderName, distribution, isBNetFriend)
    if not allowed then
        return false, "NOT_WHITELISTED"
    end
    if hasRestDebuff then
        return false, "HAS_REST_DEBUFF"
    end
    return self:EnqueueOrInvite(senderName, wlSource .. "插件", false)
end

-- Entry B: Free Chat Keyword Matching (GUILD / WHISPER / SAY)
local EVENT_TO_CHANNEL = {
    CHAT_MSG_GUILD = "GUILD",
    CHAT_MSG_WHISPER = "WHISPER",
    CHAT_MSG_SAY = "SAY",
}

function FreeHost:MatchesFreeKeyword(text, channel)
    local trimmed = Compat.Trim(text)
    if trimmed == "" then
        return false
    end
    local lowerText = lower(trimmed)

    -- 1. Exclude camp announcement strings to prevent self-trigger loops
    local excludes = Compat.SplitCSV(State.settings.excludeKeywords)
    for _, ex in ipairs(excludes) do
        if find(lowerText, lower(ex), 1, true) then
            return false
        end
    end

    -- 2. Main free keywords (substring match on all enabled channels)
    local keywords = Compat.SplitCSV(State.settings.inviteKeywords)
    for _, kw in ipairs(keywords) do
        if find(lowerText, lower(kw), 1, true) then
            return true
        end
    end

    -- 3. Short keywords (exact trimmed match on GUILD and WHISPER to avoid noisy chat false triggers)
    if channel == "GUILD" or channel == "WHISPER" then
        local shorts = Compat.SplitCSV(State.settings.guildShortKeywords)
        for _, sk in ipairs(shorts) do
            if lowerText == lower(sk) then
                return true
            end
        end
    end

    return false
end

function FreeHost:HandleChatMessage(event, rawText, rawSender)
    local channel = EVENT_TO_CHANNEL[event]
    if not channel then
        return false, "UNSUPPORTED_CHANNEL"
    end
    if not (State.settings.channels and State.settings.channels[channel]) then
        return false, "CHANNEL_DISABLED"
    end

    -- Secret value protection
    local text = Compat.SafeString(rawText)
    local sender = Compat.SafeString(rawSender)
    if not text or not sender then
        return false, "SECRET_OR_NIL"
    end

    local canAccept, reason = self:CanAcceptGuests()
    if not canAccept then
        return false, reason
    end

    if not self:MatchesFreeKeyword(text, channel) then
        return false, "NO_KEYWORD"
    end

    local allowed, wlSource = self:IsAllowedGuest(sender, channel, false)
    if not allowed then
        return false, "NOT_WHITELISTED"
    end

    return self:EnqueueOrInvite(sender, wlSource .. "口令", false)
end

function FreeHost:AdvanceQueue(nowEpoch)
    if #State.runtime.queue == 0 then
        return 0
    end
    local canAccept = self:CanAcceptGuests(nowEpoch)
    if not canAccept then
        return 0
    end

    local invited = 0
    local now = nowEpoch or Compat.NowEpoch()
    while #State.runtime.queue > 0 and self:GetAvailableSlots(now) > 0 do
        local entry = tremove(State.runtime.queue, 1)
        if entry and not self:IsInCurrentParty(entry.key) and not State:IsRecentlyCompleted(entry.key, now) then
            local ok = Compat.InviteUnit(entry.name)
            if ok then
                State.runtime.pendingInvites[entry.key] = now
                invited = invited + 1
                Compat.Print(format("空位已腾出，已自动顺延邀请排队中的 %s。", entry.shortName))
            end
        end
    end

    if invited > 0 then
        State:Fire("HOST_CHANGED")
    end
    return invited
end

function FreeHost:ClearQueue()
    State.runtime.queue = {}
    State.runtime.pendingInvites = {}
    State.runtime.pendingKicks = {}
    State:Fire("HOST_CHANGED")
end

-- Manual controls (panel buttons)
function FreeHost:ManualInvite(targetName)
    if not targetName or Compat.Trim(targetName) == "" then
        return false
    end
    return self:EnqueueOrInvite(targetName, "手动补组", true)
end

function FreeHost:ManualKick(playerKey)
    for _, m in ipairs(State.runtime.partyMembers) do
        if m.key == playerKey then
            State.runtime.pendingKicks[playerKey] = nil
            local ok = Compat.UninviteUnit(m.name)
            if ok then
                Compat.Print(format("已手动将 %s 移出小队腾出空位。", m.shortName))
            end
            return ok
        end
    end
    return false
end

function FreeHost:RemoveFromQueue(playerKey)
    for idx, q in ipairs(State.runtime.queue) do
        if q.key == playerKey then
            tremove(State.runtime.queue, idx)
            State:Fire("HOST_CHANGED")
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Party Member Scanning, Completion Detection & Gentle Kick
-- ---------------------------------------------------------------------------

function FreeHost:ScanPartyMembers(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local members = {}
    local presentKeys = {}

    local restIDs = State.settings.restBuffSpellIDs or {}
    local completeIDs = State.settings.completeSpellIDs or {}
    local sessionActive = State.session and State.session.active and not State.session.paused
    local canLeadKick = sessionActive and (not Compat.IsInRaid()) and Compat.IsGroupLeader()

    for i = 1, 4 do
        local unit = "party" .. i
        local exists = false
        if type(_G.UnitExists) == "function" then
            local ok, ex = pcall(_G.UnitExists, unit)
            exists = ok and Compat.SafeBoolean(ex, false) or false
        end
        if exists then
            local fullName = Compat.GetUnitFullName(unit)
            local key = Compat.PlayerKey(fullName)
            if fullName and key then
                presentKeys[key] = true
                -- Clear pending invite & queue entry once member has joined
                State.runtime.pendingInvites[key] = nil
                self:RemoveFromQueue(key)

                local classFile = Compat.GetUnitClassFile(unit)
                local isResting = false
                local isComplete = false

                local helpful = Compat.GetUnitAuras(unit, "HELPFUL")
                for _, aura in ipairs(helpful) do
                    local sid = aura.spellId
                    local name = aura.name or ""
                    if (sid and completeIDs[sid]) or sid == 1229741 or name == "露营增益" then
                        isComplete = true
                    end
                    if (sid and restIDs[sid]) or sid == 1229739 or name == "温馨营火" or sid == 1283391 then
                        isResting = true
                    end
                end

                local harmful = Compat.GetUnitAuras(unit, "HARMFUL")
                for _, aura in ipairs(harmful) do
                    local sid = aura.spellId
                    local name = aura.name or ""
                    if (sid and completeIDs[sid]) or sid == 1229451 or sid == 1227491 or name == "强化休息" then
                        isComplete = true
                    end
                end

                local isProtected = self:IsMemberProtected(key, fullName)
                local pendingKick = State.runtime.pendingKicks[key]

                if isComplete then
                    State:MarkCompleted(key, now)
                    if State.session and State.session.active then
                        State:RecordHelped(key, now)
                    end
                    if isProtected then
                        -- Cancel any pending kick if newly protected
                        State.runtime.pendingKicks[key] = nil
                        pendingKick = nil
                    elseif canLeadKick and State.settings.autoKickOnComplete then
                        if not pendingKick then
                            local delay = Compat.SafeNumber(State.settings.kickDelaySec, 3) or 3
                            pendingKick = {
                                key = key,
                                name = fullName,
                                shortName = Compat.ShortName(fullName),
                                unit = unit,
                                kickAt = now + max(0, delay),
                                whispered = false,
                            }
                            State.runtime.pendingKicks[key] = pendingKick
                        end
                    elseif sessionActive and not State.settings.autoKickOnComplete then
                        local rKey = tostring(State.session.sessionId or 0) .. ":" .. key
                        if not self.remindedComplete[rKey] then
                            self.remindedComplete[rKey] = true
                            Compat.Print(format("%s 已获得露营效果（当前为仅提醒模式，可手动点击「踢」腾位）。",
                                Compat.ShortName(fullName)))
                        end
                    end
                end

                tinsert(members, {
                    unit = unit,
                    key = key,
                    name = fullName,
                    shortName = Compat.ShortName(fullName),
                    classFile = classFile,
                    isResting = isResting,
                    isComplete = isComplete,
                    isProtected = isProtected,
                    pendingKick = pendingKick,
                })
            end
        end
    end

    -- Clean up pendingKicks for members who already left party
    for k in pairs(State.runtime.pendingKicks) do
        if not presentKeys[k] then
            State.runtime.pendingKicks[k] = nil
        end
    end

    State.runtime.partyMembers = members
    State:Fire("HOST_CHANGED")
    return members
end

function FreeHost:ProcessPendingKicks(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local s = State.session
    if not s or not s.active or s.paused or not State.settings.autoKickOnComplete or Compat.IsInRaid() or not Compat.IsGroupLeader() then
        return 0
    end

    local kicked = 0
    for key, pk in pairs(State.runtime.pendingKicks) do
        if self:IsMemberProtected(key, pk.name) then
            State.runtime.pendingKicks[key] = nil
        elseif now >= (pk.kickAt or 0) then
            if State.settings.whisperOnKick and not pk.whispered then
                local msg = Compat.Trim(State.settings.kickWhisperText or "")
                if msg ~= "" then
                    Compat.SendChat(msg, "WHISPER", pk.name, false)
                end
                pk.whispered = true
            end
            Compat.UninviteUnit(pk.name)
            State.runtime.pendingKicks[key] = nil
            kicked = kicked + 1
            Compat.Print(format("已温和腾出 %s 的小队空位给下一位小伙伴。", pk.shortName))
        end
    end

    if kicked > 0 then
        State:Fire("HOST_CHANGED")
    end
    return kicked
end

-- ---------------------------------------------------------------------------
-- 2m / 1m Party Warnings & 90s Cutoff Protection
-- ---------------------------------------------------------------------------

function FreeHost:CheckSessionWarnings(nowEpoch)
    local s = State.session
    if not s or not s.active then
        return
    end
    local remain = ns.CampStatus and ns.CampStatus:GetRemainingSec(nowEpoch) or 0
    if remain <= 0 then
        return
    end

    local cutoff = Compat.SafeNumber(State.settings.stopInviteRemainSec, 90) or 90

    -- 1-minute warning (takes precedence over 2m warning if jumping directly under 60s)
    if remain <= 60 and not s.partyWarned1m then
        s.partyWarned2m = true
        s.partyWarned1m = true
        if State.settings.partyCountdownWarn and Compat.IsInGroup() then
            Compat.SendChat("【露营管家】帐篷仅剩最后 1 分钟，请队内小伙伴抓紧坐满收尾！", "PARTY", nil, false)
        end
    elseif remain <= 120 and remain > 60 and not s.partyWarned2m then
        s.partyWarned2m = true
        if State.settings.partyCountdownWarn and Compat.IsInGroup() then
            Compat.SendChat("【露营管家】帐篷剩余约 2 分钟，还没拿到休息经验与露营 Buff 的小伙伴请抓紧坐下！", "PARTY", nil, false)
        end
    end

    -- 90s cutoff: stop accepting new guests so current party members have enough time
    if remain <= cutoff and not s.cutoffNotified then
        s.cutoffNotified = true
        State.runtime.queue = {}
        Compat.Print(format("帐篷剩余不足 %d 秒，已自动停止接待新客人，专心服务队内最后一批小伙伴。", cutoff))
        if ns.CampSync and ns.CampSync.BroadcastUpdate then
            ns.CampSync:BroadcastUpdate(true)
        end
        State:Fire("SESSION_CHANGED")
    end
end

-- ---------------------------------------------------------------------------
-- One-Click Hardware-Event Announcement (Zero Background Spam)
-- ---------------------------------------------------------------------------

function FreeHost:BuildAnnouncementText(channel)
    local mapID, x, y, zoneName = Compat.GetPlayerPosition()
    local coordStr = (mapID and mapID > 0) and format("(%.1f, %.1f)", x * 100, y * 100) or ""
    local s = State.session
    local remain = ns.CampStatus and ns.CampStatus:GetRemainingSec() or 0
    local remainStr = (s and s.active) and Compat.FormatMMSS(remain) or "开放中"
    local tentLabel = (s and s.tentName and s.tentName ~= "") and s.tentName or "免费营地"
    local cur = Compat.GetGroupSize()
    local maxCnt = Compat.GetMaxGroupSize()
    local freeSlots = max(0, maxCnt - cur)

    local kwList = Compat.SplitCSV(State.settings.inviteKeywords)
    local primaryKw = kwList[1] or "求组帐篷"

    if channel == "GUILD" then
        if s and s.active and s.pausedByNoFire then
            return format("[露营管家] 我在 %s%s 支起了%s（剩 %s，空位 %d/%d），正在补点营火，稍候扣 1 或「%s」免费蹭！",
                zoneName, coordStr, tentLabel, remainStr, freeSlots, maxCnt, primaryKw)
        end
        return format("[露营管家] 我在 %s%s 支起了免费营地（%s，剩 %s，空位 %d/%d），公会小伙伴扣 1 或「%s」自动进组免费蹭！",
            zoneName, coordStr, tentLabel, remainStr, freeSlots, maxCnt, primaryKw)
    else
        return format("[露营管家] %s%s 免费公益帐篷开放中（%s，剩 %s，空位 %d/%d），密语或喊「%s」自动进组，欢迎来蹭！",
            zoneName, coordStr, tentLabel, remainStr, freeSlots, maxCnt, primaryKw)
    end
end

-- Auto-announce once to GUILD when placing a tent / starting hosting (respects privacy & combat guards)
function FreeHost:TryAutoAnnounceGuild()
    local s = State.session
    local st = State.settings
    if not s or not s.active or s.guildAnnounced then
        return false, "NOT_ELIGIBLE"
    end
    if not st.autoAnnounceGuildOnTent or not st.shareWithGuild then
        return false, "DISABLED"
    end
    if not Compat.IsInGuild() then
        return false, "NO_GUILD"
    end
    if Compat.InCombat() then
        return false, "IN_COMBAT"
    end

    local text = self:BuildAnnouncementText("GUILD")
    local ok, err = Compat.SendChat(text, "GUILD", nil, false)
    if ok then
        s.guildAnnounced = true
        Compat.Print("已自动在公会频道发送营地开放通知。")
    end
    return ok, err
end

-- MUST only be called from an explicit user button click!
function FreeHost:SendHostAnnouncement(channel)
    channel = string.upper(Compat.SafeString(channel, "GUILD") or "GUILD")
    if (channel == "SAY" or channel == "YELL") and not State.settings.allowPublic then
        Compat.Print("未开启「允许所有人公益参与」，已改用公会公告。")
        channel = "GUILD"
    end
    if channel == "GUILD" and not Compat.IsInGuild() then
        Compat.Print("当前未加入公会，无法发送公会公告。")
        return false
    end

    local text = self:BuildAnnouncementText(channel)
    local ok, err = Compat.SendChat(text, channel, nil, true)
    if ok then
        if channel == "GUILD" and State.session and State.session.active then
            State.session.guildAnnounced = true
        end
        Compat.Print("已发送公益营地公告到 " .. channel .. " 频道。")
    else
        Compat.Print("发送公告失败：" .. tostring(err or "受保护限制"))
    end
    return ok
end

-- ---------------------------------------------------------------------------
-- 1-Second Heartbeat
-- ---------------------------------------------------------------------------

function FreeHost:OnTick(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    self:CheckSessionWarnings(now)
    self:ScanPartyMembers(now)
    self:ProcessPendingKicks(now)
    self:AdvanceQueue(now)
    State:PruneExpiredCompleted(now)
end
