-- Triggers the game's built-in auto-save after transitioning to a new scene map.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "AutoSaveMod"
local MOD_TITLE = "过图自动存档"
local MENU_ORDER = 40

local config = {
    enabled = true,
}

local state = {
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

local function tryAutoSave()
    if not ModCore.Game.CanSafelyInteract() then
        log("auto save skipped: game state not safe")
        return false
    end

    local managerFuncLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if not isValid(managerFuncLib) then
        return false
    end

    local saveManager = managerFuncLib:GetSaveManager()
    if isValid(saveManager) then
        saveManager:AutoSave()
        log("auto save succeeded")
        ModCore.UI.Announce("过图<color=gold>自动存档</color>成功")
        return true
    end
    return false
end

local function registerEvents()
    ModCore.Game.OnMapChanged(function(newMap)
        if not config.enabled then
            return
        end
        if newMap ~= "" and not string.find(newMap, "NewGame", 1, true) then
            state.pendingSave = true
        end
    end)

    ModCore.Game.OnSceneEntered(function()
        if not config.enabled then
            state.pendingSave = false
            return
        end
        if state.pendingSave then
            state.pendingSave = false
            tryAutoSave()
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
                        label = "启用过图自动存档",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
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
    registerEvents()
    log("loaded")
end

start()
