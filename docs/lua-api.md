# Lua 模组开发指南与 API 参考

面向基于 **ModManagerCore v1.2.0** 开发《逸剑风云决》Lua 模组的作者。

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
                                ModCore.UI.Notify("快捷键已<color=green>触发</color>")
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

1. **`ModCore.UI.Notify(text, colorOrIndex?)`**
   - 复用游戏原版 `JHNeoUICommonPopupMsgVM:Show_ItemAcquiredCommon` 播放屏幕浮动轻通知。
   - 支持 **`<color=...>...</color>` 局部颜色标签**（如 `"进城已自动恢复<color=green>气血</color>、<color=cyan>真气</color>与<color=gold>精力</color>"`），同时 `colorOrIndex` 可指定未包裹文本的默认色名、`"#RRGGBB"` 或原版整数调色板索引。
2. **`ModCore.UI.Announce(text, color?)`**
   - 复用游戏原版 `GlobalMessageModuleVM:ShowMessage`（`VE_GlobalMessage`）播放屏幕居中渐变横幅通告（同原版“某某离开了队伍”样式）。
   - 同样支持 **`<color=...>...</color>` 局部颜色标签**（如 `"过图<color=gold>自动存档</color>成功"`）及整行默认色 `color`（缺省为原版白色，自动避免污染后续原版横幅颜色）。
3. **`ModCore.UI.ItemAcquired(itemDefId, count?)`**
   - 复用原版 `Show_ItemAcquiredByItem`，弹出左侧带物品图标与名称的获得提示。
4. **`ModCore.UI.Alert(title, message, onClose?)`**
   - 弹出原版居中单按钮消息窗体（`BPCMP_JHAlert_Simple`），按 `ESC` 或点确定关闭，正文支持语义颜色标签。
5. **`ModCore.UI.Confirm(options)`**
   - 弹出原版居中双按钮确认框，正文支持语义颜色标签，支持字段：
     - `title`（默认 `"确认"`）
     - `message`（正文内容）
     - `confirmText`（默认 `"确定"`）
     - `cancelText`（默认 `"取消"`）
     - `onConfirm()` / `onCancel()`（按 `ESC` 触发 `onCancel`）

### 3.1 局部颜色标签与内置语义色名

在 `Notify` / `Announce` 中使用 `<color=色名>文字</color>` 或 `<color=#RRGGBB>文字</color>`（也兼容带引号 `<color="red">`、嵌套及 `&lt;` / `&gt;` / `&amp;` 转义）精准控制任意片段颜色；`Alert` / `Confirm` 正文自动映射至游戏原版 `RichTextStyle-16` 语义色：

```lua
ModCore.UI.Notify("进城已自动恢复<color=green>气血</color>、<color=cyan>真气</color>与<color=gold>精力</color>")
ModCore.UI.Announce("过图<color=gold>自动存档</color>成功")
ModCore.UI.Announce("<color=#FF77AA>自定义粉色</color>与<color=#66E0FF>青色</color>混排")
```

| 色名 | 含义 | 色值 |
|---|---|---|
| `white` / `default` | 默认暖白 | `#F2EEE2` |
| `gold` / `yellow` | 金色高亮 | `#FFD866` |
| `green` / `success` | 成功 / 恢复 | `#6BE675` |
| `red` / `error` / `danger` | 错误 / 警告 | `#FF5C5C` |
| `orange` / `warning` | 橙色提示 | `#FFA94D` |
| `cyan` / `info` | 青蓝信息 | `#66E0FF` |
| `blue` | 湛蓝 | `#6BA8FF` |
| `purple` / `epic` | 紫品高亮 | `#D18BFF` |

---

## 4. `ModCore.Game` API（生命周期事件与状态查询）

告别每个 Mod 手写 `waitForPlayerController` 轮询或定时查关卡名。所有事件回调在 `GameThread` 执行，并在 Lua Mod 卸载/热重载时自动取消订阅。

### 4.1 事件订阅

| 方法 | 触发时机与参数 |
|---|---|
| `ModCore.Game.OnReady(fn(currentMap)) -> subId` | `PlayerController` 与核心 `FuncLib` 全部就绪时触发（若已就绪则立即补发） |
| `ModCore.Game.OnMapChanged(fn(newMap, oldMap)) -> subId` | 关卡切换时触发（例如 `"LV_WuDang", "LV_World"`） |
| `ModCore.Game.OnSceneEntered(fn(currentMap)) -> subId` | 场景过图黑屏动画结束（`HandleShowSceneMapAnimalEnd`）时触发 |
| `ModCore.Game.OnBattleStart(fn(currentMap)) -> subId` | 进入战斗（`bIsFighting` 变为 `true`）时触发 |
| `ModCore.Game.OnBattleEnd(fn(currentMap)) -> subId` | 离开战斗（`bIsFighting` 变为 `false`）时触发 |
| `ModCore.Game.OnSaveLoaded(fn(currentMap)) -> subId` | 读档或角色重建（`PlayerController:ClientRestart`）时触发 |
| `ModCore.Game.Off(subId) -> boolean` | 手动取消指定订阅 |

### 4.2 高频只读状态查询（C++ 缓存快照，线程安全）

1. `ModCore.Game.IsReady() -> boolean`
2. `ModCore.Game.GetCurrentMap() -> string`
3. `ModCore.Game.GetWorldState() -> integer`（`1 = Scene`, `3 = Fighting`, `8 = GameSystemActived`）
4. `ModCore.Game.IsInScene() -> boolean`
5. `ModCore.Game.IsFighting() -> boolean`
6. `ModCore.Game.CanSafelyInteract() -> boolean`（场景态且非战斗、非禁用移动、非大地图打开）

---

## 5. `ModCore.Table` API（DataTable 热修与无损还原）

专为《逸剑风云决》大量 `/Game/JH/Tables/*` 数据表设计：自动等待表加载、自动备份改前原值、读档后自动重应用，并支持随时一键无损还原。

```lua
-- 1. 简写：把整张表的指定字段改为目标值（自动备份原值）
local patchId = ModCore.Table.Patch("/Game/JH/Tables/CourierStation.CourierStation", {
    Price = 0,
})

-- 2. 按行过滤 + 自定义修改（调用 record(fieldName) 即可让框架记录原值）
local customId = ModCore.Table.Patch("/Game/JH/Tables/SomeTable.SomeTable", {
    filter = function(rowName, row) return row.Price > 0 end,
    apply = function(rowName, row, record)
        record("Price")
        row.Price = math.floor(row.Price * 0.5)
    end,
})

-- 3. 开关关闭时无损还原原版数值
ModCore.Table.Restore(patchId)
-- 或一键还原当前 Mod 的所有表补丁
ModCore.Table.RestoreAll()
```

---

## 6. 持久化与热重载

1. **配置落盘路径**：`Mods/ModManagerCore/configs/<id>.json`（采用临时文件原子替换写入，防止损坏）。
2. **配置优先级**：`ModCore.Menu.Register` 时先应用代码中的 `default`，再用磁盘 JSON 中的合法字段覆盖，并按控件类型自动钳制范围/步进。
3. **热重载安全（`Ctrl+R`）**：UE4SS 停止任意 Lua Mod 时，`ModManagerCore` 自动注销该 Mod 的全部菜单项与待执行回调，重启后无缝重新注册并刷新 UI，无内存泄漏。
4. **线程保证**：所有 `onChange`、`onClick`、`onPress`、`onConfirm`、`onCancel` 回调统一在 **GameThread** 执行，可直接安全调用 UE 对象方法。
