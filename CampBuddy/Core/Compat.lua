local ADDON_NAME, ns = ...
ns = ns or {}
_G.CampBuddy = ns

local Compat = {}
ns.Compat = Compat

local floor = math.floor
local abs = math.abs
local max = math.max
local min = math.min
local format = string.format
local lower = string.lower
local gsub = string.gsub
local find = string.find
local sub = string.sub
local byte = string.byte
local pcall = pcall
local type = type
local tonumber = tonumber
local tostring = tostring
local pairs = pairs
local ipairs = ipairs
local tinsert = table.insert
local tconcat = table.concat

-- ---------------------------------------------------------------------------
-- Secret Value & Safe Type Helpers (WoW Forever 16001 / 12.x Engine)
-- ---------------------------------------------------------------------------

function Compat.IsSecret(val)
    local fn = _G.issecretvalue
    if type(fn) ~= "function" then
        return false
    end
    local ok, res = pcall(fn, val)
    return ok and res == true
end

function Compat.SafeString(val, default)
    if val == nil or Compat.IsSecret(val) then
        return default
    end
    if type(val) ~= "string" then
        return default
    end
    return val
end

function Compat.SafeNumber(val, default)
    if val == nil or Compat.IsSecret(val) then
        return default
    end
    if type(val) == "number" then
        if val ~= val then -- NaN guard
            return default
        end
        return val
    end
    return default
end

function Compat.SafeBoolean(val, default)
    if val == nil or Compat.IsSecret(val) then
        return default
    end
    if type(val) == "boolean" then
        return val
    end
    return default
end

function Compat.SafeCall(fn, ...)
    if type(fn) ~= "function" then
        return false, "not a function"
    end
    return pcall(fn, ...)
end

-- ---------------------------------------------------------------------------
-- Pure-Lua Bitmask Helpers (no dependency on external bit lib)
-- ---------------------------------------------------------------------------

function Compat.BitSet(mask, bitIndex)
    mask = Compat.SafeNumber(mask, 0) or 0
    local bitVal = 2 ^ bitIndex
    if floor(mask / bitVal) % 2 == 0 then
        return mask + bitVal
    end
    return mask
end

function Compat.BitHas(mask, bitIndex)
    mask = Compat.SafeNumber(mask, 0) or 0
    local bitVal = 2 ^ bitIndex
    return floor(mask / bitVal) % 2 == 1
end

-- ---------------------------------------------------------------------------
-- Time & Pure-Math Gregorian Calendar (Zero `_G.os` usage!)
-- ---------------------------------------------------------------------------

function Compat.NowEpoch()
    if type(_G.GetServerTime) == "function" then
        local ok, t = pcall(_G.GetServerTime)
        local n = ok and Compat.SafeNumber(t)
        if n and n > 0 then
            return floor(n)
        end
    end
    if type(_G.time) == "function" then
        local ok, t = pcall(_G.time)
        local n = ok and Compat.SafeNumber(t)
        if n and n > 0 then
            return floor(n)
        end
    end
    return 0
end

function Compat.NowMono()
    if type(_G.GetTime) == "function" then
        local ok, t = pcall(_G.GetTime)
        local n = ok and Compat.SafeNumber(t)
        if n then
            return n
        end
    end
    return 0
end

-- Howard Hinnant's civil-from-days algorithm (days since 1970-01-01)
function Compat.CivilFromDays(z)
    z = floor(z) + 719468
    local era = floor((z >= 0 and z or (z - 146096)) / 146097)
    local doe = z - era * 146097
    local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
    local mp = floor((5 * doy + 2) / 153)
    local d = doy - floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then
        y = y + 1
    end
    return y, m, d
end

-- Howard Hinnant's days-from-civil algorithm (days since 1970-01-01)
function Compat.DaysFromCivil(y, m, d)
    if m <= 2 then
        y = y - 1
    end
    local era = floor((y >= 0 and y or (y - 399)) / 400)
    local yoe = y - era * 400
    local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function Compat.ParseDateKey(dateStr)
    dateStr = Compat.SafeString(dateStr)
    if not dateStr then
        return nil
    end
    local y, m, d = dateStr:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then
        return nil
    end
    return tonumber(y), tonumber(m), tonumber(d)
end

-- Returns YYYY-MM-DD using global WoW date() with pure-math fallback (never touches _G.os)
function Compat.DateString(epoch)
    local ts = Compat.SafeNumber(epoch) or Compat.NowEpoch()
    if type(_G.date) == "function" then
        local ok, s = pcall(_G.date, "%Y-%m-%d", ts)
        s = ok and Compat.SafeString(s)
        if s and s:match("^%d%d%d%d%-%d%d%-%d%d$") then
            return s
        end
    end
    -- Fallback: pure-math UTC+8 (CN WoW Forever default) / UTC conversion
    local days = floor((ts + 28800) / 86400)
    local y, m, d = Compat.CivilFromDays(days)
    return format("%04d-%02d-%02d", y, m, d)
end

