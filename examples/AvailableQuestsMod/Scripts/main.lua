-- AvailableQuestsMod
-- Adds a fourth accordion drawer ("可接取") to the native Quest screen
-- (BPMV_PrimeQuest), listing quests currently available to accept or trigger
-- in the active save (from NPCs, scene JHTriggerBox triggers, and quest items),
-- with dedicated golden highlighting for quests that only need specific
-- teammates in the party to trigger.

local UEHelpers = require("UEHelpers")
local QuestIndex = require("quest_index")

local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "AvailableQuestsMod"
local MOD_TITLE = "可接取任务列表"
local MENU_ORDER = 86

-- ESlateVisibility values
local VIS_VISIBLE = 0
local VIS_COLLAPSED = 1
local VIS_HIDDEN = 2
local VIS_HIT_TEST_INVISIBLE = 3
local VIS_SELF_HIT_TEST_INVISIBLE = 4

-- EQuestStep values
local STEP_NONE = 0
local STEP_REQUESTED = 1
local STEP_FAILED = 2
local STEP_UNREQUEST = 3
local STEP_FINISHED = 4

-- ERequirementType values
local REQ_ITEM = 1
local REQ_PRE_QUEST = 4
local REQ_FRIENDLINESS = 6
local REQ_HAS_QUEST = 10
local REQ_NO_QUEST = 11
local REQ_MONEY = 12
local REQ_FRIENDLINESS_UP = 14
local REQ_TEAM_MEMBER = 17

-- Native blueprint paths
local QUEST_VIEW_CLASS_PATH = "/Game/JH/JHNeoUI/Modules/Prime/quest/BPMV_PrimeQuest.BPMV_PrimeQuest_C"
local FUNC_VISUAL_SHOW = QUEST_VIEW_CLASS_PATH .. ":EVT_VisualShow"
local FUNC_CLICK_UNFINISHED = QUEST_VIEW_CLASS_PATH .. ":BndEvt__BPMV_PrimeQuest_LIST_Unfinished_K2Node_ComponentBoundEvent_0_TitleBtnClick__DelegateSignature"
local FUNC_CLICK_FINISHED = QUEST_VIEW_CLASS_PATH .. ":BndEvt__BPMV_PrimeQuest_LIST_Finished_K2Node_ComponentBoundEvent_1_TitleBtnClick__DelegateSignature"
local FUNC_CLICK_FAILED = QUEST_VIEW_CLASS_PATH .. ":BndEvt__BPMV_PrimeQuest_LIST_Failed_K2Node_ComponentBoundEvent_2_TitleBtnClick__DelegateSignature"
local FUNC_TAB_UNFINISHED = "/Script/JH.JHNeoUIQuestView:HandleTabShow_Unfinished"
local FUNC_TAB_FINISHED = "/Script/JH.JHNeoUIQuestView:HandleTabShow_Finished"
local FUNC_TAB_FAILED = "/Script/JH.JHNeoUIQuestView:HandleTabShow_Failed"
local FUNC_END_ANIM = "/Script/JH.JHNeoUIQuestView:EndAnimSession"
local FUNC_BTN_PRESS = "/Script/JH.JHNeoUIGamepadConfirmButton:HandleBtnMainPress"

local GPC_BTN_CLASS_PATH = "/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/JHGPCBtn.JHGPCBtn_C"
local GPC_BTN_TXT_CLASS_PATH = "/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/JHGPCBtn_TXT.JHGPCBtn_TXT_C"
local TEX_HEADER_BG = "/Game/JH/JHNeoUI/UIAssets/Prime/Quest/renwu04_miaoshubiaotikuang.renwu04_miaoshubiaotikuang"
local TEX_ICON_QUEST = "/Game/JH/JHNeoUI/UIAssets/Prime/Quest/renwu26_weiwancheng.renwu26_weiwancheng"
local TEX_ROW_BG = "/Game/JH/JHNeoUI/UIAssets/Prime/Quest/renwu02_renwuwenzidi.renwu02_renwuwenzidi"
local TEX_ROW_ACTIVE = "/Game/JH/JHNeoUI/UIAssets/Prime/Quest/renwu21_renwuxizhongkuang.renwu21_renwuxizhongkuang"

local NON_GAMEPLAY_LEVELS = {
    [""] = true,
    LV_NewGame = true,
    LV_00_P = true,
    LV_01_P = true,
    LV_110_P = true,
    LV_111_P = true,
}

local TELEPORT_COOLDOWN_SEC = 1.5
local TELEPORT_SAFE_OFFSET = 95.0
local TELEPORT_RETRY_MAX = 8
local TELEPORT_RETRY_DELAY_MS = 150
local TELEPORT_PENDING_TIMEOUT_SEC = 25.0

local SAFE_DIR_OFFSETS = {
    { 0.0, 1.0 },
    { 1.0, 0.0 },
    { 0.0, -1.0 },
    { -1.0, 0.0 },
    { 0.707, 0.707 },
    { -0.707, 0.707 },
    { 0.707, -0.707 },
    { -0.707, -0.707 },
}

-- Layout constants (matching BPMV_PrimeQuest CANVAS_Left 771x910 & CANVAS_RIGHT 971x910)
local DRAWER_X = 20.0
local DRAWER_W = 719.0
local HEADER_H = 48.0
local HEADER_STEP = 49.0

local ORIG_UNFINISHED_TOP = 70.0
local ORIG_UNFINISHED_H = 688.0
local COMPACT_UNFINISHED_H = 639.0

local ORIG_FINISHED_TOP = 769.0
local COMPACT_FINISHED_TOP = 720.0
local ORIG_FINISHED_BOTTOM = -514.0

local ORIG_FAILED_TOP = 818.0
local COMPACT_FAILED_TOP = 769.0
local ORIG_FAILED_BOTTOM = -558.0

local AVAIL_COLLAPSED_TOP = 818.0
local AVAIL_EXPANDED_TOP = 217.0
local AVAIL_EXPANDED_H = 650.0

local DETAIL_X = 24.0
local DETAIL_Y = 71.0
local DETAIL_W = 930.0
local DETAIL_H = 772.0

local ROW_H = 48.0

-- Palette (warm ink & parchment style matching native UI)
local COL_WHITE = { R = 0.94, G = 0.91, B = 0.84, A = 1.0 }
local COL_MUTED = { R = 0.72, G = 0.68, B = 0.59, A = 0.95 }
local COL_HEADER_ICON = { R = 0.95, G = 0.82, B = 0.42, A = 1.0 }
local COL_LOCAL = { R = 0.42, G = 0.90, B = 0.72, A = 1.0 }
local COL_READY_ACCENT = { R = 0.48, G = 0.84, B = 0.62, A = 0.95 }
local COL_DAILY = { R = 0.60, G = 0.78, B = 0.95, A = 0.96 }
local COL_MAIN = { R = 0.96, G = 0.66, B = 0.42, A = 0.98 }
local COL_MISSABLE = { R = 0.96, G = 0.50, B = 0.46, A = 0.98 }

-- Teammate-needed golden highlight palette
local COL_TEAM_BAR = { R = 1.00, G = 0.74, B = 0.20, A = 1.0 }
local COL_TEAM_BORDER = { R = 0.92, G = 0.68, B = 0.22, A = 0.92 }
local COL_TEAM_ROW_BG = { R = 0.26, G = 0.18, B = 0.05, A = 0.62 }
local COL_TEAM_TEXT = { R = 1.00, G = 0.86, B = 0.46, A = 1.0 }
local COL_TEAM_CARD_BG = { R = 0.22, G = 0.15, B = 0.04, A = 0.88 }

-- General card / row surfaces
local COL_ROW_BG_FALLBACK = { R = 0.08, G = 0.08, B = 0.07, A = 0.56 }
local COL_ROW_ACTIVE_FALLBACK = { R = 0.76, G = 0.64, B = 0.36, A = 0.38 }
local COL_CARD_BORDER = { R = 0.48, G = 0.42, B = 0.30, A = 0.68 }
local COL_CARD_BG = { R = 0.06, G = 0.06, B = 0.05, A = 0.72 }
local COL_HEADER_BG_FALLBACK = { R = 0.14, G = 0.12, B = 0.09, A = 0.92 }

local config = {
    enabled = true,
    enableTeleport = false,
    highlightNeedTeam = true,
    showDaily = false,
    showMain = false,
    currentMapFirst = true,
    showMissableTag = true,
}

local state = {
    hooksInstalled = false,
    hookedFuncs = {},
    btnPressHooked = false,
    assetsPreloaded = false,
    nativeCheckReqMode = nil, -- nil=untested, true=works, false=fallback
    views = {},               -- [viewAddr] = viewCtx
    btnActions = {},          -- [btnAddr] = { kind = "header"|"row"|"teleport", viewAddr = ..., ... }
    mapViewCache = {},
    npcNameCache = {},
    questNameCache = {},
    textures = {},
    teleportLockUntil = 0.0,
    teleportTicket = 0,
    pendingTeleport = nil,
}

local function log(msg)
    print(string.format("[%s] %s\n", MOD_ID, tostring(msg)))
end

local function isValid(obj)
    if obj == nil then
        return false
    end
    local ok, v = pcall(function()
        return obj:IsValid()
    end)
    return ok and v == true
end

local function toStr(val)
    if val == nil then
        return ""
    end
    if type(val) == "string" then
        return val
    end
    local ok, s = pcall(function()
        return val:ToString()
    end)
    if ok and type(s) == "string" then
        return s
    end
    return tostring(val)
end

