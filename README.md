# CampBuddy · 露营管家

面向《魔兽世界：无限》（WoW Forever，Interface `16001`）的**合理合规、纯公益互助型**露营与帐篷助手插件，目标上架 **新手盒子（WoWBox）/ 网易有爱 / CurseForge** 等公开插件平台。

## 核心定位

- **自身与小号监控**：实时掌握帐篷剩余时间（支持暂离暂停与恢复）、营火状态与合规一键放营火、双倍休息经验防溢出进度、全账号小号帐篷/睡袋/强化休息冷却，以及可选的桌面极简 Buff 浮条。
- **公会 & 好友营地雷达**：基于暴雪官方 `AddonMessage` / `BNSendGameData` 静默通讯协议，实时看到公会成员与好友谁刚放了营地、坐标在哪、剩多久、有哪些专业 Buff，支持一键地图导航与一键申请蹭帐篷。
- **露营地全 Buff 图鉴与缺口拼团**：内置无限服 1.60.1 全部 14 项营地 Buff（经验核心 4 件套 + 9 大专业属性 Buff + 工程/营火设施），智能识别同类职业 Buff 互斥，支持一键发缺口到公会/小队摇人补齐。
- **免费公益互助接待**：支持按「公会 / 好友 / 全员公益」自由勾选白名单，响应插件申请或自定义免费口令，自带剩余 2 分钟/1 分钟队内提醒、温和完结腾位、亲友保护名单与公益驿站荣誉统计。

## 项目文档

- 产品需求与系统架构文档：[docs/PRD.md](docs/PRD.md)
- 《魔兽世界：无限》16001 实战避坑与实测 ID 手册：[docs/WOW_FOREVER_16001_NOTES.md](docs/WOW_FOREVER_16001_NOTES.md)

## 目录规划

```text
camp-buddy/
├── README.md
├── docs/
│   ├── PRD.md                         # 完整产品需求与架构设计文档
│   └── WOW_FOREVER_16001_NOTES.md     # 无限服 16001 实测 ID、沙盒约束与避坑指南
├── scripts/
│   └── package.sh                     # 新手盒子 / CurseForge 发布包自动打包脚本
├── CampBuddy/                         # 实际游戏插件目录（可软链至 Interface/AddOns/CampBuddy）
│   ├── CampBuddy.toc
│   ├── Bindings.xml
│   ├── Core/                          # Compat.lua, State.lua
│   ├── Systems/                       # CampStatus.lua, CampSync.lua, BuffAdvisor.lua, FreeHost.lua
│   ├── UI/                            # MainFrame.lua, MiniHud.lua, ToastAlert.lua, MinimapButton.lua
│   └── Init.lua
└── tests/                             # LuaJIT 端到端 Mock 回归测试套件
```

## 新会话接续开发指引

在新会话中将本目录设为活跃工作区后，请先阅读 [docs/PRD.md](docs/PRD.md) 与 [docs/WOW_FOREVER_16001_NOTES.md](docs/WOW_FOREVER_16001_NOTES.md)，按文档第 9 节里程碑逐步实现并补齐 `tests/test_campbuddy.lua` 自动化回归测试。
