-- CampBuddy LuaJIT End-to-End Automated Test Suite
-- Simulates WoW Forever 16001 (12.x modern engine):
--   - Strips _G.os = nil (proves zero os usage)
--   - Simulates issecretvalue() hostile secret objects
--   - Simulates dual-name characters ("名 姓" / "名 姓-服务器")
--   - Simulates frames, SecureActionButtonTemplate, C_ChatInfo, BNSendGameData, C_Map, C_UnitAuras, /reload

local REAL_OS_EXIT = os.exit
local REAL_IO_OPEN = io.open

-- STRICT SANDBOX: Strip _G.os completely before loading ANY addon file!
_G.os = nil

-- ---------------------------------------------------------------------------
-- Minimal Assertion & Test Framework
-- ---------------------------------------------------------------------------

local totalTests = 0
local passedTests = 0
local failedTests = {}

local function assertTrue(cond, msg)
    if not cond then
        error("ASSERTION FAILED: " .. tostring(msg or "expected true"), 2)
    end
end

local function assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("ASSERTION FAILED (%s): expected [%s], got [%s]",
            tostring(msg or "equal"), tostring(expected), tostring(actual)), 2)
    end
end

local function assertContains(haystack, needle, msg)
    if type(haystack) ~= "string" or not string.find(haystack, needle, 1, true) then
        error(string.format("ASSERTION FAILED (%s): [%s] does not contain [%s]",
            tostring(msg or "contains"), tostring(haystack), tostring(needle)), 2)
    end
end

local function runTest(name, fn)
    totalTests = totalTests + 1
    local ok, err = pcall(fn)
    if ok then
        passedTests = passedTests + 1
        print("  [PASS] " .. name)
    else
        table.insert(failedTests, { name = name, err = tostring(err) })
        print("  [FAIL] " .. name .. "\n         " .. tostring(err))
    end
end

-- ---------------------------------------------------------------------------
-- WoW Forever 16001 Mock Environment
-- ---------------------------------------------------------------------------

local Mock = {}

local SECRET_MT = {
    __concat = function() error("SECRET VALUE ERROR: attempted concatenation") end,
    __tostring = function() error("SECRET VALUE ERROR: attempted tostring") end,
    __lt = function() error("SECRET VALUE ERROR: attempted comparison") end,
    __le = function() error("SECRET VALUE ERROR: attempted comparison") end,
}

local function MakeSecret(tag)
    return setmetatable({ _secret = true, _tag = tag or "secret" }, SECRET_MT)
end

local function CreateMockFontString()
    local fs = { _text = "", _color = { 1, 1, 1, 1 }, _points = {} }
    function fs:SetPoint(...) table.insert(self._points, { ... }) end
    function fs:ClearAllPoints() self._points = {} end
    function fs:SetFont() end
    function fs:SetTextColor(r, g, b, a) self._color = { r, g, b, a } end
    function fs:SetJustifyH() end
    function fs:SetWidth(w) self._w = w end
    function fs:SetWordWrap() end
    function fs:SetText(t) self._text = tostring(t or "") end
    function fs:GetText() return self._text end
    return fs
end

local function CreateMockTexture()
    local tex = { _points = {} }
    function tex:SetAllPoints() end
    function tex:SetPoint(...) table.insert(self._points, { ... }) end
    function tex:SetSize(w, h) self._w, self._h = w, h end
    function tex:SetHeight(h) self._h = h end
    function tex:SetWidth(w) self._w = w end
    function tex:SetColorTexture() end
    function tex:SetTexture(t) self._texture = t end
    function tex:SetTexCoord() end
    return tex
end

local function CreateMockFrame(frameType, name, parent, template)
    local f = {
        _type = frameType,
        _name = name,
        _parent = parent,
        _template = template,
        _shown = true,
        _scripts = {},
        _attrs = {},
        _events = {},
        _points = {},
        _text = "",
        _hasFocus = false,
    }
    if name then
        _G[name] = f
    end
    function f:SetSize(w, h) self._w, self._h = w, h end
    function f:SetWidth(w) self._w = w end
    function f:SetHeight(h) self._h = h end
    function f:SetFrameStrata() end
    function f:SetFrameLevel() end
    function f:SetClampedToScreen() end
    function f:SetMovable() end
    function f:EnableMouse() end
    function f:RegisterForDrag() end
    function f:RegisterForClicks(...) self._registeredClicks = { ... } end
    function f:StartMoving() end
    function f:StopMovingOrSizing() end
    function f:ClearAllPoints() self._points = {} end
    function f:SetPoint(...) table.insert(self._points, { ... }) end
    function f:GetPoint() return "CENTER", _G.UIParent, "CENTER", 260, 40 end
    function f:Show() self._shown = true end
    function f:Hide() self._shown = false end
    function f:IsShown() return self._shown end
    function f:SetBackdrop(bd) self._backdrop = bd end
    function f:SetBackdropColor(...) self._bgColor = { ... } end
    function f:SetBackdropBorderColor(...) self._bdColor = { ... } end
    function f:CreateFontString() return CreateMockFontString() end
    function f:CreateTexture() return CreateMockTexture() end
    function f:SetScript(ev, fn) self._scripts[ev] = fn end
    function f:GetScript(ev) return self._scripts[ev] end
    function f:Click(mouseBtn)
        if self._scripts.OnClick then
            self._scripts.OnClick(self, mouseBtn or "LeftButton")
        end
    end
    function f:RegisterEvent(ev) self._events[ev] = true end
    function f:SetAttribute(k, v)
        if Mock.inCombat then
            error("ADDON_ACTION_BLOCKED: SetAttribute during InCombatLockdown")
        end
        self._attrs[k] = v
    end
    function f:GetAttribute(k) return self._attrs[k] end
    function f:SetAutoFocus() end
    function f:SetFontObject() end
    function f:SetText(t) self._text = tostring(t or "") end
    function f:GetText() return self._text end
    function f:HasFocus() return self._hasFocus end
    function f:GetEffectiveScale() return 1 end
    function f:GetCenter() return 100, 100 end
    return f
end

