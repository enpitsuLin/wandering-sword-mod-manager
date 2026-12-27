-- Auto fishing: casts automatically when ready, reels automatically when the
-- fishing spot's ZhongYu (fish hooked) flag becomes true, and pauses when out of stamina.

local MOD_NAME = "AutoReelMod"
local POLL_MS = 120
local CAST_DELAY_MS = 500
local modEnabled = true
local autoCastEnabled = true

local FISH_ACTOR_CLASSES = {
    "BP_InteractStaticMesh_DiaoYu_C",
    "BP_InteractStaticMesh_DiaoYu_WithSecretItem_C",
    "BP_InteractStaticMesh_DiaoYu_CloseByQuest_C",
}

local function log(msg)
    print(string.format("[%s] %s\n", MOD_NAME, tostring(msg)))
end

local function isLive(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid
end

local function unwrap(v)
    if v == nil then return nil end
    local ok, inner = pcall(function() return v:get() end)
    if ok and inner ~= nil then return inner end
    return v
end

local roundActive = false
local reeledThisRound = false
local castPending = false
local castTicket = 0
local lastStateLog = nil
local currentPoolId = nil
local staminaBlocked = false
local staminaRecheckTicks = 0

local function findFishingView()
    local names = { "BPMV_Fishing_C", "JHNeoUIFishingView" }
    for _, name in ipairs(names) do
        local ok, views = pcall(function() return FindAllOf(name) end)
        if ok and views then
            for _, view in ipairs(views) do
                if isLive(view) then
                    local okBtn, comp = pcall(function() return view.Btn_ShouGan end)
                    if okBtn and isLive(comp) then
                        return view
                    end
                end
            end
        end
        local okOne, view = pcall(function() return FindFirstOf(name) end)
        if okOne and isLive(view) then
            return view
        end
    end
    return nil
end

local function viewIsActive(view)
    if not isLive(view) then return false end
    local ok, visible = pcall(function() return view:IsVisible() end)
    if ok and visible ~= nil then
        return visible == true
    end
    return true
end

local function probeButton(comp)
    if not isLive(comp) then return false, false end
    local okBtn, btn = pcall(function() return comp.Btn end)
    if not okBtn or not isLive(btn) then return false, false end

    local okV, v = pcall(function() return btn:IsVisible() end)
    local visible = okV and v == true

    local okE, e = pcall(function() return btn:IsEnabled() end)
    if okE and e ~= nil then
        return visible, e == true
    end
    local okG, g = pcall(function() return btn:GetIsEnabled() end)
    if okG and g ~= nil then
        return visible, g == true
    end
    return visible, true
end

local function getFishingActors()
    local actors = {}
    for _, cls in ipairs(FISH_ACTOR_CLASSES) do
        local ok, list = pcall(function() return FindAllOf(cls) end)
        if ok and list then
            for _, actor in ipairs(list) do
                if isLive(actor) then
                    local okName, full = pcall(function() return actor:GetFullName() end)
                    if okName and full and full:find("/Game/JH/Maps", 1, true) then
                        actors[#actors + 1] = actor
                    end
                end
            end
        end
    end
    return actors
end

local function clearZhongYu()
    for _, actor in ipairs(getFishingActors()) do
        pcall(function() actor["ZhongYu"] = false end)
    end
end

local function fishIsHooked()
    for _, actor in ipairs(getFishingActors()) do
        local ok, hooked = pcall(function() return actor["ZhongYu"] end)
        if ok and hooked == true then
            return true
        end
    end
    return false
end

local function getCastCost()
    local actors = getFishingActors()
    if currentPoolId ~= nil then
        for _, actor in ipairs(actors) do
            local okId, id = pcall(function() return actor["鱼池ID"] end)
            if okId and id == currentPoolId then
                local okCost, cost = pcall(function() return actor["精力消耗"] end)
                if okCost and type(cost) == "number" then
                    return cost
                end
            end
        end
    end
    for _, actor in ipairs(actors) do
        local okCost, cost = pcall(function() return actor["精力消耗"] end)
        if okCost and type(cost) == "number" then
            return cost
        end
    end
    return nil
end

local function getStamina()
    local ok, value = pcall(function()
        local mgr = nil
        local managers = FindAllOf("NPCManager")
        if managers then
            for _, m in ipairs(managers) do
                if isLive(m) then
                    mgr = m
                    break
                end
            end
        end
        if not mgr then return nil end

        local info = mgr:GetNPCInfo(0, false)
        if not isLive(info) then return nil end

        local attr = nil
        local okProp, propAttr = pcall(function() return info.AttributeSet end)
        if okProp and isLive(propAttr) then
            attr = propAttr
        else
            local okGet, getAttr = pcall(function() return info:GetAttributeSet() end)
            if okGet and isLive(getAttr) then attr = getAttr end
        end
        if not attr then return nil end

        local jl = attr.JingLi
        if not jl then return nil end
        local v = jl.BaseValue
        if type(v) ~= "number" then v = jl.CurrentValue end
        return v
    end)
    if ok and type(value) == "number" then return value end
    return nil
end

local function canAffordCast()
    if staminaBlocked then
        if staminaRecheckTicks > 0 then
            staminaRecheckTicks = staminaRecheckTicks - 1
            return false
        end
        staminaRecheckTicks = 8
    end

    local cost = getCastCost()
    local stamina = getStamina()
    if not cost or not stamina then
        staminaBlocked = false
        return true
    end

    if stamina < cost then
        if not staminaBlocked then
            log(string.format("not enough stamina (%.0f < %.0f), auto cast paused", stamina, cost))
        end
        staminaBlocked = true
        staminaRecheckTicks = 8
        return false
    end

    if staminaBlocked then
        staminaBlocked = false
        log("stamina restored, resume auto cast")
    end
    return true
end

local function reelNow(reason)
    if reeledThisRound then return end
    local view = findFishingView()
    if not isLive(view) then
        log("auto reel skipped (" .. reason .. "): view not found")
        return
    end
    reeledThisRound = true
    roundActive = true
    log("auto reel (" .. reason .. ")")
    local ok, err = pcall(function()
        view:HandleShouGan()
    end)
    if not ok then
        reeledThisRound = false
        log("HandleShouGan error: " .. tostring(err))
    end
end

local function scheduleCast(reason)
    if castPending or roundActive then return end
    castPending = true
    castTicket = castTicket + 1
    local ticket = castTicket
    ExecuteWithDelay(CAST_DELAY_MS, function()
        ExecuteInGameThread(function()
            if ticket ~= castTicket then
                castPending = false
                return
            end
            castPending = false
            if not modEnabled or not autoCastEnabled or roundActive then return end

            local view = findFishingView()
            if not viewIsActive(view) then return end

            local visible, enabled = probeButton(view.Btn_ShuaiGan)
            if not (visible and enabled) then return end
            if not canAffordCast() then return end

            clearZhongYu()
            roundActive = true
            reeledThisRound = false
            log("auto cast (" .. reason .. ")")
            local ok, err = pcall(function()
                view:HandleShuaiGan()
            end)
            if not ok then
                roundActive = false
                log("HandleShuaiGan error: " .. tostring(err))
            end
        end)
    end)
end

-- Capture the pool id of the fishing spot currently being used.
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:ShowFishingUI", function(self, poolId)
        local id = unwrap(poolId)
        if type(id) == "number" then currentPoolId = id end
    end)
end)
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUICast", function(self, poolId)
        local id = unwrap(poolId)
        if type(id) == "number" then currentPoolId = id end
        log("event: HandleUICast")
    end)
