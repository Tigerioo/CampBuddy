local _, ns = ...
local Compat = ns.Compat
local State = ns.State

local BuffAdvisor = {}
ns.BuffAdvisor = BuffAdvisor

local floor = math.floor
local max = math.max
local find = string.find
local format = string.format
local pairs = pairs
local ipairs = ipairs
local tinsert = table.insert
local tconcat = table.concat
local pcall = pcall

-- Complete 14-item WoW Forever 1.60.1 Camp Buff Catalog (bits 0..13 for 14-bit buffMask)
BuffAdvisor.CATALOG = {
    -- Group 1: EXP Core (4 items, bits 0..3)
    {
        bit = 0,
        key = "senior_tent",
        group = "EXP",
        name = "资深探险帐篷",
        short = "资深帐篷",
        tiers = "账号玩具 (288185 / 法术 1325145)",
        effect = "瞬补至 20% 级休息经验（1h CD）",
        shortEffect = "20% 休息经验",
        rule = "不占营火槽；互斥：制皮营地帐篷",
        auraSpellIds = { 1229451, 1227491 },
        auraNames = { "强化休息" },
        isHarmful = true,
        isTent = true,
    },
    {
        bit = 1,
        key = "sleeping_bag",
        group = "EXP",
        name = "舒适睡袋",
        short = "睡袋",
        tiers = "14 级隐藏任务 (211527 / Buff 429959)",
        effect = "每躺 1m 叠 1%，最高 +3% 经验（2h，死亡不消）",
        shortEffect = "+3% 经验 (2h)",
        rule = "与全部 Buff 叠加；1h CD，落地留 20m",
        auraSpellIds = { 429959 },
        auraNames = { "舒适睡袋", "非常舒适" },
        tooltipHints = { "经验值提高" },
    },
    {
        bit = 2,
        key = "food",
        group = "EXP",
        name = "烹饪·食物",
        short = "食物",
        profName = "烹饪",
        profBit = 10,
        tiers = "烹饪 1+ 任意「进食充分」食物 / 曲奇的盛宴(140)",
        effect = "除食物属性外附带 +5% 杀怪经验",
        shortEffect = "+5% 杀怪经验",
        rule = "与全部 Buff 叠加；「美食家」最高翻倍时长",
        auraSpellIds = {},
        auraNames = { "进食充分", "吃饱喝足", "Well Fed" },
    },
    {
        bit = 3,
        key = "leather_tent",
        group = "EXP",
        name = "制皮·营地帐篷",
        short = "制皮帐篷",
        profName = "制皮",
        profBit = 9,
        tiers = "营地帐篷(20) / 制革架(140) / 缝纫机(300)",
        effect = "火边坐 30s 补至 5% 级休息经验（1h CD）",
        shortEffect = "5% 休息经验",
        rule = "互斥：资深探险帐篷",
        auraSpellIds = { 1229451, 1227491 },
        auraNames = { "强化休息" },
        isHarmful = true,
        isTent = true,
    },

    -- Group 2: 9 Profession Combat Stat Buffs (bits 4..12)
    {
        bit = 4,
        key = "fishing",
        group = "PROF",
        name = "钓鱼·鱼缸",
        short = "钓鱼",
        profName = "钓鱼",
        profBit = 0,
        tiers = "鱼缸(20) / 钓具架(140) / 钓鱼小屋(300)",
        effect = "全属性 +8%（2/3阶赠渔获+鱼饵）",
        shortEffect = "全属性+8%",
        rule = "互斥：王者祝福",
        conflictLabel = "王者祝福",
        auraSpellIds = {},
        auraNames = { "鱼缸", "钓鱼", "渔获", "营地：钓鱼", "钓鱼营地" },
        tooltipHints = { "全属性提高8%", "所有属性提高8%", "全属性+8%" },
        conflictSpellIds = { 20217, 25898 },
        conflictNames = { "王者祝福", "强效王者祝福", "Blessing of Kings", "Greater Blessing of Kings" },
    },
    {
        bit = 5,
        key = "firstaid",
        group = "PROF",
        name = "急救·急救包",
        short = "急救",
        profName = "急救",
        profBit = 1,
        tiers = "急救包(20) / 毒素研究(140) / 瘟疫医生实验室(300)",
        effect = "耐力 +56",
        shortEffect = "耐力+56",
        rule = "互斥：真言术：韧",
        conflictLabel = "真言术：韧",
        auraSpellIds = {},
        auraNames = { "急救包", "急救", "包扎", "营地：急救", "急救营地" },
        tooltipHints = { "耐力提高", "耐力+" },
        conflictSpellIds = { 1243, 1244, 1245, 2791, 10937, 10938, 21562, 21564 },
        conflictNames = { "真言术：韧", "真言术:韧", "坚韧祷言", "Power Word: Fortitude", "Prayer of Fortitude" },
    },
    {
        bit = 6,
        key = "enchanting",
        group = "PROF",
        name = "附魔·鲁特琴",
        short = "附魔",
        profName = "附魔",
        profBit = 2,
        tiers = "附魔鲁特琴(20) / 奥术拆解机(140) / 奥术熔炉(300)",
        effect = "护甲 +308 / 全属性 +13 / 全抗性 +22",
        shortEffect = "护甲/全抗",
        rule = "互斥：野性印记",
        conflictLabel = "野性印记",
        auraSpellIds = {},
        auraNames = { "附魔鲁特琴", "鲁特琴", "附魔旋律", "营地：附魔", "附魔营地" },
        tooltipHints = { "护甲提高", "所有抗性提高", "全抗性" },
        conflictSpellIds = { 1126, 5232, 6756, 5234, 8907, 9884, 9885, 21849, 21850 },
        conflictNames = { "野性印记", "野性赐福", "Mark of the Wild", "Gift of the Wild" },
    },
    {
        bit = 7,
        key = "mining",
        group = "PROF",
        name = "采矿·磁石",
        short = "采矿",
        profName = "采矿",
        profBit = 3,
        tiers = "磁石(20) / 岩石花园(140) / 熔火铸炉(300)",
        effect = "近战攻击强度 +90（2阶定时刷矿）",
        shortEffect = "近战攻强+90",
        rule = "互斥：力量祝福",
        conflictLabel = "力量祝福",
        auraSpellIds = {},
        auraNames = { "磁石", "采矿", "磁力", "营地：采矿", "采矿营地" },
        tooltipHints = { "近战攻击强度提高", "攻击强度提高", "攻强+" },
        conflictSpellIds = { 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916 },
        conflictNames = { "力量祝福", "强效力量祝福", "Blessing of Might", "Greater Blessing of Might" },
    },
    {
        bit = 8,
        key = "blacksmithing",
        group = "PROF",
        name = "锻造·磨刀轮",
        short = "锻造",
        profName = "锻造",
        profBit = 4,
        tiers = "磨刀轮(20) / 铁砧(140) / 大师熔炉(300)",
        effect = "力量 +34",
        shortEffect = "力量+34",
        rule = "互斥：大地之力图腾",
        conflictLabel = "大地之力图腾",
        auraSpellIds = {},
        auraNames = { "磨刀轮", "锻造", "利刃磨砺", "营地：锻造", "锻造营地" },
        tooltipHints = { "力量提高", "力量+" },
        conflictSpellIds = { 8075, 8160, 8161, 10442, 25361 },
        conflictNames = { "大地之力", "大地之力图腾", "Strength of Earth" },
    },
    {
        bit = 9,
        key = "skinning",
        group = "PROF",
        name = "剥皮·营地座椅",
        short = "剥皮",
        profName = "剥皮",
        profBit = 5,
        tiers = "营地座椅(20) / 野外指南(140) / 捕猎者工作台(300)",
        effect = "物理与法术暴击 +2%（2阶得追踪野兽）",
        shortEffect = "双暴+2%",
        rule = "互斥：枭兽光环",
        conflictLabel = "枭兽光环",
        auraSpellIds = {},
        auraNames = { "营地座椅", "剥皮", "狩猎直觉", "营地：剥皮", "剥皮营地" },
        tooltipHints = { "爆击几率提高", "暴击几率提高", "暴击+2%" },
        conflictSpellIds = { 24907 },
        conflictNames = { "枭兽光环", "Moonkin Aura" },
    },
    {
        bit = 10,
        key = "herbalism",
        group = "PROF",
        name = "采药·熏香蜡烛",
        short = "采药",
        profName = "采药",
        profBit = 6,
        tiers = "熏香蜡烛(20) / 温室(140) / 种子杂交器(300)",
        effect = "智力 +25（2阶种草药）",
        shortEffect = "智力+25",
        rule = "互斥：奥术智慧",
        conflictLabel = "奥术智慧",
        auraSpellIds = {},
        auraNames = { "熏香蜡烛", "熏香", "采药", "草药清香", "营地：采药", "采药营地" },
        tooltipHints = { "智力提高", "智力+" },
        conflictSpellIds = { 1459, 1460, 1461, 10156, 10157, 23028 },
        conflictNames = { "奥术智慧", "奥术光辉", "Arcane Intellect", "Arcane Brilliance" },
    },
    {
        bit = 11,
        key = "alchemy",
        group = "PROF",
        name = "炼金·法力之井",
        short = "炼金",
        profName = "炼金",
        profBit = 7,
        tiers = "法力之井(20) / 发酵桶(140) / 炼金实验室(300)",
        effect = "每 5 秒回蓝 +29",
        shortEffect = "5秒回蓝+29",
        rule = "互斥：智慧祝福",
        conflictLabel = "智慧祝福",
        auraSpellIds = {},
        auraNames = { "法力之井", "炼金", "法力涌泉", "营地：炼金", "炼金营地" },
        tooltipHints = { "每5秒恢复", "法力值回复", "回蓝+" },
        conflictSpellIds = { 19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918 },
        conflictNames = { "智慧祝福", "强效智慧祝福", "Blessing of Wisdom", "Greater Blessing of Wisdom" },
    },
    {
        bit = 12,
        key = "tailoring",
        group = "PROF",
        name = "裁缝·阵营旗帜",
        short = "裁缝",
        profName = "裁缝",
        profBit = 8,
        tiers = "阵营旗帜(20) / 纺车(140) / 织布机(300)",
        effect = "精神 +32（仅本阵营）",
        shortEffect = "精神+32",
        rule = "互斥：神圣之灵",
        conflictLabel = "神圣之灵",
        auraSpellIds = {},
        auraNames = { "阵营旗帜", "裁缝", "旗帜鼓舞", "营地：裁缝", "裁缝营地" },
        tooltipHints = { "精神提高", "精神+" },
        conflictSpellIds = { 14752, 14818, 14819, 27841, 27681 },
        conflictNames = { "神圣之灵", "精神祷言", "Divine Spirit", "Prayer of Spirit" },
    },

    -- Group 3: Functional Facility (1 item, bit 13)
    {
        bit = 13,
        key = "engineering",
        group = "UTIL",
        name = "工程·修理机器人",
        short = "工程",
        profName = "工程学",
        profBit = 11,
        tiers = "材料机器人(20) / 修理机器人(140) / 无政府主义者工作台(300)",
        effect = "营地卖材料 / 修理装备 / 工程工作台",
        shortEffect = "修理/卖材料",
        rule = "功能设施，无属性 Buff",
        auraSpellIds = {},
        auraNames = { "修理机器人", "材料机器人" },
        isUtility = true,
    },
}