function Mock.Reset(preserveSavedVars)
    Mock.epoch = 1780000000 -- 2026-05-28 UTC -> 2026-05-29 UTC+8
    Mock.mono = 1000.0
    Mock.inCombat = false
    Mock.inInstance = false
    Mock.inGuild = true
    Mock.inGroup = false
    Mock.inRaid = false
    Mock.isLeader = true

    Mock.playerName = "张 三"
    Mock.ownRealm = "无尽之海"
    Mock.playerClass = "MAGE"
    Mock.playerLevel = 45
    Mock.atMaxLevel = false
    Mock.restedXP = 8000
    Mock.maxXP = 10000 -- 80%
    Mock.mapID = 1455
    Mock.posX = 0.542
    Mock.posY = 0.387
    Mock.realZone = "铁炉堡"
    Mock.subZone = "铁炉堡大门"

    Mock.auras = {
        player = { HELPFUL = {}, HARMFUL = {} },
    }
    Mock.auraTooltips = {}
    Mock.bags = { [0] = {}, [1] = {}, [2] = {}, [3] = {}, [4] = {} }
    Mock.itemCounts = {}
    Mock.itemNames = {
        [279974] = "专家营火工具包",
        [279961] = "熟练营火工具包",
        [279981] = "初级营火工具包",
        [279982] = "铁烤炉",
        [288185] = "资深冒险者的探险帐篷",
        [279978] = "营地帐篷",
        [211527] = "舒适睡袋",
        [116758] = "便携营火玩具",
    }
    Mock.itemSpells = { [279982] = "放置铁烤炉" }
    Mock.itemCooldowns = {} -- [itemID] = { start, duration }
    Mock.knownSpells = { [818] = true }
    Mock.spellNames = {
        [818] = "基础营火",
        [1325145] = "资深冒险者的探险帐篷",
        [999001] = "制皮·营地帐篷",
    }
    Mock.toys = {}
    Mock.professions = { "采药", "工程学", "钓鱼", "烹饪", "急救" }

    Mock.partyUnits = {} -- [1..4] = { name, realm, classFile, auras={HELPFUL={}, HARMFUL={}} }
    Mock.guildRoster = {
        { name = "李 四-无尽之海", online = true, classFile = "PALADIN" },
        { name = "赵 六-无尽之海", online = true, classFile = "PRIEST" },
    }
    Mock.friends = {
        { name = "王 五-暗影之月", connected = true, classFile = "HUNTER" },
    }
    Mock.bnetFriends = {
        {
            bnetAccountID = 501,
            gameAccountInfo = {
                isOnline = true,
                clientProgram = "WoW",
                characterName = "孙 七",
                realmName = "暗影之月",
                factionName = "Alliance",
                className = "DRUID",
                gameAccountID = 7001,
            },
        },
    }

    Mock.sentAddonMessages = {}
    Mock.sentBNetMessages = {}
    Mock.sentChatMessages = {}
    Mock.invitedUnits = {}
    Mock.uninvitedUnits = {}
    Mock.printedLines = {}
    Mock.waypoints = {}
    Mock.superTracked = false
    Mock.tomtomWaypoints = {}
    Mock.timers = {}
    Mock.bindings = {}
    Mock.savedBindingsCount = 0
    Mock.soundsPlayed = {}

    if not preserveSavedVars then
        _G.CampBuddyDB = nil
        _G.CampBuddyCharDB = nil
    end

    _G.BackdropTemplateMixin = {}
    _G.UISpecialFrames = {}
    _G.SlashCmdList = {}
    _G.UIParent = CreateMockFrame("Frame", "UIParent")
    _G.Minimap = CreateMockFrame("Frame", "Minimap")
    _G.GameTooltip = {
        lines = {},
        SetOwner = function(self) self.lines = {} end,
        AddLine = function(self, text) table.insert(self.lines, text) end,
        AddDoubleLine = function(self, l, r) table.insert(self.lines, l .. ":" .. r) end,
        Show = function() end,
        Hide = function() end,
    }
    _G.DEFAULT_CHAT_FRAME = {
        AddMessage = function(_, line) table.insert(Mock.printedLines, line) end,
    }
    _G.Constants = {
        CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " },
    }

    _G.CreateFrame = CreateMockFrame
    _G.issecretvalue = function(v)
        return type(v) == "table" and rawget(v, "_secret") == true
    end
    _G.GetServerTime = function() return Mock.epoch end
    _G.time = function() return Mock.epoch end
    _G.date = nil -- Force pure-math Gregorian fallback test!
    _G.GetTime = function() return Mock.mono end
    _G.InCombatLockdown = function() return Mock.inCombat end
    _G.IsInInstance = function() return Mock.inInstance end
    _G.IsInGuild = function() return Mock.inGuild end
    _G.IsInGroup = function() return Mock.inGroup or (#Mock.partyUnits > 0) end
    _G.IsInRaid = function() return Mock.inRaid end
    _G.GetNumGroupMembers = function()
        if #Mock.partyUnits > 0 then
            return 1 + #Mock.partyUnits
        end
        return Mock.inGroup and 2 or 0
    end
    _G.UnitIsGroupLeader = function() return Mock.isLeader end
    _G.GetNormalizedRealmName = function() return Mock.ownRealm end
    _G.GetRealmName = function() return Mock.ownRealm end
    _G.Ambiguate = function(name) return name end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitLevel = function() return Mock.playerLevel end
    _G.IsPlayerAtEffectiveMaxLevel = function() return Mock.atMaxLevel end
    _G.GetXPExhaustion = function() return Mock.restedXP end
    _G.UnitXPMax = function() return Mock.maxXP end
    _G.GetRealZoneText = function() return Mock.realZone end
    _G.GetSubZoneText = function() return Mock.subZone end

    _G.UnitExists = function(unit)
        if unit == "player" then return true end
        local idx = tonumber(unit:match("^party(%d+)$"))
        return idx ~= nil and Mock.partyUnits[idx] ~= nil
    end
    _G.UnitName = function(unit)
        if unit == "player" then return Mock.playerName, Mock.ownRealm end
        local idx = tonumber(unit:match("^party(%d+)$"))
        local u = idx and Mock.partyUnits[idx]
        if u then return u.name, u.realm end
        return nil
    end
    _G.UnitFullName = _G.UnitName
    _G.UnitClass = function(unit)
        if unit == "player" then return Mock.playerClass, Mock.playerClass end
        local idx = tonumber(unit:match("^party(%d+)$"))
        local u = idx and Mock.partyUnits[idx]
        if u then return u.classFile, u.classFile end
        return nil
    end

    _G.C_UnitAuras = {
        GetAuraDataByIndex = function(unit, index, filter)
            local pool
            if unit == "player" then
                pool = Mock.auras.player and Mock.auras.player[filter]
            else
                local idx = tonumber(unit:match("^party(%d+)$"))
                local u = idx and Mock.partyUnits[idx]
                pool = u and u.auras and u.auras[filter]
            end
            return pool and pool[index] or nil
        end,
    }
    _G.C_TooltipInfo = {
        GetUnitBuffByAuraInstanceID = function(_, auraInstanceID)
            local lines = Mock.auraTooltips[auraInstanceID]
            if not lines then return nil end
            local out = {}
            for _, t in ipairs(lines) do
                table.insert(out, { leftText = t })
            end
            return { lines = out }
        end,
    }

    _G.C_Container = {
        GetContainerNumSlots = function(bag) return Mock.bags[bag] and #Mock.bags[bag] or 0 end,
        GetContainerItemID = function(bag, slot) return Mock.bags[bag] and Mock.bags[bag][slot] or nil end,
    }
    _G.C_Item = {
        GetItemCount = function(id) return Mock.itemCounts[id] or 0 end,
        GetItemInfo = function(id) return Mock.itemNames[id] end,
        GetItemSpell = function(id) return Mock.itemSpells[id] end,
        GetItemCooldown = function(id)
            local cd = Mock.itemCooldowns[id]
            if cd then return cd.start, cd.duration, 1 end
            return 0, 0, 1
        end,
    }
    _G.C_Spell = {
        GetSpellInfo = function(id)
            if Mock.spellNames[id] then return { name = Mock.spellNames[id] } end
            return nil
        end,
    }
    _G.IsPlayerSpell = function(id) return Mock.knownSpells[id] == true end
    _G.PlayerHasToy = function(id) return Mock.toys[id] == true end

    -- Mock sparse GetProfessions (arch=nil, matching real Classic/Forever!) & guild roster request
    Mock.guildRosterRequested = 0
    _G.C_GuildInfo = {
        GuildRoster = function() Mock.guildRosterRequested = Mock.guildRosterRequested + 1 end,
    }
    _G.GetCVarBool = function(k)
        if k == "ActionButtonUseKeyDown" then return Mock.useKeyDown == true end
        return false
    end
    _G.UnitIsPlayer = function(unit)
        if unit == "target" then return Mock.targetIsPlayer ~= false end
        return true
    end

    _G.GetProfessions = function()
        -- p1=1, p2=2, arch=nil (sparse hole!), fish=3, cook=4, fa=5
        return 1, 2, nil, 3, 4, 5
    end
    _G.GetProfessionInfo = function(idx) return Mock.professions[idx] end

    _G.GetNumGuildMembers = function() return #Mock.guildRoster end
    _G.GetGuildRosterInfo = function(i)
        local g = Mock.guildRoster[i]
        if not g then return nil end
        return g.name, "成员", 2, 60, g.classFile, "铁炉堡", "", "", g.online, 0, g.classFile
    end
    _G.C_FriendList = {
        GetNumFriends = function() return #Mock.friends end,
        GetFriendInfoByIndex = function(i) return Mock.friends[i] end,
    }
    _G.BNGetNumFriends = function() return #Mock.bnetFriends end
    _G.C_BattleNet = {
        GetFriendAccountInfo = function(i) return Mock.bnetFriends[i] end,
        GetGameAccountInfoByID = function(gid)
            for _, b in ipairs(Mock.bnetFriends) do
                if b.gameAccountInfo.gameAccountID == gid then
                    return b.gameAccountInfo
                end
            end
            return nil
        end,
    }

    _G.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function(prefix, msg, dist, target)
            table.insert(Mock.sentAddonMessages, { prefix = prefix, msg = msg, dist = dist, target = target })
            return true
        end,
        SendChatMessage = function(text, chatType, _, target)
            table.insert(Mock.sentChatMessages, { text = text, chatType = chatType, target = target })
            return true
        end,
    }
    _G.BNSendGameData = function(gameAccountID, prefix, msg)
        table.insert(Mock.sentBNetMessages, { gameAccountID = gameAccountID, prefix = prefix, msg = msg })
        return true
    end
    _G.C_PartyInfo = {
        InviteUnit = function(target)
            table.insert(Mock.invitedUnits, target)
            return true
        end,
    }
    _G.UninviteUnit = function(target)
        table.insert(Mock.uninvitedUnits, target)
        return true
    end

    _G.UiMapPoint = {
        CreateFromCoordinates = function(mapID, x, y) return { mapID = mapID, x = x, y = y } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return Mock.mapID end,
        GetPlayerMapPosition = function()
            return { GetXY = function() return Mock.posX, Mock.posY end }
        end,
        GetMapInfo = function() return { name = Mock.realZone } end,
        CanSetUserWaypointOnMap = function() return true end,
        SetUserWaypoint = function(pt) table.insert(Mock.waypoints, pt) end,
    }
    _G.C_SuperTrack = {
        SetSuperTrackedUserWaypoint = function(v) Mock.superTracked = v end,
    }
    _G.TomTom = {
        AddWaypoint = function(_, mapID, x, y, opts)
            table.insert(Mock.tomtomWaypoints, { mapID = mapID, x = x, y = y, title = opts and opts.title })
        end,
    }

    _G.C_Timer = {
        After = function(delay, fn)
            table.insert(Mock.timers, { fireAt = Mock.mono + delay, delay = delay, fn = fn, fired = false })
        end,
        NewTicker = function(interval, fn)
            return { interval = interval, fn = fn, Cancel = function() end }
        end,
    }

    _G.C_KeyBindings = {
        GetBindingContextForAction = function() return 1 end,
    }
    _G.GetBindingKey = function(cmd)
        for k, v in pairs(Mock.bindings) do
            if v == cmd then return k end
        end
        return nil
    end
    _G.SetBinding = function(key, cmd)
        Mock.bindings[key] = cmd
        return true
    end
    _G.GetCurrentBindingSet = function() return 1 end
    _G.SaveBindings = function() Mock.savedBindingsCount = Mock.savedBindingsCount + 1 end
    _G.PlaySound = function(id) table.insert(Mock.soundsPlayed, id) end
    _G.CampBuddyCampfireButton = nil
    _G.CampBuddySelfMarkButton = nil
    _G.CampBuddyMainFrame = nil
    _G.CampBuddyMiniHud = nil
    _G.CampBuddyToastAlert = nil
    _G.CampBuddyReminderBanner = nil
    _G.CampBuddyMinimapButton = nil
    _G.CampBuddyEventFrame = nil
