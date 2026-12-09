# 《魔兽世界：无限》（Interface `16001`）实战开发避坑手册

> 本文档整理自无限服 `1.60.1` 真机实测经验，供新会话开发 `CampBuddy` 时直接复用，避免重踩同类暗坑。

---

## 1. 实测物品 / 法术 / 光环 ID 速查表

### 帐篷与睡袋
| 名称 | 类型 | ID | 说明 |
| :--- | :--- | :--- | :--- |
| 资深冒险者的探险帐篷 | 玩具 ItemID | `288185` | 账号玩具，单角色独立 1h CD，瞬补 20% 休息经验，不占营火槽 |
| 资深冒险者的探险帐篷 | 施法 SpellID | `1325145` | `UNIT_SPELLCAST_SUCCEEDED` 触发 ID |
| 制皮·营地帐篷 / 制革架 / 缝纫机 | ItemID | `279978` / `279941` / `279945` | 1/2/3 阶制皮帐篷（5% 休息经验，1h CD） |
| 舒适睡袋 | ItemID / BuffID | `211527` / `429959` | 14 级隐藏任务，每躺 1m 叠 1% 最多 +3%（2h，死亡不消），1h CD |
| 资深帐篷图标 FileID | Texture | `4624631` | 可直接用于小地图按钮与 `.toc` `IconTexture` |

### 营火工具包与技能
| 名称 | 类型 | ID | 说明 |
| :--- | :--- | :--- | :--- |
| 专家营火工具包 | ItemID | `279974` | 烹饪 220，10 槽营火 |
| 熟练营火工具包 | ItemID | `279961` | 烹饪 140，5 槽营火 |
| 初级营火工具包 | ItemID | `279981` | 烹饪 1，3 槽营火 |
| 铁烤炉 | ItemID | `279982` | 烹饪 300 烤炉 |
| 基础营火 / 烹饪用火 | SpellID | `818` | 经典烹饪技能 |

### 关键光环精准区分（极易混错！）
| 光环名称 | 实测 SpellID | 性质与时长 | 正确用途 |
| :--- | :--- | :--- | :--- |
| **营火在附近** | `1283391` | `HELPFUL`，0m 常驻 | **唯一可靠的营火存活依据**（火燃即在，火灭即消） |
| **舒适的火焰** | `7353` | `HELPFUL` | 经典营火兼容兜底 |
| **温馨营火** | `1229739` | `HELPFUL`，1m 残留 | 玩家坐下烤火中的状态；**火灭后还会残留最多 1 分钟，绝不能用来判断营火是否燃烧！** |
| **强化休息** | `1229451` / `1227491` | `HARMFUL`，60m | 帐篷休息经验已拿完的 1 小时冷却减益（用于判定完结腾位） |
| **露营增益** | `1229741` | `HELPFUL`，60m | 营火旁坐满 1 分钟获得的汇总露营 Buff（用于判定完结腾位） |

---

## 2. 无限服 `16001`（12.x 现代引擎）硬性约束与避坑

1. **沙盒中没有全局 `os` 表**
   - `os.time()` / `os.date()` 会直接报 `attempt to index global 'os' (a nil value)`。
   - 必须使用 `GetServerTime()` / `time()` 和全局 `date()`（并在 `Compat.lua` 提供纯数学公历换算回退，单元测试剥离 `_G.os = nil` 验证）。

2. **Secret Value（`issecretvalue`）防护**
   - 12.x / 16001 引擎中聊天文本、发送者、光环字段、标记索引都可能返回 Secret Value，直接做字符串拼接或比较会抛出 Lua 异常。
   - 所有外部返回值必须过 `SafeString` / `SafeNumber`（先检测 `issecretvalue(val)` 再判类型）并用 `pcall` 包装。

