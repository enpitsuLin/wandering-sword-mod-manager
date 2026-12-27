# ModManagerCore 架构与维护文档

面向框架维护者及需要通过 C++ 接入的开发者。

## 1. 模块分层

| 文件 | 职责 |
|---|---|
| `include/ModManagerCore/PublicAPI.hpp` | 对外导出的纯标准 C++ 接口与 Schema 结构（零 `<Unreal/...>` 头文件依赖） |
| `src/dllmain.cpp` | UE4SS `CppUserModBase` 入口，绑定 `on_unreal_init`、`on_lua_start`、`on_lua_stop` |
| `src/ConfigStore.{hpp,cpp}` | 线程安全配置注册中心、`nlohmann/json` 原子持久化、结构/值版本计数、回调与 UI 指令队列 |
| `src/GameEventBus.{hpp,cpp}` | 游戏生命周期事件总线（`Ready`/`MapChanged`/`SceneEntered`/`BattleStart`/`BattleEnd`/`SaveLoaded`）与只读状态快照缓存 |
| `src/LuaBridge.{hpp,cpp}` | 基于 `UE4SS.dll` 导出的 `LuaMadeSimple` API 注入 `package.preload["ModManagerCore"]`（含 `Menu`/`UI`/`Game`/`Table`），管理跨 Mod 回调分发 |
| `src/UMGHelpers.{hpp,cpp}` | 纯反射驱动的 UE 4.26 `UObject`/`UFunction`/`FProperty`/`FMulticastDelegateProperty` 安全调用层 |
| `src/KeybindRegistry.hpp` | Win32 VK 码 ↔ 规范键名 ↔ 中文键帽映射表，前台窗口判定与按键状态查询 |
| `src/SettingsMenuInjector.{hpp,cpp}` | 引擎 Hook、`BPMV_ConfigView2` 页签与页面注入、控件渲染、按键捕获、全局热键引擎、模态弹窗管理 |

## 2. 关键工程决策

1. **纯 `LuaMadeSimple` 跨 DLL 桥接（杜绝双 Lua VM 冲突）**
   - 本游戏所用的 `UE4SS.dll`（`v4.0.0`）不导出原始 `lua_*` C API，而是导出 152 个 `LuaMadeSimple` 符号。
   - 若 C++ Mod 直接静态链接 `LuaRaw`，会与 `UE4SS.dll` 产生两份独立的 `luaO_nilobject_` 导致崩溃。
   - `LuaBridge` 仅调用 `UE4SS.dll` 导出的 `LuaMadeSimple::Lua` 方法，Schema 通过轻量 JSON 字符串传输，回调由 Lua 侧本地闭包按整数 ID 索引，彻底消灭跨 DLL 栈与 VM 冲突。
2. **零硬编码偏移的反射调用**
   - 所有对游戏 UMG / JH NeoUI 的方法与属性访问均通过 `UFunction::InitializeStruct` + `FProperty::ContainerPtrToValuePtr` + `ProcessEvent` 完成。
   - 对 0 参数 UFunction（`GetParmsSize() == 0`）显式跳过 `InitializeStruct`，避免触发 UE4 `check(Dest)` 断言。
3. **安全复用原版控件（零 `OwnerVM` 空指针崩溃）**
   - 左侧「MOD管理」页签与 `keybind` 行均采用 `UOverlay(HitTestInvisible 原版视觉控件 + 透明原生 UButton)` 包装，并折叠内部手柄层（`BTN_ConfigTabBtn` / `BTN_Config_InputLine` / `BTN_1BTN1TXT` / `GamepadBtns`）。
   - 按钮事件通过 detached `UImage` 代理绑定到 `Widget:RemoveFromParent` 并在 `ProcessEvent` PreHook 中按指针 `O(1)` 拦截分发，稳定兼容 UE 4.26 全量 Delegate。
4. **Alt+Tab / 焦点恢复防卡死同步**
   - 在 Wine/Proton 下切换窗口后，Slate 按钮的 `IsHovered()` 可能残留 `true`。
   - `ReconcileTabFocusState` 对全部 7 个页签执行**边沿触发检测**（仅 `false → true` 切页），并与 `CT_Contents:GetActiveWidget()` 做强一致校验，避免卡死或被旧悬停状态弹回。