-- Profession bit mapping for profMask (12 professions: 9 combat buff + leatherworking + cooking + engineering)
BuffAdvisor.PROFESSIONS = {
    { bit = 0,  short = "钓鱼", aliases = { "钓鱼", "Fishing" } },
    { bit = 1,  short = "急救", aliases = { "急救", "First Aid" } },
    { bit = 2,  short = "附魔", aliases = { "附魔", "Enchanting" } },
    { bit = 3,  short = "采矿", aliases = { "采矿", "Mining" } },
    { bit = 4,  short = "锻造", aliases = { "锻造", "Blacksmithing" } },
    { bit = 5,  short = "剥皮", aliases = { "剥皮", "Skinning" } },
    { bit = 6,  short = "采药", aliases = { "采药", "草药学", "Herbalism" } },
    { bit = 7,  short = "炼金", aliases = { "炼金", "炼金术", "Alchemy" } },
    { bit = 8,  short = "裁缝", aliases = { "裁缝", "Tailoring" } },
    { bit = 9,  short = "制皮", aliases = { "制皮", "Leatherworking" } },
    { bit = 10, short = "烹饪", aliases = { "烹饪", "Cooking" } },
    { bit = 11, short = "工程", aliases = { "工程", "工程学", "Engineering" } },
}

local function MatchIdList(spellId, list)
    if not spellId or not list then
        return false
    end
    for _, id in ipairs(list) do
        if spellId == id then
            return true
        end
    end
    return false