end

function Mock.AdvanceTime(sec)
    Mock.epoch = Mock.epoch + sec
    Mock.mono = Mock.mono + sec
    -- Fire due C_Timer.After callbacks
    for _, t in ipairs(Mock.timers) do
        if not t.fired and Mock.mono >= t.fireAt then
            t.fired = true
            t.fn()
        end
    end
end

-- Load addon files strictly in CampBuddy.toc order
local function LoadAddon(preserveSavedVars)
    Mock.Reset(preserveSavedVars)
    local ns = {}
    local tocFile = assert(REAL_IO_OPEN("CampBuddy/CampBuddy.toc", "r"))
    local files = {}
    for line in tocFile:lines() do
        local clean = line:gsub("\r", ""):match("^%s*(.-)%s*$")
        if clean ~= "" and clean:sub(1, 2) ~= "##" then
            table.insert(files, "CampBuddy/" .. clean:gsub("\\", "/"))
        end
    end
    tocFile:close()

    for _, path in ipairs(files) do
        local chunk, err = loadfile(path)
        assert(chunk, "Failed to load " .. path .. ": " .. tostring(err))
        chunk("CampBuddy", ns)
    end

    -- Fire standard login sequence
    ns:OnEvent("ADDON_LOADED", "CampBuddy")
    ns:OnEvent("PLAYER_LOGIN")
    ns:OnEvent("PLAYER_ENTERING_WORLD")
    return ns
end

-- ---------------------------------------------------------------------------
-- Test Cases
-- ---------------------------------------------------------------------------

print("Running CampBuddy LuaJIT E2E Test Suite (WoW Forever 16001 Mock)...")

runTest("1. Zero _G.os sandbox + pure-math Gregorian calendar + cross-day/week honor", function()
    assertEqual(_G.os, nil, "_G.os must be nil")
    local ns = LoadAddon(false)

    -- 2026-05-29 (Friday in UTC+8)
    local d1 = ns.Compat.DateString(Mock.epoch)
    assertTrue(d1:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil, "pure-math YYYY-MM-DD")

    -- Simulate helping 2 players today, 3 players yesterday (same ISO week), 4 players last week
    ns.State:RecordSessionStart(Mock.epoch)
    ns.State:RecordHelped("alice", Mock.epoch)
    ns.State:RecordHelped("alice", Mock.epoch) -- duplicate in same session should count once
    ns.State:RecordHelped("bob", Mock.epoch)

    local yesterday = ns.Compat.DateString(Mock.epoch - 86400)
    ns.State.db.honor.daily[yesterday] = { sessions = 1, helped = 3 }
    local lastWeek = ns.Compat.DateString(Mock.epoch - 8 * 86400)
    ns.State.db.honor.daily[lastWeek] = { sessions = 2, helped = 4 }
    ns.State.db.honor.totalHelped = ns.State.db.honor.totalHelped + 7

    local summary = ns.State:GetHonorSummary(Mock.epoch)
    assertEqual(summary.todayHelped, 2, "today helped deduped")
    assertEqual(summary.weekHelped, 5, "this week = today(2) + yesterday(3), excluding last week(4)")
    assertEqual(summary.totalHelped, 9, "total helped")
    assertEqual(summary.totalSessions, 1, "total sessions")
end)

runTest("2. Secret value (issecretvalue) resilience across chat, auras, and addon messages", function()
    local ns = LoadAddon(false)
    local sec = MakeSecret("chat")

    assertEqual(ns.Compat.IsSecret(sec), true, "IsSecret detects secret")
    assertEqual(ns.Compat.SafeString(sec, "fallback"), "fallback", "SafeString guards secret")
    assertEqual(ns.Compat.SafeNumber(sec, 42), 42, "SafeNumber guards secret")

    -- Inject secret aura alongside normal campfire aura
    Mock.auras.player.HELPFUL = {
        { name = sec, spellId = sec, expirationTime = sec },
        { name = "营火在附近", spellId = 1283391, expirationTime = 0 },
    }
    ns.CampStatus:ScanPlayerStatus()
    assertEqual(ns.State.runtime.hasCampfire, true, "campfire still detected despite secret aura")

    -- Feed secret values to chat & addon message handlers (must not throw!)
    ns:OnEvent("CHAT_MSG_GUILD", sec, sec)
    ns:OnEvent("CHAT_MSG_WHISPER", "求组帐篷", sec)
    ns:OnEvent("CHAT_MSG_ADDON", sec, sec, "GUILD", sec)
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", sec, "GUILD", "李 四-无尽之海")
    ns:OnEvent("UNIT_SPELLCAST_SUCCEEDED", sec, sec, sec)
    assertTrue(true, "zero errors on secret values")
end)

runTest("3. WoW Forever dual-name normalization (keeps space & cross-realm, strips own realm)", function()
    local ns = LoadAddon(false)
    assertEqual(ns.Compat.NormalizeName("张 三-无尽之海"), "张 三", "strips own realm, keeps space")
    assertEqual(ns.Compat.NormalizeName("王 五-暗影之月"), "王 五-暗影之月", "preserves other realm for InviteUnit")
    assertEqual(ns.Compat.ShortName("王 五-暗影之月"), "王 五", "ShortName keeps space without realm")
    assertEqual(ns.Compat.PlayerKey("王 五-暗影之月"), "王 五", "PlayerKey strips realm")
    assertEqual(ns.Compat.PlayerKey("Alice Smith-OtherRealm"), "alice smith", "PlayerKey lowercases")
end)

runTest("4. Login hides MainFrame; tent cast & CD jump auto-open; pause/resume & /reload keep exact countdown", function()
    local ns = LoadAddon(false)
    assertEqual(ns.MainFrame.frame:IsShown(), false, "MainFrame MUST stay hidden on default login")

    -- Put live campfire up so hosting doesn't auto-pause for no fire
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()

    -- Channel 1: UNIT_SPELLCAST_SUCCEEDED with Senior Tent spell 1325145
    ns:OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 1325145)
    assertEqual(ns.State.session.active, true, "session active after tent cast")
    assertEqual(ns.MainFrame.frame:IsShown(), true, "MainFrame auto-shows on tent placement")
    assertEqual(ns.CampStatus:GetRemainingSec(), 900, "starts at 15:00 (900s)")

    -- Pause for 120 seconds, then resume: remaining MUST be 780s (NEVER reset to 900s!)
    ns.CampStatus:PauseSession("MANUAL")
    assertEqual(ns.State.session.paused, true, "session paused")
    Mock.AdvanceTime(120)
    assertEqual(ns.CampStatus:GetRemainingSec(), 780, "countdown continues ticking while paused")
    ns.CampStatus:ResumeSession()
    assertEqual(ns.State.session.paused, false, "session resumed")
    assertEqual(ns.CampStatus:GetRemainingSec(), 780, "resume preserves exact 780s remaining")

    -- Simulate /reload (preserve SavedVariables, reload all scripts)
    local savedEpoch = Mock.epoch
    local ns2 = LoadAddon(true)
    Mock.epoch = savedEpoch + 30 -- 30 seconds elapsed during reload
    ns2.CampStatus:RestoreSessionOnLoad()
    assertEqual(ns2.State.session.active, true, "session restored across /reload")
    assertEqual(ns2.CampStatus:GetRemainingSec(), 750, "exact remaining time after /reload")

    -- Expire session cleanly
    Mock.AdvanceTime(755)
    ns2:OnHeartbeat()
    assertEqual(ns2.State.session.active, false, "session auto-ends on expiry")

    -- Channel 2: Cooldown jump detection on 288185 (0 -> 3600s CD)
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns2.CampStatus:ScanPlayerStatus()
    ns2.CampStatus:PrimeCooldownBaseline()
    Mock.itemCooldowns[288185] = { start = Mock.mono, duration = 3600 }
    ns2.CampStatus:PollTentCooldowns()
    assertEqual(ns2.State.session.active, true, "cooldown jump triggers tent session")
end)

runTest("5. Campfire detection strictly excludes 1229739 (1m residue) & auto-pauses when fire dies", function()
    local ns = LoadAddon(false)
    -- Only 1229739 (温馨营火) active -> must NOT count as live campfire!
    Mock.auras.player.HELPFUL = {
        { name = "温馨营火", spellId = 1229739, expirationTime = Mock.mono + 50 },
    }
    ns.CampStatus:ScanPlayerStatus()
    assertEqual(ns.State.runtime.hasCampfire, false, "1229739 residue must NEVER count as live campfire")

    -- Light real fire 1283391 -> alive!
    Mock.auras.player.HELPFUL = {
        { name = "营火在附近", spellId = 1283391, expirationTime = 0 },
        { name = "温馨营火", spellId = 1229739, expirationTime = Mock.mono + 55 },
    }
    ns.CampStatus:ScanPlayerStatus()
    assertEqual(ns.State.runtime.hasCampfire, true, "1283391 counts as live campfire")

    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)
    assertEqual(ns.State.session.paused, false, "active while fire lit")

    -- Fire goes out (1283391 disappears, 1229739 still lingering!) -> must pause hosting!
    Mock.auras.player.HELPFUL = {
        { name = "温馨营火", spellId = 1229739, expirationTime = Mock.mono + 40 },
    }
    ns.CampStatus:ScanPlayerStatus()
    assertEqual(ns.State.runtime.hasCampfire, false, "fire detected dead despite 1229739 lingering")
    assertEqual(ns.State.session.paused, true, "auto-paused when campfire extinguished")
    assertEqual(ns.State.session.pausedByNoFire, true, "marked pausedByNoFire")

    -- Relight fire -> auto-resumes!
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    assertEqual(ns.State.session.paused, false, "auto-resumes when fire relit")
end)

