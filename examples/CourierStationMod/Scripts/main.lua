-- Opens the native courier station UI via a configurable hotkey and optionally makes every station free.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "CourierStationMod"
local MOD_TITLE = "驿站快捷与免费"
local MENU_ORDER = 30

local TABLE_PATH = "/Game/JH/Tables/CourierStation.CourierStation"
local MAX_APPLY_ATTEMPTS = 120
local RETRY_INTERVAL_MS = 1000

local config = {
    hotkeyEnabled = true,
    hotkey = "F2",
    freeTravel = true,
}

local state = {
    applyAttempts = 0,
    originalPrices = {},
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

local function findCourierTable()
    local dt = StaticFindObject(TABLE_PATH)
    if isValid(dt) then
        return dt
    end
    local ok, loaded = pcall(LoadAsset, TABLE_PATH)
    if ok and isValid(loaded) then
        return loaded
    end
    return nil
end

local function applyCourierPrices()
    local ok, result = pcall(function()
        local dt = findCourierTable()
        if not dt then
            return false
        end

        local rows = 0
        local changed = 0
        dt:ForEachRow(function(name, row)
            rows = rows + 1
            local key = tostring(name)
            if state.originalPrices[key] == nil then
                state.originalPrices[key] = row.Price
            end
            local targetPrice = config.freeTravel and 0 or (state.originalPrices[key] or row.Price)
            if row.Price ~= targetPrice then
                row.Price = targetPrice
                changed = changed + 1
            end
        end)

        if changed > 0 then
            log(string.format("%s price on %d/%d courier stations", config.freeTravel and "zeroed" or "restored", changed, rows))
        end
        return true
    end)

    if not ok then
        log("applyCourierPrices error: " .. tostring(result))
        return false
    end
    return result
end

local function applyWhenReady()
    ExecuteInGameThread(function()
        if applyCourierPrices() then
            return
        end
        state.applyAttempts = state.applyAttempts + 1
        if state.applyAttempts <= MAX_APPLY_ATTEMPTS then
            ExecuteWithDelay(RETRY_INTERVAL_MS, applyWhenReady)
        end
    end)
end

local function openCourierUI()
    local ok, err = pcall(function()
        applyCourierPrices()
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

local function installHooks()
    -- Fallback to static F2 keybind only when ModManagerCore is not installed.
    if not ModCore then
        if not IsKeyBindRegistered(Key.F2) then
            RegisterKeyBind(Key.F2, function()
                ExecuteInGameThread(openCourierUI)
            end)
            log("fallback F2 keybind registered")
        end
    end

    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
    end, function()
        state.applyAttempts = 0
        applyWhenReady()
    end)
end

local function registerMenu()
    if not ModCore then
        return
    end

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
                            applyCourierPrices()
                        end,
                    },
                    {
                        type = "button",
                        key = "open_now",
                        label = "打开驿站面板",
                        onClick = function()
                            openCourierUI()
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
    installHooks()
    applyWhenReady()
    log("loaded")
end

start()
