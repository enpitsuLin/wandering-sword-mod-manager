-- F2 opens the game's native courier station UI and makes every courier station free.

local MOD_NAME = "CourierStationF2Mod"
local TABLE_PATH = "/Game/JH/Tables/CourierStation.CourierStation"
local f2Enabled = true
local freeTravelEnabled = true
local originalPrices = {}

local function log(msg)
    print(string.format("[%s] %s\n", MOD_NAME, tostring(msg)))
end

-- Must be called from the game thread (LoadAsset requirement).
local function findCourierTable()
    local dt = StaticFindObject(TABLE_PATH)
    if dt and dt:IsValid() then
        return dt
    end
    local ok, loaded = pcall(LoadAsset, TABLE_PATH)
    if ok and loaded and loaded:IsValid() then
        return loaded
    end
    return nil
end

-- Apply free travel (Price = 0) or restore original prices on CourierStation.CourierStation.
-- Returns true when the table was found and processed.
local function applyCourierPrices()
    local ok, result = pcall(function()
        local dt = findCourierTable()
        if not dt then
            return false
        end

        local rows, changed = 0, 0
        dt:ForEachRow(function(name, row)
            rows = rows + 1
            local key = tostring(name)
            if originalPrices[key] == nil then
                originalPrices[key] = row.Price
            end
            local targetPrice = freeTravelEnabled and 0 or (originalPrices[key] or row.Price)
            if row.Price ~= targetPrice then
                row.Price = targetPrice
                changed = changed + 1
            end
        end)

        if changed > 0 then
            log(string.format("%s Price on %d/%d courier stations", freeTravelEnabled and "zeroed" or "restored", changed, rows))
        end
        return true
    end)

    if not ok then
        log("applyCourierPrices error: " .. tostring(result))
        return false
    end
    return result
end

local applyAttempts = 0
local function applyWhenReady()
    ExecuteInGameThread(function()
        if applyCourierPrices() then
            return
        end
        applyAttempts = applyAttempts + 1
        if applyAttempts <= 120 then
            ExecuteWithDelay(1000, applyWhenReady)
        end
    end)
end

local function openCourierUI()
    local ok, err = pcall(function()
        applyCourierPrices()

        local jh = StaticFindObject("/Script/JH.Default__JHNeoUISubsystem")
        if jh and jh:IsValid() then
            jh:OpenCourierStation(0)
            log("OpenCourierStation(0) called")
        else
            log("JHNeoUISubsystem not found")
        end
    end)
    if not ok then
        log("error: " .. tostring(err))
    end
end

if ModMenu then
    ModMenu.Register({
        id = MOD_NAME,
        title = "驿站快捷与免费",
        order = 30,
        sections = {
            {
                title = "驿站快捷与免费（CourierStationF2Mod）",
                items = {
                    {
                        type = "toggle",
                        key = "f2_enabled",
                        label = "启用 F2 快捷打开驿站",
                        default = true,
                        onChange = function(val)
                            f2Enabled = val == true
                        end,
                    },
                    {
                        type = "toggle",
                        key = "free_travel",
                        label = "驿站免费传送",
                        default = true,
                        onChange = function(val)
                            freeTravelEnabled = val == true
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
    f2Enabled = ModMenu.Get(MOD_NAME, "f2_enabled") ~= false
    freeTravelEnabled = ModMenu.Get(MOD_NAME, "free_travel") ~= false
end

if not IsKeyBindRegistered(Key.F2) then
    RegisterKeyBind(Key.F2, function()
        if not f2Enabled then
            return
        end
        ExecuteInGameThread(openCourierUI)
    end)
    log("F2 keybind registered")
else
    log("F2 already registered, skipped")
end

-- Re-apply after loading a save / respawning the player.
RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
end, function()
    applyAttempts = 0
    applyWhenReady()
end)

applyWhenReady()
