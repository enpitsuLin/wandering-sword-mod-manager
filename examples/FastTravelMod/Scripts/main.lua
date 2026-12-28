-- Replaces the native World Map preview (Tab / HUD / Gamepad map shortcut) with the
-- Courier Station fast-travel UI and optionally makes every courier station free.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "FastTravelMod"
local MOD_TITLE = "随地免费传送"
local MENU_ORDER = 30

local TABLE_PATH = "/Game/JH/Tables/CourierStation.CourierStation"

local config = {
    replaceWorldMap = true,
    freeTravel = true,
}

local state = {
    pricePatchId = nil,
    hooksInstalled = false,
    converting = false,
    hookedViewClasses = {},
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

local function syncFreeTravelPatch()
    if config.freeTravel then
        if not state.pricePatchId then
            state.pricePatchId = ModCore.Table.Patch(TABLE_PATH, { Price = 0 })
            log("free courier travel patch enabled")
        end
    elseif state.pricePatchId then
        ModCore.Table.Restore(state.pricePatchId)
        state.pricePatchId = nil
        log("free courier travel patch restored")
    end
end

local function findWorldMapVM()
    for _, clsName in ipairs({ "JHNeoUIWorldMapVM", "JHNeoUICVM_WorldMap" }) do
        local ok, vm = pcall(FindFirstOf, clsName)
        if ok and isValid(vm) then
            return vm
        end
    end
    return nil
end

local function isWorldMapPreviewOpen(vm)
    if not isValid(vm) then
        return false
    end
    local okVis, visible = pcall(function()
        return vm:GetModuleVisibility()
    end)
    if not okVis or visible ~= true then
        return false
    end
    local okMode, isCourier = pcall(function()
        return vm:GetIsCourierStationMode()
    end)
    if not okMode then
        return false
    end
    return isCourier == false
end

local function convertWorldMapToCourier(source)
    if not config.replaceWorldMap or state.converting then
        return
    end

    local vm = findWorldMapVM()
    if not isWorldMapPreviewOpen(vm) then
        return
    end

    state.converting = true
    local ok, err = pcall(function()
        local subsystem = StaticFindObject("/Script/JH.Default__JHNeoUISubsystem")
        if not isValid(subsystem) then
            log("JHNeoUISubsystem not found")
            return
        end

        subsystem:OpenCourierStation(0)

        -- Fallback: if OpenCourierStation did not switch an already-visible WorldMap VM in place,
        -- hide it once and re-open cleanly in Courier Station mode.
        local okMode, isCourier = pcall(function()
            return vm:GetIsCourierStationMode()
        end)
        local okVis, visible = pcall(function()
            return vm:GetModuleVisibility()
        end)
        if not (okMode and isCourier == true and okVis and visible == true) then
            pcall(function()
                vm:Hide()
            end)
            subsystem:OpenCourierStation(0)
        end

        log("switched WorldMap preview to CourierStation (" .. tostring(source) .. ")")
    end)
    state.converting = false

    if not ok then
        log("convertWorldMapToCourier error: " .. tostring(err))
    end
end

local function hookViewVisualShow(viewObj)
    if not isValid(viewObj) then
        return
    end

    local okCls, cls = pcall(function()
        return viewObj:GetClass()
    end)
    if not okCls or not isValid(cls) then
        return
    end

    local okName, fullName = pcall(function()
        return cls:GetFullName()
    end)
    if not okName or type(fullName) ~= "string" then
        return
    end

    -- Extract "/Game/.../BPMV_JHNeoUIWorldMap3.BPMV_JHNeoUIWorldMap3_C" from "WidgetBlueprintGeneratedClass /Game/..."
    local classPath = fullName:match("%s+(/%S+)$") or fullName
    if state.hookedViewClasses[classPath] then
        return
    end

    local fnPath = classPath .. ":EVT_VisualShow"
    -- EVT_VisualShow is a Blueprint script event, so UE4SS invokes the 2nd parameter only.
    local okHook, errHook = pcall(RegisterHook, fnPath, function()
        ExecuteInGameThread(function()
            convertWorldMapToCourier("EVT_VisualShow")
        end)
    end)
    if okHook then
        state.hookedViewClasses[classPath] = true
        log("hooked " .. fnPath)
    else
        log("hook skipped " .. fnPath .. ": " .. tostring(errHook))
    end
end

local function registerPostHookSafe(funcPath, sourceLabel)
    local ok, err = pcall(RegisterHook, funcPath, function()
    end, function()
        convertWorldMapToCourier(sourceLabel)
    end)
    if ok then
        log("hooked " .. funcPath)
    else
        log("hook skipped " .. funcPath .. ": " .. tostring(err))
    end
end

local function installHooks()
    if state.hooksInstalled then
        return
    end
    state.hooksInstalled = true

    -- Native UFunction hooks (covers HUD button & Blueprint calls)
    registerPostHookSafe("/Script/JH.JHNeoUIHUDBottomBtns:HandleBtn_WorldMap", "HandleBtn_WorldMap")
    registerPostHookSafe("/Script/JH.JHNeoUISubsystem:OpenWorldMap", "OpenWorldMap")

    -- Hook EVT_VisualShow on any already-created WorldMap view (covers Tab & Gamepad direct C++ input bindings)
    local okList, existingViews = pcall(FindAllOf, "JHNeoUIWorldMapViewBase")
    if okList and existingViews then
        for _, view in ipairs(existingViews) do
            hookViewVisualShow(view)
        end
    end

    -- Also hook lazily constructed WorldMap views on first open
    pcall(NotifyOnNewObject, "/Script/JH.JHNeoUIWorldMapViewBase", function(newView)
        ExecuteInGameThread(function()
            hookViewVisualShow(newView)
            convertWorldMapToCourier("FirstShow")
        end)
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
                        key = "replace_world_map",
                        label = "替换大地图预览为驿站传送",
                        default = config.replaceWorldMap,
                        onChange = function(val)
                            config.replaceWorldMap = val == true
                        end,
                    },
                    {
                        type = "toggle",
                        key = "free_travel",
                        label = "驿站免费传送",
                        default = config.freeTravel,
                        onChange = function(val)
                            config.freeTravel = val == true
                            syncFreeTravelPatch()
                        end,
                    },
                },
            },
        },
    })

    config.replaceWorldMap = ModCore.Menu.Get(MOD_ID, "replace_world_map") ~= false
    config.freeTravel = ModCore.Menu.Get(MOD_ID, "free_travel") ~= false
end

local function start()
    registerMenu()
    syncFreeTravelPatch()
    ModCore.Game.OnReady(installHooks)
    log("loaded")
end

start()