-- Returns Monday's day-index for the ISO week containing dateStr (1970-01-01 was Thursday => dow=3 for 0-based Mon=0)
function Compat.WeekStartDayIndex(dateStr)
    local y, m, d = Compat.ParseDateKey(dateStr)
    if not y then
        return nil
    end
    local days = Compat.DaysFromCivil(y, m, d)
    -- 1970-01-01 is Thursday (3 when Monday=0 .. Sunday=6)
    local dow = (days + 3) % 7
    return days - dow
end

-- ---------------------------------------------------------------------------
-- String & Formatting Helpers
-- ---------------------------------------------------------------------------

function Compat.Trim(s)
    s = Compat.SafeString(s)
    if not s then
        return ""
    end
    return (gsub(s, "^%s*(.-)%s*$", "%1"))
end

function Compat.SplitCSV(str)
    str = Compat.SafeString(str, "")
    local out = {}
    -- Replace Chinese commas / semicolons / newlines with ASCII comma
    local normalized = gsub(str, "，", ",")
    normalized = gsub(normalized, "[;\r\n]+", ",")
    for token in normalized:gmatch("[^,]+") do
        local t = Compat.Trim(token)
        if t ~= "" then
            tinsert(out, t)
        end
    end
    return out
end

function Compat.SanitizeWireField(str, maxBytes)
    str = Compat.SafeString(str, "")
    str = gsub(str, "[|\r\n]", " ")
    str = Compat.Trim(str)
    if maxBytes and #str > maxBytes then
        -- UTF-8 safe byte truncation (avoid cutting mid-codepoint)
        local cut = maxBytes
        while cut > 0 do
            local b = byte(str, cut)
            if not b or b < 128 or b >= 192 then
                break
            end
            cut = cut - 1
        end
        if cut > 0 then
            local b = byte(str, cut)
            if b and b >= 192 then
                cut = cut - 1
            end
        end
        str = sub(str, 1, max(0, cut))
    end
    return str
end

function Compat.FormatMMSS(sec)
    sec = floor(max(0, Compat.SafeNumber(sec, 0) or 0))
    local m = floor(sec / 60)
    local s = sec % 60
    return format("%02d:%02d", m, s)
end

function Compat.FormatDurationCN(sec)
    sec = floor(Compat.SafeNumber(sec, 0) or 0)
    if sec <= 0 then
        return "就绪"
    end
    if sec < 60 then
        return format("%d秒", sec)
    end
    local mins = floor(sec / 60)
    if mins < 60 then
        return format("%d分", mins)
    end
    local hrs = floor(mins / 60)
    local remMin = mins % 60
    if remMin == 0 then
        return format("%d小时", hrs)
    end
    return format("%d小时%d分", hrs, remMin)
end

-- ---------------------------------------------------------------------------
-- WoW Forever Dual-Name Handling ("名 姓" & "名 姓-服务器")
-- ---------------------------------------------------------------------------

function Compat.GetSurnameSeparator()
    local c = _G.Constants
    if type(c) == "table" and type(c.CharacterNameSeparatorConsts) == "table" then
        local sep = Compat.SafeString(c.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR)
        if sep and sep ~= "" then
            return sep
        end
    end
    return " "
end

function Compat.GetOwnRealm()
    if type(_G.GetNormalizedRealmName) == "function" then
        local ok, r = pcall(_G.GetNormalizedRealmName)
        r = ok and Compat.SafeString(r)
        if r and r ~= "" then
            return r
        end
    end
    if type(_G.GetRealmName) == "function" then
        local ok, r = pcall(_G.GetRealmName)
        r = ok and Compat.SafeString(r)
        if r and r ~= "" then
            return (gsub(r, "[%s%-]+", ""))
        end
    end
    return ""
end

function Compat.SplitNameRealm(rawName, ownRealmOverride)
    local s = Compat.SafeString(rawName)
    if not s then
        return nil, nil
    end
    s = Compat.Trim(s)
    if s == "" then
        return nil, nil
    end

    local sep = Compat.GetSurnameSeparator()
    -- Count hyphens: on WoW Forever where surname separator can be "-",
    -- "名-姓-服务器" has 2 hyphens, while "名-姓" (own realm omitted) has 1 hyphen!
    local _, hyphenCount = gsub(s, "%-", "")
    if hyphenCount == 0 then
        return s, nil
    end

    local namePart, realmPart = s:match("^(.-)%-([^%-]+)$")
    if not namePart or namePart == "" or not realmPart or realmPart == "" then
        return s, nil
    end

    if hyphenCount == 1 and sep == "-" then
        -- Only treat suffix as realm if it matches ownRealm; otherwise it's "名-姓"
        local ownRealm = ownRealmOverride
        if not ownRealm or ownRealm == "" then
            ownRealm = (ns.State and ns.State.playerRealm) or Compat.GetOwnRealm()
        end
        local ownClean = gsub(ownRealm or "", "[%s%-]+", "")
        local realmClean = gsub(realmPart, "[%s%-]+", "")
        if ownClean == "" or lower(realmClean) ~= lower(ownClean) then
            return s, nil
        end
    end

    return Compat.Trim(namePart), Compat.Trim(realmPart)
