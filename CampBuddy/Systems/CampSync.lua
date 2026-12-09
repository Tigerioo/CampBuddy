local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local CampSync = {}
ns.CampSync = CampSync

CampSync.PREFIX = "CAMPBUDDY1"
CampSync.PROTOCOL_VERSION = "V1"
CampSync.MAX_PACKET_BYTES = 220
CampSync.UPD_THROTTLE_SEC = 5
CampSync.PING_COOLDOWN_SEC = 30
CampSync.PEER_STALE_SEC = 1800

local floor = math.floor
local max = math.max
local min = math.min
local random = math.random
local format = string.format
local tonumber = tonumber
local tostring = tostring
local pairs = pairs
local ipairs = ipairs
local tinsert = table.insert
local tsort = table.sort
local pcall = pcall

CampSync.lastUpdMono = -999
CampSync.updPending = false
CampSync.lastPingMono = -999
CampSync.lastRosterReqMono = -999
CampSync.pingReplyScheduled = {} -- [channelKey] = true

-- ---------------------------------------------------------------------------
-- Initialization & Roster Caching
-- ---------------------------------------------------------------------------

function CampSync:Init()
    Compat.RegisterAddonPrefix(self.PREFIX)
    self:RefreshGuildRoster()
    self:RefreshFriendsRoster()
end

-- NOTE: Do NOT call C_GuildInfo.GuildRoster() or C_FriendList.ShowFriends() automatically
-- from background login events on WoW 12.x/16001, as automated social API calls can trigger
-- ADDON_ACTION_FORBIDDEN or taint native social frames. Rely on passive roster reads & events.
function CampSync:RequestRosterUpdate()
    self:RefreshGuildRoster()
    self:RefreshFriendsRoster()
end

function CampSync:RefreshGuildRoster()
    local map = {}
    if Compat.IsInGuild() and type(_G.GetNumGuildMembers) == "function" and type(_G.GetGuildRosterInfo) == "function" then
        local okNum, total = pcall(_G.GetNumGuildMembers)
        total = okNum and Compat.SafeNumber(total, 0) or 0
        for i = 1, total do
            local ok, fullName, _, _, _, _, _, _, _, online, _, classFile = pcall(_G.GetGuildRosterInfo, i)
            if ok then
                local norm = Compat.NormalizeName(fullName)
                local key = Compat.PlayerKey(norm)
                if key then
                    map[key] = {
                        name = norm,
                        shortName = Compat.ShortName(norm),
                        classFile = Compat.SafeString(classFile),
                        online = Compat.SafeBoolean(online, false) or false,
                    }
                end
            end
        end
    end
    State.runtime.guildMembers = map
end