3. **受保护 API 与 `ADDON_ACTION_FORBIDDEN`（切勿后台调用！）**
   - 禁止后台调用 `SetRaidTarget()` → 必须使用 `SecureActionButtonTemplate` 执行 `/tm [@player] !2`（`!2` 保证幂等不会反选熄灭，`0` 为清除）。
   - 禁止在定时器/非硬件事件中向野外 `SAY` / `YELL` / `CHANNEL` 调 `SendChatMessage` → 公共喊话必须由真实按钮点击或快捷键触发。
   - `PARTY` / `GUILD` / `WHISPER` 在常规事件中可用，但仍必须 `pcall` 包裹并同时监听 `ADDON_ACTION_BLOCKED` 和 `ADDON_ACTION_FORBIDDEN` 做熔断降级。
   - 放营火必须通过 `SecureActionButtonTemplate` 的 `type1="macro"` + `macrotext1="/use item:..."` 执行，并只在 `not InCombatLockdown()` 时更新属性。
   - **严禁重写暴雪全局表引用**（如 `_G.SlashCmdList = _G.SlashCmdList or {}` 或向 `_G.UISpecialFrames` 插入含安全按钮的窗体）：即使表已存在，对全局引用本身执行赋值也会把 `SlashCmdList` 标记为插件 Taint，导致 Polestar 或原生宏执行 `/tm` → `SetRaidTarget()` 时被误判为本插件触发 `ADDON_ACTION_FORBIDDEN`！正确写法是只判断 `if type(_G.SlashCmdList) == "table" then _G.SlashCmdList["KEY"] = fn end`。

4. **无限服双名制（名 + 空格 + 姓）**
   - 无限服角色名格式为 `名 姓`（由 `Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR` 分隔，默认空格），跨服时表现为 `名 姓-服务器名`。
   - **严禁**简单用 `gsub("%-+", " ")` 破坏跨服名！应先通过 `Ambiguate(raw, "none")` 并只剥离本服后缀；`InviteUnit` 保留 `-他服`，内部去重 `PlayerKey` 统一剥离服务器后缀后转小写。

5. **`Bindings.xml` 现代按键界面格式**
   - 16001 中必须使用 `category="CampBuddy"`（旧版 `header="..."` 在现代按键设置里可能不显示）。
   - 绑定安全按钮必须自闭合：`<Binding name="CLICK CampBuddyCampfireButton:LeftButton" category="CampBuddy"/>`（不要写子节点 body）。
   - 动态改绑时配合 `C_KeyBindings.GetBindingContextForAction(cmd)` 与 `SaveBindings(GetCurrentBindingSet())` 立即持久生效。

6. **`PLAYER_LOGOUT` 卸载陷阱**
   - `PLAYER_LOGOUT` 触发时客户端已卸载角色数据，`GetMoney()`、`GetNormalizedRealmName()` 等可能返回 `0` 或 `""`。
   - **切勿**在 `PLAYER_LOGOUT` 里回写角色快照，应在 `PLAYER_LOGOUT` 设只读锁，在线期间通过实时事件 + `PLAYER_ENTERING_WORLD` 1.5s 延迟补同步完成写入。

7. **中文客户端字体缺字（方块 `□` 问题）**
   - 魔兽国服字体 `ARKai_T.ttf` 缺少 `✓`（`U+2713`）等 Unicode 符号，游戏内会渲染为方块 `□`。
   - UI 文本与按钮严格使用中文汉字、数字或基础 ASCII（如 `[已获]`、`营火开`、`睡袋好`、`×`），且宽度 ≤ 26px 的小按钮（如 `×`、`保`、`▲`、`▼`）左右内边距设为 `1px`，防止被截断成 `..`。
   - FontString 锚点不要混用 `TOPLEFT` + `RIGHT`（应成对使用 `TOPLEFT`+`TOPRIGHT` 或 `BOTTOMLEFT`+`BOTTOMRIGHT` 或 `LEFT`+`RIGHT`），避免文字高度拉伸偏移。

8. **无限服本地客户端与插件验证环境**
   - 无限服插件目录：`<World of Warcraft>/_forever_/Interface/AddOns/`
   - 开发联调可直接建立软链接：`ln -s <path-to-camp-buddy>/CampBuddy "<World of Warcraft>/_forever_/Interface/AddOns/CampBuddy"`
   - 使用 `luajit` 进行 `luajit -bl` 字节码语法校验与运行 `tests/test_campbuddy.lua`。
