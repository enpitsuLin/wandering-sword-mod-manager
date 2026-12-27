# Lua 模组开发指南与 API 参考

面向基于 **ModManagerCore v1.1.0** 开发《逸剑风云决》Lua 模组的作者。

## 1. 快速上手

### 1.1 最小模板（含未安装框架时的安全降级）

```lua
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "MySampleMod"
local config = {
    enabled = true,
    delayMs = 500,
    hotkey = "F6",
}

local function registerMenu()
    if not ModCore then
        return
    end

    ModCore.Menu.Register({
        id = MOD_ID,
        title = "示例插件",
        order = 50,
        sections = {
            {
                title = "示例插件",
                items = {
                    {
                        type = "toggle",
                        key = "enabled",
                        label = "启用功能",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                        end,
                    },
                    {
                        type = "slider",
                        key = "delay_ms",
                        label = "触发延迟",
                        min = 100,
                        max = 2000,
                        step = 100,
                        suffix = "ms",
                        default = config.delayMs,
                        onChange = function(val)
                            config.delayMs = tonumber(val) or 500
                        end,
                    },
                    {
                        type = "keybind",
                        key = "trigger_key",
                        label = "触发快捷键",
                        default = config.hotkey,
                        onChange = function(newKey)
                            config.hotkey = tostring(newKey or "")
                        end,
                        onPress = function()
                            if config.enabled then
                                ModCore.UI.Toast("快捷键已触发")
                            end
                        end,
                    },
                },
            },
        },
    })

    -- 回读已保存的用户配置（覆盖默认值）
    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.delayMs = tonumber(ModCore.Menu.Get(MOD_ID, "delay_ms")) or 500
    config.hotkey = tostring(ModCore.Menu.Get(MOD_ID, "trigger_key") or "F6")
end

registerMenu()
```

### 1.2 VS Code 自动补全（LuaLS）

1. 将仓库中的 `types/ModManagerCore.lua` 复制到游戏目录 `Mods/shared/types/ModManagerCore.lua`（本机编译部署时会自动复制）。
2. 在 VS Code 中安装 **Lua (sumneko)** 插件，打开 `Mods/` 工作区后调用 `require("ModManagerCore")` 即可自动获得完整类型提示与中文说明。

---

## 2. `ModCore.Menu` API

### 2.1 方法列表

| 方法 | 说明 |
|---|---|
| `ModCore.Menu.Register(schema) -> boolean` | 注册或覆盖一个 Mod 的设置结构，自动合并 `configs/<id>.json` 中已保存的值 |
| `ModCore.Menu.Unregister(modId?) -> boolean` | 手动注销菜单（Lua Mod 卸载或热重载时也会自动注销） |
| `ModCore.Menu.Get(modId, key) -> any` | 读取当前生效的配置值（`boolean` / `number` / `string` / `nil`） |
| `ModCore.Menu.Set(modId, key, value, triggerCallback?) -> boolean` | 更新配置值、立即写入 JSON 并同步 UI；`triggerCallback` 默认 `false` |
| `ModCore.Menu.SetInfo(modId, key, text) -> boolean` | 动态修改 `info` 类型行的右侧文本 |
| `ModCore.Menu.SetEnabled(modId, key, enabled) -> boolean` | 动态启用或禁用任意控件（常用于主开关联动子项） |
| `ModCore.Menu.Reset(modId?, triggerCallbacks?) -> boolean` | 将指定 Mod 的配置恢复为默认值；`triggerCallbacks` 默认 `true` |
| `ModCore.Menu.ResetAll(triggerCallbacks?) -> boolean` | 将全部已注册 Mod 恢复为默认值（设置页右下角「重置」按钮内部即调用此方法） |

### 2.2 `schema` 结构

1. `id`（string，可选）：Mod 唯一标识及配置文件名，缺省时自动取当前 Lua Mod 目录名。
2. `title`（string，可选）：Mod 标题，缺省时取 `id`。
3. `order`（integer，可选，默认 `100`）：排序权重，数值越小显示越靠上。
4. `sections`（array）：折叠分组列表，每项包含：
   - `title`（string，可选）：分组栏标题。
   - `collapsed`（boolean，可选，默认 `false`）：是否初始折叠（推荐低频/调试 Mod 设为 `true`）。
   - `items`（array）：控件定义列表。

### 2.3 控件类型参考

1. **`toggle`（开关，渲染为原版二选一下拉框）**
   - `key` / `label` / `default`（boolean）
   - `options`（可选，默认 `{"开启", "关闭"}`）
   - `locked`（可选，使用原版带锁样式行）
   - `onChange(value: boolean, key: string)`