end)

-- Keep the state machine in sync with fishing UI actions.
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIFishingView:HandleShuaiGan", function()
        clearZhongYu()
        roundActive = true
        reeledThisRound = false
        castPending = false
        log("event: HandleShuaiGan")
    end)
end)
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIFishingView:HandleShouGan", function()
        reeledThisRound = true
        log("event: HandleShouGan")
    end)
end)
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIFishingView:HandleLeave", function()
        castTicket = castTicket + 1
        roundActive = false
        reeledThisRound = false
        castPending = false
        currentPoolId = nil
        staminaBlocked = false
        staminaRecheckTicks = 0
        log("event: HandleLeave")
    end)
end)
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUIConfirm", function()
        roundActive = false
        reeledThisRound = false
        log("event: HandleUIConfirm")
    end)
end)
pcall(function()
    RegisterHook("/Script/JH.JHNeoUIOpenFishingAction:HandleUIClose", function()
        roundActive = false
        reeledThisRound = false
        currentPoolId = nil
        staminaBlocked = false
        staminaRecheckTicks = 0
        log("event: HandleUIClose")
    end)
end)

local function tick()
    ExecuteInGameThread(function()
        local view = findFishingView()
        if not viewIsActive(view) then
            if lastStateLog ~= "closed" then
                log("state: closed")
                lastStateLog = "closed"
            end
            castTicket = castTicket + 1
            roundActive = false
            reeledThisRound = false
            castPending = false
            currentPoolId = nil
            staminaBlocked = false
            staminaRecheckTicks = 0
            return
        end

        local sv, se = probeButton(view.Btn_ShuaiGan)
        local state = string.format(
            "open shuai=%s/%s round=%s reeled=%s pending=%s blocked=%s",
            tostring(sv), tostring(se), tostring(roundActive),
            tostring(reeledThisRound), tostring(castPending), tostring(staminaBlocked)
        )
        if state ~= lastStateLog then
            log("state: " .. state)
            lastStateLog = state
        end

        if not modEnabled then
            return
        end

        -- Fish hooked: reel in.
        if roundActive and not reeledThisRound and fishIsHooked() then
            log("fish bite detected (zhongyu)")
            reelNow("zhongyu")
            return
        end

        -- Ready to cast: cast again.
        if autoCastEnabled and sv and se and not roundActive and not castPending then
            if canAffordCast() then
                scheduleCast("ready")
            end
        end
    end)
    ExecuteWithDelay(POLL_MS, tick)