end

local function MatchNameList(name, list)
    if not name or name == "" or not list then
        return false
    end
    for _, pat in ipairs(list) do
        if name == pat or find(name, pat, 1, true) then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Profession Scanning
-- ---------------------------------------------------------------------------

function BuffAdvisor:ScanPlayerProfessions()
    local knownNames = {}

    -- Retail/Modern API: GetProfessions() + GetProfessionInfo()
    -- IMPORTANT: Use numeric loop 1..6 because arch/p2 are often nil (ipairs stops at first nil!)
    if type(_G.GetProfessions) == "function" and type(_G.GetProfessionInfo) == "function" then
        local ok, p1, p2, arch, fish, cook, fa = pcall(_G.GetProfessions)
        if ok then
            local indices = { p1, p2, arch, fish, cook, fa }
            for i = 1, 6 do
                local idx = indices[i]
                if idx then
                    local okInfo, profName = pcall(_G.GetProfessionInfo, idx)
                    profName = okInfo and Compat.SafeString(profName)
                    if profName and profName ~= "" then
                        tinsert(knownNames, profName)
                    end
                end
            end
        end
    end

    -- Classic/Forever SkillLine fallback: GetNumSkillLines() + GetSkillLineInfo()
    if #knownNames == 0 and type(_G.GetNumSkillLines) == "function" and type(_G.GetSkillLineInfo) == "function" then
        local okNum, numLines = pcall(_G.GetNumSkillLines)
        numLines = okNum and Compat.SafeNumber(numLines, 0) or 0
        for i = 1, numLines do
            local okLine, skillName, isHeader = pcall(_G.GetSkillLineInfo, i)
            if okLine and not Compat.SafeBoolean(isHeader, false) then
                local safeName = Compat.SafeString(skillName)
                if safeName and safeName ~= "" then
                    tinsert(knownNames, safeName)
                end
            end
        end
    end

    local mask = 0
    for _, prof in ipairs(self.PROFESSIONS) do
        for _, kn in ipairs(knownNames) do
            if MatchNameList(kn, prof.aliases) then
                mask = Compat.BitSet(mask, prof.bit)
                break
            end
        end
    end

    State.runtime.profMask = mask
    return mask
