-- Restores the party's health, mana and stamina when entering a town/village
-- from the overworld map (LV_World), matching the effect of resting at an inn.

local MOD_NAME = "TownAutoHealMod"
local UEHelpers = require("UEHelpers")
local TownMaps = require("town_maps")

local OVERWORLD_LEVEL = "LV_World"
local POLL_INTERVAL_MS = 500
local HEAL_DELAY_MS = 1200
local MAX_HEAL_RETRIES = 10
local modEnabled = true
local triggerMode = "仅大地图进入"

-- Build level -> town name lookup.
local TownLevels = {}
for name, levels in pairs(TownMaps) do
    for _, level in ipairs(levels) do
        TownLevels[level] = name
    end
end

local function log(msg)
    print(string.format("[%s] %s\n", MOD_NAME, tostring(msg)))
end

local function isLive(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid
end

local function getCurrentLevel()
    local ok, level = pcall(function()
        local pawn = UEHelpers.GetPlayer()
        if not isLive(pawn) then return nil end
        local full = pawn:GetFullName()
        if not full then return nil end
        return full:match("%.([%w_]+):PersistentLevel") or full:match("([%w_]+):PersistentLevel")
    end)
    if ok then return level end
    return nil
end

local function getManagerFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if isLive(lib) then return lib end
    return nil
end

local function getTeamManager()
    local lib = getManagerFuncLib()
    if not lib then return nil end
    local ok, mgr = pcall(function() return lib:GetTeamManager() end)
    if ok and isLive(mgr) then return mgr end
    return nil
end

local function isFighting()
    local lib = getManagerFuncLib()
    if not lib then return false end
    local ok, result = pcall(function() return lib:IsFighting() end)
    return ok and result == true
end

-- Sets both BaseValue and CurrentValue of a FGameplayAttributeData to its max.
local function fillAttr(current, max)
    if not current or not max then return false end
    local maxValue = max.CurrentValue
    if not maxValue or maxValue <= 0.0001 then
        maxValue = max.BaseValue or 0
    end
    if maxValue < 0 then maxValue = 0 end
    current.BaseValue = maxValue
    current.CurrentValue = maxValue
    return true
end

local function healTeamInfo(info)
    if not isLive(info) then return false end

    local attr = nil
    local okProp, propAttr = pcall(function() return info.AttributeSet end)
    if okProp and isLive(propAttr) then
        attr = propAttr
    else
        local okGet, getAttr = pcall(function() return info:GetAttributeSet() end)
        if okGet and isLive(getAttr) then attr = getAttr end
    end
    if not attr then return false end

    local ok, err = pcall(function()
        fillAttr(attr.Health, attr.MaxHealth)
        fillAttr(attr.Mana, attr.MaxMana)
        fillAttr(attr.JingLi, attr.MaxJingLi)
    end)
    if not ok then
        log("heal error: " .. tostring(err))
        return false
    end
    return true
end

local function restoreParty()
    local mgr = getTeamManager()
    if not mgr then return false end

    -- Mirror the inn-rest flow: TeamManager:HealthTeam() restores the whole
    -- party, then make sure stamina is topped up as well.
    local nativeOk, nativeErr = pcall(function()
        mgr:HealthTeam()
    end)
    if not nativeOk then
        log("HealthTeam error: " .. tostring(nativeErr))
    end

    local seen, healed = {}, 0
    local function healArray(arr)
        if not arr or not arr.ForEach then return end
        arr:ForEach(function(_, itemParam)
            local info = itemParam:get()
            if isLive(info) then
                local addr = info:GetAddress()
                if not seen[addr] then
                    seen[addr] = true
                    if healTeamInfo(info) then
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
    if healed == 0 and not nativeOk then return false end
    log(string.format("restored health/mana/stamina for %d member(s)", healed))
    return true
end

local healTicket = 0

local function attemptHeal(level, attempt)
    local ticket = healTicket
    ExecuteWithDelay(HEAL_DELAY_MS, function()
        ExecuteInGameThread(function()
            if ticket ~= healTicket then return end
            if getCurrentLevel() ~= level then return end
            if isFighting() then
                if attempt < MAX_HEAL_RETRIES then
                    attemptHeal(level, attempt + 1)
                end
                return
            end
            if not restoreParty() then
                if attempt < MAX_HEAL_RETRIES then
                    attemptHeal(level, attempt + 1)
                end
            end
        end)
    end)
end

local prevLevel = nil

local function tick()
    ExecuteInGameThread(function()
        local level = getCurrentLevel()
        if level and level ~= prevLevel then
            local from = prevLevel
            prevLevel = level

            if modEnabled then
                local shouldTrigger = (triggerMode == "所有进入城镇") or (from == OVERWORLD_LEVEL)
                if shouldTrigger then
                    local townName = TownLevels[level]
                    if townName then
                        healTicket = healTicket + 1
                        log(string.format("entered %s (%s) -> healing", townName, tostring(triggerMode)))
                        attemptHeal(level, 0)
                    end
                end
            end
        end
    end)
    ExecuteWithDelay(POLL_INTERVAL_MS, tick)
end

if ModMenu then
    ModMenu.Register({
        id = MOD_NAME,
        title = "进城自动回满",
        order = 20,
        sections = {
            {
                title = "进城自动回满（TownAutoHealMod）",
                items = {
                    {
                        type = "toggle",
                        key = "enabled",
                        label = "启用进城自动回满",
                        default = true,
                        onChange = function(val)
                            modEnabled = val == true
                            ModMenu.SetEnabled(MOD_NAME, "trigger_mode", modEnabled)
                        end,
                    },
                    {
                        type = "select",
                        key = "trigger_mode",
                        label = "触发条件",
                        options = { "仅大地图进入", "所有进入城镇" },
                        default = "仅大地图进入",
                        onChange = function(val)
                            triggerMode = tostring(val)
                        end,
                    },
                    {
                        type = "button",
                        key = "heal_now",
                        label = "立即回满全队状态",
                        onClick = function()
                            restoreParty()
                        end,
                    },
                },
            },
        },
    })
    modEnabled = ModMenu.Get(MOD_NAME, "enabled") ~= false
    triggerMode = tostring(ModMenu.Get(MOD_NAME, "trigger_mode") or "仅大地图进入")
    ModMenu.SetEnabled(MOD_NAME, "trigger_mode", modEnabled)
end

log("loaded")
tick()
