-- Restores the party's health, mana and stamina upon entering a safe settlement
-- (city, town, village, sect or manor), matching the effect of resting at an inn.

local TownMaps = require("town_maps")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "TownAutoHealMod"
local MOD_TITLE = "进城自动回满"
local MENU_ORDER = 20

local HEAL_INITIAL_DELAY_MS = 800
local HEAL_RETRY_DELAY_MS = 500
local MAX_HEAL_RETRIES = 20
local SAVE_LOAD_SUPPRESS_SECS = 10

local TRIGGER_CROSS_ZONE = "跨区进入城镇"
local TRIGGER_OVERWORLD_ONLY = "仅大地图进入"

local KNOWN_OVERWORLD_LEVELS = {
    LV_World = true,
    LV_World_2 = true,
}

local NON_GAMEPLAY_LEVELS = {
    [""] = true,
    LV_NewGame = true,
    LV_00_P = true,
    LV_01_P = true,
    LV_110_P = true,
    LV_111_P = true,
}

local config = {
    enabled = true,
    triggerMode = TRIGGER_CROSS_ZONE,
}

local state = {
    healTicket = 0,
    saveHooksRegistered = false,
    saveLoadSuppressUntil = 0,
    saveLoadFromMap = "",
}

-- townEntryByLevel: persistent levels that represent entering a settlement.
-- zoneByLevel: includes both main levels and indoor/sub-levels of the same settlement
-- so transitions inside the same settlement (e.g. exiting an inn room) never re-trigger.
local townEntryByLevel = {}
local zoneByLevel = {}
for name, entry in pairs(TownMaps) do
    for _, level in ipairs(entry.levels or {}) do
        townEntryByLevel[level] = name
        zoneByLevel[level] = name
    end
    for _, sublevel in ipairs(entry.sublevels or {}) do
        zoneByLevel[sublevel] = name
    end
end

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

local function getManagerFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    return isValid(lib) and lib or nil
end

local function getTeamManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetTeamManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function isOverworldMap(level)
    if not level or level == "" then
        return false
    end
    if KNOWN_OVERWORLD_LEVELS[level] then
        return true
    end
    local lib = getManagerFuncLib()
    if not lib then
        return false
    end
    local ok, res = pcall(function()
        local mapRes = lib:GetMapResManager()
        if isValid(mapRes) then
            return mapRes:IsWorldMap(level)
        end
        return false
    end)
    return ok and res == true
end

local function isNonGameplayMap(level)
    return level == nil or NON_GAMEPLAY_LEVELS[level] == true
end

local function isSameSettlement(oldMap, newMap)
    local oldZone = oldMap and zoneByLevel[oldMap] or nil
    local newZone = newMap and zoneByLevel[newMap] or nil
    return oldZone ~= nil and oldZone == newZone
end

local function fillAttribute(current, maxAttr)
    if not current or not maxAttr then
        return false
    end
    local maxValue = maxAttr.CurrentValue
    if not maxValue or maxValue <= 0.0001 then
        maxValue = maxAttr.BaseValue or 0
    end
    if maxValue < 0 then
        maxValue = 0
    end
    current.BaseValue = maxValue
    current.CurrentValue = maxValue
    return true
end

local function healMember(info)
    if not isValid(info) then
        return false
    end

    local attr = nil
    local okProp, propAttr = pcall(function()
        return info.AttributeSet
    end)
    if okProp and isValid(propAttr) then
        attr = propAttr
    else
        local okGet, getAttr = pcall(function()
            return info:GetAttributeSet()
        end)
        if okGet and isValid(getAttr) then
            attr = getAttr
        end
    end
    if not attr then
        return false
    end

    local ok, err = pcall(function()
        fillAttribute(attr.Health, attr.MaxHealth)
        fillAttribute(attr.Mana, attr.MaxMana)
        fillAttribute(attr.JingLi, attr.MaxJingLi)
    end)
    if not ok then
        log("heal error: " .. tostring(err))
        return false
    end
    return true
end

local function restoreParty()
    local mgr = getTeamManager()
    if not mgr then
        return false
    end

    local nativeOk, nativeErr = pcall(function()
        mgr:HealthTeam()
    end)
    if not nativeOk then
        log("HealthTeam error: " .. tostring(nativeErr))
    end

    local seen = {}
    local healed = 0
    local function healArray(arr)
        if not arr or not arr.ForEach then
            return
        end
        arr:ForEach(function(_, itemParam)
            local info = itemParam:get()
            if isValid(info) then
                local addr = info:GetAddress()
                if not seen[addr] then
                    seen[addr] = true
                    if healMember(info) then
                        healed = healed + 1
                    end
                end
            end
        end)
    end

    local ok, err = pcall(function()
        healArray(mgr.TeamInfos)
        healArray(mgr.FightTeamInfos)
    end)
    if not ok then
        log("restore error: " .. tostring(err))
        return false
    end
    if healed == 0 and not nativeOk then
        return false
    end

    log(string.format("restored health/mana/stamina for %d member(s)", healed))
    ModCore.UI.Notify("进城已自动恢复<color=#E67244>气血</color>、<color=#55A1C3>真气</color>与<color=#529F59>精力</color>")
    return true
