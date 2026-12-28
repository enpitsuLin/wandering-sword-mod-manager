-- Adds a 4x battle speed tier with matching native-style x4 button icons.
-- Supports both 3-step cycling (1x -> 2x -> 4x -> 1x) and direct 2x replacement (1x <-> 4x).

local UEHelpers = require("UEHelpers")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "BattleSpeedMod"
local MOD_TITLE = "战斗四倍速"
local MENU_ORDER = 70

local MODE_CYCLE = "三段循环 (1x → 2x → 4x)"
local MODE_REPLACE = "直接替换 (1x ↔ 4x)"

local SPEED_1X = 1.0
local SPEED_2X = 2.0
local SPEED_4X = 4.0

local VIS_VISIBLE = 0
local VIS_COLLAPSED = 1
local VIS_HIT_TEST_INVISIBLE = 3

local ALIGN_FILL = 0

local config = {
    enabled = true,
    switchMode = MODE_CYCLE,
    remember4x = true,
}

local state = {
    hooksInstalled = false,
    hookedViewClasses = {},
    internalCall = false,
    currentTier = 1,
    preferred4x = false,
    pendingPreTier = nil,
    usedFallbackDilation = false,
    normalIconPath = nil,
    hoverIconPath = nil,
    tex4xNormal = nil,
    tex4xHover = nil,
    -- Per-view overlay UImage state: [viewAddr] = { view=..., btn2=..., img=..., hovered=false, showing4x=false }
    overlayByView = {},
    hoverLoopStarted = false,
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

local function fileExists(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

local function trySetAssetDir(modDir)
    if type(modDir) ~= "string" or modDir == "" then
        return false
    end
    local norm = modDir:gsub("/", "\\"):gsub("\\+$", "")
    local pNormal = norm .. "\\assets\\beishuX400.png"
    local pHover = norm .. "\\assets\\beishuX401.png"
    if fileExists(pNormal) and fileExists(pHover) then
        state.normalIconPath = pNormal
        state.hoverIconPath = pHover
        log("resolved 4x icons in: " .. norm .. "\\assets")
        return true
    end
    return false
end

local function resolveAssetPaths()
    -- 1. Direct debug.getinfo(1, "S") (must NOT be wrapped in pcall, otherwise frame 1 is =[C])
    if debug and type(debug.getinfo) == "function" then
        local info = debug.getinfo(1, "S")
        local src = info and info.source or ""
        if src:sub(1, 1) == "@" then
            src = src:sub(2)
        end
        src = src:gsub("/", "\\")
        local scriptsDir = src:match("^(.*)\\[^\\]+$")
        local modDir = scriptsDir and scriptsDir:match("^(.*)\\[^\\]+$") or nil
        if trySetAssetDir(modDir) then
            return
        end
        for level = 2, 6 do
            local frame = debug.getinfo(level, "S")
            if not frame then
                break
            end
            local fsrc = frame.source or ""
            if fsrc:sub(1, 1) == "@" then
                fsrc = fsrc:sub(2):gsub("/", "\\")
                local sDir = fsrc:match("^(.*)\\[^\\]+$")
                local mDir = sDir and sDir:match("^(.*)\\[^\\]+$") or nil
                if trySetAssetDir(mDir) then
                    return
                end
            end
        end
    end

    -- 2. Fallback: scan package.path for our Mod directory
    if type(package) == "table" and type(package.path) == "string" then
        for entry in package.path:gmatch("[^;]+") do
            local cleaned = entry:gsub("/", "\\")
            local modDir = cleaned:match("^(.*\\Mods\\" .. MOD_ID .. ")\\")
            if trySetAssetDir(modDir) then
                return
            end
            local modsRoot = cleaned:match("^(.*\\Mods)\\")
            if modsRoot and trySetAssetDir(modsRoot .. "\\" .. MOD_ID) then
                return
            end
        end
    end

    -- 3. Relative path fallback from UE4SS working directory
    if trySetAssetDir("Mods\\" .. MOD_ID) then
        return
    end

    log("failed to resolve 4x icon paths")
end

local function getCurrentWorld()
    local mgrLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if isValid(mgrLib) then
        local ok, world = pcall(function()
            return mgrLib:GetCurrentWorld()
        end)
        if ok and isValid(world) then
            return world
        end
    end
    local world = UEHelpers.GetWorld()
    if isValid(world) then
        return world
    end
    return nil
end

local function isCurrentlyInFight()
    local mgrLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if isValid(mgrLib) then
        local ok, fighting = pcall(function()
            return mgrLib:IsFighting()
        end)
        if ok and fighting == true then
            return true
        end
    end
    if ModCore.Game.IsFighting() then
        return true
    end
    if ModCore.Game.GetWorldState() == 3 then
        return true
    end
    return false
end

local function getGameTimeManager()
    local mgrLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    if isValid(mgrLib) then
        local ok, gtm = pcall(function()
            return mgrLib:GetGameTimeManager()
        end)
        if ok and isValid(gtm) then
            return gtm
        end
    end
    local okFind, gtm = pcall(FindFirstOf, "GameTimeManager")
    if okFind and isValid(gtm) then
        return gtm
    end
    return nil
end

local function getCurrentFightDilation()
    local gtm = getGameTimeManager()
    if isValid(gtm) then
        local ok, val = pcall(function()
            return gtm:GetGameTimeDilationInFight()
        end)
        if ok and type(val) == "number" then
            return val
        end
    end
    return nil
end

local function getGlobalTimeDilation(world)
    local gs = UEHelpers.GetGameplayStatics()
    if isValid(gs) and isValid(world) then
        local ok, cur = pcall(function()
            return gs:GetGlobalTimeDilation(world)
        end)
        if ok and type(cur) == "number" then
            return cur
        end
    end
    return nil
end

local function applyFightSpeed(targetSpeed, bApply)
    local gtmAfter = nil
    local worldAfter = nil

    state.internalCall = true
    local ok, err = pcall(function()
        local gtm = getGameTimeManager()
        if isValid(gtm) then
            gtm:SetGameTimeDilationInFight(targetSpeed, bApply == true)
            local okG, vG = pcall(function()
                return gtm:GetGameTimeDilationInFight()
            end)
            if okG then
                gtmAfter = vG
            end
        end

        if bApply then
            local world = getCurrentWorld()
            local gs = UEHelpers.GetGameplayStatics()
            worldAfter = getGlobalTimeDilation(world)

            if not worldAfter or math.abs(worldAfter - targetSpeed) > 0.05 then
                local utilLib = StaticFindObject("/Script/JH.Default__JHNeoUIUtilLib")
                if isValid(utilLib) then
                    pcall(function()
                        utilLib:JHAdjustGlobalGameSpeed(targetSpeed)
                    end)
                end
                worldAfter = getGlobalTimeDilation(world)

                if (not worldAfter or math.abs(worldAfter - targetSpeed) > 0.05) and isValid(gs) and isValid(world) then
                    pcall(function()
                        gs:SetGlobalTimeDilation(world, targetSpeed)
                    end)
                    worldAfter = getGlobalTimeDilation(world)
                end
                state.usedFallbackDilation = (targetSpeed > 1.05)
            else
                state.usedFallbackDilation = false
            end
        end
    end)
    state.internalCall = false

    if not ok then
        log("applyFightSpeed error: " .. tostring(err))
    end
    return gtmAfter, worldAfter
end

local function ensure4xTextures(worldContext)
    if isValid(state.tex4xNormal) and isValid(state.tex4xHover) then
        return state.tex4xNormal, state.tex4xHover
    end

    local kismet = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    if not isValid(kismet) then
        log("KismetRenderingLibrary not found")
        return nil, nil
    end

    local ctx = isValid(worldContext) and worldContext or getCurrentWorld()
    if not isValid(ctx) then
        log("no valid world context for ImportFileAsTexture2D")
        return nil, nil
    end

    if not isValid(state.tex4xNormal) and state.normalIconPath then
        local ok, tex = pcall(function()
            return kismet:ImportFileAsTexture2D(ctx, state.normalIconPath)
        end)
        if ok and isValid(tex) then
            state.tex4xNormal = tex
            log("loaded 4x normal icon: " .. state.normalIconPath)
        else
            log("failed to import 4x normal icon: " .. tostring(state.normalIconPath) .. " err=" .. tostring(tex))
        end
    end

    if not isValid(state.tex4xHover) and state.hoverIconPath then
        local ok, tex = pcall(function()
            return kismet:ImportFileAsTexture2D(ctx, state.hoverIconPath)
        end)
        if ok and isValid(tex) then
            state.tex4xHover = tex
            log("loaded 4x hover icon: " .. state.hoverIconPath)
        else
            log("failed to import 4x hover icon: " .. tostring(state.hoverIconPath) .. " err=" .. tostring(tex))
        end
    end

    return state.tex4xNormal, state.tex4xHover
end

local function getOrCreateOverlayEntry(view)
    if not isValid(view) then
        return nil
    end

    local okAddr, viewAddr = pcall(function()
        return view:GetAddress()
    end)
    if not okAddr or not viewAddr then
        return nil
    end

    local existing = state.overlayByView[viewAddr]
    if existing and isValid(existing.img) and isValid(existing.btn2) then
        return existing
    end

    local okBtn, btn2 = pcall(function()
        return view.BTN_SpeedUp2
    end)
    if not okBtn or not isValid(btn2) then
        return nil
    end

    local okParent, overlay = pcall(function()
        return btn2:GetParent()
    end)
    if not okParent or not isValid(overlay) then
        log("BTN_SpeedUp2 parent overlay not found")
        return nil
    end

    local imgClass = StaticFindObject("/Script/UMG.Image")
    if not isValid(imgClass) then
        log("UImage class not found")
        return nil
    end

    local okConstruct, img = pcall(StaticConstructObject, imgClass, overlay)
    if not okConstruct or not isValid(img) then
        log("failed to construct UImage overlay: " .. tostring(img))
        return nil
    end

    local okAdd, slot = pcall(function()
        if overlay.AddChildToOverlay then
            return overlay:AddChildToOverlay(img)
        end
        return overlay:AddChild(img)
    end)
    if not okAdd or not isValid(slot) then
        log("failed to add UImage to overlay: " .. tostring(slot))
        return nil
    end

    pcall(function()
        slot:SetHorizontalAlignment(ALIGN_FILL)
        slot:SetVerticalAlignment(ALIGN_FILL)
    end)
    pcall(function()
        img:SetVisibility(VIS_COLLAPSED)
    end)

    local entry = {
        view = view,
        btn2 = btn2,
        img = img,
        hovered = false,
        showing4x = false,
    }
    state.overlayByView[viewAddr] = entry
    log("created 4x overlay UImage in " .. tostring(overlay:GetFName():ToString()))
    return entry
end

local function applyOverlayBrush(entry, isHovered)
    if not entry or not isValid(entry.img) then
        return false
    end
    local texNormal, texHover = ensure4xTextures(entry.view)
    local tex = isHovered and texHover or texNormal
    if not isValid(tex) then
        return false
    end
    local ok, err = pcall(function()
        -- UImage::SetBrushFromTexture calls Brush.SetResourceObject() in C++, properly invalidating Slate's ResourceHandle
        entry.img:SetBrushFromTexture(tex, true)
    end)
    if not ok then
        log("SetBrushFromTexture error: " .. tostring(err))
        return false
    end
    entry.hovered = isHovered == true
    return true
end

local function ensureHoverLoop()
    if state.hoverLoopStarted then
        return
    end
    state.hoverLoopStarted = true

    LoopAsync(50, function()
        if state.currentTier ~= 4 then
            return false
        end
        ExecuteInGameThread(function()
            if state.currentTier ~= 4 then
                return
            end
            for addr, entry in pairs(state.overlayByView) do
                if not isValid(entry.view) or not isValid(entry.btn2) or not isValid(entry.img) then
                    state.overlayByView[addr] = nil
                elseif entry.showing4x then
                    local okVis, btnVis = pcall(function()
                        return entry.btn2:GetVisibility()
                    end)
                    if okVis and btnVis ~= VIS_VISIBLE then
                        pcall(function()
                            entry.img:SetVisibility(VIS_COLLAPSED)
                            entry.btn2:SetRenderOpacity(1.0)
                        end)
                        entry.showing4x = false
                    else
                        local okHov, hovered = pcall(function()
                            return entry.btn2:IsHovered()
                        end)
                        local nowHovered = (okHov and hovered == true)
                        if nowHovered ~= entry.hovered then
                            applyOverlayBrush(entry, nowHovered)
                        end
                    end
                end
            end
        end)
        return false
    end)
end

local function setSpeedUp2ButtonIcon(view, use4x)
    if not isValid(view) then
        return false
    end

    local okBtn, btn2 = pcall(function()
        return view.BTN_SpeedUp2
    end)
    if not okBtn or not isValid(btn2) then
        return false
    end

    if not use4x then
        local okAddr, viewAddr = pcall(function()
            return view:GetAddress()
        end)
        local entry = (okAddr and viewAddr) and state.overlayByView[viewAddr] or nil
        if entry then
            entry.showing4x = false
            entry.hovered = false
            if isValid(entry.img) then
                pcall(function()
                    entry.img:SetVisibility(VIS_COLLAPSED)
                end)
            end
        end
        pcall(function()
            btn2:SetRenderOpacity(1.0)
        end)
        return true
    end

    local entry = getOrCreateOverlayEntry(view)
    if not entry then
        return false
    end

    local okHov, hovered = pcall(function()
        return btn2:IsHovered()
    end)
    local isHovered = (okHov and hovered == true)

    if not applyOverlayBrush(entry, isHovered) then
        pcall(function()
            btn2:SetRenderOpacity(1.0)
            entry.img:SetVisibility(VIS_COLLAPSED)
        end)
        entry.showing4x = false
        return false
    end

    pcall(function()
        -- Keep BTN_SpeedUp2 hit-testable & clickable underneath while hiding its x2 artwork cleanly
        btn2:SetRenderOpacity(0.0)
        entry.img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)
    entry.showing4x = true
    ensureHoverLoop()
    return true
end

local function setSpeedButtonsVisibility(view, showSpeedUp2)
    if not isValid(view) then
        return
    end
    pcall(function()
        local btn1 = view.BTN_SpeedUp1
        local btn2 = view.BTN_SpeedUp2
        if isValid(btn1) then
            btn1:SetVisibility(showSpeedUp2 and VIS_COLLAPSED or VIS_VISIBLE)
        end
        if isValid(btn2) then
            btn2:SetVisibility(showSpeedUp2 and VIS_VISIBLE or VIS_COLLAPSED)
        end
    end)
end

local function findBattleViews()
    local ok, list = pcall(FindAllOf, "JHNeoUIBattleModuleView")
    if ok and list then
        return list
    end
    return {}
end

local function isViewFlag1x(view)
    if not isValid(view) then
        return true
    end
    local ok, is1 = pcall(function()
        return view:BtnSpeedUpFlagIs1()
    end)
    return ok and is1 == true
end

local function enter4xOnView(view, shouldInvokeNativeSpeedUp1)
    state.currentTier = 4
    state.preferred4x = true

    local iconOk = false
    if isValid(view) then
        if shouldInvokeNativeSpeedUp1 then
            state.internalCall = true
            pcall(function()
                view:HandleBtn_SpeedUp_1()
            end)
            state.internalCall = false
        end
        setSpeedButtonsVisibility(view, true)
        iconOk = setSpeedUp2ButtonIcon(view, true)
    end

    local gtmVal, worldVal = applyFightSpeed(SPEED_4X, true)
    log(string.format(
        "battle speed -> 4x (gtm=%s, world=%s, icon4x=%s)",
        tostring(gtmVal),
        tostring(worldVal),
        tostring(iconOk)
    ))
end

local function enter2xOnView(view)
    state.currentTier = 2
    state.preferred4x = false

    if isValid(view) then
        setSpeedUp2ButtonIcon(view, false)
        setSpeedButtonsVisibility(view, true)
    end

    local gtmVal, worldVal = applyFightSpeed(SPEED_2X, true)
    log(string.format(
        "battle speed -> 2x (gtm=%s, world=%s)",
        tostring(gtmVal),
        tostring(worldVal)
    ))
end

local function enter1xOnView(view)
    state.currentTier = 1
    state.preferred4x = false

    if isValid(view) then
        setSpeedUp2ButtonIcon(view, false)
        setSpeedButtonsVisibility(view, false)
    end

    local gtmVal, worldVal = applyFightSpeed(SPEED_1X, true)
    log(string.format(
        "battle speed -> 1x (gtm=%s, world=%s)",
        tostring(gtmVal),
        tostring(worldVal)
    ))
end

local function syncBattleView(view)
    if not isValid(view) then
        return
    end

    if isViewFlag1x(view) then
        state.currentTier = 1
        setSpeedUp2ButtonIcon(view, false)
        return
    end

    if not config.enabled then
        state.currentTier = 2
        setSpeedUp2ButtonIcon(view, false)
        return
    end

    local want4x = (config.switchMode == MODE_REPLACE)
        or (state.currentTier == 4)
        or (config.remember4x and state.preferred4x)

    if want4x then
        state.currentTier = 4
        setSpeedButtonsVisibility(view, true)
        setSpeedUp2ButtonIcon(view, true)
        applyFightSpeed(SPEED_4X, isCurrentlyInFight())
    else
        state.currentTier = 2
        setSpeedUp2ButtonIcon(view, false)
    end
end

local function syncAllBattleViews()
    for _, view in ipairs(findBattleViews()) do
        syncBattleView(view)
    end
end

local function hookBattleViewBlueprintEvents(viewObj)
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

    local classPath = fullName:match("%s+(/%S+)$") or fullName
    if state.hookedViewClasses[classPath] then
        return
    end
    state.hookedViewClasses[classPath] = true

    local updateFnPath = classPath .. ":EVT_UpdateSpeedUpBtnStatus"
    local okUpdate, errUpdate = pcall(RegisterHook, updateFnPath, function(selfParam)
        if state.internalCall then
            return
        end
        local view = selfParam and selfParam:get() or nil
        ExecuteInGameThread(function()
            if isValid(view) then
                syncBattleView(view)
            end
        end)
    end)
    if okUpdate then
        log("hooked " .. updateFnPath)
    else
        log("hook skipped " .. updateFnPath .. ": " .. tostring(errUpdate))
    end

    local ultraFnPath = classPath .. ":EVT_HideAllExcept_UltimateSkill"
    pcall(RegisterHook, ultraFnPath, function(_, hideFlagParam)
        local hideFlag = hideFlagParam and hideFlagParam:get()
        if hideFlag == false and config.enabled and state.currentTier == 4 then
            ExecuteInGameThread(function()
                if isCurrentlyInFight() and config.enabled and state.currentTier == 4 then
                    applyFightSpeed(SPEED_4X, true)
                end
            end)
        end
    end)
end

local function installHooks()
    if state.hooksInstalled then
        return
    end
    state.hooksInstalled = true

    -- Hook native 1x -> 2x handler
    local ok1, err1 = pcall(RegisterHook, "/Script/JH.JHNeoUIBattleModuleView:HandleBtn_SpeedUp_1", function()
    end, function(selfParam)
        if state.internalCall then
            return
        end
        local view = selfParam and selfParam:get() or nil
        if not config.enabled then
            state.currentTier = 2
            ExecuteInGameThread(function()
                if isValid(view) then
                    setSpeedUp2ButtonIcon(view, false)
                end
            end)
            return
        end

        if config.switchMode == MODE_REPLACE then
            if isValid(view) then
                setSpeedUp2ButtonIcon(view, true)
            end
            ExecuteInGameThread(function()
                enter4xOnView(view, false)
            end)
        else
            state.currentTier = 2
            state.preferred4x = false
            ExecuteInGameThread(function()
                enter2xOnView(view)
            end)
        end
    end)
    if ok1 then
        log("hooked HandleBtn_SpeedUp_1")
    else
        log("failed to hook HandleBtn_SpeedUp_1: " .. tostring(err1))
    end

    -- Hook native 2x -> 1x handler (advances 2x -> 4x in cycle mode)
    local ok2, err2 = pcall(RegisterHook, "/Script/JH.JHNeoUIBattleModuleView:HandleBtn_SpeedUp_2", function()
        if state.internalCall then
            return
        end
        if state.currentTier == 4 or state.currentTier == 2 then
            state.pendingPreTier = state.currentTier
        else
            local cur = getCurrentFightDilation()
            state.pendingPreTier = (cur and cur >= 3.0) and 4 or 2
        end
    end, function(selfParam)
        if state.internalCall then
            return
        end
        local view = selfParam and selfParam:get() or nil
        local prevTier = state.pendingPreTier
        state.pendingPreTier = nil

        if config.enabled and config.switchMode == MODE_CYCLE and prevTier == 2 then
            if isValid(view) then
                setSpeedButtonsVisibility(view, true)
                setSpeedUp2ButtonIcon(view, true)
            end
            ExecuteInGameThread(function()
                enter4xOnView(view, true)
            end)
        else
            if isValid(view) then
                setSpeedUp2ButtonIcon(view, false)
            end
            ExecuteInGameThread(function()
                enter1xOnView(view)
            end)
        end
    end)
    if ok2 then
        log("hooked HandleBtn_SpeedUp_2")
    else
        log("failed to hook HandleBtn_SpeedUp_2: " .. tostring(err2))
    end

    -- Preserve 4x if native code attempts to re-apply 2x during combat
    local okTime, errTime = pcall(RegisterHook, "/Script/JH.GameTimeManager:SetGameTimeDilationInFight", function(_, newValueParam)
        if state.internalCall or not config.enabled or state.currentTier ~= 4 then
            return
        end
        if not newValueParam then
            return
        end
        local okVal, val = pcall(function()
            return newValueParam:get()
        end)
        if okVal and type(val) == "number" and val >= 1.5 and val < 3.5 then
            pcall(function()
                newValueParam:set(SPEED_4X)
            end)
        end
    end)
    if okTime then
        log("hooked GameTimeManager:SetGameTimeDilationInFight")
    else
        log("hook skipped SetGameTimeDilationInFight: " .. tostring(errTime))
    end

    -- Re-assert 4x on turn start in case native combat logic resets global time dilation
    pcall(RegisterHook, "/Script/JH.FightManager:HandlePawnTurnStart", function()
    end, function()
        if not config.enabled or state.currentTier ~= 4 then
            return
        end
        ExecuteInGameThread(function()
            if config.enabled and state.currentTier == 4 and isCurrentlyInFight() then
                local cur = getGlobalTimeDilation(getCurrentWorld())
                if not cur or math.abs(cur - SPEED_4X) > 0.05 then
                    applyFightSpeed(SPEED_4X, true)
                end
            end
        end)
    end)

    -- Hook existing and lazily constructed battle module views
    for _, view in ipairs(findBattleViews()) do
        hookBattleViewBlueprintEvents(view)
        syncBattleView(view)
    end

    pcall(NotifyOnNewObject, "/Script/JH.JHNeoUIBattleModuleView", function(newView)
        ExecuteInGameThread(function()
            hookBattleViewBlueprintEvents(newView)
            syncBattleView(newView)
        end)
    end)
end

local function onConfigUpdated()
    ExecuteInGameThread(function()
        if not config.enabled then
            local views = findBattleViews()
            for _, view in ipairs(views) do
                setSpeedUp2ButtonIcon(view, false)
            end
            if state.currentTier == 4 then
                state.currentTier = 2
                applyFightSpeed(SPEED_2X, isCurrentlyInFight())
                log("disabled while in 4x -> restored 2x")
            end
            return
        end

        if config.switchMode == MODE_REPLACE and state.currentTier == 2 then
            state.currentTier = 4
            state.preferred4x = true
        end
        syncAllBattleViews()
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
                        label = "启用战斗四倍速",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            ModCore.Menu.SetEnabled(MOD_ID, "switch_mode", config.enabled)
                            ModCore.Menu.SetEnabled(MOD_ID, "remember_4x", config.enabled)
                            onConfigUpdated()
                        end,
                    },
                    {
                        type = "select",
                        key = "switch_mode",
                        label = "倍速切换模式",
                        options = { MODE_CYCLE, MODE_REPLACE },
                        default = config.switchMode,
                        onChange = function(val)
                            if val == MODE_REPLACE then
                                config.switchMode = MODE_REPLACE
                            else
                                config.switchMode = MODE_CYCLE
                            end
                            onConfigUpdated()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "remember_4x",
                        label = "新战斗保持四倍速",
                        default = config.remember4x,
                        onChange = function(val)
                            config.remember4x = val == true
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    local savedMode = tostring(ModCore.Menu.Get(MOD_ID, "switch_mode") or MODE_CYCLE)
    config.switchMode = (savedMode == MODE_REPLACE) and MODE_REPLACE or MODE_CYCLE
    config.remember4x = ModCore.Menu.Get(MOD_ID, "remember_4x") ~= false

    ModCore.Menu.SetEnabled(MOD_ID, "switch_mode", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "remember_4x", config.enabled)
end

local function registerEvents()
    ModCore.Game.OnReady(function()
        installHooks()
    end)

    ModCore.Game.OnBattleStart(function()
        installHooks()
        syncAllBattleViews()
    end)

    ModCore.Game.OnBattleEnd(function()
        if state.usedFallbackDilation then
            state.usedFallbackDilation = false
            local world = getCurrentWorld()
            local gs = UEHelpers.GetGameplayStatics()
            if isValid(gs) and isValid(world) then
                pcall(function()
                    gs:SetGlobalTimeDilation(world, SPEED_1X)
                end)
            end
        end
    end)
end

local function start()
    resolveAssetPaths()
    registerMenu()
    registerEvents()
    log("loaded")
end

start()
