-- Grants every item in an NPC's private bag upon winning a sparring match
-- and updates both the loot summary popup and side item notifications.

local UEHelpers = require("UEHelpers")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    ModCore = nil
end

local MOD_ID = "CompareFullLootMod"
local MOD_TITLE = "切磋全掉落"
local MENU_ORDER = 50

local RETRY_INTERVAL_MS = 1000

local config = {
    enabled = true,
    showPopup = true,
}

local state = {
    npcFuncLib = nil,
    managerFuncLib = nil,
    itemFuncLib = nil,
    preRollEntries = nil,
    pendingRewardEntries = nil,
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

local function itemSpecsToEntries(itemSpecs)
    local entries = {}
    if not itemSpecs or not itemSpecs.ForEach then
        return entries
    end

    itemSpecs:ForEach(function(_, itemParam)
        local item = itemParam:get()
        if isValid(item) then
            entries[#entries + 1] = {
                ItemDefId = item.ItemDefId,
                Num = item.Num or 1,
                Raw = item,
            }
        end
    end)

    return entries
end

local function mergeEntriesByDefId(entries)
    local merged = {}
    local indexByDefId = {}

    for _, entry in ipairs(entries or {}) do
        local defId = entry.ItemDefId
        local num = entry.Num or 1
        if defId and num > 0 then
            local existingIndex = indexByDefId[defId]
            if existingIndex then
                merged[existingIndex].Num = merged[existingIndex].Num + num
            else
                indexByDefId[defId] = #merged + 1
                merged[#merged + 1] = {
                    ItemDefId = defId,
                    Num = num,
                    Raw = entry.Raw,
                }
            end
        end
    end

    return merged
end

local function makeItemSpec(entry)
    if not isValid(state.itemFuncLib) then
        return nil
    end

    local ok, spec = pcall(function()
        return state.itemFuncLib:MakeItemInfoSpec(entry.ItemDefId, entry.Num or 1, 0)
    end)
    if not ok or not isValid(spec) then
        return nil
    end

    pcall(function()
        spec.ItemDefId = entry.ItemDefId
        spec.Num = entry.Num or 1
    end)

    return spec
end

local function overwriteItemSpecs(itemSpecs, entries)
    if not itemSpecs or not itemSpecs.Empty then
        log("overwriteItemSpecs failed: target is not a TArray")
        return false
    end

    local specs = {}
    for _, entry in ipairs(entries or {}) do
        local item = makeItemSpec(entry)
        if isValid(item) then
            specs[#specs + 1] = item
        end
    end

    if #specs == 0 then
        return false
    end

    local ok, err = pcall(function()
        itemSpecs:Empty()
        for index, item in ipairs(specs) do
            itemSpecs[index] = item
        end
    end)
    if not ok then
        log("overwriteItemSpecs error: " .. tostring(err))
        return false
    end
    return true
end

local function showItemPopups(entries)
    if not entries or #entries == 0 then
        return
    end

    if ModCore then
        for _, entry in ipairs(entries) do
            ModCore.UI.ItemAcquired(entry.ItemDefId, entry.Num or 1)
        end
        return
    end

    local popupVM = FindFirstOf("JHNeoUICommonPopupMsgVM")
    if not isValid(popupVM) then
        log("JHNeoUICommonPopupMsgVM not found, skipping side popups")
        return
    end

    for _, entry in ipairs(entries) do
        pcall(function()
            popupVM:Show_ItemAcquiredByItem(entry.ItemDefId, entry.Num or 1)
        end)
    end
end

local function installHooks()
    RegisterHook("/Script/JH.CompareSystem:RollItemAndDlgs", function(_, npcIdParam)
        if not config.enabled then
            state.preRollEntries = nil
            state.pendingRewardEntries = nil
            return
        end

        local npcId = npcIdParam:get()
        local npcInfo = state.npcFuncLib:GetNPCInfoById(npcId)
        if isValid(npcInfo) then
            state.preRollEntries = itemSpecsToEntries(npcInfo.ItemSpecs)
        else
            state.preRollEntries = nil
        end
    end, function(_, _, npcIdParam)
        if not config.enabled then
            state.pendingRewardEntries = nil
            return
        end

        local npcId = npcIdParam:get()
        local npcInfo = state.npcFuncLib:GetNPCInfoById(npcId)
        if not isValid(npcInfo) then
            return
        end

        local remainingItems = itemSpecsToEntries(npcInfo.ItemSpecs)
        state.pendingRewardEntries = mergeEntriesByDefId(state.preRollEntries)

        if #remainingItems > 0 then
            local itemManager = state.managerFuncLib:GetItemManager()
            if isValid(itemManager) then
                for _, item in ipairs(remainingItems) do
                    for _ = 1, item.Num do
                        itemManager:TakeItemFromNPCPrivateBag(npcId, item.ItemDefId)
                    end
                end
            end
        end

        if config.showPopup and #remainingItems > 0 then
            local popupEntries = mergeEntriesByDefId(remainingItems)
            ExecuteWithDelay(100, function()
                showItemPopups(popupEntries)
            end)
        end
    end)

    RegisterHook("/Script/JH.AsyncTaskOpenGatherResult:OpenGatherResult", function(_, _, inItemsParam)
        if not config.enabled or not state.pendingRewardEntries or #state.pendingRewardEntries == 0 then
            return
        end
        overwriteItemSpecs(inItemsParam:get(), state.pendingRewardEntries)
    end)
end

local function initWhenReady()
    state.npcFuncLib = StaticFindObject("/Script/JH.Default__NPCFuncLib")
    state.managerFuncLib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    state.itemFuncLib = StaticFindObject("/Script/JH.Default__ItemFuncLib")

    if not isValid(state.npcFuncLib) or not isValid(state.managerFuncLib) or not isValid(state.itemFuncLib) then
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
                        label = "切磋获取 NPC 全部背包物品",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            ModCore.Menu.SetEnabled(MOD_ID, "show_popup", config.enabled)
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_popup",
                        label = "补齐左侧获得物品提示",
                        default = config.showPopup,
                        onChange = function(val)
                            config.showPopup = val == true
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.showPopup = ModCore.Menu.Get(MOD_ID, "show_popup") ~= false
    ModCore.Menu.SetEnabled(MOD_ID, "show_popup", config.enabled)
end

local function start()
    registerMenu()
    waitForPlayerController(initWhenReady)
    log("loaded")
end

start()