end

-- Preserves "名 姓" / "名-姓" and preserves "-他服" for InviteUnit; strips only own realm suffix
function Compat.NormalizeName(rawName, ownRealmOverride)
    local s = Compat.SafeString(rawName)
    if not s or s == "" then
        return nil
    end
    if type(_G.Ambiguate) == "function" then
        local ok, amb = pcall(_G.Ambiguate, s, "none")
        amb = ok and Compat.SafeString(amb)
        if amb and amb ~= "" then
            s = amb
        end
    end
    local namePart, realmPart = Compat.SplitNameRealm(s, ownRealmOverride)
    if not namePart then
        return nil
    end
    if not realmPart then
        return namePart
    end
    local ownRealm = ownRealmOverride
    if not ownRealm or ownRealm == "" then
        ownRealm = (ns.State and ns.State.playerRealm) or Compat.GetOwnRealm()
    end
    local ownClean = gsub(ownRealm or "", "[%s%-]+", "")
    local realmClean = gsub(realmPart, "[%s%-]+", "")
    if ownClean ~= "" and lower(realmClean) == lower(ownClean) then
        return namePart
    end
    return namePart .. "-" .. realmPart
end

-- Display short name: strips any realm suffix, keeps full "名 姓" or "名-姓"
function Compat.ShortName(rawName)
    local namePart = Compat.SplitNameRealm(rawName)
    return namePart or ""
end

-- Canonical dedup key: strips realm suffix and lowercases (keeps spaces/hyphens in dual-name)
function Compat.PlayerKey(rawName)
    local namePart = Compat.SplitNameRealm(rawName)
    if not namePart or namePart == "" then
        return nil
    end
    return lower(namePart)
end

-- ---------------------------------------------------------------------------
-- Class Colors
-- ---------------------------------------------------------------------------

local FALLBACK_CLASS_COLORS = {
    WARRIOR     = { r = 0.78, g = 0.61, b = 0.43, hex = "C79C6E" },
    PALADIN     = { r = 0.96, g = 0.55, b = 0.73, hex = "F58CBA" },
    HUNTER      = { r = 0.67, g = 0.83, b = 0.45, hex = "ABD473" },
    ROGUE       = { r = 1.00, g = 0.96, b = 0.41, hex = "FFF569" },
    PRIEST      = { r = 1.00, g = 1.00, b = 1.00, hex = "FFFFFF" },
    DEATHKNIGHT = { r = 0.77, g = 0.12, b = 0.23, hex = "C41F3B" },
    SHAMAN      = { r = 0.00, g = 0.44, b = 0.87, hex = "0070DE" },
    MAGE        = { r = 0.41, g = 0.80, b = 0.94, hex = "69CCF0" },
    WARLOCK     = { r = 0.58, g = 0.51, b = 0.79, hex = "9482C9" },
    MONK        = { r = 0.00, g = 1.00, b = 0.59, hex = "00FF96" },
    DRUID       = { r = 1.00, g = 0.49, b = 0.04, hex = "FF7D0A" },
    DEMONHUNTER = { r = 0.64, g = 0.19, b = 0.79, hex = "A330C9" },
    EVOKER      = { r = 0.20, g = 0.58, b = 0.50, hex = "33937F" },
}

local LOCALIZED_CLASS_TO_FILE = {
    ["战士"] = "WARRIOR",
    ["圣骑士"] = "PALADIN",
    ["猎人"] = "HUNTER",
    ["潜行者"] = "ROGUE",
    ["盗贼"] = "ROGUE",
    ["牧师"] = "PRIEST",
    ["死亡骑士"] = "DEATHKNIGHT",
    ["萨满祭司"] = "SHAMAN",
    ["萨满"] = "SHAMAN",
    ["法师"] = "MAGE",
    ["术士"] = "WARLOCK",
    ["武僧"] = "MONK",
    ["德鲁伊"] = "DRUID",
    ["恶魔猎手"] = "DEMONHUNTER",
    ["唤魔师"] = "EVOKER",
}

function Compat.NormalizeClassFile(classNameOrFile)
    local s = Compat.SafeString(classNameOrFile)
    if not s or s == "" then
        return nil
    end
    local upper = string.upper(s)
    if FALLBACK_CLASS_COLORS[upper] or (type(_G.RAID_CLASS_COLORS) == "table" and _G.RAID_CLASS_COLORS[upper]) then
        return upper
    end
    if LOCALIZED_CLASS_TO_FILE[s] then
        return LOCALIZED_CLASS_TO_FILE[s]
    end
    -- Reverse-lookup official WoW localized class tables when running in-game
    for _, tblName in ipairs({ "LOCALIZED_CLASS_NAMES_MALE", "LOCALIZED_CLASS_NAMES_FEMALE" }) do
        local tbl = _G[tblName]
        if type(tbl) == "table" then
            for token, localized in pairs(tbl) do
                if localized == s then
                    return token
                end
            end
        end
    end
    return nil