5. **自定义外部 PNG 图标**
   - 优先通过 `UKismetRenderingLibrary::ImportFileAsTexture2D` 加载 `assets/mod_tab_icon.png`（`68×56` 4x 超采样白色投影齿轮，Slot 尺寸保持原版 `34×28` 居中对齐），缺失时自动降级回原版图标资产。

## 3. 依赖的游戏原版资产清单

| 用途 | 资产路径 |
|---|---|
| 左侧设置页签视觉 | `/Game/JH/JHNeoUI/Modules/Config2/Tab/BP_JHConfigTabBtn.BP_JHConfigTabBtn_C` |
| 折叠分组面板 | `/Game/JH/JHNeoUI/Modules/Config2/video/VE_JHVideoPanel2.VE_JHVideoPanel2_C` |
| 下拉框 / 开关行 | `/Game/JH/JHNeoUI/Modules/Config2/video/BPVE_JHConfigVideoItem2.BPVE_JHConfigVideoItem2_C` |
| 带锁下拉框行 | `/Game/JH/JHNeoUI/Modules/Config2/others/BPVE_JHConfig_WithLock.BPVE_JHConfig_WithLock_C` |
| 数值滑块行 | `/Game/JH/JHNeoUI/Modules/Config2/volume_adjust/BPVE_JHConfigVolumeItem2.BPVE_JHConfigVolumeItem2_C` |
| 按键绑定行 | `/Game/JH/JHNeoUI/Modules/Config2/input_mapping/BPVE_InputMappingItem2.BPVE_InputMappingItem2_C` |
| 通用按钮 / 重置按钮 | `/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/BPCMP_JHBtn_T1.BPCMP_JHBtn_T1_C` |
| 双列只读信息行 | `/Game/JH/JHNeoUI/Modules/Shared/Common/Text/BPVE_JHCommon2TXT.BPVE_JHCommon2TXT_C` |
| 居中弹窗（Alert/Confirm） | `/Game/JH/JHNeoUI/Modules/Alert/Simple/BPCMP_JHAlert_Simple.BPCMP_JHAlert_Simple_C` |
| 浮动提示 / 物品飘字 VM | 运行时实例 `JHNeoUICommonPopupMsgVM` + `BPVE_MicroPopupMsg_C` |
| 居中渐变横幅提醒 VM | 运行时实例 `GlobalMessageModuleVM` + `VE_GlobalMessage_C` |

## 4. C++ 模组接入方式

其他同进程 C++ Mod 无需依赖 `UEPseudo`，仅需包含 `include/ModManagerCore/PublicAPI.hpp` 并链接 `ModManagerCore` 导入库（`main.lib`）：

```cpp
#include <ModManagerCore/PublicAPI.hpp>

ModManagerCore::ModDef def{};
def.id = "MyCppMod";
def.title = "我的 C++ 插件";
def.order = 50;
// 填充 sections / items 后调用：
ModManagerCore::RegisterMod(std::move(def));
ModManagerCore::ShowNotify("MyCppMod <color=green>已加载</color>");
```

## 5. 演进历程

1. **v1.0**：原生「MOD管理」页签、5 类基础控件、JSON 持久化、Linux `xwin` 交叉编译与 Windows CI。
2. **v1.1**：`require("ModManagerCore")` 模块化、LuaLS `---@meta` 类型声明、原版 `BPVE_InputMappingItem2` 键位控件与 C++ 全局热键引擎、`ModCore.UI`（`Notify` / `Announce` / `ItemAcquired` / `Alert` / `Confirm` 及局部富文本色彩渲染）、右下角「重置」按钮、分组默认折叠与滑块单位后缀。
3. **v1.2**：`ModCore.Game` 生命周期事件总线与状态缓存、`ModCore.Table` DataTable 热修与无损还原 API，以及全部 7 个实战模组重构瘦身。