function CampSync:RefreshFriendsRoster()
    local map = {}

    -- 1. Character friends (modern C_FriendList or legacy GetFriendInfo)
    if type(_G.C_FriendList) == "table" and type(_G.C_FriendList.GetNumFriends) == "function" then
        local okNum, count = pcall(_G.C_FriendList.GetNumFriends)
        count = okNum and Compat.SafeNumber(count, 0) or 0
        for i = 1, count do
            local ok, info = pcall(_G.C_FriendList.GetFriendInfoByIndex, i)
            if ok and type(info) == "table" then
                local norm = Compat.NormalizeName(info.name)
                local key = Compat.PlayerKey(norm)
                if key then
                    map[key] = {
                        name = norm,
                        shortName = Compat.ShortName(norm),
                        classFile = Compat.NormalizeClassFile(info.className),
                        online = Compat.SafeBoolean(info.connected, false) or false,
                        isBNet = false,
                    }
                end
            end
        end
    elseif type(_G.GetNumFriends) == "function" and type(_G.GetFriendInfo) == "function" then
        local okNum, count = pcall(_G.GetNumFriends)
        count = okNum and Compat.SafeNumber(count, 0) or 0
        for i = 1, count do
            local ok, name, _, classFile, _, connected = pcall(_G.GetFriendInfo, i)
            if ok then
                local norm = Compat.NormalizeName(name)
                local key = Compat.PlayerKey(norm)
                if key then
                    map[key] = {
                        name = norm,
                        shortName = Compat.ShortName(norm),
                        classFile = Compat.NormalizeClassFile(classFile),
                        online = Compat.SafeBoolean(connected, false) or false,
                        isBNet = false,
                    }
                end
            end
        end
    end

    -- 2. Battle.net friends (same faction WoW clients)
    local ownFaction = nil
    if type(_G.UnitFactionGroup) == "function" then
        local okF, f = pcall(_G.UnitFactionGroup, "player")
        ownFaction = okF and Compat.SafeString(f)
    end

    if type(_G.BNGetNumFriends) == "function" and type(_G.C_BattleNet) == "table"
        and type(_G.C_BattleNet.GetFriendAccountInfo) == "function" then
        local function RecordBNetGameAccount(acc, ga)
            if type(ga) ~= "table" then
                return
            end
            local isOnline = Compat.SafeBoolean(ga.isOnline, false)
            local client = Compat.SafeString(ga.clientProgram, "")
            local charName = Compat.SafeString(ga.characterName)
            local realmName = Compat.SafeString(ga.realmName, "")
            local faction = Compat.SafeString(ga.factionName)
            local gameAccountID = Compat.SafeNumber(ga.gameAccountID)
            local sameFaction = (not ownFaction) or (not faction) or (faction == ownFaction)

            if isOnline and (client == "WoW" or client == "") and charName and charName ~= "" and sameFaction then
                local raw = (realmName ~= "") and (charName .. "-" .. realmName) or charName
                local norm = Compat.NormalizeName(raw)
                local key = Compat.PlayerKey(norm)
                if key then
                    map[key] = {
                        name = norm,
                        shortName = Compat.ShortName(norm),
                        classFile = Compat.NormalizeClassFile(ga.className),
                        online = true,
                        isBNet = true,
                        gameAccountID = gameAccountID,
                        bnetAccountID = Compat.SafeNumber(acc.bnetAccountID),
                    }
                end
            end
        end

        local okNum, totalBNet = pcall(_G.BNGetNumFriends)
        totalBNet = okNum and Compat.SafeNumber(totalBNet, 0) or 0
        local hasMultiGA = type(_G.C_BattleNet.GetFriendNumGameAccounts) == "function"
            and type(_G.C_BattleNet.GetFriendGameAccountInfo) == "function"
        for i = 1, totalBNet do
            local okAcc, acc = pcall(_G.C_BattleNet.GetFriendAccountInfo, i)
            if okAcc and type(acc) == "table" then
                local scannedMulti = false
                if hasMultiGA then
                    local okCount, numGA = pcall(_G.C_BattleNet.GetFriendNumGameAccounts, i)
                    numGA = okCount and Compat.SafeNumber(numGA, 0) or 0
                    if numGA > 0 then
                        scannedMulti = true
                        for j = 1, numGA do
                            local okGA, ga = pcall(_G.C_BattleNet.GetFriendGameAccountInfo, i, j)
                            if okGA and type(ga) == "table" then
                                RecordBNetGameAccount(acc, ga)
                            end
                        end
                    end
                end
                if not scannedMulti and type(acc.gameAccountInfo) == "table" then
                    RecordBNetGameAccount(acc, acc.gameAccountInfo)
                end
            end
        end
    end

    State.runtime.friendMembers = map
end

-- ---------------------------------------------------------------------------
-- Wire Format Builders & Parser (Strictly < 220 bytes, ASCII + `|`)
-- ---------------------------------------------------------------------------

local function SplitPipe(msg)
    local parts = {}
    local idx = 1
    local len = #msg
    while idx <= len + 1 do
        local p = string.find(msg, "|", idx, true)
        if p then
            tinsert(parts, string.sub(msg, idx, p - 1))
            idx = p + 1
        else
            tinsert(parts, string.sub(msg, idx))
            break
        end
    end
    return parts
end

function CampSync:ComputeHostMode()
    local s = State.session
    if not s or not s.active then
        return "SELF"
    end
    if not State.settings.hostEnabled then
        return "SELF"
    end
    if s.paused then
        return "PAUSED"
    end
    local remain = ns.CampStatus and ns.CampStatus:GetRemainingSec() or 0
    local cutoff = Compat.SafeNumber(State.settings.stopInviteRemainSec, 90) or 90
    if remain <= cutoff then
        return "CUTOFF"
    end
    return "OPEN"
