# ModManagerCore

面向《逸剑风云决》（*Wandering Sword* / UE 4.26.2 + UE4SS v4.0.0）的 **UE4SS C++ 底层 MOD 框架**（`v1.2.0`）。

## 核心能力

1. **原生设置页无缝注入**：在游戏设置菜单（`BPMV_ConfigView2`）注入「**MOD管理**」页签（自定义齿轮图标）、折叠分组与右下角「重置」按钮，交互与视觉风格同原版一致。
2. **模块化 Lua API**：通过 `local ModCore = require("ModManagerCore")` 提供 `Menu` / `UI` / `Game` / `Table` 四个子模块，零全局污染，附带完整 LuaLS 自动补全类型文件（`types/ModManagerCore.lua`），支持 `Ctrl+R` 热重载自动清理。
3. **内置控件与引擎能力**：支持 `toggle`、`select`、`slider`（带单位后缀）、`keybind`（原版样式改键 + C++ 全局热键引擎）、`button`、`info`，以及 `Notify` / `Announce` / `ItemAcquired` / `Alert` / `Confirm` 原版 UI 通知与弹窗（支持局部富文本颜色标签）。
4. **生命周期事件与数据表热修**：提供 `ModCore.Game` 统一事件总线（过图/场景/战斗/读档）与 `ModCore.Table` DataTable 热修与无损还原，大幅减少 Mod 样板代码。

## 文档导航

1. **[Lua 模组开发指南与 API 参考](docs/lua-api.md)**：快速上手模板、全部 API 与控件参数表、`keybind` 键名速查、VS Code 补全配置。
2. **[架构与 C++ 扩展文档](docs/architecture.md)**：模块分层、关键工程决策、原版资产清单、C++ `PublicAPI.hpp` 接入与演进路线。

## 示例模组（`examples/`）

1. [`DemoMod`](examples/DemoMod/Scripts/main.lua)：全功能 API 演示（含局部彩色 `Notify` / `Announce` / `Confirm`）
2. [`AutoFishingMod`](examples/AutoFishingMod/Scripts/main.lua)：自动钓鱼（开关 + 带 `ms` 后缀延迟滑块）
3. [`TownAutoHealMod`](examples/TownAutoHealMod/Scripts/main.lua)：进城自动回满（开关 + 触发条件 + 进城彩色 `Notify` 提示）
4. [`FastTravelMod`](examples/FastTravelMod/Scripts/main.lua)：随地免费传送（直接替换原版大地图预览为驿站传送，支持键鼠 Tab 与手柄大地图键 + `ModCore.Table` 免费传送与原价恢复）
5. [`AutoSaveMod`](examples/AutoSaveMod/Scripts/main.lua)：过图自动存档（开关 + 过图金色 `Announce` 居中横幅）
6. [`CompareFullLootMod`](examples/CompareFullLootMod/Scripts/main.lua)：切磋全掉落（全掉落开关 + `ModCore.UI.ItemAcquired`）
7. [`SleepSoundMod`](examples/SleepSoundMod/Scripts/main.lua)：睡眠音效（开关 + 带 `%` 后缀音量滑块）
8. [`BattleSpeedMod`](examples/BattleSpeedMod/Scripts/main.lua)：战斗四倍速（支持 `1x → 2x → 4x` 三段循环 / `1x ↔ 4x` 直接替换，附原版水墨风格 `×4` 按钮图标）
9. [`TreasureGuideMod`](examples/TreasureGuideMod/Scripts/main.lua)：宝箱位置指引（HUD 浮标与屏幕边缘水墨方向箭头 + 距离显示，支持仅最近/全图/仅屏幕外模式、过图剩余宝箱播报与热键开关）
10. [`LikingLocationMod`](examples/LikingLocationMod/Scripts/main.lua)：好感地图显示（在属性 → 好感列表每个 NPC 名称下方以副标题显示当前/常驻地图，支持一键「前往」传送至非队中 NPC 位置、队中状态、剧情动态迁徙与暂隐标注、同名 NPC 精准消歧）
11. [`AvailableQuestsMod`](examples/AvailableQuestsMod/Scripts/main.lua)：可接取任务列表（在原生任务界面注入第四个「可接取」手风琴抽屉，全量覆盖 NPC 对话、场景触发盒与道具触发任务，对「仅差队友在队即可触发」的支线金色高亮并提示队友位置，支持可选开关启用一键「前往」传送，默认关闭）
12. [`DebugTraceMod`](examples/DebugTraceMod/Scripts/main.lua)：调试函数追踪（默认折叠 `collapsed = true` + 按需延迟挂钩）

## 构建与安装

### 前置依赖

1. 将 GitHub 账号关联 Epic Games 并接受 `@EpicGames` 组织邀请（用于拉取 `RE-UE4SS/deps/first/Unreal`）。
2. 初始化子模块：
   ```bash
   git submodule update --init --recursive
   ```

### Windows 本地（Visual Studio 2022 + MSVC >= 19.43）

```powershell
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Game__Shipping__Win64 --target ModManagerCore --parallel
```

### Linux 交叉编译（`xwin` + `clang-cl`）

```bash
sudo dnf install clang lld llvm wine
cargo install xwin && rustup target add x86_64-pc-windows-msvc
xwin --accept-license splat --output "$HOME/.xwin"

XWIN_DIR="$HOME/.xwin" GAME_UE4SS_MODS_DIR="/path/to/ue4ss/Mods" ./scripts/build_linux_xwin.sh
```

### 安装到游戏

1. 复制 `build/stage/ModManagerCore/`（含 `dlls/main.dll`、`assets/mod_tab_icon.png`）至 `Wandering_Sword/Binaries/Win64/ue4ss/Mods/ModManagerCore/`。
2. （可选）复制 `types/ModManagerCore.lua` 至 `Mods/shared/types/ModManagerCore.lua` 获得 VS Code LuaLS 补全。
3. 在 `Mods/mods.txt` 与 `Mods/mods.json` 中启用 `ModManagerCore`。