end

function Compat.GetClassColor(classFile)
    classFile = Compat.NormalizeClassFile(classFile)
    if classFile then
        local raidColors = _G.RAID_CLASS_COLORS
        if type(raidColors) == "table" and type(raidColors[classFile]) == "table" then
            local c = raidColors[classFile]
            local r = Compat.SafeNumber(c.r, 0.9)
            local g = Compat.SafeNumber(c.g, 0.9)
            local b = Compat.SafeNumber(c.b, 0.9)
            local hex = format("%02X%02X%02X", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
            return "|cFF" .. hex, r, g, b
        end
        local fb = FALLBACK_CLASS_COLORS[classFile]
        if fb then
            return "|cFF" .. fb.hex, fb.r, fb.g, fb.b
        end
    end
    return "|cFFE5E7EB", 0.90, 0.91, 0.92
end

function Compat.ColorizeName(name, classFile)
    local short = Compat.ShortName(name)
    if short == "" then
        short = Compat.SafeString(name, "未知")
    end
    local prefix = Compat.GetClassColor(classFile)
    return prefix .. short .. "|r"
end

-- ---------------------------------------------------------------------------
-- Modern / Classic WoW API Shims
-- ---------------------------------------------------------------------------

function Compat.GetUnitAuras(unit, filter)
    unit = Compat.SafeString(unit)
    if not unit then
        return {}
    end
    filter = filter or "HELPFUL"
    local isHarmful = (find(filter, "HARMFUL", 1, true) ~= nil)
    local list = {}

    if type(_G.C_UnitAuras) == "table" and type(_G.C_UnitAuras.GetAuraDataByIndex) == "function" then
        for i = 1, 60 do
            local ok, aura = pcall(_G.C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
            if not ok or type(aura) ~= "table" then
                break
            end
            local spellId = Compat.SafeNumber(aura.spellId)
            local name = Compat.SafeString(aura.name)
            if spellId or name then
                tinsert(list, {
                    name = name,
                    spellId = spellId,
                    icon = Compat.SafeNumber(aura.icon),
                    applications = Compat.SafeNumber(aura.applications, 0),
                    duration = Compat.SafeNumber(aura.duration, 0),
                    expirationTime = Compat.SafeNumber(aura.expirationTime, 0),
                    auraInstanceID = Compat.SafeNumber(aura.auraInstanceID),
                    isHarmful = isHarmful,
                })
            end
        end
        return list
    end

    if type(_G.UnitAura) == "function" then
        for i = 1, 60 do
            local ok, name, icon, count, _, duration, expirationTime, _, _, _, spellId =
                pcall(_G.UnitAura, unit, i, filter)
            if not ok or (name == nil and spellId == nil) then
                break
            end
            local safeName = Compat.SafeString(name)
            local safeSpellId = Compat.SafeNumber(spellId)
            if safeName or safeSpellId then
                tinsert(list, {
                    name = safeName,
                    spellId = safeSpellId,
                    icon = Compat.SafeNumber(icon),
                    applications = Compat.SafeNumber(count, 0),
                    duration = Compat.SafeNumber(duration, 0),
                    expirationTime = Compat.SafeNumber(expirationTime, 0),
                    isHarmful = isHarmful,
                })
            end
        end
    end

    return list
end

function Compat.GetAuraTooltipLines(unit, auraInstanceID, isHarmful)
    local lines = {}
    if not auraInstanceID then
        return lines
    end
    local tipApi = _G.C_TooltipInfo
    if type(tipApi) ~= "table" then
        return lines
    end
    local fn = isHarmful and tipApi.GetUnitDebuffByAuraInstanceID or tipApi.GetUnitBuffByAuraInstanceID
    if type(fn) ~= "function" then
        return lines
    end
    local ok, data = pcall(fn, unit, auraInstanceID)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
        return lines
    end
    for _, line in ipairs(data.lines) do
        if type(line) == "table" then
            local left = Compat.SafeString(line.leftText)
            if left and left ~= "" then
                tinsert(lines, left)
            end
        end
    end
    return lines
end

function Compat.GetContainerNumSlots(bag)
    if type(_G.C_Container) == "table" and type(_G.C_Container.GetContainerNumSlots) == "function" then
        local ok, n = pcall(_G.C_Container.GetContainerNumSlots, bag)
        return ok and Compat.SafeNumber(n, 0) or 0
    end
    if type(_G.GetContainerNumSlots) == "function" then
        local ok, n = pcall(_G.GetContainerNumSlots, bag)
        return ok and Compat.SafeNumber(n, 0) or 0
    end
    return 0
end

function Compat.GetContainerItemID(bag, slot)
    if type(_G.C_Container) == "table" and type(_G.C_Container.GetContainerItemID) == "function" then
        local ok, id = pcall(_G.C_Container.GetContainerItemID, bag, slot)
        return ok and Compat.SafeNumber(id) or nil
    end
    if type(_G.GetContainerItemID) == "function" then
        local ok, id = pcall(_G.GetContainerItemID, bag, slot)
        return ok and Compat.SafeNumber(id) or nil
    end
    return nil
end

function Compat.GetItemCount(itemID)
    if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemCount) == "function" then
        local ok, n = pcall(_G.C_Item.GetItemCount, itemID, false, false, false)
        if ok then
            return Compat.SafeNumber(n, 0) or 0
        end
    end
    if type(_G.GetItemCount) == "function" then
        local ok, n = pcall(_G.GetItemCount, itemID)
        if ok then
            return Compat.SafeNumber(n, 0) or 0
        end
    end
    return 0
end

function Compat.GetItemName(itemID)
    if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemInfo) == "function" then
        local ok, name = pcall(_G.C_Item.GetItemInfo, itemID)
        local safe = ok and Compat.SafeString(name)
        if safe then
            return safe
        end
    end
    if type(_G.GetItemInfo) == "function" then
        local ok, name = pcall(_G.GetItemInfo, itemID)
        local safe = ok and Compat.SafeString(name)
        if safe then
            return safe
        end
    end
    return nil
