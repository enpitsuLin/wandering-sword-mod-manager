---@meta ModManagerCore

---@alias ModCoreItemType "toggle" | "select" | "slider" | "keybind" | "button" | "info"

---@class ModCoreItemDef
---@field type ModCoreItemType 控件类型
---@field key string 配置键名（同 Mod 内唯一）
---@field label string 左侧显示名称
---@field default? boolean|number|string 默认值
---@field options? string[] 下拉框或开关选项文案
---@field locked? boolean 是否使用带锁样式下拉框（仅 select/toggle）
---@field enabled? boolean 初始启用状态（默认 true）
---@field min? number 滑块最小值（仅 slider）
---@field max? number 滑块最大值（仅 slider）
---@field step? number 滑块步长（仅 slider）
---@field integer? boolean 滑块是否强制取整（默认自动按 min/max/step 推断）
---@field suffix? string 滑块数值显示后缀，如 "ms" / "%"（仅 slider）
---@field value? string 静态/动态信息文本（仅 info）
---@field onChange? fun(value: any, key: string) 值变更回调（在 GameThread 执行）
---@field onClick? fun(key: string) 按钮点击回调（仅 button，在 GameThread 执行）
---@field onPress? fun(key: string) 快捷键按下回调（仅 keybind，在 GameThread 执行）

---@class ModCoreSectionDef
---@field title? string 分组标题（留空则继承 Mod 标题）
---@field collapsed? boolean 是否初始折叠（默认 false）
---@field items ModCoreItemDef[] 该分组内的控件列表

---@class ModCoreModSchema
---@field id? string Mod 唯一标识（留空则自动使用当前 Lua Mod 目录名）
---@field title? string Mod 显示名称
---@field order? integer 排序权重（越小越靠前，默认 100）
---@field sections ModCoreSectionDef[] 折叠分组列表

---@class ModCoreConfirmOptions
---@field title? string 弹窗标题（默认 "确认"）
---@field message string 弹窗正文内容
---@field confirmText? string 确认按钮文案（默认 "确定"）
---@field cancelText? string 取消按钮文案（默认 "取消"）
---@field onConfirm? fun() 点击确认回调（在 GameThread 执行）
---@field onCancel? fun() 点击取消或按 ESC 关闭回调（在 GameThread 执行）

---@class ModCoreMenuModule
local Menu = {}

---注册或更新一个 Mod 的设置页结构，并自动合并已保存的 JSON 配置
---@param schema ModCoreModSchema
---@return boolean
function Menu.Register(schema) end

---注销指定 Mod 的设置项（Lua Mod 卸载或热重载时也会自动调用）
---@param modId? string
---@return boolean
function Menu.Unregister(modId) end

---读取当前生效的配置值
---@param modId string
---@param key string
---@return any
function Menu.Get(modId, key) end

---更新配置值、写入 JSON 并同步 UI 控件
---@param modId string
---@param key string
---@param value boolean|number|string
---@param triggerCallback? boolean 是否触发 onChange（默认 false）
---@return boolean
function Menu.Set(modId, key, value, triggerCallback) end

---动态更新 info 行文案
---@param modId string
---@param key string
---@param text string
---@return boolean
function Menu.SetInfo(modId, key, text) end

---动态启用或禁用控件
---@param modId string
---@param key string
---@param enabled boolean
---@return boolean
function Menu.SetEnabled(modId, key, enabled) end

---将指定 Mod 的全部配置恢复为默认值
---@param modId? string
---@param triggerCallbacks? boolean 是否触发 onChange（默认 true）
---@return boolean
function Menu.Reset(modId, triggerCallbacks) end

---将所有已注册 Mod 的配置恢复为默认值
---@param triggerCallbacks? boolean 是否触发 onChange（默认 true）
---@return boolean
function Menu.ResetAll(triggerCallbacks) end

---@alias ModCoreColorName "white" | "default" | "gold" | "yellow" | "green" | "success" | "red" | "error" | "danger" | "orange" | "warning" | "cyan" | "info" | "blue" | "purple" | "epic"

---@class ModCoreUIModule
local UI = {}

---弹出原版风格浮动轻通知（支持 `<color=...>...</color>` 局部颜色标签，如 `"恢复<color=green>气血</color>与<color=#FFD866>精力</color>"`）
---@param text string 提示文案，支持 `<color=...>...</color>`
---@param colorOrIndex? ModCoreColorName | string | integer 未包裹文本的默认色名、"#RRGGBB" 或原版颜色索引
---@return boolean
function UI.Notify(text, colorOrIndex) end