local function trimStr(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function makeSlateColor(c)
    return {
        SpecifiedColor = { R = c.R, G = c.G, B = c.B, A = c.A },
        ColorUseRule = 0,
    }
end

-- ============================================================================
-- Engine Manager Helpers
-- ============================================================================

local function getManagerFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    return isValid(lib) and lib or nil
end

local function getQuestFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__QuestFuncLib")
    return isValid(lib) and lib or nil
end

local function getNPCFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__NPCFuncLib")
    return isValid(lib) and lib or nil
end

local function getQuestManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetQuestManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function getTeamManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetTeamManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function getNPCManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetNPCManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function getMapResManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetMapResManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function getWidgetBlueprintLibrary()
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    return isValid(lib) and lib or nil
end

local function getCurrentWorld()
    local lib = getManagerFuncLib()
    if lib then
        local ok, w = pcall(function()
            return lib:GetCurrentWorld()
        end)
        if ok and isValid(w) then
            return w
        end
    end
    local okW, w = pcall(UEHelpers.GetWorld)
    return (okW and isValid(w)) and w or nil
end

local function getPlayerController()
    local lib = getManagerFuncLib()
    if lib then
        local ok, pc = pcall(function()
            return lib:GetPlayerController(0)
        end)
        if ok and isValid(pc) then
            return pc
        end
    end
    local okPC, pc = pcall(UEHelpers.GetPlayerController)
    return (okPC and isValid(pc)) and pc or nil
end

local function createUserWidgetSafe(widgetClass, fallbackOuter)
    local wbl = getWidgetBlueprintLibrary()
    local world = getCurrentWorld()
    local pc = getPlayerController()
    if isValid(wbl) and isValid(world) and isValid(pc) then
        local ok, w = pcall(function()
            return wbl:Create(world, widgetClass, pc)
        end)
        if ok and isValid(w) then
            return w
        end
    end
    local okF, fb = pcall(StaticConstructObject, widgetClass, fallbackOuter)
    return (okF and isValid(fb)) and fb or nil
end

local function preloadTextures()
    if state.assetsPreloaded then
        return
    end
    state.assetsPreloaded = true

    local paths = {
        headerBg = TEX_HEADER_BG,
        iconQuest = TEX_ICON_QUEST,
        rowBg = TEX_ROW_BG,
        rowActive = TEX_ROW_ACTIVE,
    }
    for key, path in pairs(paths) do
        local obj = StaticFindObject(path)
        if not isValid(obj) then
            pcall(LoadAsset, path)
            obj = StaticFindObject(path)
        end
        if isValid(obj) then
            state.textures[key] = obj
        end
    end
    if not isValid(StaticFindObject(GPC_BTN_CLASS_PATH)) then
        pcall(LoadAsset, GPC_BTN_CLASS_PATH)
    end
    if not isValid(StaticFindObject(GPC_BTN_TXT_CLASS_PATH)) then
        pcall(LoadAsset, GPC_BTN_TXT_CLASS_PATH)
    end
end

local function getTexture(key)
    local tex = state.textures[key]
    if isValid(tex) then
        return tex
    end
    local map = {
        headerBg = TEX_HEADER_BG,
        iconQuest = TEX_ICON_QUEST,
        rowBg = TEX_ROW_BG,
        rowActive = TEX_ROW_ACTIVE,
    }
    local path = map[key]
    if not path then
        return nil
    end
    local obj = StaticFindObject(path)
    if isValid(obj) then
        state.textures[key] = obj
        return obj
    end
    return nil
end

-- ============================================================================
-- NPC / Map / Quest Name & Live Location Resolution
-- ============================================================================

local function getNPCName(npcId)
    if not npcId or npcId <= 0 then
        return ""
    end
    local cached = state.npcNameCache[npcId]
    if cached ~= nil then
        return cached
    end
    local indexed = QuestIndex.npcNames and QuestIndex.npcNames[npcId]
    if indexed and indexed ~= "" then
        state.npcNameCache[npcId] = indexed
        return indexed
    end
    local npcLib = getNPCFuncLib()
    if npcLib then
        local ok, txt = pcall(function()
            return npcLib:GetNPCNameById(npcId)
        end)
        if ok and txt ~= nil then
            local s = trimStr(toStr(txt))
            if s ~= "" then
                state.npcNameCache[npcId] = s
                return s
            end
        end
    end
    return "NPC#" .. tostring(npcId)
end

local function getMapViewName(levelName)
    local key = trimStr(levelName or "")
    if key == "" or key == "None" then
        return ""
    end
    local cached = state.mapViewCache[key]
    if cached ~= nil then
        return cached
    end
    local mapRes = getMapResManager()
    if mapRes then
        local ok, txt = pcall(function()
            return mapRes:GetMapViewName(UEHelpers.FindOrAddFName(key))
        end)
        if ok and txt ~= nil then
            local vn = trimStr(toStr(txt))
            if vn ~= "" and vn ~= "None" then
                state.mapViewCache[key] = vn
                return vn
            end
        end
    end
    return ""
end

local function getQuestDisplayName(questId)
    if not questId or questId <= 0 then
        return ""
    end
    local cached = state.questNameCache[questId]
    if cached ~= nil then
        return cached
    end
    local qLib = getQuestFuncLib()
    if qLib then
        local ok, info = pcall(function()
            return qLib:GetQuestInfo(questId)
        end)
        if ok and isValid(info) then
            local okN, nm = pcall(function()
                return trimStr(toStr(info.QuestName))
            end)
            if okN and nm ~= "" then
                state.questNameCache[questId] = nm
                return nm
            end
        end
    end
    return ""
end

local function isNonZeroVec(v)
    if not v then
        return false
    end
    local x = tonumber(v.X) or 0.0
    local y = tonumber(v.Y) or 0.0
    local z = tonumber(v.Z) or 0.0
    return (x * x + y * y + z * z) > 1.0
end

local function copyVec(v)
    if not v then
        return nil
    end
    local ok, x, y, z = pcall(function()
        return v.X, v.Y, v.Z
    end)
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return { X = x, Y = y, Z = z }
    end
    return nil
end

-- Resolves an NPC's live location & visibility:
-- returns { map = levelName, view = displayName, inParty = bool, isHidden = bool, dynamicLoc = vec|nil }
local function resolveNPCLiveLocation(npcId, fallbackMap, fallbackView)
    local res = {
        map = fallbackMap or "",
        view = fallbackView or "",
        inParty = false,
        isHidden = false,
        dynamicLoc = nil,
    }
    if not npcId or npcId <= 0 then
        return res
    end

    local teamMgr = getTeamManager()
    if teamMgr then
        local okT, inTeam = pcall(function()
            return teamMgr:IsInTeam(npcId)
        end)
        if okT and inTeam == true then
            res.inParty = true
        end
    end

    local npcMgr = getNPCManager()
    if npcMgr then
        local okI, info = pcall(function()
            return npcMgr:GetNPCInfo(npcId, false)
        end)
        if okI and isValid(info) then
            pcall(function()
                local loc = info.NPCLocation
                if loc ~= nil and loc.IsDynamic == true then
                    if loc.IsVisible == false then
                        res.isHidden = true
                    end
                    local mn = trimStr(toStr(loc.MapName))
                    if mn ~= "" and mn ~= "None" then
                        res.map = mn
                        local vn = getMapViewName(mn)
                        if vn ~= "" then
                            res.view = vn
                        end
                    end
                    local vec = copyVec(loc.Location)
                    if isNonZeroVec(vec) then
                        res.dynamicLoc = vec
                    end
                end
            end)
        end
    end

    if res.view == "" then
        local st = QuestIndex.npcStaticMaps and QuestIndex.npcStaticMaps[npcId]
        if st then
            if res.map == "" then
                res.map = st.map or ""
            end
            res.view = st.view or ""
        end
    end

    if res.view == "" and res.map ~= "" then
        res.view = getMapViewName(res.map)
    end

    return res
end

-- ============================================================================
-- Runtime Quest Availability Evaluator
-- ============================================================================

local function getQuestStepSafe(questMgr, questId)
    if not isValid(questMgr) or not questId or questId <= 0 then
        return STEP_NONE
    end
    local ok, step = pcall(function()
        return questMgr:GetQuestStep(questId)
    end)
    if ok and type(step) == "number" then
        return step
    end
    return STEP_NONE
end

local function isInTeamSafe(teamMgr, npcId)
    if not isValid(teamMgr) or not npcId or npcId <= 0 then
        return false
    end
    local ok, res = pcall(function()
        return teamMgr:IsInTeam(npcId)
    end)
    return ok and res == true
end

local function getHeroFriendlinessSafe(npcMgr, npcId)
    if not isValid(npcMgr) or not npcId or npcId <= 0 then
        return nil
    end
    local okH, hero = pcall(function()
        return npcMgr:GetNPCInfo(0, false)
    end)
    if not okH or not isValid(hero) then
        return nil
    end
    local found = nil
    pcall(function()
        local fmap = hero.Friendliness
        if fmap and fmap.ForEach then
            fmap:ForEach(function(kP, vP)
                if found ~= nil then
                    return
                end
                local okKV, k, v = pcall(function()
                    return kP:get(), vP:get()
                end)
                if okKV and k == npcId and type(v) == "number" then
                    if v > 127 then
                        v = v - 256
                    end
                    found = v
                end
            end)
        end
    end)
    return found
end

local function checkRequirementNative(qLib, req)
    if not isValid(qLib) then
        return nil
    end
    if state.nativeCheckReqMode == false then
        return nil
    end
    local ok, res = pcall(function()
        return qLib:CheckRequirement(
            { Type = req.t, ID = req.id, Num = req.n },
            { ObjectState = nil, IntState = 0 }
        )
    end)
    if ok and type(res) == "boolean" then
        state.nativeCheckReqMode = true
        return res
    end
    -- Try fallback once without setting permanent failure if first call returned nil
    if state.nativeCheckReqMode == nil then
        state.nativeCheckReqMode = false
        log("QuestFuncLib:CheckRequirement unavailable in Lua struct bridge; using direct Lua evaluator")
    end
    return nil
end

local function evaluateNonTeamRequirement(questMgr, npcMgr, qLib, req)
    local t = req.t
    -- 1. Try native CheckRequirement first (100% faithful to C++ for DLC/NoQuest/Item/Money/etc.)
    local nativeRes = checkRequirementNative(qLib, req)
    if nativeRes ~= nil then
        return nativeRes
    end

    -- 2. Direct Lua fallback for common requirement types
    if t == REQ_PRE_QUEST then
        local step = getQuestStepSafe(questMgr, req.id)
        return step == math.floor(req.n + 0.5)
    elseif t == REQ_HAS_QUEST then
        local ok, has = pcall(function()
            return questMgr:HasQuest(req.id)
        end)
        return ok and has == true
    elseif t == REQ_NO_QUEST then
        local step = getQuestStepSafe(questMgr, req.id)
        local target = math.floor(req.n + 0.5)
        if target == 0 then
            return step == STEP_NONE or step == STEP_UNREQUEST
        else
            return step ~= target
        end
    elseif t == REQ_FRIENDLINESS then
        local f = getHeroFriendlinessSafe(npcMgr, req.id)
        return f ~= nil and f >= req.n
    elseif t == REQ_FRIENDLINESS_UP then
        local f = getHeroFriendlinessSafe(npcMgr, req.id)
        return f ~= nil and f <= req.n
    end

    -- Conservative fallback for unknown/DLC types when native check unavailable
    return false
end

local function isQuestAlreadyStartedOrEnded(questMgr, entry)
    for _, cid in ipairs(entry.checkIds) do
        local step = getQuestStepSafe(questMgr, cid)
        if step == STEP_REQUESTED or step == STEP_FAILED or step == STEP_FINISHED then
            return true
        end
    end
    return false
end

local function evaluateTrigger(questMgr, teamMgr, npcMgr, qLib, trigger)
    -- If starterId itself is already finished or active, skip
    local starterStep = getQuestStepSafe(questMgr, trigger.starterId)
    if starterStep == STEP_REQUESTED or starterStep == STEP_FINISHED then
        return nil
    end

    local teamReqs = {}
    local otherReqs = {}
    for _, r in ipairs(trigger.reqs or {}) do
        if r.t == REQ_TEAM_MEMBER then
            teamReqs[#teamReqs + 1] = r
        else
            otherReqs[#otherReqs + 1] = r
        end
    end

    -- All non-team requirements must be satisfied
    for _, r in ipairs(otherReqs) do
        if not evaluateNonTeamRequirement(questMgr, npcMgr, qLib, r) then
            return nil
        end
    end

    -- Check NPC visibility for NPC-started quests (hide if NPC is explicitly hidden dynamically)
    local npcLoc = nil
    if trigger.kind == "npc" and trigger.npcId then
        npcLoc = resolveNPCLiveLocation(trigger.npcId, trigger.map, trigger.mapView)
        if npcLoc.isHidden then
            return nil
        end
    end

    -- Evaluate team requirements separately so we can highlight "missing teammates only"
    local missingTeam = {}
    local presentTeam = {}
    for _, tr in ipairs(teamReqs) do
        local nid = tr.id
        local nm = getNPCName(nid)
        if isInTeamSafe(teamMgr, nid) then
            presentTeam[#presentTeam + 1] = { id = nid, name = nm }
        else
            local loc = resolveNPCLiveLocation(nid, nil, nil)
            missingTeam[#missingTeam + 1] = {
                id = nid,
                name = nm,
                map = loc.map,
                mapView = loc.view,
                isHidden = loc.isHidden,
                dynamicLoc = loc.dynamicLoc,
            }
        end
    end

    -- For NPC triggers with no missing teammates, cross-verify with native QuestManager:CanRequest
    if trigger.kind == "npc" and #missingTeam == 0 then
        local okCan, canReq = pcall(function()
            return questMgr:CanRequest(trigger.starterId)
        end)
        if okCan and canReq == false then
            return nil
        end
    end

    if #missingTeam > 0 and not config.highlightNeedTeam then
        return nil
    end

    local targetMap = trigger.map or ""
    local targetView = trigger.mapView or ""
    if trigger.kind == "npc" and npcLoc then
        if npcLoc.inParty then
            targetView = "队中"
            targetMap = ""
        else
            if npcLoc.map ~= "" then
                targetMap = npcLoc.map
            end
            if npcLoc.view ~= "" then
                targetView = npcLoc.view
            end
        end
    end
    if targetView == "" and targetMap ~= "" then
        targetView = getMapViewName(targetMap)
    end

    return {
        trigger = trigger,
        needTeam = (#missingTeam > 0),
        missingTeam = missingTeam,
        presentTeam = presentTeam,
        targetMap = targetMap,
        targetView = targetView,
        targetLoc = (trigger.kind == "npc" and npcLoc and npcLoc.dynamicLoc) or trigger.loc,
        npcName = trigger.npcId and getNPCName(trigger.npcId) or "",
        npcInParty = npcLoc and npcLoc.inParty == true or false,
    }
end

local function computeAvailableQuests()
    local questMgr = getQuestManager()
    if not isValid(questMgr) then
        return {}
    end
    local teamMgr = getTeamManager()
    local npcMgr = getNPCManager()
    local qLib = getQuestFuncLib()

    local curMap = trimStr(ModCore.Game.GetCurrentMap() or "")
    local curMapView = getMapViewName(curMap)

    local results = {}
    for _, entry in ipairs(QuestIndex.quests) do
        local catOk = (entry.cat == "side")
            or (entry.cat == "daily" and config.showDaily)
            or (entry.cat == "main" and config.showMain)

        if catOk and not isQuestAlreadyStartedOrEnded(questMgr, entry) then
            local bestEval = nil
            for _, trig in ipairs(entry.triggers) do
                local ev = evaluateTrigger(questMgr, teamMgr, npcMgr, qLib, trig)
                if ev then
                    if not bestEval then
                        bestEval = ev
                    elseif bestEval.needTeam and not ev.needTeam then
                        -- Prefer directly triggerable entry over missing-team entry
                        bestEval = ev
                    elseif bestEval.needTeam and ev.needTeam and #ev.missingTeam < #bestEval.missingTeam then
                        bestEval = ev
                    end
                    if not bestEval.needTeam then
                        break
                    end
                end
            end

            if bestEval then
                local isLocal = false
                if curMap ~= "" and bestEval.targetMap ~= "" and bestEval.targetMap == curMap then
                    isLocal = true
                elseif curMapView ~= "" and bestEval.targetView ~= "" and bestEval.targetView == curMapView then
                    isLocal = true
                end

                results[#results + 1] = {
                    entry = entry,
                    eval = bestEval,
                    isLocal = isLocal,
                    needTeam = bestEval.needTeam,
                }
            end
        end
    end

    local catWeight = { side = 1, main = 2, daily = 3 }
    table.sort(results, function(a, b)
        -- 1. Current map first (if enabled)
        if config.currentMapFirst and a.isLocal ~= b.isLocal then
            return a.isLocal
        end
        -- 2. Highlighted missing-team quests stand out near the top of their group
        if a.needTeam ~= b.needTeam then
            return a.needTeam
        end
        -- 3. Category order: side -> main -> daily
        local wa = catWeight[a.entry.cat] or 9
        local wb = catWeight[b.entry.cat] or 9
        if wa ~= wb then
            return wa < wb
        end
        return a.entry.id < b.entry.id
    end)

    return results
end

-- ============================================================================
-- Optional Teleportation (Disabled by Default via ModCore Setting)
-- ============================================================================

local function getJHNeoUISubsystem()
    local ok, sub = pcall(FindFirstOf, "JHNeoUISubsystem")
    return (ok and isValid(sub)) and sub or nil
end

local function getAsyncChangeMapClass()
    local cdo = StaticFindObject("/Script/JH.Default__AsyncTaskChangeSceneMap")
    return isValid(cdo) and cdo or nil
end

local function getHeroActor(world)
    local npcLib = getNPCFuncLib()
    if npcLib and isValid(world) then
        local ok, hero = pcall(function()
            return npcLib:GetSceneHero(world)
        end)
        if ok and isValid(hero) then
            return hero
        end
    end
    local pc = getPlayerController()
    if isValid(pc) then
        local okP, pawn = pcall(function()
            return pc:K2_GetPawn()
        end)
        if okP and isValid(pawn) then
            return pawn
        end
    end
    return nil
end

local function playUIErrorSound()
    local uiSub = getJHNeoUISubsystem()
    if not isValid(uiSub) then
        return
    end
    pcall(function()
        local sndMgr = uiSub.SoundManager
        if isValid(sndMgr) and sndMgr.PlayCommonError then
            sndMgr:PlayCommonError()
        end
    end)
end

local function isDialogCurrentlyOpen(uiSub)
    if not isValid(uiSub) then
        return false
    end
    local okView, dlgView = pcall(function()
        return uiSub:GetDialogView()
    end)
    if not okView or not isValid(dlgView) then
        return false
    end
    local okVis, vis = pcall(function()
        return dlgView:GetVisibility()
    end)
    if not okVis or type(vis) ~= "number" then
        return false
    end
    return vis ~= VIS_COLLAPSED and vis ~= VIS_HIDDEN
end

local function closeMenusToHUD()
    local uiSub = getJHNeoUISubsystem()
    if not isValid(uiSub) then
        return
    end
    pcall(function()
        uiSub:GotoDefaultStatus()
    end)
end

local function getWorldWalkLocation(npcId)
    local npcMgr = getNPCManager()
    if not npcMgr or not npcId or npcId <= 0 then
        return nil
    end
    local found = nil
    pcall(function()
        local wmap = npcMgr.WorldWalkNPCInfos
        if not wmap or not wmap.ForEach then
            return
        end
        wmap:ForEach(function(kParam, vParam)
            if found ~= nil then
                return
            end
            local okKV, k, v = pcall(function()
                return kParam:get(), vParam:get()
            end)
            if okKV and k == npcId and v ~= nil then
                local loc = copyVec(v.CurrentLocation)
                if isNonZeroVec(loc) then
                    found = loc
                end
            end
        end)
    end)
    return found
end

local function findSceneNPCActor(npcId)
    if not npcId or npcId <= 0 then
        return nil
    end
    local okList, actors = pcall(FindAllOf, "SceneNPC")
    if not okList or not actors then
        return nil
    end
    local hiddenFallback = nil
    for _, actor in ipairs(actors) do
        if isValid(actor) then
            local okId, aid = pcall(function()
                return actor.NPCId
            end)
            if okId and aid == npcId then
                local hidden = false
                pcall(function()
                    if actor.IsHidden then
                        hidden = actor:IsHidden() == true
                    else
                        hidden = actor.bHidden == true
                    end
                end)
                if not hidden then
                    return actor
                elseif not hiddenFallback then
                    hiddenFallback = actor
                end
            end
        end
    end
    return hiddenFallback
end

local function getHeroRotationSafe(hero)
    local rot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    if not isValid(hero) then
        return rot
    end
    pcall(function()
        local r = hero:K2_GetActorRotation()
        if r ~= nil and type(r.Pitch) == "number" and type(r.Yaw) == "number" and type(r.Roll) == "number" then
            rot = { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }
        end
    end)
    return rot
end

local function teleportHeroNearPoint(hero, targetLoc, offsetDist)
    if not isValid(hero) or not isNonZeroVec(targetLoc) then
        return false
    end
    local rot = getHeroRotationSafe(hero)
    local baseZ = targetLoc.Z + 8.0
    local dist = offsetDist or TELEPORT_SAFE_OFFSET

    for _, dir in ipairs(SAFE_DIR_OFFSETS) do
        local cand = {
            X = targetLoc.X + dir[1] * dist,
            Y = targetLoc.Y + dir[2] * dist,
            Z = baseZ,
        }
        local ok, moved = pcall(function()
            return hero:K2_TeleportTo(cand, rot)
        end)
        if ok and moved == true then
            return true
        end
    end

    local okExact, movedExact = pcall(function()
        return hero:K2_TeleportTo({ X = targetLoc.X, Y = targetLoc.Y, Z = baseZ }, rot)
    end)
    return okExact and movedExact == true
end

local function tryPlaceHeroNearSceneNPC(npcId)
    local world = getCurrentWorld()
    local hero = getHeroActor(world)
    if not isValid(world) or not isValid(hero) then
        return false
    end
    local npcActor = findSceneNPCActor(npcId)
    if not isValid(npcActor) then
        return false
    end
    local okLoc, rawLoc = pcall(function()
        return npcActor:K2_GetActorLocation()
    end)
    local npcLoc = okLoc and copyVec(rawLoc) or nil
    if not isNonZeroVec(npcLoc) then
        return false
    end
    return teleportHeroNearPoint(hero, npcLoc, TELEPORT_SAFE_OFFSET)
end

local function clearPendingTeleport()
    state.pendingTeleport = nil
end

local function runPendingTeleportLocate(ticket, attempt)
    local pending = state.pendingTeleport
    if not pending or pending.ticket ~= ticket then
        return
    end
    if (os.clock() - pending.startedAt) > TELEPORT_PENDING_TIMEOUT_SEC then
        clearPendingTeleport()
        return
    end

    local curMap = trimStr(ModCore.Game.GetCurrentMap() or "")
    if curMap ~= pending.targetMap then
        return
    end

    -- NPC target: retry locating live SceneNPC actor
    if pending.npcId and pending.npcId > 0 then
        if tryPlaceHeroNearSceneNPC(pending.npcId) then
            local label = pending.label
            local viewName = pending.targetView
            clearPendingTeleport()
            ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color>（%s）", label, viewName))
            return
        end
        if attempt < TELEPORT_RETRY_MAX then
            ExecuteWithDelay(TELEPORT_RETRY_DELAY_MS, function()
                ExecuteInGameThread(function()
                    runPendingTeleportLocate(ticket, attempt + 1)
                end)
            end)
            return
        end
    end

    -- Trigger-box or NPC fallback coordinate placement
    local world = getCurrentWorld()
    local hero = getHeroActor(world)
    local label = pending.label
    local viewName = pending.targetView
    local fb = pending.fallbackLoc
    clearPendingTeleport()

    if isNonZeroVec(fb) and isValid(hero) then
        if teleportHeroNearPoint(hero, fb, pending.offsetDist or TELEPORT_SAFE_OFFSET) then
            ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color> 附近（%s）", label, viewName))
            return
        end
    end
    ModCore.UI.Notify(string.format("已到达 <color=gold>%s</color>（%s）", viewName, label), "info")
end

local function onArrivedAtMapForTeleport(currentMap)
    local pending = state.pendingTeleport
    if not pending or pending.locating then
        return
    end
    if trimStr(currentMap or "") ~= pending.targetMap then
        return
    end
    pending.locating = true
    local ticket = pending.ticket
    ExecuteWithDelay(150, function()
        ExecuteInGameThread(function()
            runPendingTeleportLocate(ticket, 1)
        end)
    end)
end

-- target = { targetMap, targetView, label, npcId?, targetLoc?, offsetDist? }
local function triggerTeleportToTarget(target)
    if not config.enableTeleport or not target or not target.targetMap or target.targetMap == "" then
        return
    end

    local now = os.clock()
    if now < state.teleportLockUntil then
        return
    end

    if ModCore.Game.IsFighting() then
        playUIErrorSound()
        ModCore.UI.Notify("战斗中无法传送", "warning")
        return
    end

    local curMap = trimStr(ModCore.Game.GetCurrentMap() or "")
    if NON_GAMEPLAY_LEVELS[curMap] then
        playUIErrorSound()
        ModCore.UI.Notify("当前场景无法传送", "warning")
        return
    end

    local uiSub = getJHNeoUISubsystem()
    if isDialogCurrentlyOpen(uiSub) then
        playUIErrorSound()
        ModCore.UI.Notify("剧情对话中无法传送", "warning")
        return
    end

    local world = getCurrentWorld()
    if not isValid(world) then
        playUIErrorSound()
        ModCore.UI.Notify("无法获取当前场景，传送取消", "warning")
        return
    end

    state.teleportLockUntil = now + TELEPORT_COOLDOWN_SEC

    local targetMap = target.targetMap
    local targetView = (target.targetView and target.targetView ~= "") and target.targetView or getMapViewName(targetMap)
    if targetView == "" then
        targetView = targetMap
    end
    local label = (target.label and target.label ~= "") and target.label or targetView
    local npcId = target.npcId
    local targetLoc = target.targetLoc
    local offsetDist = target.offsetDist or TELEPORT_SAFE_OFFSET

    -- Case 1: Same map -> close UI and position hero directly near NPC or trigger location
    if curMap == targetMap then
        closeMenusToHUD()
        if npcId and npcId > 0 then
            if tryPlaceHeroNearSceneNPC(npcId) then
                ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color>", label))
                return
            end
            local walkLoc = getWorldWalkLocation(npcId)
            local fb = isNonZeroVec(targetLoc) and targetLoc or walkLoc
            if isNonZeroVec(fb) then
                local hero = getHeroActor(world)
                if teleportHeroNearPoint(hero, fb, offsetDist) then
                    ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color> 附近", label))
                    return
                end
            end
            ModCore.UI.Notify(string.format("当前地图未找到 <color=gold>%s</color>（可能暂未出现）", label), "warning")
            return
        else
            if isNonZeroVec(targetLoc) then
                local hero = getHeroActor(world)
                if teleportHeroNearPoint(hero, targetLoc, offsetDist) then
                    ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color> 触发区域附近", label))
                    return
                end
            end
            ModCore.UI.Notify(string.format("已在目标地图 <color=gold>%s</color>", targetView), "info")
            return
        end
    end

    -- Case 2: Cross-level -> native AsyncTaskChangeSceneMap + post-load precise placement
    local asyncCls = getAsyncChangeMapClass()
    if not isValid(asyncCls) then
        ModCore.UI.Notify("传送组件未就绪，请稍后重试", "warning")
        return
    end

    local isWorldMap = (targetMap == "LV_World" or targetMap == "LV_World_2")
    local initialLoc = { X = 0.0, Y = 0.0, Z = 0.0 }
    local hintLoc = nil

    if npcId and npcId > 0 then
        local walkLoc = getWorldWalkLocation(npcId)
        if isWorldMap and isNonZeroVec(walkLoc) then
            initialLoc = walkLoc
            hintLoc = walkLoc
        elseif isNonZeroVec(targetLoc) then
            hintLoc = targetLoc
            if isWorldMap then
                initialLoc = targetLoc
            end
        elseif isNonZeroVec(walkLoc) then
            hintLoc = walkLoc
        end
    else
        if isNonZeroVec(targetLoc) then
            hintLoc = targetLoc
            if isWorldMap then
                initialLoc = targetLoc
            end
        end
    end

    state.teleportTicket = state.teleportTicket + 1
    state.pendingTeleport = {
        ticket = state.teleportTicket,
        npcId = npcId,
        label = label,
        targetMap = targetMap,
        targetView = targetView,
        fallbackLoc = hintLoc,
        offsetDist = offsetDist,
        startedAt = now,
        locating = false,
    }

    closeMenusToHUD()

    local okCall, errCall = pcall(function()
        asyncCls:ChangeSceneMap(
            world,
            UEHelpers.FindOrAddFName(targetMap),
            initialLoc,
            3,
            true,
            true,
            true,
            true,
            false
        )
    end)

    if not okCall then
        clearPendingTeleport()
        log("ChangeSceneMap failed for " .. tostring(targetMap) .. ": " .. tostring(errCall))
        ModCore.UI.Notify("前往 " .. targetView .. " 失败", "error")
        return
    end

    log(string.format("teleport initiated: %s -> %s (%s)", curMap, targetMap, label))
end

-- ============================================================================
-- UMG Styling & Construction Helpers
-- ============================================================================

local function copyFontWithSize(tb, templateFont, sizeOverride)
    if not isValid(tb) then
        return
    end
    if templateFont ~= nil then
        pcall(function()
            tb:SetFont(templateFont)
            if sizeOverride then
                local f = tb.Font
                f.Size = sizeOverride
                tb:SetFont(f)
            end
        end)
    end
    pcall(function()
        tb:SetShadowOffset({ X = 1.0, Y = 1.0 })
        tb:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.85 })
    end)
end

local function setTextStyle(tb, templateFont, size, color, justification, autoWrap)
    if not isValid(tb) then
        return
    end
    copyFontWithSize(tb, templateFont, size)
    if color then
        pcall(function()
            tb:SetColorAndOpacity(makeSlateColor(color))
        end)
    end
    if justification ~= nil then
        pcall(function()
            tb:SetJustification(justification)
        end)
    end
    if autoWrap ~= nil then
        pcall(function()
            tb:SetAutoWrapText(autoWrap)
        end)
    end
end

local function createTextBlock(owner, text, templateFont, size, color, justification, autoWrap)
    local cls = StaticFindObject("/Script/UMG.TextBlock")
    if not isValid(cls) then
        return nil
    end
    local ok, tb = pcall(StaticConstructObject, cls, owner)
    if not ok or not isValid(tb) then
        return nil
    end
    setTextStyle(tb, templateFont, size, color, justification or 0, autoWrap == true)
    pcall(function()
        tb:SetText(FText(text or ""))
        tb:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)
    return tb
end

local function createBorder(owner, bgColor, padL, padT, padR, padB, visibility)
    local cls = StaticFindObject("/Script/UMG.Border")
    if not isValid(cls) then
        return nil
    end
    local ok, b = pcall(StaticConstructObject, cls, owner)
    if not ok or not isValid(b) then
        return nil
    end
    if bgColor then
        pcall(function()
            b:SetBrushColor(bgColor)
        end)
    end
    if padL ~= nil then
        pcall(function()
            b:SetPadding({ Left = padL, Top = padT or padL, Right = padR or padL, Bottom = padB or padT or padL })
        end)
    end
    pcall(function()
        b:SetHorizontalAlignment(0) -- Fill
        b:SetVerticalAlignment(0)   -- Fill
        b:SetVisibility(visibility or VIS_HIT_TEST_INVISIBLE)
    end)
    return b
end

local function createImage(owner, tex, tint)
    local cls = StaticFindObject("/Script/UMG.Image")
    if not isValid(cls) then
        return nil
    end
    local ok, img = pcall(StaticConstructObject, cls, owner)
    if not ok or not isValid(img) then
        return nil
    end
    if isValid(tex) then
        pcall(function()
            img:SetBrushFromTexture(tex, false)
        end)
    end
    if tint then
        pcall(function()
            img:SetColorAndOpacity(tint)
        end)
    end
    pcall(function()
        img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)
    return img
end

local function createHitButton(owner)
    local btnCls = StaticFindObject(GPC_BTN_CLASS_PATH)
    if not isValid(btnCls) then
        pcall(LoadAsset, GPC_BTN_CLASS_PATH)
        btnCls = StaticFindObject(GPC_BTN_CLASS_PATH)
    end
    if not isValid(btnCls) then
        return nil, nil
    end
    local btn = createUserWidgetSafe(btnCls, owner)
    if not isValid(btn) then
        return nil, nil
    end
    pcall(function()
        btn.bEnableDoubleClick = false
        btn.bIsFocusable = false
    end)
    pcall(function()
        local bm = btn.BtnMain
        if isValid(bm) then
            bm.IsFocusable = false
        end
    end)
    local okA, addr = pcall(function()
        return btn:GetAddress()
    end)
    return btn, (okA and addr or nil)
end

local function setCanvasSlotRect(slot, x, y, w, h, zOrder)
    if not isValid(slot) then
        return
    end
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
        slot:SetAlignment({ X = 0.0, Y = 0.0 })
        slot:SetAutoSize(false)
        slot:SetPosition({ X = x, Y = y })
        slot:SetSize({ X = w, Y = h })
        if zOrder ~= nil then
            slot:SetZOrder(zOrder)
        end
    end)
end

-- ============================================================================
-- Accordion Geometry & Native Tab Synchronization
-- ============================================================================

local function getQuestViewCanvases(view)
    if not isValid(view) then
        return nil, nil
    end
    local canvasLeft = nil
    local canvasRight = nil
    pcall(function()
        if isValid(view.LIST_Unfinished) then
            canvasLeft = view.LIST_Unfinished:GetParent()
        end
    end)
    if not isValid(canvasLeft) then
        pcall(function()
            canvasLeft = view.CANVAS_Left
        end)
    end
    pcall(function()
        if isValid(view.VE_Detail) then
            canvasRight = view.VE_Detail:GetParent()
        end
    end)
    if not isValid(canvasRight) then
        pcall(function()
            canvasRight = view.CANVAS_RIGHT
        end)
    end
    return (isValid(canvasLeft) and canvasLeft or nil), (isValid(canvasRight) and canvasRight or nil)
end

local function setNativeListSlotPosition(listWidget, top, height, bottomOffset)
    if not isValid(listWidget) then
        return
    end
    pcall(function()
        local slot = listWidget.Slot
        if not isValid(slot) then
            return
        end
        if height ~= nil then
            local pos = slot:GetPosition()
            local sz = slot:GetSize()
            slot:SetPosition({ X = (pos and pos.X) or DRAWER_X, Y = top })
            slot:SetSize({ X = (sz and sz.X) or 725.0, Y = height })
        else
            local off = slot:GetOffsets()
            if off ~= nil then
                slot:SetOffsets({
                    Left = off.Left,
                    Top = top,
                    Right = off.Right,
                    Bottom = (bottomOffset ~= nil) and bottomOffset or off.Bottom,
                })
            else
                local pos = slot:GetPosition()
                slot:SetPosition({ X = (pos and pos.X) or DRAWER_X, Y = top })
            end
        end
    end)
end

local function setNativeListBodyVisible(listWidget, visible)
    if not isValid(listWidget) then
        return
    end
    pcall(function()
        local lv = listWidget.LIST
        if isValid(lv) then
            lv:SetVisibility(visible and VIS_VISIBLE or VIS_COLLAPSED)
        end
    end)
end

local function setNativeListBodyBottom(listWidget, bottomVal)
    if not isValid(listWidget) then
        return
    end
    pcall(function()
        local lv = listWidget.LIST
        if isValid(lv) and isValid(lv.Slot) then
            local off = lv.Slot:GetOffsets()
            if off ~= nil then
                lv.Slot:SetOffsets({
                    Left = off.Left,
                    Top = off.Top,
                    Right = off.Right,
                    Bottom = bottomVal,
                })
            end
        end
    end)
end

local function detectNativeActiveTab(view)
    if not isValid(view) then
        return 0
    end
    local ok, cur = pcall(function()
        return view:GetCurrentList()
    end)
    if ok and isValid(cur) then
        local okC, cAddr = pcall(function() return cur:GetAddress() end)
        if okC then
            if isValid(view.LIST_Finished) then
                local okF, fAddr = pcall(function() return view.LIST_Finished:GetAddress() end)
                if okF and fAddr == cAddr then
                    return 1
                end
            end
            if isValid(view.LIST_Failed) then
                local okFa, faAddr = pcall(function() return view.LIST_Failed:GetAddress() end)
                if okFa and faAddr == cAddr then
                    return 2
                end
            end
        end
    end
    return 0
end

local function restoreNativeLayoutCompletely(view, ctx)
    if not isValid(view) then
        return
    end
    setNativeListSlotPosition(view.LIST_Unfinished, ORIG_UNFINISHED_TOP, ORIG_UNFINISHED_H, nil)
    setNativeListSlotPosition(view.LIST_Finished, ORIG_FINISHED_TOP, nil, ORIG_FINISHED_BOTTOM)
    setNativeListSlotPosition(view.LIST_Failed, ORIG_FAILED_TOP, nil, ORIG_FAILED_BOTTOM)
    setNativeListBodyBottom(view.LIST_Unfinished, -16.0)
    setNativeListBodyBottom(view.LIST_Finished, -16.0)
    setNativeListBodyBottom(view.LIST_Failed, -16.0)

    setNativeListBodyVisible(view.LIST_Unfinished, true)
    setNativeListBodyVisible(view.LIST_Finished, true)
    setNativeListBodyVisible(view.LIST_Failed, true)

    local tab = detectNativeActiveTab(view)
    pcall(function()
        if isValid(view.LIST_Finished) then
            view.LIST_Finished:SetRenderTranslation({ X = 0.0, Y = (tab >= 1) and -650.0 or 0.0 })
        end
        if isValid(view.LIST_Failed) then
            view.LIST_Failed:SetRenderTranslation({ X = 0.0, Y = (tab >= 2) and -650.0 or 0.0 })
        end
        if isValid(view.VE_Detail) then
            view.VE_Detail:SetVisibility(VIS_VISIBLE)
        end
    end)

    if ctx then
        ctx.availableOpen = false
        if isValid(ctx.drawerCanvas) then
            pcall(function() ctx.drawerCanvas:SetVisibility(VIS_COLLAPSED) end)
        end
        if isValid(ctx.detailPanel) then
            pcall(function() ctx.detailPanel:SetVisibility(VIS_COLLAPSED) end)
        end
    end
end

local function applyFourDrawerLayout(view, ctx, snapTransform)
    if not isValid(view) or not ctx then
        return
    end
    if not config.enabled then
        restoreNativeLayoutCompletely(view, ctx)
        return
    end

    if isValid(ctx.drawerCanvas) then
        pcall(function() ctx.drawerCanvas:SetVisibility(VIS_VISIBLE) end)
    end

    if ctx.availableOpen then
        -- Fourth drawer expanded: stack native 3 headers neatly at top (70, 119, 168)
        setNativeListSlotPosition(view.LIST_Unfinished, ORIG_UNFINISHED_TOP, HEADER_H, nil)
        setNativeListSlotPosition(view.LIST_Finished, ORIG_UNFINISHED_TOP + HEADER_STEP, nil, ORIG_FINISHED_BOTTOM)
        setNativeListSlotPosition(view.LIST_Failed, ORIG_UNFINISHED_TOP + HEADER_STEP * 2, nil, ORIG_FAILED_BOTTOM)

        pcall(function()
            if isValid(view.LIST_Finished) then
                view.LIST_Finished:SetRenderTranslation({ X = 0.0, Y = 0.0 })
            end
            if isValid(view.LIST_Failed) then
                view.LIST_Failed:SetRenderTranslation({ X = 0.0, Y = 0.0 })
            end
        end)

        setNativeListBodyVisible(view.LIST_Unfinished, false)
        setNativeListBodyVisible(view.LIST_Finished, false)
        setNativeListBodyVisible(view.LIST_Failed, false)

        setCanvasSlotRect(ctx.drawerSlot, DRAWER_X, AVAIL_EXPANDED_TOP, DRAWER_W, AVAIL_EXPANDED_H, 16)
        if isValid(ctx.listScroll) then
            pcall(function() ctx.listScroll:SetVisibility(VIS_VISIBLE) end)
        end
        if isValid(view.VE_Detail) then
            pcall(function() view.VE_Detail:SetVisibility(VIS_COLLAPSED) end)
        end
        if isValid(ctx.detailPanel) then
            pcall(function() ctx.detailPanel:SetVisibility(VIS_VISIBLE) end)
        end
    else
        -- Native tab active (0=Unfinished, 1=Finished, 2=Failed): keep 4th drawer docked at Y=818
        local tab = ctx.nativeTab
        if tab == nil then
            tab = detectNativeActiveTab(view)
            ctx.nativeTab = tab
        end

        setNativeListSlotPosition(view.LIST_Unfinished, ORIG_UNFINISHED_TOP, COMPACT_UNFINISHED_H, nil)
        setNativeListSlotPosition(
            view.LIST_Finished,
            (tab >= 1) and ORIG_FINISHED_TOP or COMPACT_FINISHED_TOP,
            nil,
            ORIG_FINISHED_BOTTOM
        )
        setNativeListSlotPosition(
            view.LIST_Failed,
            (tab >= 2) and ORIG_FAILED_TOP or COMPACT_FAILED_TOP,
            nil,
            ORIG_FAILED_BOTTOM
        )

        -- Shrink each native LIST's CanvasPanelSlot bottom inset (Anchors 0,0->1,1: positive Bottom shrinks inward)
        -- so the scroll area and scrollbar stop cleanly ~11px above the collapsed header below:
        --   Unfinished: bottom = 70 + 639 - 0   = 709 (above Finished @ 720)
        --   Finished:   bottom = 119 + 655 - 16 = 758 (above Failed   @ 769)
        --   Failed:     bottom = 168 + 650 - 11 = 807 (above Available @ 818)
        setNativeListBodyBottom(view.LIST_Unfinished, 0.0)
        setNativeListBodyBottom(view.LIST_Finished, 16.0)
        setNativeListBodyBottom(view.LIST_Failed, 11.0)

        if snapTransform then
            pcall(function()
                if isValid(view.LIST_Finished) then
                    view.LIST_Finished:SetRenderTranslation({ X = 0.0, Y = (tab >= 1) and -650.0 or 0.0 })
                end
                if isValid(view.LIST_Failed) then
                    view.LIST_Failed:SetRenderTranslation({ X = 0.0, Y = (tab >= 2) and -650.0 or 0.0 })
                end
            end)
        end

        -- Keep all native LIST visibility restored so native FadeInAnim/FadeOutAnim owns opacity
        setNativeListBodyVisible(view.LIST_Unfinished, true)
        setNativeListBodyVisible(view.LIST_Finished, true)
        setNativeListBodyVisible(view.LIST_Failed, true)

        setCanvasSlotRect(ctx.drawerSlot, DRAWER_X, AVAIL_COLLAPSED_TOP, DRAWER_W, HEADER_H, 16)
        if isValid(ctx.listScroll) then
            pcall(function() ctx.listScroll:SetVisibility(VIS_COLLAPSED) end)
        end
        if isValid(ctx.detailPanel) then
            pcall(function() ctx.detailPanel:SetVisibility(VIS_COLLAPSED) end)
        end
        if isValid(view.VE_Detail) then
            pcall(function() view.VE_Detail:SetVisibility(VIS_VISIBLE) end)
        end
    end
end

-- ============================================================================
-- Right-Hand Detail Panel Renderer
-- ============================================================================

local function addCardToDetail(owner, detailVBox, borderColor, bgColor, padTop)
    -- Use SelfHitTestInvisible (4) so child action buttons inside cards receive mouse hover/clicks!
    local outer = createBorder(owner, borderColor, 1.0, 1.0, 1.0, 1.0, VIS_SELF_HIT_TEST_INVISIBLE)
    local inner = createBorder(owner, bgColor, 18.0, 12.0, 18.0, 14.0, VIS_SELF_HIT_TEST_INVISIBLE)
    local vbCls = StaticFindObject("/Script/UMG.VerticalBox")
    if not (isValid(outer) and isValid(inner) and isValid(vbCls)) then
        return nil
    end
    local okV, vb = pcall(StaticConstructObject, vbCls, owner)
    if not okV or not isValid(vb) then
        return nil
    end
    pcall(function()
        vb:SetVisibility(VIS_SELF_HIT_TEST_INVISIBLE)
        inner:SetContent(vb)
        outer:SetContent(inner)
        local slot = detailVBox:AddChildToVerticalBox(outer)
        if isValid(slot) then
            slot:SetPadding({ Left = 0.0, Top = padTop or 12.0, Right = 0.0, Bottom = 0.0 })
            slot:SetHorizontalAlignment(0)
        end
    end)
    return vb
end

local function appendDetailLine(owner, vb, text, templateFont, size, color, topPad)
    local tb = createTextBlock(owner, text, templateFont, size, color, 0, true)
    if not isValid(tb) then
        return
    end
    pcall(function()
        local slot = vb:AddChildToVerticalBox(tb)
        if isValid(slot) then
            slot:SetPadding({ Left = 0.0, Top = topPad or 4.0, Right = 0.0, Bottom = 0.0 })
            slot:SetHorizontalAlignment(0)
        end
    end)
end

local function formatRequirementLine(r, teamMgr)
    local t = r.t
    if t == REQ_TEAM_MEMBER then
        local nm = getNPCName(r.id)
        if isInTeamSafe(teamMgr, r.id) then
            return string.format("✓ 队友【%s】已在队中", nm), COL_READY_ACCENT
        else
            local loc = resolveNPCLiveLocation(r.id, nil, nil)
            local locStr = (loc.view ~= "" and not loc.isHidden) and (" · 当前位置：" .. loc.view) or (loc.isHidden and " · 当前暂隐" or "")
            return string.format("★ 需队友【%s】在队（尚未入队%s）", nm, locStr), COL_TEAM_TEXT
        end
    elseif t == REQ_PRE_QUEST then
        local qn = getQuestDisplayName(r.id)
        local label = (qn ~= "") and qn or ("任务 #" .. tostring(r.id))
        local stepText = (math.floor(r.n + 0.5) == 4) and "已完成" or ((math.floor(r.n + 0.5) == 1) and "进行中" or "状态已满足")
        return string.format("✓ 前置任务【%s】%s", label, stepText), COL_MUTED
    elseif t == REQ_NO_QUEST then
        local qn = getQuestDisplayName(r.id)
        local label = (qn ~= "") and qn or ("剧情节点 #" .. tostring(r.id))
        return string.format("✓ 尚未经过截止节点【%s】（推进主线可能错过）", label), COL_MISSABLE
    elseif t == REQ_FRIENDLINESS then
        return string.format("✓ 【%s】好感度 ≥ %d", getNPCName(r.id), math.floor(r.n + 0.5)), COL_MUTED
    elseif t == REQ_ITEM then
        local itemName = (QuestIndex.itemNames and QuestIndex.itemNames[r.id]) or ("道具 #" .. tostring(r.id))
        return string.format("✓ 持有道具【%s】×%d", itemName, math.max(1, math.floor(r.n + 0.5))), COL_MUTED
    elseif t == REQ_MONEY then
        return string.format("✓ 持有铜钱 ≥ %d", math.floor(r.n + 0.5)), COL_MUTED
    end
    return nil, nil
end

local function applyNativeTextButtonStyle(hitBtn, labelText, templateFont, fontSize)
    if not isValid(hitBtn) then
        return
    end
    pcall(function()
        hitBtn.bEnableDoubleClick = false
        hitBtn.bIsFocusable = false
    end)
    pcall(function()
        hitBtn.TXT_Title = FText(labelText)
    end)
    pcall(function()
        local tb = hitBtn.txt or hitBtn.TXT
        if isValid(tb) then
            tb:SetText(FText(labelText))
            if templateFont ~= nil then
                tb:SetFont(templateFont)
            end
            local f = tb.Font
            if f ~= nil then
                f.Size = fontSize or 13
                tb:SetFont(f)
            end
            tb:SetJustification(1)
        end
    end)
    pcall(function()
        local bm = hitBtn.BtnMain
        if isValid(bm) then
            bm.IsFocusable = false
        end
    end)
end

-- Creates a compact native stone/ink button (JHGPCBtn_TXT with Border+JHGPCBtn fallback)
-- wrapped in a SizeBox so it drops cleanly into HorizontalBox / VerticalBox slots.
local function createGoToActionButton(owner, labelText, templateFont, width, height, fontSize)
    local sbCls = StaticFindObject("/Script/UMG.SizeBox")
    if not isValid(sbCls) then
        return nil, nil
    end
    local okSB, sb = pcall(StaticConstructObject, sbCls, owner)
    if not okSB or not isValid(sb) then
        return nil, nil
    end
    pcall(function()
        sb:SetWidthOverride(width or 96.0)
        sb:SetHeightOverride(height or 30.0)
        sb:SetVisibility(VIS_SELF_HIT_TEST_INVISIBLE)
    end)

    -- Preferred: native 3-state text button (JHGPCBtn_TXT_C)
    local txtBtnCls = StaticFindObject(GPC_BTN_TXT_CLASS_PATH)
    if not isValid(txtBtnCls) then
        pcall(LoadAsset, GPC_BTN_TXT_CLASS_PATH)
        txtBtnCls = StaticFindObject(GPC_BTN_TXT_CLASS_PATH)
    end
    if isValid(txtBtnCls) then
        local hitBtn = createUserWidgetSafe(txtBtnCls, owner)
        if isValid(hitBtn) then
            applyNativeTextButtonStyle(hitBtn, labelText, templateFont, fontSize or 13)
            pcall(function()
                hitBtn:SetVisibility(VIS_VISIBLE)
                sb:SetContent(hitBtn)
            end)
            ExecuteInGameThread(function()
                applyNativeTextButtonStyle(hitBtn, labelText, templateFont, fontSize or 13)
            end)
            ExecuteWithDelay(40, function()
                ExecuteInGameThread(function()
                    applyNativeTextButtonStyle(hitBtn, labelText, templateFont, fontSize or 13)
                end)
            end)
            local okA, btnAddr = pcall(function() return hitBtn:GetAddress() end)
            return sb, (okA and btnAddr or nil)
        end
    end

    -- Fallback: styled Border + transparent JHGPCBtn overlay
    local overlayCls = StaticFindObject("/Script/UMG.Overlay")
    if not isValid(overlayCls) then
        return nil, nil
    end
    local okOv, ov = pcall(StaticConstructObject, overlayCls, owner)
    if not okOv or not isValid(ov) then
        return nil, nil
    end
    local outer = createBorder(owner, COL_TEAM_BORDER, 1.0, 1.0, 1.0, 1.0)
    local inner = createBorder(owner, COL_HEADER_BG_FALLBACK, 6.0, 2.0, 6.0, 2.0)
    local tb = createTextBlock(owner, labelText, templateFont, fontSize or 13, COL_TEAM_TEXT, 1, false)
    local hitBtn, btnAddr = createHitButton(owner)
    if not (isValid(outer) and isValid(inner) and isValid(tb) and isValid(hitBtn)) then
        return nil, nil
    end
    pcall(function()
        inner:SetHorizontalAlignment(2)
        inner:SetVerticalAlignment(2)
        inner:SetContent(tb)
        outer:SetContent(inner)
        local s1 = ov:AddChildToOverlay(outer)
        if isValid(s1) then
            s1:SetHorizontalAlignment(0)
            s1:SetVerticalAlignment(0)
        end
        local s2 = ov:AddChildToOverlay(hitBtn)
        if isValid(s2) then
            s2:SetHorizontalAlignment(0)
            s2:SetVerticalAlignment(0)
        end
        sb:SetContent(ov)
    end)
    return sb, btnAddr
end

local function unregisterDetailButtons(ctx)
    if not ctx or not ctx.detailBtnAddrs then
        return
    end
    for _, addr in ipairs(ctx.detailBtnAddrs) do
        state.btnActions[addr] = nil
    end
    ctx.detailBtnAddrs = {}
end

local function registerDetailTeleportButton(ctx, btnAddr, target)
    if not ctx or not btnAddr or not target then
        return
    end
    ctx.detailBtnAddrs = ctx.detailBtnAddrs or {}
    state.btnActions[btnAddr] = {
        kind = "teleport",
        viewAddr = ctx.viewAddr,
        target = target,
    }
    ctx.detailBtnAddrs[#ctx.detailBtnAddrs + 1] = btnAddr
end

local function renderDetailPanel(ctx)
    if not ctx or not isValid(ctx.detailVBox) then
        return
    end
    unregisterDetailButtons(ctx)
    local owner = ctx.view
    local detailVBox = ctx.detailVBox
    local font = ctx.templateFont

    pcall(function()
        detailVBox:ClearChildren()
    end)

    local items = ctx.items or {}
    if #items == 0 then
        local vb = addCardToDetail(owner, detailVBox, COL_CARD_BORDER, COL_CARD_BG, 24.0)
        if vb then
            appendDetailLine(owner, vb, "当前暂无符合条件的可接取任务", font, 20, COL_WHITE, 4.0)
            appendDetailLine(
                owner,
                vb,
                "可在「设置 → MOD管理 → 可接取任务列表」中调整是否包含门派日常、主线任务或「仅差队友在队」的高亮任务。",
                font,
                15,
                COL_MUTED,
                10.0
            )
        end
        return
    end

    local idx = ctx.selectedIndex or 1
    if idx < 1 or idx > #items then
        idx = 1
        ctx.selectedIndex = 1
    end
    local item = items[idx]
    local entry = item.entry
    local ev = item.eval
    local trig = ev.trigger

    -- 1. Title Card
    local titleBorder = item.needTeam and COL_TEAM_BORDER or COL_CARD_BORDER
    local titleBg = item.needTeam and COL_TEAM_CARD_BG or COL_CARD_BG
    local titleVB = addCardToDetail(owner, detailVBox, titleBorder, titleBg, 4.0)
    if titleVB then
        appendDetailLine(owner, titleVB, entry.name, font, 24, item.needTeam and COL_TEAM_TEXT or COL_WHITE, 0.0)

        local tags = {}
        if entry.cat == "daily" then
            tags[#tags + 1] = "门派日常"
        elseif entry.cat == "main" then
            tags[#tags + 1] = "主线任务"
        else
            tags[#tags + 1] = "支线任务"
        end
        if item.isLocal then
            tags[#tags + 1] = "就在当前地图"
        end
        if item.needTeam then
            tags[#tags + 1] = "★ 仅差队友在队即可触发"
        else
            tags[#tags + 1] = "当前可直接触发"
        end
        if config.showMissableTag and entry.missable then
            tags[#tags + 1] = "限时节点（推进主线可能错过）"
        end

        local tagColor = item.needTeam and COL_TEAM_BAR or (item.isLocal and COL_LOCAL or COL_READY_ACCENT)
        appendDetailLine(owner, titleVB, table.concat(tags, "  ·  "), font, 15, tagColor, 6.0)
    end

    -- 2. Highlighted Teammate Banner (only for "missing teammates only" quests)
    if item.needTeam and #ev.missingTeam > 0 then
        local teamVB = addCardToDetail(owner, detailVBox, COL_TEAM_BAR, COL_TEAM_CARD_BG, 12.0)
        if teamVB then
            appendDetailLine(owner, teamVB, "★ 仅差队友在队即可触发", font, 18, COL_TEAM_BAR, 0.0)
            appendDetailLine(owner, teamVB, "该任务的其余前置条件已全部满足，将下列队友邀请入队后即可触发：", font, 15, COL_WHITE, 6.0)
            for _, mt in ipairs(ev.missingTeam) do
                local locHint = ""
                if mt.isHidden then
                    locHint = "（当前剧情暂隐）"
                elseif mt.mapView and mt.mapView ~= "" then
                    locHint = "（常驻/当前位置：" .. mt.mapView .. "）"
                end
                local canGoMate = config.enableTeleport and (not mt.isHidden) and mt.map and mt.map ~= ""
                if canGoMate then
                    local hbCls = StaticFindObject("/Script/UMG.HorizontalBox")
                    local okHB, hb = pcall(StaticConstructObject, hbCls, owner)
                    local lineTb = createTextBlock(owner, "  •  " .. mt.name .. locHint, font, 16, COL_TEAM_TEXT, 0, true)
                    local goWidget, goAddr = createGoToActionButton(owner, "前往找TA", font, 92.0, 28.0, 12)
                    if okHB and isValid(hb) and isValid(lineTb) and isValid(goWidget) then
                        pcall(function()
                            local s1 = hb:AddChildToHorizontalBox(lineTb)
                            if isValid(s1) then
                                s1:SetVerticalAlignment(2)
                                s1:SetSize({ Value = 1.0, SizeRule = 1 }) -- Fill
                            end
                            local s2 = hb:AddChildToHorizontalBox(goWidget)
                            if isValid(s2) then
                                s2:SetVerticalAlignment(2)
                                s2:SetPadding({ Left = 10.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
                            end
                            local vSlot = teamVB:AddChildToVerticalBox(hb)
                            if isValid(vSlot) then
                                vSlot:SetPadding({ Left = 0.0, Top = 4.0, Right = 0.0, Bottom = 0.0 })
                                vSlot:SetHorizontalAlignment(0)
                            end
                        end)
                        registerDetailTeleportButton(ctx, goAddr, {
                            targetMap = mt.map,
                            targetView = mt.mapView,
                            label = mt.name,
                            npcId = mt.id,
                            targetLoc = mt.dynamicLoc,
                        })
                    else
                        appendDetailLine(owner, teamVB, "  •  " .. mt.name .. locHint, font, 16, COL_TEAM_TEXT, 4.0)
                    end
                else
                    appendDetailLine(owner, teamVB, "  •  " .. mt.name .. locHint, font, 16, COL_TEAM_TEXT, 4.0)
                end
            end
            for _, pt in ipairs(ev.presentTeam or {}) do
                appendDetailLine(owner, teamVB, "  ✓  " .. pt.name .. "（已在队中）", font, 15, COL_READY_ACCENT, 4.0)
            end
        end
    end

    -- 3. Trigger / Location Card
    local locVB = addCardToDetail(owner, detailVBox, COL_CARD_BORDER, COL_CARD_BG, 12.0)
    if locVB then
        appendDetailLine(owner, locVB, "接取方式与地点", font, 18, COL_HEADER_ICON, 0.0)
        if trig.kind == "npc" then
            local npcStr = (ev.npcName ~= "") and ev.npcName or ("NPC #" .. tostring(trig.npcId or 0))
            local whereStr = (ev.targetView ~= "") and ev.targetView or "未知地点"
            if ev.npcInParty then
                whereStr = "队中（直接对话）"
            elseif item.isLocal then
                whereStr = whereStr .. "（就在当前地图）"
            end
            appendDetailLine(owner, locVB, "触发方式：与 NPC 对话接取", font, 15, COL_WHITE, 6.0)
            appendDetailLine(owner, locVB, "接取人物：" .. npcStr, font, 16, COL_WHITE, 4.0)
            appendDetailLine(owner, locVB, "所在位置：" .. whereStr, font, 16, item.isLocal and COL_LOCAL or COL_TEAM_TEXT, 4.0)
        elseif trig.kind == "map" then
            local whereStr = (ev.targetView ~= "") and ev.targetView or "未知场景"
            if item.isLocal then
                whereStr = whereStr .. "（就在当前地图，探索触发区域）"
            end
            appendDetailLine(owner, locVB, "触发方式：前往目标场景踩点触发剧情", font, 15, COL_WHITE, 6.0)
            appendDetailLine(owner, locVB, "触发地点：" .. whereStr, font, 16, item.isLocal and COL_LOCAL or COL_TEAM_TEXT, 4.0)
        elseif trig.kind == "item" then
            local itemName = (QuestIndex.itemNames and QuestIndex.itemNames[trig.itemId]) or ("道具 #" .. tostring(trig.itemId or 0))
            appendDetailLine(owner, locVB, "触发方式：在背包中使用道具触发", font, 15, COL_WHITE, 6.0)
            appendDetailLine(owner, locVB, "触发道具：" .. itemName, font, 16, COL_TEAM_TEXT, 4.0)
        end

        -- Optional "前往" teleport action button (only shown when enableTeleport is toggled ON)
        if config.enableTeleport and ev.targetMap and ev.targetMap ~= "" then
            local tpTarget = nil
            local btnLabel = "前往地点"
            if trig.kind == "npc" and not ev.npcInParty then
                btnLabel = "前往接取"
                tpTarget = {
                    targetMap = ev.targetMap,
                    targetView = ev.targetView,
                    label = (ev.npcName ~= "") and ev.npcName or entry.name,
                    npcId = trig.npcId,
                    targetLoc = ev.targetLoc,
                    offsetDist = TELEPORT_SAFE_OFFSET,
                }
            elseif trig.kind == "map" then
                btnLabel = "前往地点"
                tpTarget = {
                    targetMap = ev.targetMap,
                    targetView = ev.targetView,
                    label = entry.name,
                    npcId = nil,
                    targetLoc = ev.targetLoc,
                    offsetDist = 110.0,
                }
            end
            if tpTarget then
                local goWidget, goAddr = createGoToActionButton(owner, btnLabel, font, 114.0, 34.0, 14)
                if isValid(goWidget) then
                    pcall(function()
                        local vSlot = locVB:AddChildToVerticalBox(goWidget)
                        if isValid(vSlot) then
                            vSlot:SetPadding({ Left = 0.0, Top = 10.0, Right = 0.0, Bottom = 2.0 })
                            vSlot:SetHorizontalAlignment(1) -- Left
                        end
                    end)
                    registerDetailTeleportButton(ctx, goAddr, tpTarget)
                end
            end
        end
    end

    -- 4. Description Card
    if entry.desc and entry.desc ~= "" then
        local descVB = addCardToDetail(owner, detailVBox, COL_CARD_BORDER, COL_CARD_BG, 12.0)
        if descVB then
            appendDetailLine(owner, descVB, "任务简介", font, 18, COL_HEADER_ICON, 0.0)
            appendDetailLine(owner, descVB, entry.desc, font, 16, COL_WHITE, 6.0)
        end
    end

    -- 5. Requirements Breakdown Card
    local reqs = trig.reqs or {}
    if #reqs > 0 then
        local teamMgr = getTeamManager()
        local lines = {}
        for _, r in ipairs(reqs) do
            local txt, col = formatRequirementLine(r, teamMgr)
            if txt then
                lines[#lines + 1] = { txt = txt, col = col }
            end
        end
        if #lines > 0 then
            local reqVB = addCardToDetail(owner, detailVBox, COL_CARD_BORDER, COL_CARD_BG, 12.0)
            if reqVB then
                appendDetailLine(owner, reqVB, "触发条件核验", font, 18, COL_HEADER_ICON, 0.0)
                for _, ln in ipairs(lines) do
                    appendDetailLine(owner, reqVB, ln.txt, font, 14, ln.col or COL_MUTED, 4.0)
                end
            end
        end
    end
end

-- ============================================================================
-- Drawer List Renderer
-- ============================================================================

local function unregisterRowButtons(ctx)
    if not ctx or not ctx.rowBtnAddrs then
        return
    end
    for _, addr in ipairs(ctx.rowBtnAddrs) do
        state.btnActions[addr] = nil
    end
    ctx.rowBtnAddrs = {}
end

local function updateRowSelectionVisuals(ctx)
    if not ctx or not ctx.rows then
        return
    end
    local sel = ctx.selectedIndex or 1
    for i, row in ipairs(ctx.rows) do
        if isValid(row.activeImg) then
            pcall(function()
                row.activeImg:SetVisibility((i == sel) and VIS_VISIBLE or VIS_COLLAPSED)
            end)
        end
    end
end

local function updateDrawerHeaderTitle(ctx)
    if not ctx or not isValid(ctx.headerTitle) then
        return
    end
    local items = ctx.items or {}
    local total = #items
    local teamCnt = 0
    for _, it in ipairs(items) do
        if it.needTeam then
            teamCnt = teamCnt + 1
        end
    end
    local titleStr = string.format("可接取 (%d)", total)
    pcall(function()
        ctx.headerTitle:SetText(FText(titleStr))
    end)
    if isValid(ctx.headerSub) then
        if teamCnt > 0 then
            pcall(function()
                ctx.headerSub:SetText(FText(string.format("含 %d 个需队友触发", teamCnt)))
                ctx.headerSub:SetColorAndOpacity(makeSlateColor(COL_TEAM_TEXT))
                ctx.headerSub:SetVisibility(VIS_HIT_TEST_INVISIBLE)
            end)
        else
            pcall(function()
                ctx.headerSub:SetVisibility(VIS_COLLAPSED)
            end)
        end
    end
end

local function rebuildDrawerRows(ctx)
    if not ctx or not isValid(ctx.listScroll) then
        return
    end
    unregisterRowButtons(ctx)
    ctx.rows = {}
    pcall(function()
        ctx.listScroll:ClearChildren()
    end)

    local owner = ctx.view
    local font = ctx.templateFont
    local items = ctx.items or {}
    local texRowBg = getTexture("rowBg")
    local texRowActive = getTexture("rowActive")

    if #items == 0 then
        local emptyTb = createTextBlock(owner, "当前暂无可接取任务", font, 16, COL_MUTED, 1, false)
        if isValid(emptyTb) then
            pcall(function()
                local s = ctx.listScroll:AddChild(emptyTb)
                if isValid(s) then
                    s:SetPadding({ Left = 16.0, Top = 28.0, Right = 16.0, Bottom = 8.0 })
                end
            end)
        end
        return
    end

    local sizeBoxCls = StaticFindObject("/Script/UMG.SizeBox")
    local canvasCls = StaticFindObject("/Script/UMG.CanvasPanel")
    if not (isValid(sizeBoxCls) and isValid(canvasCls)) then
        return
    end

    local sel = ctx.selectedIndex or 1
    if sel < 1 or sel > #items then
        sel = 1
        ctx.selectedIndex = 1
    end

    for idx, item in ipairs(items) do
        local okSB, sb = pcall(StaticConstructObject, sizeBoxCls, owner)
        local okCV, cv = pcall(StaticConstructObject, canvasCls, owner)
        if okSB and isValid(sb) and okCV and isValid(cv) then
            pcall(function()
                sb:SetHeightOverride(ROW_H)
                sb:SetWidthOverride(DRAWER_W - 18.0)
                sb:SetContent(cv)
            end)

            local rowW = DRAWER_W - 18.0

            -- Background surface
            if item.needTeam then
                -- Golden highlight outer frame + warm amber translucent inner surface
                local teamBorder = createBorder(owner, COL_TEAM_BORDER, 1.0, 1.0, 1.0, 1.0)
                local teamInner = createBorder(owner, COL_TEAM_ROW_BG, 0.0, 0.0, 0.0, 0.0)
                if isValid(teamBorder) and isValid(teamInner) then
                    pcall(function() teamBorder:SetContent(teamInner) end)
                    local okBS, bs = pcall(function() return cv:AddChildToCanvas(teamBorder) end)
                    if okBS and isValid(bs) then
                        setCanvasSlotRect(bs, 0.0, 2.0, rowW, ROW_H - 4.0, 1)
                    end
                end
                -- Left bright gold accent bar
                local bar = createBorder(owner, COL_TEAM_BAR, 0.0, 0.0, 0.0, 0.0)
                if isValid(bar) then
                    local okBarS, barS = pcall(function() return cv:AddChildToCanvas(bar) end)
                    if okBarS and isValid(barS) then
                        setCanvasSlotRect(barS, 0.0, 2.0, 5.0, ROW_H - 4.0, 3)
                    end
                end
            else
                if isValid(texRowBg) then
                    local bgImg = createImage(owner, texRowBg, { R = 1.0, G = 1.0, B = 1.0, A = 0.85 })
                    if isValid(bgImg) then
                        local okS, s = pcall(function() return cv:AddChildToCanvas(bgImg) end)
                        if okS and isValid(s) then
                            setCanvasSlotRect(s, 0.0, 2.0, rowW, ROW_H - 4.0, 1)
                        end
                    end
                else
                    local fbBg = createBorder(owner, COL_ROW_BG_FALLBACK, 0.0, 0.0, 0.0, 0.0)
                    if isValid(fbBg) then
                        local okS, s = pcall(function() return cv:AddChildToCanvas(fbBg) end)
                        if okS and isValid(s) then
                            setCanvasSlotRect(s, 0.0, 2.0, rowW, ROW_H - 4.0, 1)
                        end
                    end
                end
                -- Subtle left dot/bar for current-map quests
                if item.isLocal then
                    local locBar = createBorder(owner, COL_LOCAL, 0.0, 0.0, 0.0, 0.0)
                    if isValid(locBar) then
                        local okLS, ls = pcall(function() return cv:AddChildToCanvas(locBar) end)
                        if okLS and isValid(ls) then
                            setCanvasSlotRect(ls, 0.0, 8.0, 4.0, ROW_H - 16.0, 3)
                        end
                    end
                end
            end

            -- Active selection highlight frame
            local activeImg = nil
            if isValid(texRowActive) then
                activeImg = createImage(owner, texRowActive, { R = 1.0, G = 1.0, B = 1.0, A = 0.95 })
            else
                activeImg = createBorder(owner, COL_ROW_ACTIVE_FALLBACK, 0.0, 0.0, 0.0, 0.0)
            end
            if isValid(activeImg) then
                local okAS, aS = pcall(function() return cv:AddChildToCanvas(activeImg) end)
                if okAS and isValid(aS) then
                    setCanvasSlotRect(aS, 0.0, 2.0, rowW, ROW_H - 4.0, 2)
                end
                pcall(function()
                    activeImg:SetVisibility((idx == sel) and VIS_VISIBLE or VIS_COLLAPSED)
                end)
            end

            -- Left title text
            local prefix = ""
            if item.needTeam then
                prefix = "★[缺队友] "
            elseif item.isLocal then
                prefix = "[本地] "
            end
            local titleColor = COL_WHITE
            if item.needTeam then
                titleColor = COL_TEAM_TEXT
            elseif item.entry.cat == "daily" then
                titleColor = COL_DAILY
            elseif item.entry.cat == "main" then
                titleColor = COL_MAIN
            end
            local titleTb = createTextBlock(owner, prefix .. item.entry.name, font, 16, titleColor, 0, false)
            if isValid(titleTb) then
                local okTS, ts = pcall(function() return cv:AddChildToCanvas(titleTb) end)
                if okTS and isValid(ts) then
                    pcall(function()
                        ts:SetAnchors({ Minimum = { X = 0.0, Y = 0.5 }, Maximum = { X = 0.0, Y = 0.5 } })
                        ts:SetAlignment({ X = 0.0, Y = 0.5 })
                        ts:SetAutoSize(true)
                        ts:SetPosition({ X = 18.0, Y = 0.0 })
                        ts:SetZOrder(5)
                    end)
                end
            end

            -- Right location / missing-teammate badge
            local rightText = ""
            local rightColor = item.isLocal and COL_LOCAL or COL_MUTED
            if item.needTeam and #item.eval.missingTeam > 0 then
                local names = {}
                for _, mt in ipairs(item.eval.missingTeam) do
                    names[#names + 1] = mt.name
                end
                local where = (item.eval.targetView ~= "") and (item.eval.targetView .. " · ") or ""
                rightText = where .. "需" .. table.concat(names, "/")
                rightColor = COL_TEAM_BAR
            else
                if item.eval.targetView ~= "" then
                    rightText = item.eval.targetView
                elseif item.eval.npcName ~= "" then
                    rightText = item.eval.npcName
                end
                if config.showMissableTag and item.entry.missable then
                    rightText = (rightText ~= "") and (rightText .. " · 限时") or "限时"
                end
            end

            if rightText ~= "" then
                local rightTb = createTextBlock(owner, rightText, font, 13, rightColor, 2, false)
                if isValid(rightTb) then
                    local okRS, rs = pcall(function() return cv:AddChildToCanvas(rightTb) end)
                    if okRS and isValid(rs) then
                        pcall(function()
                            rs:SetAnchors({ Minimum = { X = 1.0, Y = 0.5 }, Maximum = { X = 1.0, Y = 0.5 } })
                            rs:SetAlignment({ X = 1.0, Y = 0.5 })
                            rs:SetAutoSize(true)
                            rs:SetPosition({ X = -16.0, Y = 0.0 })
                            rs:SetZOrder(5)
                        end)
                    end
                end
            end

            -- Transparent click hit target
            local btn, btnAddr = createHitButton(owner)
            if isValid(btn) then
                local okBtnS, btnS = pcall(function() return cv:AddChildToCanvas(btn) end)
                if okBtnS and isValid(btnS) then
                    setCanvasSlotRect(btnS, 0.0, 0.0, rowW, ROW_H, 10)
                end
                if btnAddr then
                    state.btnActions[btnAddr] = {
                        kind = "row",
                        viewAddr = ctx.viewAddr,
                        index = idx,
                    }
                    ctx.rowBtnAddrs[#ctx.rowBtnAddrs + 1] = btnAddr
                end
            end

            pcall(function()
                local scSlot = ctx.listScroll:AddChild(sb)
                if isValid(scSlot) then
                    scSlot:SetPadding({ Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 2.0 })
                end
            end)

            ctx.rows[idx] = {
                activeImg = activeImg,
            }
        end
    end
end

local function refreshViewData(view, ctx)
    if not isValid(view) or not ctx then
        return
    end
    local prevId = nil
    if ctx.items and ctx.selectedIndex and ctx.items[ctx.selectedIndex] then
        prevId = ctx.items[ctx.selectedIndex].entry.id
    end

    ctx.items = computeAvailableQuests()

    local newSel = 1
    if prevId ~= nil then
        for i, it in ipairs(ctx.items) do
            if it.entry.id == prevId then
                newSel = i
                break
            end
        end
    end
    ctx.selectedIndex = newSel

    updateDrawerHeaderTitle(ctx)
    if ctx.availableOpen then
        rebuildDrawerRows(ctx)
        renderDetailPanel(ctx)
    end
end

-- ============================================================================
-- Inject Fourth Drawer + Detail Panel into BPMV_PrimeQuest
-- ============================================================================

local function cleanupViewCtx(viewAddr)
    local ctx = state.views[viewAddr]
    if not ctx then
        return
    end
    if ctx.headerBtnAddr then
        state.btnActions[ctx.headerBtnAddr] = nil
    end
    unregisterRowButtons(ctx)
    unregisterDetailButtons(ctx)
    state.views[viewAddr] = nil
end

local function isCtxStillValid(view, ctx)
    if not ctx or not isValid(ctx.view) or not isValid(ctx.drawerCanvas) or not isValid(ctx.detailPanel) then
        return false
    end
    if not isValid(ctx.headerBtn) then
        return false
    end
    local canvasLeft = getQuestViewCanvases(view)
    if not isValid(canvasLeft) then
        return false
    end
    local okP, sameP = pcall(function()
        local p = ctx.drawerCanvas:GetParent()
        return isValid(p) and p:GetAddress() == canvasLeft:GetAddress()
    end)
    return okP and sameP
end

local function getOrCreateViewCtx(view)
    if not isValid(view) then
        return nil
    end
    local okAddr, viewAddr = pcall(function()
        return view:GetAddress()
    end)
    if not okAddr or not viewAddr then
        return nil
    end

    local existing = state.views[viewAddr]
    if isCtxStillValid(view, existing) then
        return existing
    end
    if existing then
        cleanupViewCtx(viewAddr)
    end

    local canvasLeft, canvasRight = getQuestViewCanvases(view)
    if not isValid(canvasLeft) or not isValid(canvasRight) then
        return nil
    end

    preloadTextures()

    -- Grab native font template from LIST_Unfinished.Title (C++ property) or TITLE (BP name)
    local templateFont = nil
    pcall(function()
        if isValid(view.LIST_Unfinished) then
            local titleTb = view.LIST_Unfinished.Title or view.LIST_Unfinished.TITLE
            if isValid(titleTb) then
                templateFont = titleTb.Font
            end
        end
    end)

    local canvasCls = StaticFindObject("/Script/UMG.CanvasPanel")
    local scrollCls = StaticFindObject("/Script/UMG.ScrollBox")
    local vbCls = StaticFindObject("/Script/UMG.VerticalBox")
    if not (isValid(canvasCls) and isValid(scrollCls) and isValid(vbCls)) then
        return nil
    end

    -- 1. Build 4th Drawer Container inside CANVAS_Left
    local okDC, drawerCanvas = pcall(StaticConstructObject, canvasCls, view)
    if not okDC or not isValid(drawerCanvas) then
        return nil
    end
    local okDS, drawerSlot = pcall(function()
        return canvasLeft:AddChildToCanvas(drawerCanvas)
    end)
    if not okDS or not isValid(drawerSlot) then
        return nil
    end
    setCanvasSlotRect(drawerSlot, DRAWER_X, AVAIL_COLLAPSED_TOP, DRAWER_W, HEADER_H, 16)

    -- Header Bar (matches native BPVE_QuestList header: 719 x 48)
    local texHeaderBg = getTexture("headerBg")
    if isValid(texHeaderBg) then
        local hBg = createImage(view, texHeaderBg, { R = 1.0, G = 1.0, B = 1.0, A = 1.0 })
        if isValid(hBg) then
            local okS, s = pcall(function() return drawerCanvas:AddChildToCanvas(hBg) end)
            if okS and isValid(s) then
                setCanvasSlotRect(s, 0.0, 0.0, DRAWER_W, HEADER_H, 1)
            end
        end
    else
        local hBg = createBorder(view, COL_HEADER_BG_FALLBACK, 0.0, 0.0, 0.0, 0.0)
        if isValid(hBg) then
            local okS, s = pcall(function() return drawerCanvas:AddChildToCanvas(hBg) end)
            if okS and isValid(s) then
                setCanvasSlotRect(s, 0.0, 0.0, DRAWER_W, HEADER_H, 1)
            end
        end
    end

    local texIcon = getTexture("iconQuest")
    if isValid(texIcon) then
        local hIcon = createImage(view, texIcon, COL_HEADER_ICON)
        if isValid(hIcon) then
            local okIS, islot = pcall(function() return drawerCanvas:AddChildToCanvas(hIcon) end)
            if okIS and isValid(islot) then
                setCanvasSlotRect(islot, 12.0, 10.0, 26.0, 26.0, 3)
            end
        end
    end

    local headerTitle = createTextBlock(view, "可接取 (0)", templateFont, 20, COL_WHITE, 0, false)
    if isValid(headerTitle) then
        local okTS, ts = pcall(function() return drawerCanvas:AddChildToCanvas(headerTitle) end)
        if okTS and isValid(ts) then
            pcall(function()
                ts:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
                ts:SetAlignment({ X = 0.0, Y = 0.5 })
                ts:SetAutoSize(true)
                ts:SetPosition({ X = 45.0, Y = HEADER_H * 0.5 })
                ts:SetZOrder(4)
            end)
        end
    end

    local headerSub = createTextBlock(view, "", templateFont, 13, COL_TEAM_TEXT, 2, false)
    if isValid(headerSub) then
        local okSS, ss = pcall(function() return drawerCanvas:AddChildToCanvas(headerSub) end)
        if okSS and isValid(ss) then
            pcall(function()
                ss:SetAnchors({ Minimum = { X = 1.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 0.0 } })
                ss:SetAlignment({ X = 1.0, Y = 0.5 })
                ss:SetAutoSize(true)
                ss:SetPosition({ X = -18.0, Y = HEADER_H * 0.5 })
                ss:SetZOrder(4)
                headerSub:SetVisibility(VIS_COLLAPSED)
            end)
        end
    end

    local headerBtn, headerBtnAddr = createHitButton(view)
    if isValid(headerBtn) then
        local okBS, bs = pcall(function() return drawerCanvas:AddChildToCanvas(headerBtn) end)
        if okBS and isValid(bs) then
            setCanvasSlotRect(bs, 0.0, 0.0, DRAWER_W, HEADER_H, 12)
        end
    end

    -- Scrollable Quest List inside 4th Drawer (below header)
    local okLS, listScroll = pcall(StaticConstructObject, scrollCls, view)
    if okLS and isValid(listScroll) then
        local okLSlot, lSlot = pcall(function() return drawerCanvas:AddChildToCanvas(listScroll) end)
        if okLSlot and isValid(lSlot) then
            setCanvasSlotRect(lSlot, 4.0, HEADER_H + 4.0, DRAWER_W - 8.0, AVAIL_EXPANDED_H - HEADER_H - 12.0, 5)
        end
        pcall(function()
            listScroll:SetVisibility(VIS_COLLAPSED)
        end)
    end

    -- 2. Build Right-Hand Detail Overlay Panel inside CANVAS_RIGHT
    local okDP, detailPanel = pcall(StaticConstructObject, scrollCls, view)
    local okDV, detailVBox = pcall(StaticConstructObject, vbCls, view)
    if not (okDP and isValid(detailPanel) and okDV and isValid(detailVBox)) then
        return nil
    end
    local okDPos, detailSlot = pcall(function()
        return canvasRight:AddChildToCanvas(detailPanel)
    end)
    if not okDPos or not isValid(detailSlot) then
        return nil
    end
    setCanvasSlotRect(detailSlot, DETAIL_X, DETAIL_Y, DETAIL_W, DETAIL_H, 16)
    pcall(function()
        detailPanel:AddChild(detailVBox)
        detailPanel:SetVisibility(VIS_COLLAPSED)
    end)

    local ctx = {
        view = view,
        viewAddr = viewAddr,
        templateFont = templateFont,
        drawerCanvas = drawerCanvas,
        drawerSlot = drawerSlot,
        headerTitle = headerTitle,
        headerSub = headerSub,
        headerBtn = headerBtn,
        headerBtnAddr = headerBtnAddr,
        listScroll = listScroll,
        detailPanel = detailPanel,
        detailVBox = detailVBox,
        availableOpen = false,
        nativeTab = detectNativeActiveTab(view),
        items = {},
        rows = {},
        rowBtnAddrs = {},
        detailBtnAddrs = {},
        selectedIndex = 1,
    }

    state.views[viewAddr] = ctx
    if headerBtnAddr then
        state.btnActions[headerBtnAddr] = {
            kind = "header",
            viewAddr = viewAddr,
        }
    end

    log("Injected 4th accordion drawer into BPMV_PrimeQuest")
    return ctx
end

-- ============================================================================
-- User Interaction Handlers
-- ============================================================================

local function openAvailableDrawer(ctx)
    if not ctx or not isValid(ctx.view) or not config.enabled then
        return
    end
    ctx.availableOpen = true
    refreshViewData(ctx.view, ctx)
    applyFourDrawerLayout(ctx.view, ctx, true)
end

local function closeAvailableDrawerToNativeTab(view, targetTab)
    if not isValid(view) then
        return
    end
    local okAddr, viewAddr = pcall(function() return view:GetAddress() end)
    if not okAddr or not viewAddr then
        return
    end
    local ctx = state.views[viewAddr]
    if not ctx then
        return
    end

    local wasOpen = ctx.availableOpen
    local prevTab = ctx.nativeTab
    ctx.availableOpen = false
    if targetTab ~= nil then
        ctx.nativeTab = targetTab
    else
        ctx.nativeTab = detectNativeActiveTab(view)
    end

    -- Snap immediately if returning from "可接取" (native won't animate if same tab)
    local needSnap = wasOpen and (prevTab == ctx.nativeTab)
    applyFourDrawerLayout(view, ctx, needSnap or wasOpen)

    -- Re-align after native animation settles (~350ms and ~850ms)
    ExecuteWithDelay(50, function()
        ExecuteInGameThread(function()
            if isValid(view) and state.views[viewAddr] == ctx and not ctx.availableOpen then
                applyFourDrawerLayout(view, ctx, false)
            end
        end)
    end)
    ExecuteWithDelay(400, function()
        ExecuteInGameThread(function()
            if isValid(view) and state.views[viewAddr] == ctx and not ctx.availableOpen then
                applyFourDrawerLayout(view, ctx, true)
            end
        end)
    end)
end

local function handleInjectedButtonClick(btn)
    if not config.enabled or not isValid(btn) then
        return
    end
    local okA, addr = pcall(function() return btn:GetAddress() end)
    if not okA or not addr then
        return
    end
    local action = state.btnActions[addr]
    if not action then
        return
    end
    local ctx = state.views[action.viewAddr]
    if not ctx or not isValid(ctx.view) then
        state.btnActions[addr] = nil
        return
    end

    if action.kind == "header" then
        if ctx.availableOpen then
            -- Clicking header again collapses back to previous native tab
            closeAvailableDrawerToNativeTab(ctx.view, ctx.nativeTab or 0)
        else
            openAvailableDrawer(ctx)
        end
    elseif action.kind == "row" then
        if ctx.availableOpen and action.index and action.index ~= ctx.selectedIndex then
            ctx.selectedIndex = action.index
            updateRowSelectionVisuals(ctx)
            renderDetailPanel(ctx)
        end
    elseif action.kind == "teleport" then
        if config.enableTeleport and action.target then
            triggerTeleportToTarget(action.target)
        end
    end
end

local function onQuestViewShown(view)
    if not isValid(view) then
        return
    end
    local ctx = getOrCreateViewCtx(view)
    if not ctx then
        return
    end
    ctx.availableOpen = false
    ctx.nativeTab = detectNativeActiveTab(view)

    if config.enabled then
        refreshViewData(view, ctx)
        applyFourDrawerLayout(view, ctx, true)
        -- Re-sync after native visual show setup completes
        ExecuteWithDelay(60, function()
            ExecuteInGameThread(function()
                if isValid(view) and state.views[ctx.viewAddr] == ctx and not ctx.availableOpen then
                    ctx.nativeTab = detectNativeActiveTab(view)
                    applyFourDrawerLayout(view, ctx, true)
                end
            end)
        end)
    else
        restoreNativeLayoutCompletely(view, ctx)
    end
end

local function refreshAllActiveViews()
    for viewAddr, ctx in pairs(state.views) do
        if isValid(ctx.view) then
            if config.enabled then
                refreshViewData(ctx.view, ctx)
                applyFourDrawerLayout(ctx.view, ctx, true)
            else
                restoreNativeLayoutCompletely(ctx.view, ctx)
            end
        else
            cleanupViewCtx(viewAddr)
        end
    end
end

-- ============================================================================
-- Hooks & Lifecycle
-- ============================================================================

local function tryRegisterHook(funcPath, callback)
    if state.hookedFuncs[funcPath] then
        return true
    end
    local ok = pcall(RegisterHook, funcPath, callback)
    if ok then
        state.hookedFuncs[funcPath] = true
        return true
    end
    return false
end

local function installHooks()
    if not state.btnPressHooked then
        if tryRegisterHook(FUNC_BTN_PRESS, function(selfParam)
            local okB, btn = pcall(function() return selfParam:get() end)
            if okB and isValid(btn) then
                ExecuteInGameThread(function()
                    handleInjectedButtonClick(btn)
                end)
            end
        end) then
            state.btnPressHooked = true
        end
    end

    -- Native C++ UJHNeoUIQuestView tab handlers
    tryRegisterHook(FUNC_TAB_UNFINISHED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 0)
            end)
        end
    end)

    tryRegisterHook(FUNC_TAB_FINISHED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 1)
            end)
        end
    end)

    tryRegisterHook(FUNC_TAB_FAILED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 2)
            end)
        end
    end)

    tryRegisterHook(FUNC_END_ANIM, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                local okA, addr = pcall(function() return view:GetAddress() end)
                local ctx = okA and state.views[addr] or nil
                if ctx and not ctx.availableOpen and config.enabled then
                    ctx.nativeTab = detectNativeActiveTab(view)
                    applyFourDrawerLayout(view, ctx, false)
                end
            end)
        end
    end)

    -- Blueprint hooks on BPMV_PrimeQuest_C (available once quest UI BP is loaded)
    local hookedShow = tryRegisterHook(FUNC_VISUAL_SHOW, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                onQuestViewShown(view)
            end)
        end
    end)

    tryRegisterHook(FUNC_CLICK_UNFINISHED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 0)
            end)
        end
    end)

    tryRegisterHook(FUNC_CLICK_FINISHED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 1)
            end)
        end
    end)

    tryRegisterHook(FUNC_CLICK_FAILED, function(selfParam)
        local okV, view = pcall(function() return selfParam:get() end)
        if okV and isValid(view) then
            ExecuteInGameThread(function()
                closeAvailableDrawerToNativeTab(view, 2)
            end)
        end
    end)

    if hookedShow and not state.hooksInstalled then
        state.hooksInstalled = true
        log("Installed BPMV_PrimeQuest hooks")
    end

    -- Attach to any already-instantiated quest views (e.g. after Ctrl+R hot reload)
    local okAll, views = pcall(FindAllOf, "BPMV_PrimeQuest_C")
    if okAll and views then
        for _, v in ipairs(views) do
            if isValid(v) then
                onQuestViewShown(v)
            end
        end
    end
end

-- Watch for BPMV_PrimeQuest creation so hooks attach on first open even if BP loads lazily
pcall(NotifyOnNewObject, "/Script/JH.JHNeoUIQuestView", function(newView)
    ExecuteInGameThread(function()
        installHooks()
        if isValid(newView) then
            onQuestViewShown(newView)
        end
    end)
end)

-- ============================================================================
-- ModManagerCore Menu Registration
-- ============================================================================

local function countByCategory()
    local side, daily, main = 0, 0, 0
    for _, q in ipairs(QuestIndex.quests) do
        if q.cat == "daily" then
            daily = daily + 1
        elseif q.cat == "main" then
            main = main + 1
        else
            side = side + 1
        end
    end
    return #QuestIndex.quests, side, daily, main
end

local function registerMenu()
    local total, side, daily, main = countByCategory()
    local summaryText = string.format("%d 条（支线 %d / 日常 %d / 主线 %d）", total, side, daily, main)

    local function syncSubItemStates()
        ModCore.Menu.SetEnabled(MOD_ID, "enable_teleport", config.enabled)
        ModCore.Menu.SetEnabled(MOD_ID, "highlight_need_team", config.enabled)
        ModCore.Menu.SetEnabled(MOD_ID, "show_daily", config.enabled)
        ModCore.Menu.SetEnabled(MOD_ID, "show_main", config.enabled)
        ModCore.Menu.SetEnabled(MOD_ID, "current_map_first", config.enabled)
        ModCore.Menu.SetEnabled(MOD_ID, "show_missable_tag", config.enabled)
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
                        label = "启用「可接取」任务栏",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            syncSubItemStates()
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "enable_teleport",
                        label = "允许点击「前往」传送至任务/队友地点",
                        default = config.enableTeleport,
                        onChange = function(val)
                            config.enableTeleport = val == true
                            if not config.enableTeleport then
                                clearPendingTeleport()
                            end
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "highlight_need_team",
                        label = "高亮「仅差队友在队」可触发任务",
                        default = config.highlightNeedTeam,
                        onChange = function(val)
                            config.highlightNeedTeam = val == true
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "current_map_first",
                        label = "当前所在地图任务置顶",
                        default = config.currentMapFirst,
                        onChange = function(val)
                            config.currentMapFirst = val == true
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_daily",
                        label = "包含门派日常任务",
                        default = config.showDaily,
                        onChange = function(val)
                            config.showDaily = val == true
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_main",
                        label = "包含主线任务",
                        default = config.showMain,
                        onChange = function(val)
                            config.showMain = val == true
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_missable_tag",
                        label = "标注限时节点（防错过提示）",
                        default = config.showMissableTag,
                        onChange = function(val)
                            config.showMissableTag = val == true
                            refreshAllActiveViews()
                        end,
                    },
                    {
                        type = "info",
                        key = "index_summary",
                        label = "已索引任务库",
                        value = summaryText,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.enableTeleport = ModCore.Menu.Get(MOD_ID, "enable_teleport") == true
    config.highlightNeedTeam = ModCore.Menu.Get(MOD_ID, "highlight_need_team") ~= false
    config.currentMapFirst = ModCore.Menu.Get(MOD_ID, "current_map_first") ~= false
    config.showDaily = ModCore.Menu.Get(MOD_ID, "show_daily") == true
    config.showMain = ModCore.Menu.Get(MOD_ID, "show_main") == true
    config.showMissableTag = ModCore.Menu.Get(MOD_ID, "show_missable_tag") ~= false
    syncSubItemStates()
end

registerMenu()

ModCore.Game.OnReady(function()
    installHooks()
end)

ModCore.Game.OnSaveLoaded(function()
    clearPendingTeleport()
    state.mapViewCache = {}
    installHooks()
end)

ModCore.Game.OnMapChanged(function(newMap)
    onArrivedAtMapForTeleport(newMap)
end)

ModCore.Game.OnSceneEntered(function(currentMap)
    installHooks()
    onArrivedAtMapForTeleport(currentMap)
end)

if ModCore.Game.IsReady() then
    ExecuteInGameThread(function()
        installHooks()
    end)
end

log(string.format("Loaded (%d indexed quests)", #QuestIndex.quests))
