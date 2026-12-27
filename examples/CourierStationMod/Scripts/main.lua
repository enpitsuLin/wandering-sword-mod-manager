-- Opens the native courier station UI via a configurable hotkey and optionally makes every station free.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "CourierStationMod"
local MOD_TITLE = "驿站快捷与免费"
local MENU_ORDER = 30

local TABLE_PATH = "/Game/JH/Tables/CourierStation.CourierStation"

local config = {
    hotkeyEnabled = true,
    hotkey = "F2",
    freeTravel = true,
}

local state = {
    pricePatchId = nil,
}

local function log(message)
    print(string.format("[%s] %s\n", MOD_ID, tostring(message)))
end

local function isValid(obj)
    if obj == nil then
        return false
    end
    local ok, valid = pcall(function()
        return obj:IsValid()
    end)
    return ok and valid
end

local function syncFreeTravelPatch()
    if config.freeTravel then
        if not state.pricePatchId then
            state.pricePatchId = ModCore.Table.Patch(TABLE_PATH, { Price = 0 })
            log("free courier travel patch enabled")
        end
    elseif state.pricePatchId then
        ModCore.Table.Restore(state.pricePatchId)
        state.pricePatchId = nil
        log("free courier travel patch restored")
    end
end

local function openCourierUI()
    local ok, err = pcall(function()
        local subsystem = StaticFindObject("/Script/JH.Default__JHNeoUISubsystem")
        if isValid(subsystem) then
            subsystem:OpenCourierStation(0)
            log("OpenCourierStation(0) called")
        else
            log("JHNeoUISubsystem not found")
        end
    end)
    if not ok then
        log("openCourierUI error: " .. tostring(err))
    end
end

local function registerMenu()
    ModCore.Menu.Register({
        id = MOD_ID,
        title = MOD_TITLE,
        order = MENU_ORDER,
        sections = {
            {
                title = MOD_TITLE,
                items = {
                    {
                        type = "toggle",
                        key = "hotkey_enabled",
                        label = "启用快捷打开驿站",
                        default = config.hotkeyEnabled,
                        onChange = function(val)
                            config.hotkeyEnabled = val == true
                            ModCore.Menu.SetEnabled(MOD_ID, "open_hotkey", config.hotkeyEnabled)
                        end,
                    },
                    {
                        type = "keybind",
                        key = "open_hotkey",
                        label = "快捷打开驿站按键",
                        default = config.hotkey,
                        onChange = function(newKey)
                            config.hotkey = tostring(newKey or "")
                            log("hotkey changed to: " .. (config.hotkey ~= "" and config.hotkey or "unbound"))
                        end,
                        onPress = function()
                            if config.hotkeyEnabled then
                                openCourierUI()
                            end
                        end,
                    },
                    {
                        type = "toggle",
                        key = "free_travel",
                        label = "驿站免费传送",
                        default = config.freeTravel,
                        onChange = function(val)
                            config.freeTravel = val == true
                            syncFreeTravelPatch()
                        end,
                    },
                },
            },
        },
    })

    config.hotkeyEnabled = ModCore.Menu.Get(MOD_ID, "hotkey_enabled") ~= false
    config.hotkey = tostring(ModCore.Menu.Get(MOD_ID, "open_hotkey") or "F2")
    config.freeTravel = ModCore.Menu.Get(MOD_ID, "free_travel") ~= false
    ModCore.Menu.SetEnabled(MOD_ID, "open_hotkey", config.hotkeyEnabled)
end

local function start()
    registerMenu()
    syncFreeTravelPatch()
    log("loaded")
end

start()
