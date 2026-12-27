# ModManagerCore

面向《逸剑风云决》（*Wandering Sword* / UE 4.26.2 + UE4SS v4.0.0）的 **UE4SS C++ 底层 MOD 配置框架**。

## 核心能力

1. **原生设置页无缝注入**：在原版游戏设置菜单（`BPMV_ConfigView2`）左侧注入「**MOD管理**」页签（支持自定义 PNG 齿轮图标）与右侧可滚动折叠分组页面，视觉风格与交互（悬停/点击切换、防 Alt+Tab 焦点卡死同步）与原版一致。
2. **声明式 Lua API（`ModMenu`）**：通过 `CppUserModBase::on_lua_start` 自动向所有 Lua Mod 注入全局表 `ModMenu`，无需写任何 UMG、线程调度或配置读写代码；支持 UE4SS `Ctrl+R` 热重载自动清理与重建。
3. **自动 JSON 持久化**：每个 Mod 的配置自动读写至 `Mods/ModManagerCore/configs/<modId>.json`，支持默认值合并、范围钳制与原子落盘。
4. **C++ 公开接口**：导出 `include/ModManagerCore/PublicAPI.hpp`，供其他 C++ Mod 直接注册配置项。

## Lua API 速查

`ModManagerCore` 启动后会自动向所有 Lua Mod 注入全局表 `ModMenu`：

```lua
ModMenu.Register({
    id = "MyMod",
    title = "我的插件",
    order = 10,
    sections = {
        {
            title = "基础设置",
            items = {
                { type = "toggle",  key = "enabled", label = "启用功能", default = true, onChange = function(v) end },
                { type = "select",  key = "mode",    label = "模式",     options = { "模式A", "模式B" }, default = "模式A", locked = false, onChange = function(v) end },
                { type = "slider",  key = "rate",    label = "倍率",     min = 0, max = 100, step = 5, default = 50, onChange = function(v) end },
                { type = "keybind", key = "hotkey",  label = "快捷键",   default = "F2", onChange = function(k) end, onPress = function() end },
                { type = "button",  key = "reset",   label = "恢复默认", onClick = function() end },
                { type = "info",    key = "status",  label = "状态：",   value = "就绪" },
            },
        },
    },
})
```

可用方法：

1. `ModMenu.Register(schema) -> boolean`：注册或覆盖一个 Mod 的菜单结构，并自动合并已保存的 JSON 配置。
2. `ModMenu.Unregister(modId) -> boolean`：手动注销（Lua Mod 卸载/热重载时也会自动注销）。
3. `ModMenu.Get(modId, key) -> any`：读取当前配置值。
4. `ModMenu.Set(modId, key, value, triggerCallback?) -> boolean`：更新配置值、落盘并同步 UI。
5. `ModMenu.SetInfo(modId, key, text) -> boolean`：动态更新 `info` 行文案。
6. `ModMenu.SetEnabled(modId, key, enabled) -> boolean`：动态启用/禁用控件（对 `locked = true` 的下拉框同步切换锁状态）。

完整 API 演示见 [`examples/DemoMod/Scripts/main.lua`](examples/DemoMod/Scripts/main.lua)，仓库 `examples/` 目录还包含以下真实接入的实用模组示例：

1. [`examples/AutoFishingMod`](examples/AutoFishingMod/Scripts/main.lua)：自动钓鱼（总开关、自动甩竿、延迟滑块）
2. [`examples/TownAutoHealMod`](examples/TownAutoHealMod/Scripts/main.lua)：进城自动回满（开关、触发模式下拉框、手动回满按钮）
3. [`examples/CourierStationMod`](examples/CourierStationMod/Scripts/main.lua)：驿站快捷与免费（快捷开关、原版样式自定义键位 `keybind`、免费开关及原价恢复、打开驿站按钮）
4. [`examples/AutoSaveMod`](examples/AutoSaveMod/Scripts/main.lua)：过图自动存档（开关、立即存档按钮）
5. [`examples/CompareFullLootMod`](examples/CompareFullLootMod/Scripts/main.lua)：切磋全掉落（全掉落开关、左侧提示补齐开关）
6. [`examples/SleepSoundMod`](examples/SleepSoundMod/Scripts/main.lua)：睡眠音效（开关、音量滑块）
7. [`examples/DebugTraceMod`](examples/DebugTraceMod/Scripts/main.lua)：调试函数追踪（按需延迟挂钩开关，数据表独立于 `trace_targets.lua`）

## 构建指南（匹配 UE4SS v4.0.0 `Game__Shipping__Win64`）

### 前置依赖

1. **Epic Games 关联（UE4SS 官方要求）**：`RE-UE4SS` 的 `deps/first/Unreal` 指向私有仓库 `Re-UE4SS/UEPseudo`（Unreal Engine 源码派生），构建前需将 GitHub 账号关联 Epic Games 并接受 `@EpicGames` 组织邀请。
2. 初始化子模块（固定至 `v4.0.0`）：
   ```bash
   git submodule update --init --recursive
   ```

### 方式一：Windows 本地（Visual Studio 2022 + MSVC >= 19.43）

```powershell
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Game__Shipping__Win64 --target ModManagerCore --parallel
```

产物自动整理至 `build/stage/ModManagerCore/`。

### 方式二：Linux 交叉编译（`xwin` + `clang-cl`）

```bash
# 1. 安装 clang / lld / llvm / wine / xwin
sudo dnf install clang lld llvm wine
cargo install xwin
rustup target add x86_64-pc-windows-msvc

# 2. 下载 MSVC CRT & Windows SDK
xwin --accept-license splat --output ./xwin

# 3. 编译并可选自动部署到游戏目录
GAME_UE4SS_MODS_DIR="/path/to/Wandering_Sword/Binaries/Win64/ue4ss/Mods" \
  ./scripts/build_linux_xwin.sh
```

### 方式三：GitHub Actions 自动构建

仓库已内置 [`.github/workflows/build.yml`](.github/workflows/build.yml)。在仓库 Secrets 中配置可访问 `@EpicGames` / `Re-UE4SS/UEPseudo` 的 PAT（命名为 `UEPSEUDO_PAT`），推送即可自动产出 `ModManagerCore-Win64-Shipping.zip`。

## 安装到游戏

1. 将编译产物目录 `ModManagerCore/`（含 `dlls/main.dll` 与 `assets/mod_tab_icon.png`）复制到 `Wandering_Sword/Binaries/Win64/ue4ss/Mods/ModManagerCore/`。
2. 在 `Mods/mods.txt` 与 `Mods/mods.json` 中启用 `ModManagerCore`（并禁用旧的 Lua 原型 `ModManagerMenuMod`）。
3. 可将 `examples/DemoMod` 复制到 `Mods/DemoMod` 并在 `mods.txt` / `mods.json` 中启用以测试全部控件。
