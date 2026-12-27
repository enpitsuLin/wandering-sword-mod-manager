-- On-demand UFunction call tracer for debugging Wandering Sword game logic.

local UEHelpers = require("UEHelpers")
local TraceTargets = require("trace_targets")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "DebugTraceMod"
local MOD_TITLE = "调试函数追踪"
local MENU_ORDER = 90

local RETRY_INTERVAL_MS = 1000

local config = {
    enabled = false,
}

local state = {
    ready = false,
    hooksInstalled = false,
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

local function installTraceHooks()
    if not config.enabled or state.hooksInstalled then
        return
    end
    state.hooksInstalled = true

    local excludeMap = {}
    for _, path in ipairs(TraceTargets.exclude or {}) do
        excludeMap[path] = true
    end

    local hookCount = 0
    local skipCount = 0
    for _, funcName in ipairs(TraceTargets.functions or {}) do
        if funcName and funcName ~= "" then
            if excludeMap[funcName] then
                skipCount = skipCount + 1
            else
                local ok, err = pcall(function()
                    RegisterHook(funcName, function()
                        if config.enabled then
                            log("trace hit: " .. funcName)
                        end
                    end)
                end)
                if ok then
                    hookCount = hookCount + 1
                else
                    log(string.format("hook failed: %s (%s)", funcName, tostring(err)))
                end
            end
        end
    end

    log(string.format("installed %d trace hooks (filtered %d)", hookCount, skipCount))
end

local function initWhenReady()
    local npcFuncLib = StaticFindObject("/Script/JH.Default__NPCFuncLib")
    if not isValid(npcFuncLib) then
        ExecuteWithDelay(RETRY_INTERVAL_MS * 2, initWhenReady)
        return
    end
    state.ready = true
    installTraceHooks()
end

local function waitForPlayerController(callback)
    local ok = pcall(function()
        return UEHelpers.GetPlayerController()
    end)
    if ok then
        callback()
        return
    end

    local preId, postId
    preId, postId = RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
        if preId and postId then
            UnregisterHook("/Script/Engine.PlayerController:ClientRestart", preId, postId)
        end
        ExecuteWithDelay(RETRY_INTERVAL_MS, callback)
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
                collapsed = true,
                items = {
                    {
                        type = "toggle",
                        key = "enabled",
                        label = "启用函数调用追踪（日志量大）",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            if config.enabled and state.ready then
                                installTraceHooks()
                            end
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") == true
end

local function start()
    registerMenu()
    waitForPlayerController(initWhenReady)
    log("loaded")
end

start()
