-- Example Lua mod demonstrating all ModMenu API controls provided by ModManagerCore.

local MOD_ID = "DemoMod"
local MOD_TITLE = "示例辅助插件"
local MENU_ORDER = 10

local function log(message)
    print(string.format("[%s] %s\n", MOD_ID, tostring(message)))
end

local function registerMenu()
    if not ModMenu then
        log("ModManagerCore not loaded, skipping menu registration")
        return
    end

    ModMenu.Register({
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
                            ModMenu.SetEnabled(MOD_ID, "reel_sensitivity", val)
                            ModMenu.SetInfo(MOD_ID, "status", "自动钓鱼已切换为：" .. (val and "开启" or "关闭"))
                        end,
                    },
                    {
                        type = "select",
                        key = "heal_mode",
                        label = "进城自动回满",
                        options = { "仅大地图进入", "所有传送", "关闭" },
                        default = "仅大地图进入",
                        onChange = function(val)
                            ModMenu.SetInfo(MOD_ID, "status", "回血策略已变更为：" .. tostring(val))
                        end,
                    },
                    {
                        type = "select",
                        key = "log_level",
                        label = "调试日志级别",
                        options = { "关闭", "仅错误", "详细日志" },
                        default = "仅错误",
                        locked = true,
                        onChange = function(val)
                            ModMenu.SetInfo(MOD_ID, "status", "日志级别：" .. tostring(val))
                        end,
                    },
                },
            },
            {
                title = "示例插件：参数与操作",
                items = {
                    {
                        type = "slider",
                        key = "reel_sensitivity",
                        label = "收竿灵敏度",
                        min = 0,
                        max = 100,
                        step = 5,
                        default = 70,
                        onChange = function(val)
                            ModMenu.SetInfo(MOD_ID, "status", string.format("收竿灵敏度已调整为 %d", val))
                        end,
                    },
                    {
                        type = "slider",
                        key = "cast_delay",
                        label = "甩竿延迟（秒）",
                        min = 0.0,
                        max = 3.0,
                        step = 0.1,
                        default = 0.5,
                        onChange = function(val)
                            ModMenu.SetInfo(MOD_ID, "status", string.format("甩竿延迟已调整为 %.2f 秒", val))
                        end,
                    },
                    {
                        type = "button",
                        key = "btn_inspect",
                        label = "读取当前配置",
                        onClick = function()
                            local summary = string.format(
                                "钓鱼=%s / 回血=%s / 灵敏度=%s / 延迟=%.2f",
                                tostring(ModMenu.Get(MOD_ID, "auto_fishing")),
                                tostring(ModMenu.Get(MOD_ID, "heal_mode")),
                                tostring(ModMenu.Get(MOD_ID, "reel_sensitivity")),
                                tonumber(ModMenu.Get(MOD_ID, "cast_delay")) or 0.0
                            )
                            ModMenu.SetInfo(MOD_ID, "status", summary)
                        end,
                    },
                    {
                        type = "button",
                        key = "btn_reset",
                        label = "恢复默认",
                        onClick = function()
                            ModMenu.Set(MOD_ID, "auto_fishing", true, true)
                            ModMenu.Set(MOD_ID, "heal_mode", "仅大地图进入", false)
                            ModMenu.Set(MOD_ID, "log_level", "仅错误", false)
                            ModMenu.Set(MOD_ID, "reel_sensitivity", 70, false)
                            ModMenu.Set(MOD_ID, "cast_delay", 0.5, false)
                            ModMenu.SetInfo(MOD_ID, "status", "已恢复全部示例配置默认值")
                        end,
                    },
                    {
                        type = "info",
                        key = "status",
                        label = "运行状态：",
                        value = "DemoMod 已就绪，配置变更会自动保存到 configs/DemoMod.json",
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