runTest("6. 5-tier 1-click campfire macro priority + combat lockdown deferral", function()
    local ns = LoadAddon(false)

    -- Tier 5: Only toy available
    Mock.knownSpells[818] = false
    Mock.toys[116758] = true
    local a5 = ns.CampStatus:ResolveCampfireAction()
    assertEqual(a5.tier, 5, "tier 5 toy")
    assertEqual(a5.macro, "/use item:116758", "toy macro")

    -- Tier 4: Classic basic campfire spell 818 beats toy
    Mock.knownSpells[818] = true
    local a4 = ns.CampStatus:ResolveCampfireAction()
    assertEqual(a4.tier, 4, "tier 4 basic campfire")
    assertEqual(a4.macro, "/cast 基础营火", "spell 818 macro")

    -- Tier 3: Other usable campfire item in bag (279982 铁烤炉) beats spell 818
    Mock.bags[0] = { 279982 }
    local a3 = ns.CampStatus:ResolveCampfireAction()
    assertEqual(a3.tier, 3, "tier 3 usable bag campfire")
    assertEqual(a3.macro, "/use item:279982", "bag campfire macro")

    -- Tier 2: High-tier Forever kits: 279974 > 279961 > 279981
    Mock.itemCounts[279981] = 2
    assertEqual(ns.CampStatus:ResolveCampfireAction().macro, "/use item:279981", "primary kit")
    Mock.itemCounts[279961] = 1
    assertEqual(ns.CampStatus:ResolveCampfireAction().macro, "/use item:279961", "skilled kit beats primary")
    Mock.itemCounts[279974] = 1
    assertEqual(ns.CampStatus:ResolveCampfireAction().macro, "/use item:279974", "expert kit beats skilled")

    -- Tier 1: User custom action overrides all
    ns.State.settings.campfireCustomAction = "279981"
    assertEqual(ns.CampStatus:ResolveCampfireAction().tier, 1, "tier 1 custom overrides")
    assertEqual(ns.CampStatus:ResolveCampfireAction().macro, "/use item:279981", "custom item macro")
    ns.CampStatus:SyncSecureButtons()
    assertEqual(_G.CampBuddyCampfireButton:GetAttribute("macrotext1"), "/use item:279981", "synced custom macro")

    -- Combat lockdown deferral: must NOT throw on SyncSecureButtons during combat, flushes on PLAYER_REGEN_ENABLED
    ns.State.settings.campfireCustomAction = ""
    Mock.inCombat = true
    local okSync = ns.CampStatus:SyncSecureButtons()
    assertEqual(okSync, false, "deferred during combat")
    assertEqual(ns.State.runtime.pendingSecureUpdate, true, "pending flag set")
    assertEqual(_G.CampBuddyCampfireButton:GetAttribute("macrotext1"), "/use item:279981", "attribute untouched in combat")

    Mock.inCombat = false
    ns:OnEvent("PLAYER_REGEN_ENABLED")
    assertEqual(ns.State.runtime.pendingSecureUpdate, false, "flushed after combat")
    assertEqual(_G.CampBuddyCampfireButton:GetAttribute("macrotext1"), "/use item:279974", "updated to expert kit")
    assertEqual(_G.CampBuddySelfMarkButton:GetAttribute("macrotext1"), "/tm [@player] !2", "idempotent self mark")
end)