---弹出原版屏幕居中渐变横幅通告（同“某某离开了队伍”样式，支持 `<color=...>...</color>` 局部颜色标签）
---@param text string 提示文案，支持 `<color=...>...</color>`
---@param color? ModCoreColorName | string 未包裹文本的默认色名或 "#RRGGBB"（默认原版白色）
---@return boolean
function UI.Announce(text, color) end

---弹出原版左侧获得物品提示
---@param itemDefId integer 物品定义 ID
---@param count? integer 数量（默认 1）
---@return boolean
function UI.ItemAcquired(itemDefId, count) end

---弹出原版居中单按钮消息框
---@param title string 标题
---@param message string 正文
---@param onClose? fun() 关闭回调
---@return boolean
function UI.Alert(title, message, onClose) end

---弹出原版居中双按钮确认框
---@param options ModCoreConfirmOptions
---@return boolean
function UI.Confirm(options) end

---@class ModCoreGameModule
local Game = {}

---核心 FuncLib 与 PlayerController 就绪时触发（若已就绪则立即补发）
---@param fn fun(currentMap: string)
---@return integer subId
function Game.OnReady(fn) end

---关卡切换时触发
---@param fn fun(newMap: string, oldMap: string)
---@return integer subId
function Game.OnMapChanged(fn) end

---场景加载/过图黑屏动画结束时触发
---@param fn fun(currentMap: string)
---@return integer subId
function Game.OnSceneEntered(fn) end

---进入战斗时触发
---@param fn fun(currentMap: string)
---@return integer subId
function Game.OnBattleStart(fn) end

---离开战斗时触发
---@param fn fun(currentMap: string)
---@return integer subId
function Game.OnBattleEnd(fn) end

---读档或角色重置（ClientRestart）时触发
---@param fn fun(currentMap: string)
---@return integer subId
function Game.OnSaveLoaded(fn) end

---手动取消指定事件订阅
---@param subId integer
---@return boolean
function Game.Off(subId) end

---核心游戏管理器是否已就绪
---@return boolean
function Game.IsReady() end

---获取当前关卡名（如 "LV_World" / "LV_NewGame"）
---@return string
function Game.GetCurrentMap() end

---获取当前 EWorldStateType 数值（1 = Scene）
---@return integer
function Game.GetWorldState() end

---当前是否处于自由探索场景态
---@return boolean
function Game.IsInScene() end

---当前是否正在战斗中
---@return boolean
function Game.IsFighting() end

---当前是否处于安全可交互/可存档的场景态
---@return boolean
function Game.CanSafelyInteract() end

---@class ModCoreTablePatchSpec
---@field filter? fun(rowName: string, row: any): boolean 可选行过滤器
---@field fields? table<string, any> 要覆盖的字段表（自动记录原值）
---@field apply? fun(rowName: string, row: any, record: fun(fieldName: string)) 自定义逐行修补函数

---@class ModCoreTableModule
local Table = {}

---热修 UDataTable：自动等待表加载、自动备份改前原值、读档后自动重应用
---@param tablePath string 资产路径，如 "/Game/JH/Tables/CourierStation.CourierStation"
---@param specOrFn table<string, any> | ModCoreTablePatchSpec | fun(rowName: string, row: any, record: fun(fieldName: string))
---@return integer|nil patchId
function Table.Patch(tablePath, specOrFn) end

---按原值快照无损还原指定补丁并停止自动重应用
---@param patchId integer
---@return boolean
function Table.Restore(patchId) end

---还原当前 Mod 注册的全部 DataTable 补丁
---@return boolean
function Table.RestoreAll() end

---@class ModManagerCoreModule
---@field Version string 模块版本号
---@field Menu ModCoreMenuModule 设置菜单与持久化配置 API
---@field UI ModCoreUIModule 原版风格提示与弹窗 API
---@field Game ModCoreGameModule 生命周期事件总线与只读状态查询 API
---@field Table ModCoreTableModule DataTable 热修与无损还原 API
local ModManagerCore = {
    Version = "1.2.0",
    Menu = Menu,
    UI = UI,
    Game = Game,
    Table = Table,
}

return ModManagerCore
