-- Restores the party's health, mana and stamina upon entering a town/village,
-- matching the effect of resting at an inn.

local TownMaps = require("town_maps")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "TownAutoHealMod"
local MOD_TITLE = "进城自动回满"
local MENU_ORDER = 20

local OVERWORLD_LEVEL = "LV_World"
local HEAL_DELAY_MS = 1200
local MAX_HEAL_RETRIES = 10

local TRIGGER_OVERWORLD_ONLY = "仅大地图进入"
local TRIGGER_ANY_ENTRY = "所有进入城镇"

local config = {
    enabled = true,
    triggerMode = TRIGGER_OVERWORLD_ONLY,
}

local state = {
    healTicket = 0,
}

local townLevels = {}
for name, levels in pairs(TownMaps) do
    for _, level in ipairs(levels) do
        townLevels[level] = name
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

local function getTeamManager()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if not isValid(lib) then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetTeamManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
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
    ExecuteWithDelay(HEAL_DELAY_MS, function()
        ExecuteInGameThread(function()
            if ticket ~= state.healTicket or ModCore.Game.GetCurrentMap() ~= level then
                return
            end
            if ModCore.Game.IsFighting() then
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

local function registerEvents()
    ModCore.Game.OnMapChanged(function(newMap, oldMap)
        if not config.enabled then
            return
        end
        local shouldTrigger = (config.triggerMode == TRIGGER_ANY_ENTRY) or (oldMap == OVERWORLD_LEVEL)
        local townName = shouldTrigger and townLevels[newMap] or nil
        if townName then
            state.healTicket = state.healTicket + 1
            log(string.format("entered %s (%s) -> healing", townName, config.triggerMode))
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
                        options = { TRIGGER_OVERWORLD_ONLY, TRIGGER_ANY_ENTRY },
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
    config.triggerMode = tostring(ModCore.Menu.Get(MOD_ID, "trigger_mode") or TRIGGER_OVERWORLD_ONLY)
    ModCore.Menu.SetEnabled(MOD_ID, "trigger_mode", config.enabled)
end

local function start()
    registerMenu()
    registerEvents()
    log("loaded")
end

start()
