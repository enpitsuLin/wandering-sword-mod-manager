-- Auto fishing: casts automatically when ready, reels in when ZhongYu becomes true,
-- and pauses auto-cast when the player lacks stamina.

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "AutoFishingMod"
local MOD_TITLE = "自动钓鱼"
local MENU_ORDER = 10

local POLL_INTERVAL_MS = 120
local FISH_ACTOR_CLASSES = {
    "BP_InteractStaticMesh_DiaoYu_C",
    "BP_InteractStaticMesh_DiaoYu_WithSecretItem_C",
    "BP_InteractStaticMesh_DiaoYu_CloseByQuest_C",
}

local config = {
    enabled = true,
    autoCast = true,
    castDelayMs = 500,
}

local state = {
    roundActive = false,
    reeledThisRound = false,
    reelingAnim = false,
    castPending = false,
    castTicket = 0,
    lastStateLog = nil,
    currentPoolId = nil,
    staminaBlocked = false,
    staminaRecheckTicks = 0,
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

local function unwrap(value)
    if value == nil then
        return nil
    end
    local ok, inner = pcall(function()
        return value:get()
    end)
    if ok and inner ~= nil then
        return inner
    end
    return value
end

local function findFishingView()
    local names = { "BPMV_Fishing_C", "JHNeoUIFishingView" }
    for _, name in ipairs(names) do
        local ok, views = pcall(function()
            return FindAllOf(name)
        end)
        if ok and views then
            for _, view in ipairs(views) do
                if isValid(view) then
                    local okBtn, comp = pcall(function()
                        return view.Btn_ShouGan
                    end)
                    if okBtn and isValid(comp) then
                        return view
                    end
                end
            end
        end
        local okOne, view = pcall(function()
            return FindFirstOf(name)
        end)
        if okOne and isValid(view) then
            return view
        end
    end
    return nil
end

local function isViewActive(view)
    if not isValid(view) then
        return false
    end
    local ok, visible = pcall(function()
        return view:IsVisible()
    end)
    if ok and visible ~= nil then
        return visible == true
    end
    return true
end

local function probeButton(comp)
    if not isValid(comp) then
        return false, false
    end
    local okCompVis, compVis = pcall(function()
        return comp:IsVisible()
    end)
    if okCompVis and compVis == false then
        return false, false
    end
    local okBtn, btn = pcall(function()
        return comp.Btn
    end)
    if not okBtn or not isValid(btn) then
        return false, false
    end

    local okVis, vis = pcall(function()
        return btn:IsVisible()
    end)
    local visible = okVis and vis == true

    local okEn, en = pcall(function()
        return btn:IsEnabled()
    end)
    if okEn and en ~= nil then
        return visible, en == true
    end

    local okGet, ge = pcall(function()
        return btn:GetIsEnabled()
    end)
    if okGet and ge ~= nil then
        return visible, ge == true
    end
    return visible, true
end

local function getFishingActors()
    local actors = {}
    for _, className in ipairs(FISH_ACTOR_CLASSES) do
        local ok, list = pcall(function()
            return FindAllOf(className)
        end)
        if ok and list then
            for _, actor in ipairs(list) do
                if isValid(actor) then
                    local okName, fullName = pcall(function()
                        return actor:GetFullName()
                    end)
                    if okName and fullName and fullName:find("/Game/JH/Maps", 1, true) then
                        actors[#actors + 1] = actor
                    end
                end
            end
        end
    end
    return actors
end

local function clearHookFlag()
    for _, actor in ipairs(getFishingActors()) do
        pcall(function()
            actor["ZhongYu"] = false
        end)
    end
end

local function isFishHooked()
    for _, actor in ipairs(getFishingActors()) do
        local ok, hooked = pcall(function()
            return actor["ZhongYu"]
        end)
        if ok and hooked == true then
            return true
        end
    end
    return false
end

local function getCastCost()
    local actors = getFishingActors()
    if state.currentPoolId ~= nil then
        for _, actor in ipairs(actors) do
            local okId, id = pcall(function()
                return actor["鱼池ID"]
            end)
            if okId and id == state.currentPoolId then
                local okCost, cost = pcall(function()
                    return actor["精力消耗"]
                end)
                if okCost and type(cost) == "number" then
                    return cost
                end
            end
        end
    end
    for _, actor in ipairs(actors) do
        local okCost, cost = pcall(function()
            return actor["精力消耗"]
        end)
        if okCost and type(cost) == "number" then
            return cost
        end
    end
    return nil
end

local function getPlayerStamina()
    local ok, value = pcall(function()
        local mgr = nil
        local managers = FindAllOf("NPCManager")
        if managers then
            for _, candidate in ipairs(managers) do
                if isValid(candidate) then
                    mgr = candidate
                    break
                end
            end
        end
        if not mgr then
            return nil
        end

        local info = mgr:GetNPCInfo(0, false)
        if not isValid(info) then
            return nil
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
            return nil
        end

        local stamina = attr.JingLi
        if not stamina then
            return nil
        end
        local v = stamina.BaseValue
        if type(v) ~= "number" then
            v = stamina.CurrentValue
        end
        return v
    end)
    if ok and type(value) == "number" then
        return value
    end
    return nil
end

local function canAffordCast()
    if state.staminaBlocked then
        if state.staminaRecheckTicks > 0 then
            state.staminaRecheckTicks = state.staminaRecheckTicks - 1
            return false
        end
        state.staminaRecheckTicks = 8
    end

    local cost = getCastCost()
    local stamina = getPlayerStamina()
    if not cost or not stamina then
        state.staminaBlocked = false
        return true
    end

    if stamina < cost then
        if not state.staminaBlocked then
            log(string.format("not enough stamina (%.0f < %.0f), auto cast paused", stamina, cost))
        end
        state.staminaBlocked = true
        state.staminaRecheckTicks = 8
        return false
    end

    if state.staminaBlocked then
        state.staminaBlocked = false
        log("stamina restored, resume auto cast")
    end
    return true
end

local function reelNow(reason)
    if state.reeledThisRound then
        return
    end
    local view = findFishingView()
    if not isValid(view) then
        log("auto reel skipped (" .. reason .. "): view not found")
        return
    end

    state.reeledThisRound = true
    state.roundActive = true
    log("auto reel (" .. reason .. ")")
    local ok, err = pcall(function()
        view:HandleShouGan()
    end)
    if not ok then
        state.reeledThisRound = false
        log("HandleShouGan error: " .. tostring(err))
    end
end

local function scheduleCast(reason)
    if state.castPending or state.roundActive or state.reelingAnim then
        return
    end
    state.castPending = true
    state.castTicket = state.castTicket + 1
    local ticket = state.castTicket

    ExecuteWithDelay(config.castDelayMs, function()
        ExecuteInGameThread(function()
            if ticket ~= state.castTicket then
                state.castPending = false
                return
            end
            state.castPending = false
            if not config.enabled or not config.autoCast or state.roundActive or state.reelingAnim then
                return
            end

            local view = findFishingView()
            if not isViewActive(view) then
                return
            end

            local visible, enabled = probeButton(view.Btn_ShuaiGan)
            if not (visible and enabled) or not canAffordCast() then
                return
            end

            clearHookFlag()
            state.roundActive = true
            state.reeledThisRound = false
            log("auto cast (" .. reason .. ")")
            local ok, err = pcall(function()
                view:HandleShuaiGan()
            end)
            if not ok then
                state.roundActive = false
                log("HandleShuaiGan error: " .. tostring(err))
            end
        end)
    end)
end

local function resetSession()
    state.castTicket = state.castTicket + 1
    state.roundActive = false
    state.reeledThisRound = false
    state.reelingAnim = false
    state.castPending = false
    state.currentPoolId = nil
    state.staminaBlocked = false
    state.staminaRecheckTicks = 0
end

local function installHooks()
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:ShowFishingUI", function(_, poolId)
            local id = unwrap(poolId)
            if type(id) == "number" then
                state.currentPoolId = id
            end
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUICast", function(_, poolId)
            local id = unwrap(poolId)
            if type(id) == "number" then
                state.currentPoolId = id
            end
            log("event: HandleUICast")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIFishingView:HandleShuaiGan", function()
            clearHookFlag()
            state.roundActive = true
            state.reeledThisRound = false
            state.reelingAnim = false
            state.castPending = false
            log("event: HandleShuaiGan")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIFishingView:HandleShouGan", function()
            state.reeledThisRound = true
            state.reelingAnim = true
            state.castTicket = state.castTicket + 1
            state.castPending = false
            log("event: HandleShouGan")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIFishingView:HandleLeave", function()
            resetSession()
            log("event: HandleLeave")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUIConfirm", function()
            -- Keep reelingAnim = true until JHWMS_FishingManager:GotoDefault fires after
            -- the reel-in Flipbook finishes; casting earlier overlaps Flipbooks and crashes
            -- UAsyncTaskPlayFlipbook::OnFlipbookPlayFinish when CloseByQuest destroys Hero_obj.
            state.reeledThisRound = true
            state.reelingAnim = true
            state.castTicket = state.castTicket + 1
            state.castPending = false
            log("event: HandleUIConfirm (waiting for GotoDefault)")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHWMS_FishingManager:GotoDefault", function()
        end, function()
            state.roundActive = false
            state.reeledThisRound = false
            state.reelingAnim = false
            log("event: GotoDefault")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHWMS_FishingManager:GotoShouGan", function()
        end, function()
            state.roundActive = true
            state.reelingAnim = false
            log("event: GotoShouGan")
        end)
    end)
    pcall(function()
        RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUIClose", function()
            resetSession()
            log("event: HandleUIClose")
        end)
    end)