end

function Compat.GetItemSpell(itemID)
    if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemSpell) == "function" then
        local ok, spellName, spellID = pcall(_G.C_Item.GetItemSpell, itemID)
        if ok then
            return Compat.SafeString(spellName), Compat.SafeNumber(spellID)
        end
    end
    if type(_G.GetItemSpell) == "function" then
        local ok, spellName, spellID = pcall(_G.GetItemSpell, itemID)
        if ok then
            return Compat.SafeString(spellName), Compat.SafeNumber(spellID)
        end
    end
    return nil, nil
end

function Compat.GetItemCooldownRemaining(itemID)
    local startTime, duration
    if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemCooldown) == "function" then
        local ok, s, d = pcall(_G.C_Item.GetItemCooldown, itemID)
        if ok then
            startTime, duration = Compat.SafeNumber(s, 0), Compat.SafeNumber(d, 0)
        end
    elseif type(_G.C_Container) == "table" and type(_G.C_Container.GetItemCooldown) == "function" then
        local ok, s, d = pcall(_G.C_Container.GetItemCooldown, itemID)
        if ok then
            startTime, duration = Compat.SafeNumber(s, 0), Compat.SafeNumber(d, 0)
        end
    elseif type(_G.GetItemCooldown) == "function" then
        local ok, s, d = pcall(_G.GetItemCooldown, itemID)
        if ok then
            startTime, duration = Compat.SafeNumber(s, 0), Compat.SafeNumber(d, 0)
        end
    end

    if not startTime or not duration or startTime <= 0 or duration <= 1.5 then
        return 0
    end
    local remain = (startTime + duration) - Compat.NowMono()
    return remain > 0 and remain or 0
end

function Compat.GetSpellCooldownRemaining(spellID)
    local startTime, duration
    if type(_G.C_Spell) == "table" and type(_G.C_Spell.GetSpellCooldown) == "function" then
        local ok, cd = pcall(_G.C_Spell.GetSpellCooldown, spellID)
        if ok and type(cd) == "table" then
            startTime = Compat.SafeNumber(cd.startTime, 0)
            duration = Compat.SafeNumber(cd.duration, 0)
        end
    elseif type(_G.GetSpellCooldown) == "function" then
        local ok, s, d = pcall(_G.GetSpellCooldown, spellID)
        if ok then
            startTime, duration = Compat.SafeNumber(s, 0), Compat.SafeNumber(d, 0)
        end
    end
    if not startTime or not duration or startTime <= 0 or duration <= 1.5 then
        return 0
    end
    local remain = (startTime + duration) - Compat.NowMono()
    return remain > 0 and remain or 0
end

function Compat.IsMaxOrLockedLevel()
    if type(_G.IsXPUserDisabled) == "function" then
        local ok, disabled = pcall(_G.IsXPUserDisabled)
        if ok and Compat.SafeBoolean(disabled, false) then
            return true, "已锁定经验"
        end
    end
    if type(_G.IsPlayerAtEffectiveMaxLevel) == "function" then
        local ok, atMax = pcall(_G.IsPlayerAtEffectiveMaxLevel)
        if ok and Compat.SafeBoolean(atMax, false) then
            return true, "已满级"
        end
    end
    local level = 0
    if type(_G.UnitLevel) == "function" then
        local ok, lv = pcall(_G.UnitLevel, "player")
        level = ok and Compat.SafeNumber(lv, 0) or 0
    end
    if level > 0 then
        local cap = 0
        if type(_G.GameRulesUtil) == "table" and type(_G.GameRulesUtil.GetEffectiveMaxLevelForPlayer) == "function" then
            local ok, c = pcall(_G.GameRulesUtil.GetEffectiveMaxLevelForPlayer)
            cap = ok and Compat.SafeNumber(c, 0) or 0
        end
        if cap <= 0 and type(_G.GetMaxPlayerLevel) == "function" then
            local ok, c = pcall(_G.GetMaxPlayerLevel)
            cap = ok and Compat.SafeNumber(c, 0) or 0
        end
        if cap > 0 and level >= cap then
            return true, format("已满级 (%d)", level)
        end
    end
    return false, nil
