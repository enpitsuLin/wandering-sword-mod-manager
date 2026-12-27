-- Plays a custom rooster sound effect while sleeping and resumes scene BGM afterwards.

local UEHelpers = require("UEHelpers")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "SleepSoundMod"
local MOD_TITLE = "睡眠音效"
local MENU_ORDER = 60

local SOUND_ASSET_PATH = "/Game/Mods/MusicMod/Rooster.Rooster"

local config = {
    enabled = true,
    volume = 0.2,
}

local state = {
    envFuncLib = nil,
    hooksInstalled = false,
    playedSleepSound = false,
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

local function installHooks()
    if state.hooksInstalled then
        return
    end
    state.envFuncLib = StaticFindObject("/Script/JH.Default__EnvironmentFuncLib")
    if not isValid(state.envFuncLib) then
        return
    end
    state.hooksInstalled = true

    RegisterHook("/Script/JH.JHNeoUISubsystem:HideAllForSleepSystem", function()
    end, function()
        if not config.enabled then
            return
        end

        local sound = StaticFindObject(SOUND_ASSET_PATH)
        local world = UEHelpers.GetWorld()
        local gameplayStatics = UEHelpers.GetGameplayStatics()
        if not isValid(sound) or not isValid(world) or not isValid(gameplayStatics) then
            return
        end

        state.envFuncLib:PauseBackgroundMusic(world, true)
        gameplayStatics:PlaySound2D(
            world,
            sound,
            config.volume,
            1,
            0,
            CreateInvalidObject(),
            CreateInvalidObject(),
            true
        )
        state.playedSleepSound = true
    end)
end

local function registerEvents()
    ModCore.Game.OnReady(installHooks)
    ModCore.Game.OnSceneEntered(function()
        if not state.playedSleepSound then
            return
        end
        state.playedSleepSound = false
        local world = UEHelpers.GetWorld()
        if isValid(world) and isValid(state.envFuncLib) then
            state.envFuncLib:PlayBackgroundMusic(world)
            log("background music resumed")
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
                        label = "启用睡眠鸡鸣音效",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            ModCore.Menu.SetEnabled(MOD_ID, "volume", config.enabled)
                        end,
                    },
                    {
                        type = "slider",
                        key = "volume",
                        label = "音效音量",
                        min = 0,
                        max = 100,
                        step = 5,
                        suffix = "%",
                        default = 20,
                        onChange = function(val)
                            config.volume = (tonumber(val) or 20) / 100.0
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.volume = (tonumber(ModCore.Menu.Get(MOD_ID, "volume")) or 20) / 100.0
    ModCore.Menu.SetEnabled(MOD_ID, "volume", config.enabled)
end

local function start()
    registerMenu()
    registerEvents()
    log("loaded")
end

start()