end

function CampSync:BuildOpenPacket()
    local s = State.session
    local tentType = Compat.SanitizeWireField((s and s.tentType) or "SENIOR", 12)
    local expires = floor(Compat.SafeNumber(s and s.expiresEpoch, 0) or 0)
    local mapID, x, y, zoneName = Compat.GetPlayerPosition()
    local x100 = format("%.1f", max(0, min(100, (x or 0) * 100)))
    local y100 = format("%.1f", max(0, min(100, (y or 0) * 100)))
    local partyCnt = Compat.GetGroupSize()
    local maxCnt = Compat.GetMaxGroupSize()
    local hostMode = self:ComputeHostMode()
    local buffMask = (ns.BuffAdvisor and ns.BuffAdvisor:GetBuffMask()) or 0

    local prefix = format("V1|OPEN|%s|%d|%d|%s|%s|%d|%d|%s|%d|",
        tentType, expires, mapID, x100, y100, partyCnt, maxCnt, hostMode, buffMask)
    local zoneBudget = max(0, self.MAX_PACKET_BYTES - #prefix)
    local safeZone = Compat.SanitizeWireField(zoneName, zoneBudget)
    return prefix .. safeZone
end

function CampSync:BuildUpdPacket()
    local s = State.session
    local expires = floor(Compat.SafeNumber(s and s.expiresEpoch, 0) or 0)
    local partyCnt = Compat.GetGroupSize()
    local maxCnt = Compat.GetMaxGroupSize()
    local hostMode = self:ComputeHostMode()
    local buffMask = (ns.BuffAdvisor and ns.BuffAdvisor:GetBuffMask()) or 0
    local paused = (s and s.paused) and 1 or 0
    return format("V1|UPD|%d|%d|%d|%s|%d|%d", expires, partyCnt, maxCnt, hostMode, buffMask, paused)
end

function CampSync:BuildClosePacket()
    return "V1|CLOSE"
end

function CampSync:BuildPingPacket()
    return "V1|PING"
end

function CampSync:BuildStatPacket()
    local now = Compat.NowEpoch()
    local seniorRem = Compat.GetItemCooldownRemaining(ns.CampStatus and ns.CampStatus.SENIOR_TENT_ITEM_ID or 288185)
    local tentReadyAt = seniorRem > 0 and (now + floor(seniorRem)) or 0

    local bagId = ns.CampStatus and ns.CampStatus.SLEEPING_BAG_ITEM_ID or 211527
    local bagReadyAt = -1
    if Compat.GetItemCount(bagId) > 0 then
        local bagRem = Compat.GetItemCooldownRemaining(bagId)
        bagReadyAt = bagRem > 0 and (now + floor(bagRem)) or 0
    end

    local profMask = State.runtime.profMask or 0
    if ns.BuffAdvisor and ns.BuffAdvisor.ScanPlayerProfessions then
        profMask = ns.BuffAdvisor:ScanPlayerProfessions()
    end

    return format("V1|STAT|%d|%d|%d", tentReadyAt, bagReadyAt, profMask)
end

function CampSync:BuildReqPacket()
    local level = 1
    if type(_G.UnitLevel) == "function" then
        local ok, lv = pcall(_G.UnitLevel, "player")
        level = (ok and Compat.SafeNumber(lv, 1)) or 1
    end
    local hasRestDebuff = ((State.runtime.restCdRemainSec or 0) > 0) and 1 or 0
    return format("V1|REQ|%d|%d", level, hasRestDebuff)
end

-- ---------------------------------------------------------------------------
-- Outgoing Broadcasts (Privacy-Gated)
-- ---------------------------------------------------------------------------

function CampSync:SendToFriends(packet)
    if not State.settings.shareWithFriends then
        return 0
    end
    local sent = 0
    local ownKey = State.playerKey
    for key, f in pairs(State.runtime.friendMembers) do
        if f.online and key ~= ownKey then
            if f.isBNet and f.gameAccountID then
                if Compat.SendBNetAddonMessage(f.gameAccountID, self.PREFIX, packet) then
                    sent = sent + 1
                end
            elseif f.name and f.name ~= "" then
                if Compat.SendAddonMessage(self.PREFIX, packet, "WHISPER", f.name) then
                    sent = sent + 1
                end
            end
        end
    end
    return sent
end

function CampSync:SendToChannels(packet, includeParty)
    local sent = 0
    if State.settings.shareWithGuild and Compat.IsInGuild() then
        if Compat.SendAddonMessage(self.PREFIX, packet, "GUILD") then
            sent = sent + 1
        end
    end
    sent = sent + self:SendToFriends(packet)
    if includeParty and Compat.IsInGroup() then
        local dist = Compat.IsInRaid() and "RAID" or "PARTY"
        if Compat.SendAddonMessage(self.PREFIX, packet, dist) then
            sent = sent + 1
        end
    end
    return sent
end

function CampSync:BroadcastOpen()
    if not State.session or not State.session.active then
        return 0
    end
    local pkt = self:BuildOpenPacket()
    self.lastUpdMono = Compat.NowMono()
    return self:SendToChannels(pkt, true)
end

function CampSync:BroadcastUpdate(force)
    if not State.session or not State.session.active then
        return 0
    end
    local nowMono = Compat.NowMono()
    if not force and (nowMono - self.lastUpdMono) < self.UPD_THROTTLE_SEC then
        if not self.updPending then
            self.updPending = true
            local wait = max(0.2, self.UPD_THROTTLE_SEC - (nowMono - self.lastUpdMono))
            Compat.After(wait, function()
                self.updPending = false
                if State.session and State.session.active then
                    self:BroadcastUpdate(true)
                end
            end)
        end
        return 0
    end
    self.lastUpdMono = nowMono
    local pkt = self:BuildUpdPacket()
    return self:SendToChannels(pkt, true)
end

function CampSync:BroadcastClose()
    local pkt = self:BuildClosePacket()
    return self:SendToChannels(pkt, true)
end

function CampSync:SendPing(manual)
    if not manual and Compat.InCombat() then
        return false
    end
    local nowMono = Compat.NowMono()
    if (nowMono - self.lastPingMono) < self.PING_COOLDOWN_SEC then
        if manual then
            local wait = floor(self.PING_COOLDOWN_SEC - (nowMono - self.lastPingMono) + 0.5)
            Compat.Print(format("雷达刷新冷却中，请 %d 秒后再试。", max(1, wait)))
        end
        return false
    end
    self.lastPingMono = nowMono

    local pkt = self:BuildPingPacket()
    local sent = 0
    if Compat.IsInGuild() then
        if Compat.SendAddonMessage(self.PREFIX, pkt, "GUILD") then
            sent = sent + 1
        end
    end
    -- Only ping individual online friends/BNet on explicit manual refresh to avoid login burst / BNet restrictions
    if manual and State.settings.shareWithFriends then
        sent = sent + self:SendToFriends(pkt)
    end
    if manual then
        Compat.Print("已向公会与在线好友发送营地雷达刷新请求。")
    end
    return sent > 0
end

function CampSync:SchedulePingReply(distribution, replyTarget, bnetGameAccountID)
    if distribution == "GUILD" and not State.settings.shareWithGuild then
        return false
    end
    if (distribution == "WHISPER" or distribution == "BNET") and not State.settings.shareWithFriends then
        return false
    end

    local dedupKey = distribution .. ":" .. tostring(replyTarget or bnetGameAccountID or "")
    if self.pingReplyScheduled[dedupKey] then
        return false
    end
    self.pingReplyScheduled[dedupKey] = true

    -- Random backoff 0.5~3.0s to prevent large-guild reply storms
    local delay = 0.5 + random() * 2.5
    Compat.After(delay, function()
        self.pingReplyScheduled[dedupKey] = nil
        -- Re-check privacy toggle in case user turned it off during backoff!
        if distribution == "GUILD" and not State.settings.shareWithGuild then
            return
        end
        if (distribution == "WHISPER" or distribution == "BNET") and not State.settings.shareWithFriends then
            return
        end

        local statPkt = self:BuildStatPacket()
        local openPkt = (State.session and State.session.active) and self:BuildOpenPacket() or nil

        if distribution == "GUILD" then
            if Compat.IsInGuild() then
                Compat.SendAddonMessage(self.PREFIX, statPkt, "GUILD")
                if openPkt then
                    Compat.SendAddonMessage(self.PREFIX, openPkt, "GUILD")
                end
            end
        elseif distribution == "BNET" and bnetGameAccountID then
            Compat.SendBNetAddonMessage(bnetGameAccountID, self.PREFIX, statPkt)
            if openPkt then
                Compat.SendBNetAddonMessage(bnetGameAccountID, self.PREFIX, openPkt)
            end
        elseif distribution == "WHISPER" and replyTarget then
            Compat.SendAddonMessage(self.PREFIX, statPkt, "WHISPER", replyTarget)
            if openPkt then
                Compat.SendAddonMessage(self.PREFIX, openPkt, "WHISPER", replyTarget)
            end
        end
    end)
    return true
end

-- ---------------------------------------------------------------------------
-- Incoming Packet Handling
-- ---------------------------------------------------------------------------

local function ResolveSourceTag(senderName, distribution, isBNet)
    if isBNet or State:IsFriend(senderName) then
        if distribution == "GUILD" then
            return "GUILD"
        end
        return "FRIEND"
    end
    if distribution == "GUILD" or State:IsGuildMember(senderName) then
        return "GUILD"
    end
    if distribution == "PARTY" or distribution == "RAID" then
        return "PARTY"
    end
    return "FRIEND"
end

function CampSync:HandleMessage(prefix, message, distribution, sender, bnetGameAccountID)
    if Compat.SafeString(prefix) ~= self.PREFIX then
        return false
    end
    local msg = Compat.SafeString(message)
    local dist = Compat.SafeString(distribution, "")
    local normSender = Compat.NormalizeName(sender)
    local senderKey = Compat.PlayerKey(normSender)
    if not msg or msg == "" or not senderKey then
        return false
    end

    -- Ignore own echoed addon messages
    if State.playerKey ~= "" and senderKey == State.playerKey then
        return false
    end

    local parts = SplitPipe(msg)
    if parts[1] ~= self.PROTOCOL_VERSION then
        return false
    end
    local cmd = parts[2]
    local now = Compat.NowEpoch()
    local isBNet = (bnetGameAccountID ~= nil)
    local source = ResolveSourceTag(normSender, dist, isBNet)
    local classFile = State:GetMemberClass(normSender)

    if cmd == "OPEN" then
        local tentType = parts[3] or "SENIOR"
        local expiresEpoch = tonumber(parts[4]) or 0
        local mapID = tonumber(parts[5]) or 0
        local x100 = tonumber(parts[6]) or 0
        local y100 = tonumber(parts[7]) or 0
        local partyCnt = tonumber(parts[8]) or 1
        local maxCnt = tonumber(parts[9]) or 5
        local hostMode = parts[10] or "SELF"
        local buffMask = tonumber(parts[11]) or 0
        local zoneName = parts[12] or "未知区域"

        if expiresEpoch <= now then
            return true
        end

        local camp = {
            senderKey = senderKey,
            sender = normSender,
            shortName = Compat.ShortName(normSender),
            classFile = classFile,
            source = source,
            isBNet = isBNet,
            bnetGameAccountID = bnetGameAccountID,
            tentType = tentType,
            expiresEpoch = expiresEpoch,
            mapID = mapID,
            x = max(0, min(1, x100 / 100)),
            y = max(0, min(1, y100 / 100)),
            partyCnt = partyCnt,
            maxCnt = max(1, maxCnt),
            hostMode = hostMode,
            paused = (hostMode == "PAUSED"),
            buffMask = buffMask,
            zoneName = zoneName,
            updatedAt = now,
        }
        State.runtime.activeCamps[senderKey] = camp
        State:Fire("SYNC_CHANGED")

        local toastKey = senderKey .. ":" .. tostring(expiresEpoch)
        if not State.runtime.seenCampToasts[toastKey] then
            State.runtime.seenCampToasts[toastKey] = true
            State:Fire("TOAST_CAMP_OPEN", camp)
        end
        return true

    elseif cmd == "UPD" then
        local camp = State.runtime.activeCamps[senderKey]
        if camp then
            local expiresEpoch = tonumber(parts[3]) or camp.expiresEpoch
            if expiresEpoch <= now then
                State.runtime.activeCamps[senderKey] = nil
            else
                camp.expiresEpoch = expiresEpoch
                camp.partyCnt = tonumber(parts[4]) or camp.partyCnt
                camp.maxCnt = max(1, tonumber(parts[5]) or camp.maxCnt)
                camp.hostMode = parts[6] or camp.hostMode
                camp.buffMask = tonumber(parts[7]) or camp.buffMask
                camp.paused = (tonumber(parts[8]) == 1) or (camp.hostMode == "PAUSED")
                camp.updatedAt = now
            end
            State:Fire("SYNC_CHANGED")
        end
        return true

    elseif cmd == "CLOSE" then
        if State.runtime.activeCamps[senderKey] then
            State.runtime.activeCamps[senderKey] = nil
            State:Fire("SYNC_CHANGED")
        end
        return true

    elseif cmd == "PING" then
        local replyDist = isBNet and "BNET" or dist
        self:SchedulePingReply(replyDist, normSender, bnetGameAccountID)
        return true

    elseif cmd == "STAT" then
        local tentReadyAt = tonumber(parts[3]) or 0
        local bagReadyAt = tonumber(parts[4]) or -1
        local profMask = tonumber(parts[5]) or 0
        State.runtime.standbyPeers[senderKey] = {
            senderKey = senderKey,
            sender = normSender,
            shortName = Compat.ShortName(normSender),
            classFile = classFile,
            source = source,
            isBNet = isBNet,
            bnetGameAccountID = bnetGameAccountID,
            tentReadyAt = tentReadyAt,
            bagReadyAt = bagReadyAt,
            profMask = profMask,
            updatedAt = now,
        }
        State:Fire("SYNC_CHANGED")
        return true

    elseif cmd == "REQ" then
        local charLevel = tonumber(parts[3]) or 1
        local hasRestDebuff = (tonumber(parts[4]) == 1)
        if ns.FreeHost and ns.FreeHost.HandleAddonRequest then
            ns.FreeHost:HandleAddonRequest(normSender, dist, charLevel, hasRestDebuff, isBNet)
        end
        return true
    end

    return false
end

function CampSync:OnAddonMessage(prefix, message, distribution, sender)
    return self:HandleMessage(prefix, message, distribution, sender, nil)
end

function CampSync:OnBNetAddonMessage(prefix, message, distribution, senderBNetGameAccountID)
    -- Resolve sender name from friend cache or C_BattleNet
    local senderName = nil
    local gid = Compat.SafeNumber(senderBNetGameAccountID)
    if gid then
        for _, f in pairs(State.runtime.friendMembers) do
            if f.isBNet and f.gameAccountID == gid then
                senderName = f.name
                break
            end
        end
        if not senderName and type(_G.C_BattleNet) == "table" and type(_G.C_BattleNet.GetGameAccountInfoByID) == "function" then
            local ok, ga = pcall(_G.C_BattleNet.GetGameAccountInfoByID, gid)
            if ok and type(ga) == "table" then
                local cname = Compat.SafeString(ga.characterName)
                local rname = Compat.SafeString(ga.realmName, "")
                if cname and cname ~= "" then
                    senderName = (rname ~= "") and (cname .. "-" .. rname) or cname
                end
            end
        end
    end
    if not senderName then
        return false
    end
    return self:HandleMessage(prefix, message, "BNET", senderName, gid)
end

-- ---------------------------------------------------------------------------
-- Radar Queries & User Actions (Navigate / Request Join)
-- ---------------------------------------------------------------------------

function CampSync:PruneExpired(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local changed = false
    for k, camp in pairs(State.runtime.activeCamps) do
        if (camp.expiresEpoch or 0) <= now then
            State.runtime.activeCamps[k] = nil
            changed = true
        end
    end
    for k, peer in pairs(State.runtime.standbyPeers) do
        if (now - (peer.updatedAt or 0)) > self.PEER_STALE_SEC then
            State.runtime.standbyPeers[k] = nil
            changed = true
        end
    end
    if changed then
        State:Fire("SYNC_CHANGED")
    end
end

function CampSync:GetSortedActiveCamps(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local list = {}
    for _, camp in pairs(State.runtime.activeCamps) do
        local rem = (camp.expiresEpoch or 0) - now
        if rem > 0 then
            camp.remainSec = rem
            camp.hasFreeSlot = (camp.partyCnt or 1) < (camp.maxCnt or 5)
            tinsert(list, camp)
        end
    end
    tsort(list, function(a, b)
        if a.hasFreeSlot ~= b.hasFreeSlot then
            return a.hasFreeSlot
        end
        if a.remainSec ~= b.remainSec then
            return a.remainSec > b.remainSec
        end
        return a.shortName < b.shortName
    end)
    return list
end

function CampSync:GetSortedStandbyPeers(nowEpoch)
    local now = nowEpoch or Compat.NowEpoch()
    local list = {}
    for _, peer in pairs(State.runtime.standbyPeers) do
        if (now - (peer.updatedAt or 0)) <= self.PEER_STALE_SEC then
            peer.tentRemainSec = max(0, (peer.tentReadyAt or 0) - now)
            peer.tentReady = (peer.tentRemainSec <= 0)
            peer.hasBag = (peer.bagReadyAt or -1) >= 0
            peer.bagRemainSec = peer.hasBag and max(0, (peer.bagReadyAt or 0) - now) or 0
            peer.bagReady = peer.hasBag and (peer.bagRemainSec <= 0)
            tinsert(list, peer)
        end
    end
    tsort(list, function(a, b)
        if a.tentReady ~= b.tentReady then
            return a.tentReady
        end
        if a.tentRemainSec ~= b.tentRemainSec then
            return a.tentRemainSec < b.tentRemainSec
        end
        if a.bagReady ~= b.bagReady then
            return a.bagReady
        end
        return a.shortName < b.shortName
    end)
    return list
end

function CampSync:NavigateToCamp(senderKey)
    local camp = State.runtime.activeCamps[senderKey]
    if not camp then
        Compat.Print("该营地已结束或不再活跃。")
        return false
    end
    local ok = Compat.SetWaypoint(camp.mapID, camp.x, camp.y, camp.shortName .. "的营地")
    if ok then
        Compat.Print(format("已设置地图路径点：%s - %s (%.1f, %.1f)。",
            camp.shortName, camp.zoneName, camp.x * 100, camp.y * 100))
    else
        Compat.Print(format("目标营地位于：%s (%.1f, %.1f)（当前地图暂不支持自动标点）。",
            camp.zoneName, camp.x * 100, camp.y * 100))
    end
    return ok
end

function CampSync:RequestJoinCamp(senderKey)
    local camp = State.runtime.activeCamps[senderKey]
    if not camp then
        Compat.Print("该营地已结束或不再活跃。")
        return false
    end

    if camp.hostMode == "OPEN" and (camp.partyCnt or 1) < (camp.maxCnt or 5) then
        local reqPkt = self:BuildReqPacket()
        local ok
        if camp.isBNet and camp.bnetGameAccountID then
            ok = Compat.SendBNetAddonMessage(camp.bnetGameAccountID, self.PREFIX, reqPkt)
        else
            ok = Compat.SendAddonMessage(self.PREFIX, reqPkt, "WHISPER", camp.sender)
        end
        if ok then
            Compat.Print(format("已向 %s 发送静默求组申请，请留意进组邀请。", camp.shortName))
        end
        return ok
    else
        -- Host not auto-inviting / paused / full: send polite whisper on explicit user click
        local ok = Compat.SendChat("你好，请问你的营地还有空位可以蹭一下帐篷吗？谢谢！", "WHISPER", camp.sender, true)
        if ok then
            Compat.Print(format("对方当前未开启自动接待或队满，已礼貌密语问询 %s。", camp.shortName))
        end
        return ok
    end
end

function CampSync:OnTick()
    self:PruneExpired()
end