end

function Compat.AreAurasSecretRestricted()
    if type(_G.C_Secrets) == "table" and type(_G.C_Secrets.ShouldAurasBeSecret) == "function" then
        local ok, res = pcall(_G.C_Secrets.ShouldAurasBeSecret)
        if ok and type(res) == "boolean" then
            return res
        end
        return true
    end
    return false
end

function Compat.GetSpellName(spellID)
    if type(_G.C_Spell) == "table" and type(_G.C_Spell.GetSpellInfo) == "function" then
        local ok, info = pcall(_G.C_Spell.GetSpellInfo, spellID)
        if ok and type(info) == "table" then
            return Compat.SafeString(info.name)
        end
    end
    if type(_G.GetSpellInfo) == "function" then
        local ok, name = pcall(_G.GetSpellInfo, spellID)
        if ok then
            return Compat.SafeString(name)
        end
    end
    return nil
end

function Compat.IsSpellKnown(spellID)
    if type(_G.IsPlayerSpell) == "function" then
        local ok, known = pcall(_G.IsPlayerSpell, spellID)
        if ok and Compat.SafeBoolean(known) then
            return true
        end
    end
    if type(_G.IsSpellKnown) == "function" then
        local ok, known = pcall(_G.IsSpellKnown, spellID)
        if ok and Compat.SafeBoolean(known) then
            return true
        end
    end
    return false
end

function Compat.HasToy(itemID)
    if type(_G.PlayerHasToy) == "function" then
        local ok, has = pcall(_G.PlayerHasToy, itemID)
        if ok and Compat.SafeBoolean(has) then
            return true
        end
    end
    return false
end

function Compat.InCombat()
    if type(_G.InCombatLockdown) == "function" then
        local ok, c = pcall(_G.InCombatLockdown)
        return ok and Compat.SafeBoolean(c, false) or false
    end
    return false
end

function Compat.IsInInstance()
    if type(_G.IsInInstance) == "function" then
        local ok, inInst = pcall(_G.IsInInstance)
        return ok and Compat.SafeBoolean(inInst, false) or false
    end
    return false
end

function Compat.IsInGuild()
    if type(_G.IsInGuild) == "function" then
        local ok, g = pcall(_G.IsInGuild)
        return ok and Compat.SafeBoolean(g, false) or false
    end
    return false
end

function Compat.IsInGroup()
    if type(_G.IsInGroup) == "function" then
        local ok, g = pcall(_G.IsInGroup)
        return ok and Compat.SafeBoolean(g, false) or false
    end
    return false
end

function Compat.IsInRaid()
    if type(_G.IsInRaid) == "function" then
        local ok, r = pcall(_G.IsInRaid)
        return ok and Compat.SafeBoolean(r, false) or false
    end
    return false
end

function Compat.GetGroupSize()
    if type(_G.GetNumGroupMembers) == "function" then
        local ok, n = pcall(_G.GetNumGroupMembers)
        local safe = ok and Compat.SafeNumber(n, 0) or 0
        return safe > 0 and safe or 1
    end
    return 1
end

function Compat.GetMaxGroupSize()
    return Compat.IsInRaid() and 40 or 5
end

function Compat.IsGroupLeader()
    if not Compat.IsInGroup() then
        return true
    end
    if type(_G.UnitIsGroupLeader) == "function" then
        local ok, lead = pcall(_G.UnitIsGroupLeader, "player")
        return ok and Compat.SafeBoolean(lead, false) or false
    end
    return false
end

function Compat.GetUnitFullName(unit)
    local ownRealm = (ns.State and ns.State.playerRealm) or Compat.GetOwnRealm()
    local ownClean = gsub(ownRealm or "", "[%s%-]+", "")

    local function FormatSeparate(name, realm)
        local safeName = Compat.SafeString(name)
        local safeRealm = Compat.SafeString(realm)
        if not safeName or safeName == "" then
            return nil
        end
        -- UnitName / UnitFullName already return name and realm separately:
        -- DO NOT run SplitNameRealm on safeName, or WoW Forever "名-姓" surnames get stripped!
        if safeRealm and safeRealm ~= "" then
            local realmClean = gsub(safeRealm, "[%s%-]+", "")
            if ownClean ~= "" and lower(realmClean) == lower(ownClean) then
                return safeName
            end
            return safeName .. "-" .. safeRealm
        end
        return safeName
    end

    if type(_G.UnitFullName) == "function" then
        local ok, name, realm = pcall(_G.UnitFullName, unit)
        if ok then
            local res = FormatSeparate(name, realm)
            if res then
                return res
            end
        end
    end
    if type(_G.UnitName) == "function" then
        local ok, name, realm = pcall(_G.UnitName, unit)
        if ok then
            local res = FormatSeparate(name, realm)
            if res then
                return res
            end
        end
    end
    return nil
