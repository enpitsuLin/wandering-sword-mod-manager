# ModManagerCore

面向《逸剑风云决》（*Wandering Sword* / UE 4.26.2 + UE4SS v4.0.0）的 **UE4SS C++ 底层 MOD 框架**（`v1.1.0`）。

## 核心能力

1. **原生设置页无缝注入**：在原版游戏设置菜单（`BPMV_ConfigView2`）左侧注入「**MOD管理**」页签（含自定义齿轮图标）、右侧折叠分组页面及右下角原生「重置」按钮，支持悬停/点击切换与 Alt+Tab 焦点防卡死同步。
2. **模块化 Lua API（`require("ModManagerCore")`）**：通过 `package.preload["ModManagerCore"]` 零污染注入，提供 `ModCore.Menu` 与 `ModCore.UI` 两大子模块，附带完整 LuaLS `---@meta` 类型提示文件（`types/ModManagerCore.lua`），并支持 UE4SS `Ctrl+R` 热重载自动清理。
3. **自动 JSON 持久化**：每个 Mod 的配置自动读写至 `Mods/ModManagerCore/configs/<modId>.json`，支持默认值合并、范围钳制与原子落盘。
4. **C++ 公开接口**：导出 `include/ModManagerCore/PublicAPI.hpp`，供其他 C++ Mod 直接注册配置项与调用原生提示/弹窗。

## Lua API 速查

```lua
local ok, ModCore = pcall(require, "ModManagerCore")
if not ok then return end

ModCore.Menu.Register({
    id = "MyMod",
    title = "我的插件",
    order = 10,
    sections = {
        {
            title = "基础设置",
            collapsed = false, -- 可选：初始折叠
            items = {
                { type = "toggle",  key = "enabled", label = "启用功能", default = true, onChange = function(v) end },
                { type = "select",  key = "mode",    label = "模式",     options = { "模式A", "模式B" }, default = "模式A", onChange = function(v) end },
                { type = "slider",  key = "delay",   label = "延迟",     min = 100, max = 2000, step = 100, suffix = "ms", default = 500, onChange = function(v) end },
                { type = "keybind", key = "hotkey",  label = "快捷键",   default = "F2", onChange = function(k) end, onPress = function() end },
                { type = "button",  key = "action",  label = "执行操作", onClick = function() ModCore.UI.Toast("操作成功") end },
                { type = "info",    key = "status",  label = "状态：",   value = "就绪" },
            },
        },
    },
})
```

### `ModCore.Menu`

1. `Register(schema) -> boolean`：注册或更新设置结构，自动合并已保存 JSON。
2. `Unregister(modId?) -> boolean`：手动注销（卸载/热重载也会自动清理）。
3. `Get(modId, key) -> any`：读取当前生效值。
4. `Set(modId, key, value, triggerCallback?) -> boolean`：更新值、落盘并同步 UI。
5. `SetInfo(modId, key, text) -> boolean`：动态更新 `info` 行文案。
6. `SetEnabled(modId, key, enabled) -> boolean`：动态启用/禁用控件。
7. `Reset(modId?, triggerCallbacks?)` / `ResetAll(triggerCallbacks?)`：一键恢复默认值。

### `ModCore.UI`

1. `Toast(text, colorIndex?)`：原版风格浮动轻提示。
2. `ItemAcquired(itemDefId, count?)`：原版左侧物品获得飘字。
3. `Alert(title, message, onClose?)`：原版居中单按钮消息框。
4. `Confirm({ title, message, confirmText?, cancelText?, onConfirm, onCancel? })`：原版居中双按钮确认框。

### 示例模组

完整 API 演示见 [`examples/DemoMod/Scripts/main.lua`](examples/DemoMod/Scripts/main.lua)，仓库 `examples/` 目录还包含以下真实接入的实用模组：

1. [`examples/AutoFishingMod`](examples/AutoFishingMod/Scripts/main.lua)：自动钓鱼（总开关、自动甩竿、带 `ms` 后缀延迟滑块）
2. [`examples/TownAutoHealMod`](examples/TownAutoHealMod/Scripts/main.lua)：进城自动回满（开关、触发条件、手动回满 + `Toast` 提示）
3. [`examples/CourierStationMod`](examples/CourierStationMod/Scripts/main.lua)：驿站快捷与免费（开关、原版样式 `keybind` 自定义键位、免费传送与原价恢复）
4. [`examples/AutoSaveMod`](examples/AutoSaveMod/Scripts/main.lua)：过图自动存档（开关、立即存档 + `Toast` 提示）
5. [`examples/CompareFullLootMod`](examples/CompareFullLootMod/Scripts/main.lua)：切磋全掉落（全掉落开关、使用 `ModCore.UI.ItemAcquired` 补齐左侧提示）
6. [`examples/SleepSoundMod`](examples/SleepSoundMod/Scripts/main.lua)：睡眠音效（开关、带 `%` 后缀音量滑块）
7. [`examples/DebugTraceMod`](examples/DebugTraceMod/Scripts/main.lua)：调试函数追踪（默认折叠 `collapsed = true`、按需延迟挂钩）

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

1. 复制 `ModManagerCore/`（含 `dlls/main.dll`、`assets/mod_tab_icon.png`）至 `Wandering_Sword/Binaries/Win64/ue4ss/Mods/ModManagerCore/`。
2. （可选）复制 `types/ModManagerCore.lua` 至 `Mods/shared/types/ModManagerCore.lua` 获得 VS Code LuaLS 补全。
3. 在 `Mods/mods.txt` 与 `Mods/mods.json` 中启用 `ModManagerCore`。