end

local function pollTick()
    ExecuteInGameThread(function()
        local view = findFishingView()
        if not isViewActive(view) then
            if state.lastStateLog ~= "closed" then
                log("state: closed")
                state.lastStateLog = "closed"
            end
            resetSession()
            return
        end

        local visible, enabled = probeButton(view.Btn_ShuaiGan)
        local summary = string.format(
            "open shuai=%s/%s round=%s reeled=%s reeling=%s pending=%s blocked=%s",
            tostring(visible),
            tostring(enabled),
            tostring(state.roundActive),
            tostring(state.reeledThisRound),
            tostring(state.reelingAnim),
            tostring(state.castPending),
            tostring(state.staminaBlocked)
        )
        if summary ~= state.lastStateLog then
            log("state: " .. summary)
            state.lastStateLog = summary
        end

        if not config.enabled then
            return
        end

        if state.roundActive and not state.reeledThisRound and not state.reelingAnim and isFishHooked() then
            log("fish bite detected (zhongyu)")
            reelNow("zhongyu")
            return
        end

        if config.autoCast and visible and enabled and not state.roundActive and not state.reelingAnim and not state.castPending then
            if canAffordCast() then
                scheduleCast("ready")
            end
        end
    end)
    ExecuteWithDelay(POLL_INTERVAL_MS, pollTick)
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
                        label = "启用自动钓鱼",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            if not config.enabled then
                                state.castTicket = state.castTicket + 1
                                state.castPending = false
                            end
                            ModCore.Menu.SetEnabled(MOD_ID, "auto_cast", config.enabled)
                            ModCore.Menu.SetEnabled(MOD_ID, "cast_delay_ms", config.enabled)
                        end,
                    },
                    {
                        type = "toggle",
                        key = "auto_cast",
                        label = "自动甩竿（关闭则仅自动收竿）",
                        default = config.autoCast,
                        onChange = function(val)
                            config.autoCast = val == true
                            if not config.autoCast then
                                state.castTicket = state.castTicket + 1
                                state.castPending = false
                            end
                        end,
                    },
                    {
                        type = "slider",
                        key = "cast_delay_ms",
                        label = "甩竿延迟",
                        min = 100,
                        max = 2000,
                        step = 100,
                        suffix = "ms",
                        default = config.castDelayMs,
                        onChange = function(val)
                            config.castDelayMs = tonumber(val) or 500
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.autoCast = ModCore.Menu.Get(MOD_ID, "auto_cast") ~= false
    config.castDelayMs = tonumber(ModCore.Menu.Get(MOD_ID, "cast_delay_ms")) or 500
    ModCore.Menu.SetEnabled(MOD_ID, "auto_cast", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "cast_delay_ms", config.enabled)
end

local function start()
    registerMenu()
    installHooks()
    pollTick()
    log("loaded")
end

start()