end

function Compat.GetUnitClassFile(unit)
    if type(_G.UnitClass) == "function" then
        local ok, _, classFile = pcall(_G.UnitClass, unit)
        if ok then
            return Compat.SafeString(classFile)
        end
    end
    return nil
end

function Compat.InviteUnit(target)
    target = Compat.SafeString(target)
    if not target or target == "" then
        return false
    end
    if type(_G.C_PartyInfo) == "table" and type(_G.C_PartyInfo.InviteUnit) == "function" then
        local ok = pcall(_G.C_PartyInfo.InviteUnit, target)
        return ok
    end
    if type(_G.InviteUnit) == "function" then
        local ok = pcall(_G.InviteUnit, target)
        return ok
    end
    return false
end

function Compat.UninviteUnit(target)
    target = Compat.SafeString(target)
    if not target or target == "" then
        return false
    end
    if type(_G.UninviteUnit) == "function" then
        local ok = pcall(_G.UninviteUnit, target)
        return ok
    end
    return false
end

-- Strict compliance: SAY/YELL/CHANNEL only permitted under explicit hardware event!
function Compat.SendChat(text, chatType, target, isHardwareEvent)
    text = Compat.SafeString(text)
    chatType = Compat.SafeString(chatType)
    if not text or text == "" or not chatType then
        return false, "invalid_args"
    end

    if ns.State and ns.State.runtime and ns.State.runtime.chatCircuitBroken then
        return false, "circuit_broken"
    end

    local upperType = string.upper(chatType)
    if (upperType == "SAY" or upperType == "YELL" or upperType == "CHANNEL") and not isHardwareEvent then
        return false, "hardware_event_required"
    end
    if not isHardwareEvent and Compat.InCombat() then
        return false, "in_combat"
    end

    if type(_G.C_ChatInfo) == "table" and type(_G.C_ChatInfo.SendChatMessage) == "function" then
        local ok, err = pcall(_G.C_ChatInfo.SendChatMessage, text, upperType, nil, target)
        return ok, err
    end
    if type(_G.SendChatMessage) == "function" then
        local ok, err = pcall(_G.SendChatMessage, text, upperType, nil, target)
        return ok, err
    end
    return false, "no_api"
end

function Compat.RegisterAddonPrefix(prefix)
    if type(_G.C_ChatInfo) == "table" and type(_G.C_ChatInfo.RegisterAddonMessagePrefix) == "function" then
        local ok, res = pcall(_G.C_ChatInfo.RegisterAddonMessagePrefix, prefix)
        return ok and res
    end
    return false
end

function Compat.SendAddonMessage(prefix, msg, chatType, target)
    if type(_G.C_ChatInfo) == "table" and type(_G.C_ChatInfo.SendAddonMessage) == "function" then
        local ok, res = pcall(_G.C_ChatInfo.SendAddonMessage, prefix, msg, chatType, target)
        return ok and (res ~= false)
    end
    return false
end

function Compat.SendBNetAddonMessage(gameAccountID, prefix, msg)
    if type(_G.BNSendGameData) == "function" and gameAccountID then
        local ok = pcall(_G.BNSendGameData, gameAccountID, prefix, msg)
        return ok
    end
    return false
end

function Compat.GetPlayerPosition()
    local mapID = 0
    local x, y = 0, 0
    local zoneName = ""

    if type(_G.C_Map) == "table" and type(_G.C_Map.GetBestMapForUnit) == "function" then
        local ok, id = pcall(_G.C_Map.GetBestMapForUnit, "player")
        mapID = (ok and Compat.SafeNumber(id, 0)) or 0
        if mapID > 0 and type(_G.C_Map.GetPlayerMapPosition) == "function" then
            local okPos, pos = pcall(_G.C_Map.GetPlayerMapPosition, mapID, "player")
            if okPos and type(pos) == "table" and type(pos.GetXY) == "function" then
                local okXY, px, py = pcall(pos.GetXY, pos)
                if okXY then
                    x = Compat.SafeNumber(px, 0) or 0
                    y = Compat.SafeNumber(py, 0) or 0
                end
            end
        end
        if mapID > 0 and type(_G.C_Map.GetMapInfo) == "function" then
            local okInfo, info = pcall(_G.C_Map.GetMapInfo, mapID)
            if okInfo and type(info) == "table" then
                zoneName = Compat.SafeString(info.name, "") or ""
            end
        end
    end

    if type(_G.GetSubZoneText) == "function" then
        local ok, subZone = pcall(_G.GetSubZoneText)
        subZone = ok and Compat.SafeString(subZone, "") or ""
        local realZone = ""
        if type(_G.GetRealZoneText) == "function" then
            local okR, rz = pcall(_G.GetRealZoneText)
            realZone = okR and Compat.SafeString(rz, "") or ""
        end
        if realZone ~= "" and subZone ~= "" and realZone ~= subZone then
            zoneName = realZone .. "-" .. subZone
        elseif realZone ~= "" then
            zoneName = realZone
        elseif subZone ~= "" then
            zoneName = subZone
        end
    end

    if zoneName == "" then
        zoneName = "未知区域"
    end
    return mapID, x, y, zoneName