end

function BuffAdvisor:DecodeProfMask(mask)
    local out = {}
    mask = Compat.SafeNumber(mask, 0) or 0
    for _, prof in ipairs(self.PROFESSIONS) do
        if Compat.BitHas(mask, prof.bit) then
            tinsert(out, prof.short)
        end
    end
    return out
end

function BuffAdvisor:DecodeBuffMask(mask)
    local out = {}
    mask = Compat.SafeNumber(mask, 0) or 0
    for _, entry in ipairs(self.CATALOG) do
        if Compat.BitHas(mask, entry.bit) then
            tinsert(out, entry.short)
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- 14-Item Real-Time Buff Scanning & Tri-State Evaluation
-- ---------------------------------------------------------------------------

function BuffAdvisor:ScanPlayerBuffs()
    local nowMono = Compat.NowMono()
    local helpful = Compat.GetUnitAuras("player", "HELPFUL")
    local harmful = Compat.GetUnitAuras("player", "HARMFUL")

    -- Collect tooltip text of 露营增益 (1229741) if present, since Forever aggregates camp effects into it
    local campGainTooltipText = ""
    local campGainRemainSec = 0
    for _, aura in ipairs(helpful) do
        if aura.spellId == 1229741 or aura.name == "露营增益" then
            if aura.expirationTime and aura.expirationTime > 0 then
                campGainRemainSec = max(campGainRemainSec, floor(aura.expirationTime - nowMono))
            end
            local lines = Compat.GetAuraTooltipLines("player", aura.auraInstanceID, false)
            if #lines > 0 then
                campGainTooltipText = campGainTooltipText .. "\n" .. tconcat(lines, "\n")
            end
        end
    end

    local profMask = State.runtime.profMask or 0
    local results = {}
    local byKey = {}
    local buffMask = 0
    local profCovered = 0
    local profTotal = 0
    local missingProfEntries = {}

    for _, entry in ipairs(self.CATALOG) do
        local status = "MISSING"
        local remainSec = 0
        local matchedLabel = nil

        if entry.isUtility then
            -- Functional facility (Engineering repair bot)
            local knowsEng = entry.profBit and Compat.BitHas(profMask, entry.profBit)
            status = knowsEng and "FACILITY_OWNED" or "FACILITY"
            for _, aura in ipairs(helpful) do
                if MatchNameList(aura.name, entry.auraNames) then
                    status = "ACTIVE"
                    buffMask = Compat.BitSet(buffMask, entry.bit)
                    break
                end
            end
        else
            -- 1. Check direct camp aura (harmful for 强化休息, helpful for others)
            local pool = entry.isHarmful and harmful or helpful
            for _, aura in ipairs(pool) do
                if MatchIdList(aura.spellId, entry.auraSpellIds) or MatchNameList(aura.name, entry.auraNames) then
                    status = "ACTIVE"
                    matchedLabel = aura.name or entry.short
                    if aura.expirationTime and aura.expirationTime > 0 then
                        remainSec = max(0, floor(aura.expirationTime - nowMono))
                    end
                    break
                end
            end

            -- 2. Check bundled tooltip inside 露营增益 (1229741)
            if status == "MISSING" and campGainTooltipText ~= "" and entry.tooltipHints then
                if MatchNameList(campGainTooltipText, entry.tooltipHints) then
                    status = "ACTIVE"
                    matchedLabel = "露营增益"
                    remainSec = campGainRemainSec
                end
            end

            -- 3. Check mutually exclusive class buff substitution (e.g. 王者祝福 replaces 钓鱼鱼缸)
            if status == "MISSING" and (entry.conflictSpellIds or entry.conflictNames) then
                for _, aura in ipairs(helpful) do
                    if MatchIdList(aura.spellId, entry.conflictSpellIds) or MatchNameList(aura.name, entry.conflictNames) then
                        status = "CLASS_ALT"
                        matchedLabel = aura.name or entry.conflictLabel
                        if aura.expirationTime and aura.expirationTime > 0 then
                            remainSec = max(0, floor(aura.expirationTime - nowMono))
                        end
                        break
                    end
                end
            end

            -- Status finalized; buffMask computed after mutual-exclusion pass below
        end

        if entry.group == "PROF" then
            profTotal = profTotal + 1
            if status == "ACTIVE" or status == "CLASS_ALT" then
                profCovered = profCovered + 1
            else
                tinsert(missingProfEntries, entry)
            end
        end

        local item = {
            entry = entry,
            bit = entry.bit,
            key = entry.key,
            group = entry.group,
            status = status,           -- "ACTIVE" | "CLASS_ALT" | "MISSING" | "FACILITY" | "FACILITY_OWNED"
            remainSec = remainSec,
            matchedLabel = matchedLabel,
        }
        tinsert(results, item)
        byKey[entry.key] = item
    end

    -- Mutual exclusion annotation between senior_tent and leather_tent:
    -- If player has 强化休息 and last cast was senior tent (or default), mark senior_tent ACTIVE and leather_tent CLASS_ALT (mutually exclusive)
    if byKey.senior_tent and byKey.leather_tent and byKey.senior_tent.status == "ACTIVE" and byKey.leather_tent.status == "ACTIVE" then
        local sessionType = State.session and State.session.tentType
        if sessionType == "LEATHER" then
            byKey.senior_tent.status = "CLASS_ALT"
            byKey.senior_tent.matchedLabel = "制皮帐篷互斥"
        else
            byKey.leather_tent.status = "CLASS_ALT"
            byKey.leather_tent.matchedLabel = "资深帐篷互斥"
        end
    end

    -- Compute 14-bit buffMask from finalized ACTIVE statuses
    for _, item in ipairs(results) do
        if item.status == "ACTIVE" then
            buffMask = Compat.BitSet(buffMask, item.bit)
        end
    end

    local snapshot = {
        items = results,
        byKey = byKey,
        buffMask = buffMask,
        profCovered = profCovered,
        profTotal = profTotal,
        missingProfEntries = missingProfEntries,
    }
    State.runtime.buffSnapshot = snapshot
    State:Fire("BUFFS_CHANGED")
    return snapshot
