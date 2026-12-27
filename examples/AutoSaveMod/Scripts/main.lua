-- Triggers the game's built-in auto-save after transitioning to a new scene map.

local UEHelpers = require("UEHelpers")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "AutoSaveMod"
local MOD_TITLE = "过图自动存档"
local MENU_ORDER = 40

local RETRY_INTERVAL_MS = 1000

local WORLD_STATE_SCENE = 1

local config = {
    enabled = true,
}

local state = {
    managerFuncLib = nil,
    pendingSave = false,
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

local function canSaveNow(gameInstance)
    if not isValid(gameInstance) then
        return false, "game instance invalid"
    end
    if gameInstance.WorldStateType ~= WORLD_STATE_SCENE then
        return false, "world state = " .. tostring(gameInstance.WorldStateType)
    end
    if gameInstance.bDisableInputMove then
        return false, "input move disabled"
    end
    if gameInstance.bIsFighting then
        return false, "fighting"
    end
    if gameInstance.bWorldMapOpening then
        return false, "world map opening"
    end
    return true, "ok"
end

local function tryAutoSave(showFeedback)
    if not isValid(state.managerFuncLib) then
        return false
    end
    local world = UEHelpers.GetWorld()
    local gameInstance = isValid(world) and world.OwningGameInstance or nil
    local ok, reason = canSaveNow(gameInstance)
    if not ok then
        log("auto save skipped: " .. tostring(reason))
        if showFeedback and ModCore then
            ModCore.UI.Toast("当前场景无法自动存档")
        end
        return false
    end

    local saveManager = state.managerFuncLib:GetSaveManager()
    if isValid(saveManager) then
        saveManager:AutoSave()
        log("auto save succeeded")
        if showFeedback and ModCore then
            ModCore.UI.Toast("自动存档成功")
        end
        return true
    end
    return false
end

local function installHooks()
    RegisterHook("/Script/JH.FightMapLoadingWidget:HandleShowSceneMapAnimalEnd", function()
    end, function()
        if not config.enabled then
            state.pendingSave = false
            return
        end
        if state.pendingSave then
            state.pendingSave = false
            tryAutoSave()
        end
    end)

    RegisterLoadMapPostHook(function(_, worldParam)
        if not config.enabled then
            return
        end
        local mapName = tostring(worldParam:get():GetFullName())
        if not string.find(mapName, "NewGame", 1, true) then
            state.pendingSave = true
        end
    end)
end

local function initWhenReady()
    state.managerFuncLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if not isValid(state.managerFuncLib) then
        ExecuteWithDelay(RETRY_INTERVAL_MS * 2, initWhenReady)
        return
    end
    installHooks()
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
                items = {
                    {
                        type = "toggle",
                        key = "enabled",
                        label = "启用过图自动存档",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                        end,
                    },
                    {
                        type = "button",
                        key = "save_now",
                        label = "立即自动存档",
                        onClick = function()
                            tryAutoSave(true)
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
end

local function start()
    registerMenu()
    waitForPlayerController(initWhenReady)
    log("loaded")
end

start()
