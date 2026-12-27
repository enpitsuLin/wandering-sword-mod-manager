-- Opens the native courier station UI via F2 and optionally makes every station free.

local MOD_ID = "CourierStationMod"
local MOD_TITLE = "驿站快捷与免费"
local MENU_ORDER = 30

local TABLE_PATH = "/Game/JH/Tables/CourierStation.CourierStation"
local MAX_APPLY_ATTEMPTS = 120
local RETRY_INTERVAL_MS = 1000

local config = {
    f2Enabled = true,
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
    if not IsKeyBindRegistered(Key.F2) then
        RegisterKeyBind(Key.F2, function()
            if not config.f2Enabled then
                return
            end
            ExecuteInGameThread(openCourierUI)
        end)
        log("F2 keybind registered")
    else
        log("F2 already registered, skipped")
    end

    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
    end, function()
        state.applyAttempts = 0
        applyWhenReady()
    end)
end

local function registerMenu()
    if not ModMenu then
        return
    end

    ModMenu.Register({
        id = MOD_ID,
        title = MOD_TITLE,
        order = MENU_ORDER,
        sections = {
            {
                title = MOD_TITLE,
                items = {
                    {
                        type = "toggle",
                        key = "f2_enabled",
                        label = "启用 F2 快捷打开驿站",
                        default = config.f2Enabled,
                        onChange = function(val)
                            config.f2Enabled = val == true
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

    config.f2Enabled = ModMenu.Get(MOD_ID, "f2_enabled") ~= false
    config.freeTravel = ModMenu.Get(MOD_ID, "free_travel") ~= false
end

local function start()
    registerMenu()
    installHooks()
    applyWhenReady()
    log("loaded")
end

start()