end

function BuffAdvisor:GetBuffMask()
    local snap = State.runtime.buffSnapshot or self:ScanPlayerBuffs()
    return snap and snap.buffMask or 0
end

-- ---------------------------------------------------------------------------
-- Gap Callout Text & One-Click Announce (Hardware-Click Triggered)
-- ---------------------------------------------------------------------------

function BuffAdvisor:BuildMissingCalloutText()
    local snap = State.runtime.buffSnapshot or self:ScanPlayerBuffs()
    if #snap.missingProfEntries == 0 then
        return format("[露营管家] 营地 9 大专业属性 Buff 已全齐（%d/%d），可以直接开打！",
            snap.profCovered, snap.profTotal)
    end

    local parts = {}
    for _, e in ipairs(snap.missingProfEntries) do
        tinsert(parts, format("%s(%s)", e.short, e.shortEffect))
    end
    return format("[露营管家] 当前营地专业 Buff %d/%d，还缺：%s，欢迎对应专业小伙伴带物件来拼满！",
        snap.profCovered, snap.profTotal, tconcat(parts, "、"))
end

function BuffAdvisor:AnnounceMissingBuffs(channel)
    channel = string.upper(Compat.SafeString(channel, "PARTY") or "PARTY")
    if channel == "PARTY" and not Compat.IsInGroup() then
        Compat.Print("当前不在小队中，无法发送到小队频道。")
        return false
    end
    if channel == "GUILD" and not Compat.IsInGuild() then
        Compat.Print("当前未加入公会，无法发送到公会频道。")
        return false
    end

    local text = self:BuildMissingCalloutText()
    local ok = Compat.SendChat(text, channel, nil, true)
    if ok then
        Compat.Print("已发送营地 Buff 缺口呼唤到" .. (channel == "GUILD" and "公会频道。" or "小队频道。"))
    end
    return ok
end