end

local function attemptHeal(level, attempt)
    local ticket = state.healTicket
    local delayMs = (attempt == 0) and HEAL_INITIAL_DELAY_MS or HEAL_RETRY_DELAY_MS
    ExecuteWithDelay(delayMs, function()
        ExecuteInGameThread(function()
            if ticket ~= state.healTicket or ModCore.Game.GetCurrentMap() ~= level then
                return
            end
            if not ModCore.Game.IsInScene() or ModCore.Game.IsFighting() then
                if attempt < MAX_HEAL_RETRIES then
                    attemptHeal(level, attempt + 1)
                end
                return
            end
            if not restoreParty() and attempt < MAX_HEAL_RETRIES then
                attemptHeal(level, attempt + 1)
            end
        end)
    end)
end

local function markSaveLoading()
    state.saveLoadSuppressUntil = os.clock() + SAVE_LOAD_SUPPRESS_SECS
    state.saveLoadFromMap = ModCore.Game.GetCurrentMap()
end

local function installSaveLoadHooks()
    if state.saveHooksRegistered then
        return
    end
    local ok1 = pcall(RegisterHook, "/Script/JH.SaveManager:LoadSlot", markSaveLoading)
    local ok2 = pcall(RegisterHook, "/Script/JH.SaveManager:LoadSaveData", markSaveLoading)
    if ok1 or ok2 then
        state.saveHooksRegistered = true
    end
end

local function shouldTriggerHeal(newMap, oldMap)
    local townName = townEntryByLevel[newMap]
    if not townName then
        return nil
    end
    if isNonGameplayMap(oldMap) then
        return nil
    end
    if isSameSettlement(oldMap, newMap) then
        return nil
    end
    if config.triggerMode == TRIGGER_OVERWORLD_ONLY and not isOverworldMap(oldMap) then
        return nil
    end
    return townName
end

local function registerEvents()
    ModCore.Game.OnReady(function()
        installSaveLoadHooks()
    end)

    -- Clear same-map reload suppression once the reloaded level finishes ClientRestart.
    ModCore.Game.OnSaveLoaded(function(currentMap)
        if state.saveLoadSuppressUntil > os.clock()
            and currentMap ~= ""
            and currentMap == state.saveLoadFromMap
        then
            state.saveLoadSuppressUntil = 0
            state.saveLoadFromMap = ""
        end
    end)

    ModCore.Game.OnMapChanged(function(newMap, oldMap)
        -- Cancel any pending heal from a previous transition.
        state.healTicket = state.healTicket + 1

        if isNonGameplayMap(oldMap) then
            state.saveLoadSuppressUntil = 0
            state.saveLoadFromMap = ""
            return
        end

        if state.saveLoadSuppressUntil > os.clock() then
            state.saveLoadSuppressUntil = 0
            state.saveLoadFromMap = ""
            log(string.format("skipped save load transition: %s -> %s", tostring(oldMap), tostring(newMap)))
            return
        end

        if not config.enabled then
            return
        end

        local townName = shouldTriggerHeal(newMap, oldMap)
        if townName then
            log(string.format("entered %s from %s (%s) -> healing", townName, tostring(oldMap), config.triggerMode))
            attemptHeal(newMap, 0)
        end
    end)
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
                        key = "enabled",
                        label = "启用进城自动回满",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            ModCore.Menu.SetEnabled(MOD_ID, "trigger_mode", config.enabled)
                        end,
                    },
                    {
                        type = "select",
                        key = "trigger_mode",
                        label = "触发条件",
                        options = { TRIGGER_CROSS_ZONE, TRIGGER_OVERWORLD_ONLY },
                        default = config.triggerMode,
                        onChange = function(val)
                            config.triggerMode = tostring(val)
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    local savedMode = tostring(ModCore.Menu.Get(MOD_ID, "trigger_mode") or TRIGGER_CROSS_ZONE)
    if savedMode ~= TRIGGER_CROSS_ZONE and savedMode ~= TRIGGER_OVERWORLD_ONLY then
        savedMode = TRIGGER_CROSS_ZONE
    end
    config.triggerMode = savedMode
    ModCore.Menu.SetEnabled(MOD_ID, "trigger_mode", config.enabled)
end

local function start()
    registerMenu()
    registerEvents()
    log("loaded")
end

start()