end

function Compat.SetWaypoint(mapID, x, y, title)
    mapID = Compat.SafeNumber(mapID, 0) or 0
    x = Compat.SafeNumber(x, 0) or 0
    y = Compat.SafeNumber(y, 0) or 0
    if mapID <= 0 or x < 0 or x > 1 or y < 0 or y > 1 then
        return false, "invalid_coords"
    end

    local setOk = false
    if type(_G.C_Map) == "table" and type(_G.C_Map.SetUserWaypoint) == "function"
        and type(_G.UiMapPoint) == "table" and type(_G.UiMapPoint.CreateFromCoordinates) == "function" then
        local canSet = true
        if type(_G.C_Map.CanSetUserWaypointOnMap) == "function" then
            local okCan, res = pcall(_G.C_Map.CanSetUserWaypointOnMap, mapID)
            canSet = okCan and (res ~= false)
        end
        if canSet then
            local okPt, pt = pcall(_G.UiMapPoint.CreateFromCoordinates, mapID, x, y)
            if okPt and pt then
                local okSet = pcall(_G.C_Map.SetUserWaypoint, pt)
                if okSet then
                    setOk = true
                    if type(_G.C_SuperTrack) == "table" and type(_G.C_SuperTrack.SetSuperTrackedUserWaypoint) == "function" then
                        pcall(_G.C_SuperTrack.SetSuperTrackedUserWaypoint, true)
                    end
                end
            end
        end
    end

    -- Optional TomTom compatibility
    if type(_G.TomTom) == "table" and type(_G.TomTom.AddWaypoint) == "function" then
        local okTT = pcall(_G.TomTom.AddWaypoint, _G.TomTom, mapID, x, y, {
            title = title or "CampBuddy 营地",
            persistent = false,
            minimap = true,
            world = true,
        })
        if okTT then
            setOk = true
        end
    end

    return setOk
end

function Compat.After(delaySec, fn)
    if type(fn) ~= "function" then
        return
    end
    if type(_G.C_Timer) == "table" and type(_G.C_Timer.After) == "function" then
        pcall(_G.C_Timer.After, delaySec, fn)
    else
        fn()
    end
end

function Compat.PlaySoundSafe(soundID)
    if ns.State and ns.State.db and ns.State.db.settings and not ns.State.db.settings.soundAlert then
        return
    end
    if type(_G.PlaySound) == "function" and soundID then
        pcall(_G.PlaySound, soundID)
    end
end

function Compat.Print(msg)
    msg = Compat.SafeString(msg, tostring(msg))
    local line = "|cFFD4A853[露营管家]|r " .. msg
    if _G.DEFAULT_CHAT_FRAME and type(_G.DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        pcall(_G.DEFAULT_CHAT_FRAME.AddMessage, _G.DEFAULT_CHAT_FRAME, line)
    elseif type(_G.print) == "function" then
        _G.print(line)
    end
end

local STATIC_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    tile = false,
    edgeSize = 1,
    insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

-- Avoid double-firing SecureActionButtonTemplate on WoW 12.x/16001 (respect ActionButtonUseKeyDown CVar)
function Compat.ConfigureSecureClicks(btn)
    if not btn or type(btn.RegisterForClicks) ~= "function" then
        return
    end
    local useDown = false
    if type(_G.GetCVarBool) == "function" then
        local ok, v = pcall(_G.GetCVarBool, "ActionButtonUseKeyDown")
        useDown = ok and Compat.SafeBoolean(v, false) or false
    end
    if useDown then
        pcall(btn.RegisterForClicks, btn, "AnyDown")
    else
        pcall(btn.RegisterForClicks, btn, "AnyUp")
    end
end

function Compat.ApplyBackdrop(frame, bgColor, borderColor)
    if not frame then
        return
    end
    bgColor = bgColor or { 0.08, 0.08, 0.10, 0.94 }
    borderColor = borderColor or { 0.83, 0.66, 0.33, 0.9 }
    if type(frame.SetBackdrop) == "function" then
        if not frame._cbBackdropInit then
            pcall(frame.SetBackdrop, frame, STATIC_BACKDROP)
            frame._cbBackdropInit = true
        end
        if type(frame.SetBackdropColor) == "function" then
            pcall(frame.SetBackdropColor, frame, bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
        end
        if type(frame.SetBackdropBorderColor) == "function" then
            pcall(frame.SetBackdropBorderColor, frame, borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1)
        end
    elseif type(frame.CreateTexture) == "function" then
        if not frame._cbBgTex then
            local tex = frame:CreateTexture(nil, "BACKGROUND")
            tex:SetAllPoints(frame)
            frame._cbBgTex = tex
        end
        if type(frame._cbBgTex.SetColorTexture) == "function" then
            frame._cbBgTex:SetColorTexture(bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
        end
    end
end