2. **`select`（下拉选择框）**
   - `key` / `label` / `options`（string[]） / `default`（string）
   - `locked`（可选）
   - `onChange(value: string, key: string)`
3. **`slider`（数值滑块）**
   - `key` / `label` / `min` / `max` / `step` / `default`
   - `integer`（boolean，可选；缺省时按 `min/max/step` 是否为整数自动判断）
   - `suffix`（string，可选，如 `"ms"`、`"%""`，自动显示在右侧数值后并扩展留白）
   - `onChange(value: number, key: string)`
4. **`keybind`（原版「按键设置」样式自定义快捷键 + 全局热键）**
   - `key` / `label` / `default`（规范键名，如 `"F2"`，`""` 表示未绑定）
   - `onChange(newKeyName: string, key: string)`：改键或解绑时触发
   - `onPress(key: string)`：游戏窗口位于前台、设置页未打开、且该项启用时按下按键自动在 GameThread 触发
   - 交互操作：点击行进入录键态（`请按键...`）→ 按任意支持键完成绑定；按 `ESC` 或鼠标右键取消；按 `Backspace` 或 `Delete` 清空为 `未绑定`
5. **`button`（原版样式按钮，相邻多个按钮自动横排）**
   - `key` / `label`（按钮宽度自动按文字长度自适应）
   - `onClick(key: string)`
   - 注意：打开设置菜单期间游戏处于全局菜单状态，不建议在按钮回调中执行依赖场景态的操作（如打开其他全局面板或场景存档）
6. **`info`（只读双列状态文本）**
   - `key` / `label` / `value`（可通过 `ModCore.Menu.SetInfo` 动态刷新）

### 2.4 `keybind` 规范键名速查

1. **功能键**：`F1` ~ `F12`
2. **字母与主键盘数字**：`A` ~ `Z`、`0` ~ `9`
3. **小键盘**：`Num0` ~ `Num9`、`NumMultiply`、`NumAdd`、`NumSubtract`、`NumDecimal`、`NumDivide`
4. **控制与方向键**：`Space`、`Tab`、`Enter`、`CapsLock`、`Insert`、`Home`、`End`、`PageUp`、`PageDown`、`Up`、`Down`、`Left`、`Right`
5. **修饰键**：`LShift`、`RShift`、`LCtrl`、`RCtrl`、`LAlt`、`RAlt`
6. **常用符号与鼠标扩展键**：`Tilde`、``Minus``、`Equals`、`LBracket`、`RBracket`、`Backslash`、`Semicolon`、`Quote`、`Comma`、`Period`、`Slash`、`MiddleMouse`、`Mouse4`、`Mouse5`
7. **未绑定**：`""`（空字符串）

---

## 3. `ModCore.UI` API

所有方法均线程安全，由框架自动调度至 `GameThread` 执行。

1. **`ModCore.UI.Toast(text, colorIndex?)`**
   - 复用游戏原版 `JHNeoUICommonPopupMsgVM:Show_ItemAcquiredCommon` 播放屏幕浮动轻提示。
   - 适合在游戏正常游玩期间反馈事件（如过图自动存档成功、进城自动回满完成、快捷键触发结果）。
2. **`ModCore.UI.ItemAcquired(itemDefId, count?)`**
   - 复用原版 `Show_ItemAcquiredByItem`，弹出左侧带物品图标与名称的获得提示。
3. **`ModCore.UI.Alert(title, message, onClose?)`**
   - 弹出原版居中单按钮消息窗体（`BPCMP_JHAlert_Simple`），按 `ESC` 或点确定关闭。
4. **`ModCore.UI.Confirm(options)`**
   - 弹出原版居中双按钮确认框，支持字段：
     - `title`（默认 `"确认"`）
     - `message`（正文内容）
     - `confirmText`（默认 `"确定"`）
     - `cancelText`（默认 `"取消"`）
     - `onConfirm()` / `onCancel()`（按 `ESC` 触发 `onCancel`）

---

## 4. 持久化与热重载

1. **配置落盘路径**：`Mods/ModManagerCore/configs/<id>.json`（采用临时文件原子替换写入，防止损坏）。
2. **配置优先级**：`ModCore.Menu.Register` 时先应用代码中的 `default`，再用磁盘 JSON 中的合法字段覆盖，并按控件类型自动钳制范围/步进。
3. **热重载安全（`Ctrl+R`）**：UE4SS 停止任意 Lua Mod 时，`ModManagerCore` 自动注销该 Mod 的全部菜单项与待执行回调，重启后无缝重新注册并刷新 UI，无内存泄漏。
4. **线程保证**：所有 `onChange`、`onClick`、`onPress`、`onConfirm`、`onCancel` 回调统一在 **GameThread** 执行，可直接安全调用 UE 对象方法。