end

if ModMenu then
    ModMenu.Register({
        id = MOD_NAME,
        title = "自动钓鱼",
        order = 10,
        sections = {
            {
                title = "自动钓鱼（AutoReelMod）",
                items = {
                    {
                        type = "toggle",
                        key = "enabled",
                        label = "启用自动钓鱼",
                        default = true,
                        onChange = function(val)
                            modEnabled = val == true
                            if not modEnabled then
                                castTicket = castTicket + 1
                                castPending = false
                            end
                            ModMenu.SetEnabled(MOD_NAME, "auto_cast", modEnabled)
                            ModMenu.SetEnabled(MOD_NAME, "cast_delay_ms", modEnabled)
                        end,
                    },
                    {
                        type = "toggle",
                        key = "auto_cast",
                        label = "自动甩竿（关闭则仅自动收竿）",
                        default = true,
                        onChange = function(val)
                            autoCastEnabled = val == true
                            if not autoCastEnabled then
                                castTicket = castTicket + 1
                                castPending = false
                            end
                        end,
                    },
                    {
                        type = "slider",
                        key = "cast_delay_ms",
                        label = "甩竿延迟（毫秒）",
                        min = 100,
                        max = 2000,
                        step = 100,
                        default = 500,
                        onChange = function(val)
                            CAST_DELAY_MS = tonumber(val) or 500
                        end,
                    },
                },
            },
        },
    })
    modEnabled = ModMenu.Get(MOD_NAME, "enabled") ~= false
    autoCastEnabled = ModMenu.Get(MOD_NAME, "auto_cast") ~= false
    CAST_DELAY_MS = tonumber(ModMenu.Get(MOD_NAME, "cast_delay_ms")) or 500
    ModMenu.SetEnabled(MOD_NAME, "auto_cast", modEnabled)
    ModMenu.SetEnabled(MOD_NAME, "cast_delay_ms", modEnabled)
end

log("loaded")
tick()
