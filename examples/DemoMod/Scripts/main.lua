-- Example Lua mod demonstrating all ModCore.Menu and ModCore.UI APIs.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "DemoMod"
local MOD_TITLE = "示例辅助插件"
local MENU_ORDER = 10

local function log(message)
    print(string.format("[%s] %s\n", MOD_ID, tostring(message)))
end

local function registerMenu()
    if not ModCore then
        log("ModManagerCore not loaded, skipping menu registration")
        return
    end

    ModCore.Menu.Register({
        id = MOD_ID,
        title = MOD_TITLE,
        order = MENU_ORDER,
        sections = {
            {
                title = "示例插件：功能开关",
                items = {
                    {
                        type = "toggle",
                        key = "auto_fishing",
                        label = "自动钓鱼",
                        default = true,
                        onChange = function(val)
                            ModCore.Menu.SetEnabled(MOD_ID, "reel_sensitivity", val)
                            ModCore.Menu.SetInfo(MOD_ID, "status", "自动钓鱼已切换为：" .. (val and "开启" or "关闭"))
                        end,
                    },
                    {
                        type = "select",
                        key = "heal_mode",
                        label = "进城自动回满",
                        options = { "仅大地图进入", "所有传送", "关闭" },
                        default = "仅大地图进入",
                        onChange = function(val)
                            ModCore.Menu.SetInfo(MOD_ID, "status", "回血策略已变更为：" .. tostring(val))
                        end,
                    },
                    {
                        type = "keybind",
                        key = "demo_hotkey",
                        label = "测试快捷键",
                        default = "F8",
                        onPress = function()
                            ModCore.UI.Notify("DemoMod <color=cyan>快捷键</color>已触发")
                        end,
                    },
                },
            },
            {
                title = "示例插件：参数与弹窗",
                collapsed = false,
                items = {
                    {
                        type = "slider",
                        key = "reel_sensitivity",
                        label = "收竿灵敏度",
                        min = 0,
                        max = 100,
                        step = 5,
                        suffix = "%",
                        default = 70,
                        onChange = function(val)
                            ModCore.Menu.SetInfo(MOD_ID, "status", string.format("收竿灵敏度已调整为 %d%%", val))
                        end,
                    },
                    {
                        type = "button",
                        key = "btn_notify",
                        label = "弹出浮动提示",
                        onClick = function()
                            ModCore.UI.Notify("来自 DemoMod 的<color=green>彩色</color>浮动提示")
                        end,
                    },
                    {
                        type = "button",
                        key = "btn_announce",
                        label = "弹出居中通告",
                        onClick = function()
                            ModCore.UI.Announce("来自 DemoMod 的<color=gold>居中通告</color>")
                        end,
                    },
                    {
                        type = "button",
                        key = "btn_confirm",
                        label = "弹出确认框",
                        onClick = function()
                            ModCore.UI.Confirm({
                                title = "确认重置",
                                message = "确定要将 DemoMod 的配置恢复为<color=gold>默认值</color>吗？",
                                onConfirm = function()
                                    ModCore.Menu.Reset(MOD_ID, true)
                                    ModCore.UI.Notify("DemoMod 已恢复<color=green>默认配置</color>")
                                end,
                            })
                        end,
                    },
                    {
                        type = "info",
                        key = "status",
                        label = "运行状态：",
                        value = "DemoMod 已就绪",
                    },
                },
            },
        },
    })
end

local function start()
    registerMenu()
    log("loaded")
end

start()