runTest("7. Rested XP overflow risk & Alt Cooldown Board sorting + PLAYER_LOGOUT read-only lock", function()
    local ns = LoadAddon(false)
    -- 80% rested -> safe
    Mock.restedXP = 8000
    Mock.maxXP = 10000
    ns.CampStatus:UpdateRestedXP()
    assertEqual(ns.State.runtime.restedPct, 80, "80% rested")
    assertEqual(ns.State.runtime.restedOverflowRisk, false, "no overflow at 80%")

    -- 135% rested (remaining space 15% < 20%) -> overflow warning!
    Mock.restedXP = 13500
    ns.CampStatus:UpdateRestedXP()
    assertEqual(ns.State.runtime.restedPct, 135, "135% rested")
    assertEqual(ns.State.runtime.restedOverflowRisk, true, "overflow warning at 135%")

    -- Account alts sorting: ready first, then soonest ready ascending
    local now = Mock.epoch
    ns.State.db.alts["小号甲-无尽之海"] = { shortName = "小号甲", classFile = "WARRIOR", level = 50, tentReadyAt = now + 1800, bagReadyAt = 0, hasBag = true, restedPct = 40 }
    ns.State.db.alts["小号乙-无尽之海"] = { shortName = "小号乙", classFile = "PRIEST", level = 40, tentReadyAt = 0, bagReadyAt = 0, hasBag = true, restedPct = 10 }
    ns.State.db.alts["小号丙-无尽之海"] = { shortName = "小号丙", classFile = "ROGUE", level = 60, tentReadyAt = now + 600, bagReadyAt = 0, hasBag = true, restedPct = 0 }

    local sorted = ns.CampStatus:GetSortedAlts(now)
    -- Both player ("张 三", ready) and "小号乙" (ready) come before "小号丙" (600s) before "小号甲" (1800s)
    assertEqual(sorted[#sorted - 1].shortName, "小号丙", "soonest CD before longer CD")
    assertEqual(sorted[#sorted].shortName, "小号甲", "longest CD last")

    -- PLAYER_LOGOUT trap protection: simulate client unloading realm & level during logout
    local beforeSnap = ns.State.db.alts[ns.State.charKey]
    assertTrue(beforeSnap ~= nil and beforeSnap.level == 45, "valid snapshot before logout")
    ns:OnEvent("PLAYER_LOGOUT")
    assertEqual(ns.State:IsLogoutLocked(), true, "logout lock engaged")
    Mock.ownRealm = ""
    Mock.playerLevel = 0
    local wrote = ns.CampStatus:UpdateAltSnapshot(true)
    assertEqual(wrote, false, "snapshot write refused during PLAYER_LOGOUT")
    assertEqual(ns.State.db.alts[ns.State.charKey].level, 45, "saved alt data remains uncorrupted")
end)

runTest("8. BuffAdvisor: all 14 camp buffs, tri-state conflict detection, tooltip scan, gap callout", function()
    local ns = LoadAddon(false)
    assertEqual(#ns.BuffAdvisor.CATALOG, 14, "catalog contains all 14 items")

    -- Equip: Sleeping Bag (429959), Well Fed, King's Blessing (conflicts with Fishing!),
    -- and aggregated 露营增益 (1229741) containing First Aid + Enchanting in tooltip
    Mock.auras.player.HELPFUL = {
        { name = "舒适睡袋", spellId = 429959, expirationTime = Mock.mono + 3600 },
        { name = "进食充分", spellId = 19705, expirationTime = Mock.mono + 1800 },
        { name = "王者祝福", spellId = 20217, expirationTime = Mock.mono + 600 },
        { name = "露营增益", spellId = 1229741, auraInstanceID = 88, expirationTime = Mock.mono + 3500 },
    }
    Mock.auraTooltips[88] = {
        "露营增益",
        "耐力提高56点。",
        "护甲提高308点，所有抗性提高22点。",
    }
    Mock.auras.player.HARMFUL = {
        { name = "强化休息", spellId = 1229451, expirationTime = Mock.mono + 3500 },
    }

    local snap = ns.BuffAdvisor:ScanPlayerBuffs()
    assertEqual(snap.byKey.senior_tent.status, "ACTIVE", "senior tent active via 强化休息")
    assertEqual(snap.byKey.leather_tent.status, "CLASS_ALT", "leather tent mutually exclusive with senior tent")
    assertEqual(snap.byKey.sleeping_bag.status, "ACTIVE", "sleeping bag active")
    assertEqual(snap.byKey.food.status, "ACTIVE", "food active")
    assertEqual(snap.byKey.fishing.status, "CLASS_ALT", "fishing substituted by 王者祝福")
    assertEqual(snap.byKey.firstaid.status, "ACTIVE", "firstaid parsed from 露营增益 tooltip")
    assertEqual(snap.byKey.enchanting.status, "ACTIVE", "enchanting parsed from 露营增益 tooltip")
    assertEqual(snap.byKey.herbalism.status, "MISSING", "herbalism missing")
    assertEqual(snap.byKey.engineering.status, "FACILITY_OWNED", "player knows engineering")

    assertEqual(snap.profTotal, 9, "9 profession buffs")
    assertEqual(snap.profCovered, 3, "fishing(alt) + firstaid + enchanting = 3/9")
    assertEqual(#snap.missingProfEntries, 6, "6 missing profession buffs")

    -- Check buffMask decode (must include senior_tent, sleeping_bag, food, firstaid, enchanting; NOT leather_tent)
    assertTrue(ns.Compat.BitHas(snap.buffMask, 0), "bit 0 senior_tent")
    assertTrue(not ns.Compat.BitHas(snap.buffMask, 3), "bit 3 leather_tent cleared by mutual exclusion")
    local decoded = ns.BuffAdvisor:DecodeBuffMask(snap.buffMask)
    assertTrue(#decoded >= 5, "decoded active tags")

    -- One-click gap callout to GUILD
    Mock.sentChatMessages = {}
    local okCall = ns.BuffAdvisor:AnnounceMissingBuffs("GUILD")
    assertEqual(okCall, true, "guild gap callout sent")
    assertEqual(#Mock.sentChatMessages, 1, "1 chat message sent")
    assertContains(Mock.sentChatMessages[1].text, "3/9", "includes 3/9 coverage")
    assertContains(Mock.sentChatMessages[1].text, "采药", "lists missing herbalism")
end)

runTest("9. CampSync CAMPBUDDY1 full wire protocol, backoff, waypoints, ToastAlert & strict privacy", function()
    local ns = LoadAddon(false)
    -- Flush initial 1.5s world-entry timer
    Mock.AdvanceTime(2)
    Mock.sentAddonMessages = {}
    Mock.sentBNetMessages = {}

    -- Host opens camp -> broadcasts OPEN (< 220 bytes) to GUILD + online WoW friend + online BNet friend
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)

    local guildOpen = nil
    for _, m in ipairs(Mock.sentAddonMessages) do
        if m.dist == "GUILD" and m.msg:match("^V1|OPEN|") then
            guildOpen = m
        end
    end
    assertTrue(guildOpen ~= nil, "GUILD OPEN packet broadcast")
    assertTrue(#guildOpen.msg < 220, "OPEN packet strictly < 220 bytes")
    assertEqual(#Mock.sentBNetMessages, 1, "BNet friend also received OPEN")

    -- Test UPD throttling (>= 5s)
    local countBefore = #Mock.sentAddonMessages
    ns.CampSync:BroadcastUpdate(false) -- within 5s -> throttled/deferred
    assertEqual(#Mock.sentAddonMessages, countBefore, "UPD throttled within 5s")
    Mock.AdvanceTime(6)
    assertTrue(#Mock.sentAddonMessages > countBefore, "deferred UPD flushed after 5s")

    -- Incoming OPEN from guildmate "李 四-无尽之海" -> populates radar & triggers ToastAlert
    local peerExp = Mock.epoch + 600
    local incomingOpen = string.format("V1|OPEN|SENIOR|%d|1455|54.2|38.7|2|5|OPEN|50|铁炉堡", peerExp)
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", incomingOpen, "GUILD", "李 四-无尽之海")

    local camps = ns.CampSync:GetSortedActiveCamps()
    assertEqual(#camps, 1, "1 active remote camp")
    assertEqual(camps[1].shortName, "李 四", "dual-name preserved")
    assertEqual(ns.ToastAlert.frame:IsShown(), true, "ToastAlert shown out of combat")

    -- ToastAlert suppression in combat
    ns.ToastAlert:Dismiss()
    Mock.inCombat = true
    local incomingOpen2 = string.format("V1|OPEN|SENIOR|%d|1455|50.0|50.0|1|5|OPEN|2|暴风城", peerExp + 60)
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", incomingOpen2, "WHISPER", "王 五-暗影之月")
    assertEqual(ns.ToastAlert.frame:IsShown(), false, "ToastAlert suppressed in combat")
    Mock.inCombat = false

    -- Waypoint navigation (native C_Map + C_SuperTrack + TomTom)
    local navOk = ns.CampSync:NavigateToCamp(camps[1].senderKey)
    assertEqual(navOk, true, "waypoint set")
    assertEqual(#Mock.waypoints, 1, "C_Map.SetUserWaypoint called")
    assertEqual(Mock.superTracked, true, "C_SuperTrack enabled")
    assertEqual(#Mock.tomtomWaypoints, 1, "TomTom waypoint added")

    -- Silent REQ join (zero chat spam!)
    Mock.sentAddonMessages = {}
    Mock.sentChatMessages = {}
    local reqOk = ns.CampSync:RequestJoinCamp(camps[1].senderKey)
    assertEqual(reqOk, true, "silent REQ sent")
    assertEqual(#Mock.sentChatMessages, 0, "zero chat spam for silent REQ")
    assertEqual(#Mock.sentAddonMessages, 1, "1 WHISPER addon message")
    assertContains(Mock.sentAddonMessages[1].msg, "V1|REQ|", "valid REQ wire format")

    -- Incoming CLOSE removes camp immediately
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", "V1|CLOSE", "GUILD", "李 四-无尽之海")
    assertEqual(#ns.CampSync:GetSortedActiveCamps(), 1, "李 四 camp removed, 王 五 remains")

    -- Incoming PING triggers 0.5~3.0s backoff -> sends STAT
    Mock.sentAddonMessages = {}
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", "V1|PING", "GUILD", "赵 六-无尽之海")
    assertEqual(#Mock.sentAddonMessages, 0, "PING reply must wait for random backoff")
    Mock.AdvanceTime(4)
    local gotStat = false
    for _, m in ipairs(Mock.sentAddonMessages) do
        if m.dist == "GUILD" and m.msg:match("^V1|STAT|") then gotStat = true end
    end
    assertTrue(gotStat, "STAT reply sent after backoff")

    -- STRICT PRIVACY TEST: disable shareWithGuild -> ZERO OPEN/UPD/STAT packets to GUILD!
    ns.State.settings.shareWithGuild = false
    Mock.sentAddonMessages = {}
    ns.CampSync:BroadcastOpen()
    ns.CampSync:BroadcastUpdate(true)
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", "V1|PING", "GUILD", "赵 六-无尽之海")
    Mock.AdvanceTime(5)
    for _, m in ipairs(Mock.sentAddonMessages) do
        assertTrue(m.dist ~= "GUILD", "privacy off MUST send zero OPEN/UPD/STAT to GUILD, got: " .. tostring(m.msg))
    end

    -- Disable shareWithFriends -> ZERO WHISPER / BNSendGameData to friends!
    ns.State.settings.shareWithFriends = false
    Mock.sentAddonMessages = {}
    Mock.sentBNetMessages = {}
    ns.CampSync:BroadcastOpen()
    assertEqual(#Mock.sentBNetMessages, 0, "zero BNet packets when shareWithFriends=false")
    for _, m in ipairs(Mock.sentAddonMessages) do
        assertTrue(m.dist ~= "WHISPER", "zero friend WHISPER packets when shareWithFriends=false")
    end

    -- Battle.net incoming OPEN via BN_CHAT_MSG_ADDON
    local bnetOpen = string.format("V1|OPEN|SENIOR|%d|1455|33.3|44.4|1|5|OPEN|2|达纳苏斯", Mock.epoch + 500)
    ns:OnEvent("BN_CHAT_MSG_ADDON", "CAMPBUDDY1", bnetOpen, "BNET", 7001)
    assertTrue(ns.State.runtime.activeCamps["孙 七"] ~= nil, "BNet friend camp parsed into activeCamps")
end)

runTest("10. FreeHost: whitelist, keywords/anti-loop, queue, dedup, 90s cutoff, 2m/1m warns, gentle kick & protection", function()
    local ns = LoadAddon(false)
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)

    -- 1. Non-whitelisted stranger rejected when allowPublic = false
    Mock.invitedUnits = {}
    ns:OnEvent("CHAT_MSG_WHISPER", "求组帐篷", "路人甲-暗影之月")
    assertEqual(#Mock.invitedUnits, 0, "stranger rejected when allowPublic=false")

    -- 2. Guild announcement anti-loop excludeKeywords ignored
    ns:OnEvent("CHAT_MSG_GUILD", "[露营管家] 我在铁炉堡支起了免费营地，扣求组帐篷自动进组", "李 四-无尽之海")
    assertEqual(#Mock.invitedUnits, 0, "announcement text excluded from self-trigger")

    -- 3. Short keyword exact match: normal chat containing "1" must NOT trigger; exact "1" MUST trigger!
    ns:OnEvent("CHAT_MSG_GUILD", "我还有1个任务没交", "李 四-无尽之海")
    assertEqual(#Mock.invitedUnits, 0, "normal chat with digit 1 must NOT trigger")
    ns:OnEvent("CHAT_MSG_GUILD", "1", "李 四-无尽之海")
    assertEqual(#Mock.invitedUnits, 1, "guildmate exact short keyword '1' invited")
    assertEqual(Mock.invitedUnits[1], "李 四", "own-realm suffix stripped cleanly")

    -- 4. Cross-realm friend via silent V1|REQ preserves "-暗影之月" in InviteUnit!
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", "V1|REQ|40|0", "WHISPER", "王 五-暗影之月")
    assertEqual(#Mock.invitedUnits, 2, "friend silent REQ invited")
    assertEqual(Mock.invitedUnits[2], "王 五-暗影之月", "cross-realm suffix preserved for InviteUnit")

    -- 5. Full party (5/5) queues additional whitelisted guest, then auto-invites on open slot
    Mock.partyUnits = {
        { name = "李 四", realm = "无尽之海", classFile = "PALADIN", auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "王 五", realm = "暗影之月", classFile = "HUNTER",  auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "队员三", realm = "无尽之海", classFile = "WARRIOR", auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "队员四", realm = "无尽之海", classFile = "ROGUE",   auras = { HELPFUL = {}, HARMFUL = {} } },
    }
    ns.FreeHost:ScanPartyMembers()
    ns:OnEvent("CHAT_MSG_GUILD", "求组帐篷", "赵 六-无尽之海")
    assertEqual(#ns.State.runtime.queue, 1, "queued when party full (5/5)")

    -- 6. Completion detection -> protected member ("李 四") NOT kicked, unprotected ("队员三") kicked after 3s with whisper!
    ns.State:ToggleProtected("李 四", "李 四")
    Mock.partyUnits[1].auras.HARMFUL = { { name = "强化休息", spellId = 1229451 } }
    Mock.partyUnits[3].auras.HELPFUL = { { name = "露营增益", spellId = 1229741 } }
    Mock.sentChatMessages = {}
    Mock.uninvitedUnits = {}
    ns.FreeHost:OnTick()
    assertEqual(ns.State.session.helpedCount, 2, "both completed members counted in honor")

    Mock.AdvanceTime(4) -- past 3s kickDelaySec
    ns.FreeHost:OnTick()
    assertEqual(#Mock.uninvitedUnits, 1, "only unprotected member kicked")
    assertEqual(Mock.uninvitedUnits[1], "队员三", "队员三 gently kicked, protected 李 四 kept")
    assertEqual(#Mock.sentChatMessages, 1, "friendly whisper sent before kick")
    assertEqual(Mock.sentChatMessages[1].chatType, "WHISPER", "whisper channel")

    -- Remove 队员三 from party -> queued 赵 六 auto-invited!
    table.remove(Mock.partyUnits, 3)
    ns:OnEvent("GROUP_ROSTER_UPDATE")
    assertEqual(#ns.State.runtime.queue, 0, "queue advanced when slot opened")
    assertEqual(Mock.invitedUnits[#Mock.invitedUnits], "赵 六", "赵 六 auto-invited from queue")

    -- 7. 60-min dedup blocks repeat invite for 队员三, but manual 补组 bypasses it!
    ns.State.settings.allowPublic = true
    -- Free one more slot (队员四 leaves) so slot 5 is open for immediate invite check
    table.remove(Mock.partyUnits, 3)
    ns.FreeHost:ScanPartyMembers()
    local invBefore = #Mock.invitedUnits
    ns:OnEvent("CHAT_MSG_WHISPER", "求组帐篷", "队员三-无尽之海")
    assertEqual(#Mock.invitedUnits, invBefore, "dedup blocks repeat auto-invite within 60m")
    local okManual, reasonManual = ns.FreeHost:ManualInvite("队员三-无尽之海")
    assertEqual(okManual, true, "manual 补组 succeeds")
    assertEqual(reasonManual, "INVITED", "manual 补组 invited immediately")
    assertEqual(#Mock.invitedUnits, invBefore + 1, "manual 补组 bypasses dedup")

    -- 7b. protectFriendsAndGuild protects friend 王 五 even without manual 保 toggle
    ns.State.settings.protectFriendsAndGuild = true
    Mock.partyUnits[2].auras.HARMFUL = { { name = "强化休息", spellId = 1229451 } }
    Mock.uninvitedUnits = {}
    ns.FreeHost:OnTick()
    Mock.AdvanceTime(4)
    ns.FreeHost:OnTick()
    assertEqual(#Mock.uninvitedUnits, 0, "protectFriendsAndGuild protects friend from auto-kick")

    -- 8. 2-minute warning, 90-second cutoff, and 1-minute warning
    Mock.sentChatMessages = {}
    Mock.AdvanceTime(781) -- remaining ~111s (<= 120, > 90)
    ns.FreeHost:OnTick()
    assertEqual(#Mock.sentChatMessages, 1, "2-minute /p warning sent")
    assertContains(Mock.sentChatMessages[1].text, "2 分钟", "2m text")

    Mock.AdvanceTime(30) -- remaining ~81s (<= 90 cutoff)
    ns.FreeHost:OnTick()
    assertEqual(ns.State.session.cutoffNotified, true, "90s cutoff engaged")
    local okAccept, reason = ns.FreeHost:CanAcceptGuests()
    assertEqual(okAccept, false, "invites stopped at 90s cutoff")
    assertEqual(reason, "CUTOFF", "reason is CUTOFF")

    Mock.AdvanceTime(25) -- remaining ~56s (<= 60)
    ns.FreeHost:OnTick()
    assertEqual(#Mock.sentChatMessages, 2, "1-minute /p warning sent once")
    assertContains(Mock.sentChatMessages[2].text, "1 分钟", "1m text")

    -- 9. Hardware-event compliance & ADDON_ACTION_FORBIDDEN circuit breaker
    local okBg, errBg = ns.Compat.SendChat("background spam", "YELL", nil, false)
    assertEqual(okBg, false, "background YELL strictly blocked")
    assertEqual(errBg, "hardware_event_required", "hardware event enforced")

    local okHw = ns.FreeHost:SendHostAnnouncement("GUILD")
    assertEqual(okHw, true, "explicit button-click guild announcement succeeds")

    ns:OnEvent("ADDON_ACTION_FORBIDDEN", "CampBuddy", "SendChatMessage")
    assertEqual(ns.State.runtime.chatCircuitBroken, true, "circuit breaker tripped on forbidden")
    local okAfter, errAfter = ns.Compat.SendChat("test", "PARTY", nil, true)
    assertEqual(okAfter, false, "chat blocked while circuit broken")
    assertEqual(errAfter, "circuit_broken", "circuit_broken error")
end)

runTest("11. Slash commands & full UI rendering across all 4 tabs, MiniHud, MinimapButton", function()
    local ns = LoadAddon(false)
    local slash = _G.SlashCmdList.CAMPBUDDY
    assertTrue(type(slash) == "function", "/cb slash handler registered")

    -- Exercise every tab and refresh
    slash("")
    assertEqual(ns.MainFrame.frame:IsShown(), true, "/cb toggles MainFrame open")
    slash("radar")
    assertEqual(ns.MainFrame.activeTab, "radar", "/cb radar opens radar tab")
    slash("buffs")
    assertEqual(ns.MainFrame.activeTab, "buffs", "/cb buffs opens buffs tab")
    ns.MainFrame:SelectTab("settings")
    assertEqual(ns.MainFrame.activeTab, "settings", "settings tab renders cleanly")
    ns.MainFrame:SelectTab("camp")
    assertEqual(ns.MainFrame.activeTab, "camp", "camp tab renders cleanly")

    -- Toggle MiniHud
    assertEqual(ns.MiniHud.frame:IsShown(), false, "MiniHud hidden by default")
    slash("hud")
    assertEqual(ns.MiniHud.frame:IsShown(), true, "/cb hud shows MiniHud")
    ns.MiniHud:Refresh()

    -- Fire & bindfire commands
    slash("fire 279974")
    assertEqual(ns.State.settings.campfireCustomAction, "279974", "/cb fire sets custom")
    slash("fire auto")
    assertEqual(ns.State.settings.campfireCustomAction, "", "/cb fire auto resets")

    slash("bindfire ALT-F")
    assertEqual(Mock.bindings["ALT-F"], "CLICK CampBuddyCampfireButton:LeftButton", "/cb bindfire binds key")
    assertTrue(Mock.savedBindingsCount >= 1, "SaveBindings called")
    slash("bindfire clear")
    assertEqual(Mock.bindings["ALT-F"], nil, "/cb bindfire clear removes key")

    -- Privacy, alts, learn, auras, help
    slash("privacy guild")
    assertEqual(ns.State.settings.shareWithGuild, false, "/cb privacy guild toggles")
    slash("privacy friends")
    assertEqual(ns.State.settings.shareWithFriends, false, "/cb privacy friends toggles")
    slash("alts")
    slash("learn")
    slash("auras")
    slash("help")

    -- MinimapButton tooltip & click
    assertEqual(ns.MinimapButton.button.icon._texture, 4624631, "minimap button uses tent icon 4624631")
    ns.MinimapButton:ShowTooltip(ns.MinimapButton.button)
    assertTrue(#_G.GameTooltip.lines > 0, "minimap tooltip populated")
    ns.MinimapButton.button:Click("LeftButton")
    assertEqual(ns.MainFrame.frame:IsShown(), false, "minimap left-click toggles MainFrame")
    ns.MinimapButton.button:Click("RightButton")
    assertEqual(ns.State.session.active, true, "minimap right-click starts hosting")

    -- Verify Bindings.xml labels exist
    assertEqual(_G.BINDING_HEADER_CAMPBUDDY, "CampBuddy · 露营管家", "binding header set")
    assertEqual(_G["BINDING_NAME_CLICK CampBuddyCampfireButton:LeftButton"], "一键放营火", "campfire binding name set")
end)

runTest("12. UI button interactions, remind-only mode, and ToastAlert actions", function()
    local ns = LoadAddon(false)
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    ns:ShowMainUI("camp")

    -- Click ctrlBtn: start -> pause -> resume -> right-click reset
    ns.MainFrame.ctrlBtn:Click("LeftButton")
    assertEqual(ns.State.session.active, true, "ctrlBtn starts session")
    ns.MainFrame.ctrlBtn:Click("LeftButton")
    assertEqual(ns.State.session.paused, true, "ctrlBtn pauses session")
    ns.MainFrame.ctrlBtn:Click("LeftButton")
    assertEqual(ns.State.session.paused, false, "ctrlBtn resumes session")
    ns.MainFrame.ctrlBtn:Click("RightButton")
    assertEqual(ns.State.session.active, false, "ctrlBtn right-click resets session")

    -- Remind-only mode (autoKickOnComplete = false) does NOT uninvite
    ns.State.settings.autoKickOnComplete = false
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)
    Mock.partyUnits = {
        { name = "路人乙", realm = "无尽之海", classFile = "MAGE", auras = { HELPFUL = { { name = "露营增益", spellId = 1229741 } }, HARMFUL = {} } },
    }
    Mock.uninvitedUnits = {}
    ns.FreeHost:OnTick()
    Mock.AdvanceTime(5)
    ns.FreeHost:OnTick()
    assertEqual(#Mock.uninvitedUnits, 0, "remind-only mode never auto-kicks")

    -- Panel manual reinviteBox + reinviteBtn ("补组")
    Mock.invitedUnits = {}
    ns.MainFrame.reinviteBox:SetText("老友甲-暗影之月")
    ns.MainFrame.reinviteBtn:Click("LeftButton")
    assertEqual(#Mock.invitedUnits, 1, "reinviteBtn invites typed target")
    assertEqual(Mock.invitedUnits[1], "老友甲-暗影之月", "cross-realm preserved via UI reinvite")

    -- ToastAlert nav & req button clicks
    local peerExp = Mock.epoch + 600
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1", string.format("V1|OPEN|SENIOR|%d|1455|42.0|61.5|1|5|OPEN|4|暴风城", peerExp), "GUILD", "李 四-无尽之海")
    assertEqual(ns.ToastAlert.frame:IsShown(), true, "toast shown")
    Mock.waypoints = {}
    ns.ToastAlert.frame.navBtn:Click("LeftButton")
    assertEqual(#Mock.waypoints, 1, "toast navBtn sets waypoint")
    assertEqual(ns.ToastAlert.frame:IsShown(), false, "toast dismissed after click")
end)

runTest("13. Audit regressions: sparse GetProfessions, 舒适的火焰 false-positive, localized class, multi-BNet, Raid guard, EditBox TICK", function()
    local ns = LoadAddon(false)

    -- (1) Sparse GetProfessions (arch=nil): fish(3), cook(4), fa(5) MUST all be scanned!
    local pm = ns.BuffAdvisor:ScanPlayerProfessions()
    assertTrue(ns.Compat.BitHas(pm, 0), "钓鱼 scanned past nil archaeology slot")
    assertTrue(ns.Compat.BitHas(pm, 1), "急救 scanned past nil archaeology slot")
    assertTrue(ns.Compat.BitHas(pm, 6), "采药 scanned")
    assertTrue(ns.Compat.BitHas(pm, 10), "烹饪 scanned past nil archaeology slot")
    assertTrue(ns.Compat.BitHas(pm, 11), "工程 scanned")

    -- (2) Classic basic campfire '舒适的火焰' (7353) must NOT falsely trigger '舒适睡袋'!
    Mock.auras.player.HELPFUL = {
        { name = "舒适的火焰", spellId = 7353, expirationTime = 0 },
    }
    local snap = ns.BuffAdvisor:ScanPlayerBuffs()
    assertEqual(snap.byKey.sleeping_bag.status, "MISSING", "舒适的火焰 must NOT match 舒适睡袋")

    -- (3) Localized Chinese className (e.g. '法师') maps to English token 'MAGE' for class color!
    assertEqual(ns.Compat.NormalizeClassFile("法师"), "MAGE", "zhCN 法师 -> MAGE")
    assertEqual(ns.Compat.NormalizeClassFile("圣骑士"), "PALADIN", "zhCN 圣骑士 -> PALADIN")
    local hex = ns.Compat.GetClassColor("法师")
    assertEqual(hex, "|cFF69CCF0", "localized class gets exact MAGE color")

    -- (4) Zero taint on login: UISpecialFrames untouched, SlashCmdList reference never overwritten, no automated GuildRoster()!
    assertEqual(#_G.UISpecialFrames, 0, "UISpecialFrames must remain completely untouched")
    assertEqual(Mock.guildRosterRequested, 0, "no automated GuildRoster() on login")
    assertTrue(type(_G.SlashCmdList.CAMPBUDDY) == "function", "CAMPBUDDY registered on existing SlashCmdList")

    -- (4b) Combat lockdown defers MainFrame Show/Hide safely until PLAYER_REGEN_ENABLED
    Mock.inCombat = true
    ns:ShowMainUI("camp")
    assertEqual(ns.MainFrame.frame:IsShown(), false, "MainFrame does not Show during combat")
    assertEqual(ns.MainFrame.pendingShow, true, "MainFrame Show queued for post-combat")
    Mock.inCombat = false
    ns:OnEvent("PLAYER_REGEN_ENABLED")
    assertEqual(ns.MainFrame.frame:IsShown(), true, "MainFrame auto-opens after leaving combat")
    ns:HideMainUI()

    -- (4c) WoW Forever hyphenated dual-name ('陌上猛虎-爱冲锋') preserved intact without truncating surname!
    Mock.playerName = "陌上猛虎-爱冲锋"
    Mock.ownRealm = ""
    ns.State.playerRealm = ""
    _G.Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR = "-"
    ns.State:InitCharacterIdentity()
    assertEqual(ns.State.playerShortName, "陌上猛虎-爱冲锋", "hyphenated Forever surname preserved")
    assertEqual(ns.State.charKey, "陌上猛虎-爱冲锋", "charKey keeps full hyphenated Forever name")
    assertEqual(ns.Compat.ShortName("陌上猛虎-爱冲锋"), "陌上猛虎-爱冲锋", "ShortName keeps hyphenated Forever name")
    assertEqual(ns.Compat.GetUnitFullName("player"), "陌上猛虎-爱冲锋", "GetUnitFullName keeps hyphenated Forever name")
    Mock.playerName = "张 三"
    Mock.ownRealm = "无尽之海"
    _G.Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR = " "
    ns.State:InitCharacterIdentity()

    -- (4d) ADDON_ACTION_FORBIDDEN persists diagnostic trace to CampBuddyDB.debugForbidden
    ns:OnEvent("ADDON_ACTION_FORBIDDEN", "CampBuddy", "TestProtectedFunc")
    assertTrue(type(ns.State.db.debugForbidden) == "table" and #ns.State.db.debugForbidden == 1, "diagnostic persisted")
    assertEqual(ns.State.db.debugForbidden[1].func, "TestProtectedFunc", "exact forbidden function captured")
    ns.State:ResetCircuitBreaker()

    -- (5) SecureActionButton registers single edge only (never both AnyUp and AnyDown!)
    assertEqual(#_G.CampBuddyCampfireButton._registeredClicks, 1, "single click edge avoids double-fire")

    -- (6) Multi-gameAccount Battle.net friend (Desktop App + WoW secondary gameAccount)
    _G.C_BattleNet.GetFriendNumGameAccounts = function() return 2 end
    _G.C_BattleNet.GetFriendGameAccountInfo = function(_, j)
        if j == 1 then
            return { isOnline = true, clientProgram = "App" }
        else
            return {
                isOnline = true,
                clientProgram = "WoW",
                characterName = "钱 十",
                realmName = "暗影之月",
                factionName = "Alliance",
                className = "法师",
                gameAccountID = 7099,
            }
        end
    end
    ns.CampSync:RefreshFriendsRoster()
    local bnetF = ns.State.runtime.friendMembers["钱 十"]
    assertTrue(bnetF ~= nil, "secondary WoW gameAccount detected alongside Desktop App")
    assertEqual(bnetF.classFile, "MAGE", "BNet localized class normalized to MAGE")

    -- (7) Raid safety: FreeHost refuses auto-invites and auto-kicks in a 40-man Raid!
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)
    Mock.inRaid = true
    local okRaid, reasonRaid = ns.FreeHost:CanAcceptGuests()
    assertEqual(okRaid, false, "FreeHost refuses invites in Raid")
    assertEqual(reasonRaid, "IN_RAID", "IN_RAID reason")
    Mock.inRaid = false

    -- (8) ManualInvite ("补组") does not enqueue duplicate when party is full
    Mock.partyUnits = {
        { name = "队员一", realm = "无尽之海", classFile = "WARRIOR", auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "队员二", realm = "无尽之海", classFile = "PRIEST",  auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "队员三", realm = "无尽之海", classFile = "MAGE",    auras = { HELPFUL = {}, HARMFUL = {} } },
        { name = "队员四", realm = "无尽之海", classFile = "ROGUE",   auras = { HELPFUL = {}, HARMFUL = {} } },
    }
    ns.FreeHost:ScanPartyMembers()
    ns.FreeHost:ManualInvite("老友乙-无尽之海")
    ns.FreeHost:ManualInvite("老友乙-无尽之海")
    assertEqual(#ns.State.runtime.queue, 1, "ManualInvite does not duplicate queue entry")

    -- (9) Settings EditBox unsaved text NOT overwritten by 1-second TICK!
    ns:ShowMainUI("settings")
    ns.MainFrame.kwBox:SetText("自定义口令1,自定义口令2")
    ns.MainFrame.kwBox._hasFocus = false
    ns:OnHeartbeat() -- triggers TICK -> Refresh()
    assertEqual(ns.MainFrame.kwBox:GetText(), "自定义口令1,自定义口令2", "unsaved EditBox text survives 1s TICK")

    -- (10) NPC target ignored by reinviteBtn ("补组")
    Mock.targetIsPlayer = false
    Mock.invitedUnits = {}
    ns.MainFrame.reinviteBox:SetText("")
    ns.MainFrame.reinviteBtn:Click("LeftButton")
    assertEqual(#Mock.invitedUnits, 0, "NPC target not invited by 补组")
    Mock.targetIsPlayer = true
end)

runTest("14. Auto guild announcement on tent start: default OFF, opt-in fires once, respects privacy, anti-loop safe", function()
    local ns = LoadAddon(false)
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    ns.CampStatus:ScanPlayerStatus()
    Mock.sentChatMessages = {}

    -- Default OFF: casting tent does NOT send unsolicited guild chat
    assertEqual(ns.State.settings.autoAnnounceGuildOnTent, false, "autoAnnounceGuildOnTent defaults to false")
    ns:OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-default-quiet", 1325145)
    assertEqual(#Mock.sentChatMessages, 0, "default OFF sends zero guild chat on tent cast")

    -- Opt-in ON: casting tent automatically announces once to GUILD
    ns.CampStatus:ResetSession(true)
    ns.State.settings.autoAnnounceGuildOnTent = true
    Mock.AdvanceTime(6)
    Mock.sentChatMessages = {}
    ns:OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-auto-guild", 1325145)
    assertEqual(#Mock.sentChatMessages, 1, "auto-announced to guild when opted in")
    assertEqual(Mock.sentChatMessages[1].chatType, "GUILD", "sent to GUILD channel")
    assertContains(Mock.sentChatMessages[1].text, "资深冒险者的探险帐篷", "includes tent name")
    assertContains(Mock.sentChatMessages[1].text, "54.2, 38.7", "includes coordinates")
    assertEqual(ns.FreeHost:MatchesFreeKeyword(Mock.sentChatMessages[1].text, "GUILD"), false, "announcement never self-triggers")

    -- Pause & resume must NOT re-spam guild chat
    ns.CampStatus:PauseSession("MANUAL")
    ns.CampStatus:ResumeSession()
    assertEqual(#Mock.sentChatMessages, 1, "no duplicate guild announcement on pause/resume")

    -- No campfire when placing tent: still announces with '正在补点营火' wording
    ns.CampStatus:ResetSession(true)
    Mock.auras.player.HELPFUL = {}
    ns.CampStatus:ScanPlayerStatus()
    Mock.sentChatMessages = {}
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)
    assertEqual(#Mock.sentChatMessages, 1, "still announces when tent placed before campfire")
    assertContains(Mock.sentChatMessages[1].text, "正在补点营火", "mentions lighting campfire")
    assertEqual(ns.FreeHost:MatchesFreeKeyword(Mock.sentChatMessages[1].text, "GUILD"), false, "no-fire announcement never self-triggers")

    -- Respects shareWithGuild = false even when autoAnnounceGuildOnTent = true
    ns.CampStatus:ResetSession(true)
    ns.State.settings.autoAnnounceGuildOnTent = true
    ns.State.settings.shareWithGuild = false
    Mock.sentChatMessages = {}
    ns.CampStatus:StartTentSession("资深冒险者的探险帐篷", "SENIOR", 900, false)
    assertEqual(#Mock.sentChatMessages, 0, "no guild chat when shareWithGuild=false")
end)

runTest("15. TentReminder & ReminderBanner: ready alert, campfire/guild hints, sitting->complete, 10m snooze, dismiss, combat defer, max-level silence", function()
    local ns = LoadAddon(false)
    -- Wait past 3s login settle window
    Mock.AdvanceTime(4)

    -- 1. Rested XP = 0.1%, owns Senior Tent toy (288185) ready -> READY_TO_EAT banner shown!
    Mock.restedXP = 10
    Mock.maxXP = 10000 -- 0.1%
    Mock.toys[288185] = true
    Mock.printedLines = {}
    local snap = ns.TentReminder:Evaluate()
    assertEqual(snap.state, "READY_TO_EAT", "READY_TO_EAT when rested 0.1% < 0.5%")
    assertEqual(snap.headline, "该吃帐篷了！", "exact classic headline")
    assertContains(snap.subline, "双倍仅剩 0.1%", "shows 0.1% rested")
    assertContains(snap.subline, "自有资深帐篷就绪", "shows owned senior tent ready")
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "ReminderBanner shown")
    assertEqual(ns.ReminderBanner.frame.snoozeBtn:IsShown(), true, "10m snooze button shown")
    assertEqual(ns.ReminderBanner.frame.closeBtn:IsShown(), true, "dismiss button shown")

    -- 2. Campfire nearby (1283391) changes headline to sit down
    Mock.auras.player.HELPFUL = { { name = "营火在附近", spellId = 1283391, expirationTime = 0 } }
    snap = ns.TentReminder:Evaluate()
    assertEqual(snap.headline, "营火已就绪 · 坐下吃帐篷！", "campfire ready headline")

    -- 3. No own tent, but guildmate has active camp with free slots -> synergy hint!
    Mock.toys[288185] = false
    Mock.auras.player.HELPFUL = {}
    ns:OnEvent("CHAT_MSG_ADDON", "CAMPBUDDY1",
        string.format("V1|OPEN|SENIOR|%d|1455|54.2|38.7|2|5|OPEN|2|铁炉堡", Mock.epoch + 600),
        "GUILD", "李 四-无尽之海")
    snap = ns.TentReminder:Evaluate()
    assertContains(snap.subline, "公会/好友有 1 个空位营地", "shows guild/friend active camp hint")

    -- 4. Click 10m snooze button -> hides banner; clicking ClearMute brings it back
    ns.ReminderBanner.frame.snoozeBtn:Click("LeftButton")
    assertEqual(ns.ReminderBanner.frame:IsShown(), false, "10m snooze hides banner")
    ns.TentReminder:ClearMute()
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "ClearMute restores banner")

    -- 5. Click dismiss (x) -> hides for current cycle
    ns.ReminderBanner.frame.closeBtn:Click("LeftButton")
    assertEqual(ns.ReminderBanner.frame:IsShown(), false, "dismiss hides banner")

    -- 6. Sit down (1229739 温馨营火) -> resets dismiss, shows green SITTING progress; finish -> COOLDOWN + completion chat!
    Mock.auras.player.HELPFUL = { { name = "温馨营火", spellId = 1229739, expirationTime = Mock.mono + 45 } }
    snap = ns.TentReminder:Evaluate()
    assertEqual(snap.state, "SITTING", "SITTING state on 1229739")
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "banner shown while sitting")
    assertContains(snap.headline, "正在吃帐篷", "sitting headline")

    Mock.auras.player.HELPFUL = {}
    Mock.auras.player.HARMFUL = { { name = "强化休息", spellId = 1229451, expirationTime = Mock.mono + 3590 } }
    Mock.restedXP = 2000 -- 20%
    Mock.printedLines = {}
    snap = ns.TentReminder:Evaluate()
    assertEqual(snap.state, "COOLDOWN", "COOLDOWN after 强化休息")
    assertEqual(ns.ReminderBanner.frame:IsShown(), false, "hidden during COOLDOWN in remind mode")
    local gotCompleteMsg = false
    for _, line in ipairs(Mock.printedLines) do
        if line:find("吃帐篷完成", 1, true) then gotCompleteMsg = true end
    end
    assertTrue(gotCompleteMsg, "prints completion notice when SITTING -> COOLDOWN")

    -- 7. Combat hide & deferred alert on PLAYER_REGEN_ENABLED
    Mock.auras.player.HARMFUL = {}
    Mock.restedXP = 0
    Mock.inCombat = true
    snap = ns.TentReminder:Evaluate()
    assertEqual(snap.state, "READY_TO_EAT", "ready during combat")
    assertEqual(ns.ReminderBanner.frame:IsShown(), false, "hidden during combat")
    assertEqual(ns.TentReminder.pendingCombatAlert, true, "alert deferred until combat end")
    Mock.inCombat = false
    ns:OnEvent("PLAYER_REGEN_ENABLED")
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "banner pops out after combat")

    -- 8. Max level auto-silences reminder
    Mock.atMaxLevel = true
    snap = ns.TentReminder:Evaluate()
    assertEqual(snap.state, "MAX_LEVEL", "MAX_LEVEL state")
    assertEqual(ns.ReminderBanner.frame:IsShown(), false, "silent at max level")
    Mock.atMaxLevel = false

    -- 9. Optional sleep bag + food buff watch & /cb remind preview command
    Mock.restedXP = 5000 -- 50% (enough rested)
    ns.State.settings.reminderWatchSleepBag = true
    ns.State.settings.reminderWatchFoodBuff = true
    snap = ns.TentReminder:Evaluate()
    assertEqual(#snap.missingExtras, 2, "tracks missing sleep bag & food")
    assertContains(snap.subline, "睡袋(+3%)/食物(+5%)", "shows missing extras")
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "banner shown when watched extra buff missing")

    -- Slash /cb remind preview & cap/threshold
    local slash = _G.SlashCmdList.CAMPBUDDY
    slash("remind cap 5")
    assertEqual(ns.State.settings.reminderTentCapPct, 5, "/cb remind cap 5")
    slash("remind threshold 10")
    assertEqual(ns.State.settings.reminderThreshold, 10, "/cb remind threshold 10")
    slash("remind preview")
    assertEqual(ns.ReminderBanner.frame:IsShown(), true, "/cb remind preview shows banner")
    ns.ReminderBanner:ShowTooltip(ns.ReminderBanner.frame)
    assertTrue(#_G.GameTooltip.lines > 0, "ReminderBanner tooltip renders cleanly")
end)

-- ---------------------------------------------------------------------------
-- Summary
-- ---------------------------------------------------------------------------

print(string.format("\nTest Summary: %d/%d passed.", passedTests, totalTests))
if #failedTests > 0 then
    REAL_OS_EXIT(1)
end
REAL_OS_EXIT(0)
