-- Displays each NPC's current or default map location as a subtle subtitle
-- underneath their name on the Attributes -> Favor (好感) screen, with an
-- optional "前往" button to teleport directly to non-party NPCs.
--
-- Location resolution priority:
--   1. Currently in the player's party (TeamManager:IsInTeam)
--   2. Dynamic story/quest location (TeamInfo.NPCLocation when IsDynamic == true)
--   3. Patrol / world-walk level (npc_default_maps.walkMaps / FNPCSetting.WalkLevelName)
--   4. Static scene placement scanned from game levels (npc_default_maps.staticMaps)

local UEHelpers = require("UEHelpers")
local NpcMaps = require("npc_default_maps")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "LikingLocationMod"
local MOD_TITLE = "好感地图显示"
local MENU_ORDER = 85

local PARTY_MODE_ONLY = "仅显示「队中」"
local PARTY_MODE_WITH_MAP = "显示「队中 · 地图」"

-- ESlateVisibility values
local VIS_VISIBLE = 0
local VIS_COLLAPSED = 1
local VIS_HIDDEN = 2
local VIS_HIT_TEST_INVISIBLE = 3

local NON_GAMEPLAY_LEVELS = {
    [""] = true,
    LV_NewGame = true,
    LV_00_P = true,
    LV_01_P = true,
    LV_110_P = true,
    LV_111_P = true,
}

local CELL_TARGETS = {
    {
        className = "BPVE_LikingListCell_C",
        funcPath = "/Game/JH/JHNeoUI/Modules/Prime/team/property/liking/BPVE_LikingListCell.BPVE_LikingListCell_C:EVT_RenderView",
        viewClass = "/Script/JH.JHNeoUITeam_Property_LikingView",
    },
    {
        className = "BPVE_LikingListCell_mobile_C",
        funcPath = "/Game/JH/JHNeoUI_Mobile/Modules/Prime/team/property/liking/BPVE_LikingListCell_mobile.BPVE_LikingListCell_mobile_C:EVT_RenderView",
        viewClass = "/Script/JH.JHNeoUITeam_Property_LikingView_mobile",
    },
}

local BTN_PRESS_FUNC_PATH = "/Script/JH.JHNeoUIGamepadConfirmButton:HandleBtnMainPress"
local GPC_BTN_TXT_CLASS_PATH = "/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/JHGPCBtn_TXT.JHGPCBtn_TXT_C"
local GPC_BTN_CLASS_PATH = "/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/JHGPCBtn.JHGPCBtn_C"

local NAME_SHIFT_Y = -11.0
local SUBTITLE_OFFSET_Y = 12.0
local GOTO_BTN_OFFSET_X = 132.0  -- 92 + 132 = 224; width 72 -> right 296 (12px gap before TXT_Count at 308)
local GOTO_BTN_WIDTH = 72.0      -- matches native jh_btn_* 166x61 (~2.72:1) aspect ratio
local GOTO_BTN_HEIGHT = 27.0
local SNAPSHOT_TTL_SEC = 0.25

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

local COLOR_MAP = { r = 0.78, g = 0.73, b = 0.62, a = 0.94 }
local COLOR_PARTY = { r = 0.95, g = 0.83, b = 0.48, a = 0.96 }
local COLOR_HIDDEN = { r = 0.60, g = 0.60, b = 0.60, a = 0.88 }

local COLOR_BTN_BORDER = { R = 0.58, G = 0.49, B = 0.30, A = 0.80 }
local COLOR_BTN_BG = { R = 0.12, G = 0.11, B = 0.09, A = 0.88 }
local COLOR_BTN_TEXT = { r = 0.94, g = 0.85, b = 0.58, a = 0.98 }

local COLOR_TIP_BORDER = { R = 0.56, G = 0.47, B = 0.29, A = 0.88 }
local COLOR_TIP_BG = { R = 0.07, G = 0.07, B = 0.06, A = 0.94 }
local COLOR_TIP_TEXT = { r = 0.92, g = 0.89, b = 0.81, a = 0.98 }

local config = {
    enabled = true,
    enableTeleport = true,
    partyMode = PARTY_MODE_ONLY,
    showHiddenTag = true,
}

local state = {
    hooksInstalled = false,
    anyCellHooked = false,
    btnPressHooked = false,
    nativeBtnLoadAttempted = false,
    hookedFuncs = {},
    cellWidgets = {},          -- [cellAddr] = cell UI entry + bound NPC target info
    teleportBtnToEntry = {},   -- [btnAddr] = entry from cellWidgets
    mapViewNameCache = {},     -- [mapLevelName] = localized display name
    npcNameCache = {},         -- [npcId] = localized npc name
    friendSnapshot = nil,      -- { time = clock, ordered = { { npcId, liking }, ... } }
    teleportLockUntil = 0.0,
    teleportTicket = 0,
    pendingTeleport = nil,     -- { ticket, npcId, npcName, fromMap, targetMap, targetViewName, fallbackLoc, startedAt, locating }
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

local function getManagerFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    return isValid(lib) and lib or nil
end

local function getNPCFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__NPCFuncLib")
    return isValid(lib) and lib or nil
end

local function getAsyncChangeMapClass()
    local cdo = StaticFindObject("/Script/JH.Default__AsyncTaskChangeSceneMap")
    return isValid(cdo) and cdo or nil
end

local function getCurrentWorld()
    local lib = getManagerFuncLib()
    if lib then
        local ok, world = pcall(function()
            return lib:GetCurrentWorld()
        end)
        if ok and isValid(world) then
            return world
        end
    end
    local okW, world = pcall(UEHelpers.GetWorld)
    return (okW and isValid(world)) and world or nil
end

local function getWidgetBlueprintLibrary()
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    return isValid(lib) and lib or nil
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
        local ok, widget = pcall(function()
            return wbl:Create(world, widgetClass, pc)
        end)
        if ok and isValid(widget) then
            return widget
        end
    end
    local okF, fallback = pcall(StaticConstructObject, widgetClass, fallbackOuter)
    return (okF and isValid(fallback)) and fallback or nil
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
    local lib = getManagerFuncLib()
    if lib then
        local okPC, pc = pcall(function()
            return lib:GetPlayerController(0)
        end)
        if okPC and isValid(pc) then
            local okPawn, pawn = pcall(function()
                return pc:K2_GetPawn()
            end)
            if okPawn and isValid(pawn) then
                return pawn
            end
        end
    end
    return nil
end

local function getJHNeoUISubsystem()
    local ok, sub = pcall(FindFirstOf, "JHNeoUISubsystem")
    return (ok and isValid(sub)) and sub or nil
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

local function getNPCResManager()
    local lib = getManagerFuncLib()
    if not lib then
        return nil
    end
    local ok, mgr = pcall(function()
        return lib:GetNPCResManager()
    end)
    return (ok and isValid(mgr)) and mgr or nil
end

local function getNPCDisplayName(npcId)
    local cached = state.npcNameCache[npcId]
    if cached ~= nil then
        return cached
    end
    local npcLib = getNPCFuncLib()
    if not npcLib then
        return ""
    end
    local ok, nameText = pcall(function()
        return npcLib:GetNPCNameById(npcId)
    end)
    if ok and nameText ~= nil then
        local s = trimStr(toStr(nameText))
        if s ~= "" then
            state.npcNameCache[npcId] = s
            return s
        end
    end
    return ""
end

local function getMapDisplayName(mapLevelName)
    if type(mapLevelName) ~= "string" then
        return ""
    end
    local key = trimStr(mapLevelName)
    if key == "" or key == "None" then
        return ""
    end

    local cached = state.mapViewNameCache[key]
    if cached ~= nil then
        return cached
    end

    local viewName = ""
    local mapRes = getMapResManager()
    if mapRes then
        local ok, textVal = pcall(function()
            return mapRes:GetMapViewName(UEHelpers.FindOrAddFName(key))
        end)
        if ok and textVal ~= nil then
            viewName = trimStr(toStr(textVal))
        end
    end

    if viewName == "" or viewName == "None" then
        viewName = (NpcMaps.fallbackMapNames and NpcMaps.fallbackMapNames[key]) or ""
    end

    if viewName ~= "" then
        state.mapViewNameCache[key] = viewName
    end
    return viewName
end

local function getWorldWalkLocation(npcId)
    local npcMgr = getNPCManager()
    if not npcMgr then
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

local function buildFriendlinessSnapshot(force)
    local now = os.clock()
    if not force and state.friendSnapshot and (now - state.friendSnapshot.time) < SNAPSHOT_TTL_SEC then
        return state.friendSnapshot.ordered
    end

    local npcMgr = getNPCManager()
    if not npcMgr then
        return nil
    end

    local okHero, heroInfo = pcall(function()
        return npcMgr:GetNPCInfo(0, false)
    end)
    if not okHero or not isValid(heroInfo) then
        return nil
    end

    local ordered = {}
    local notShow = NpcMaps.notShowInUI or {}

    local okMap = pcall(function()
        local fmap = heroInfo.Friendliness
        if not fmap or not fmap.ForEach then
            return
        end
        fmap:ForEach(function(keyParam, valParam)
            local okKV, npcId, likingVal = pcall(function()
                return keyParam:get(), valParam:get()
            end)
            if okKV and type(npcId) == "number" and not notShow[npcId] then
                if type(likingVal) == "number" and likingVal > 127 then
                    likingVal = likingVal - 256
                end
                ordered[#ordered + 1] = {
                    npcId = npcId,
                    liking = likingVal or 0,
                }
            end
        end)
    end)

    if not okMap then
        return nil
    end

    state.friendSnapshot = {
        time = now,
        ordered = ordered,
    }
    return ordered
end

local function resolveNPCIdForCell(cellIndex, cellName, cellLiking, cellPortrait)
    local function tryWithSnapshot(ordered)
        if not ordered or #ordered == 0 then
            return nil
        end

        if type(cellIndex) == "number" and cellIndex >= 0 then
            local direct = ordered[cellIndex + 1]
            if direct then
                local directName = getNPCDisplayName(direct.npcId)
                if direct.liking == cellLiking and (directName == "" or cellName == "" or directName == cellName) then
                    return direct.npcId
                end
            end
        end

        local matches = {}
        for _, item in ipairs(ordered) do
            if item.liking == cellLiking then
                local nm = getNPCDisplayName(item.npcId)
                if nm ~= "" and nm == cellName then
                    matches[#matches + 1] = item.npcId
                end
            end
        end

        if #matches == 1 then
            return matches[1]
        end

        if #matches > 1 and cellPortrait ~= "" then
            local npcMgr = getNPCManager()
            if npcMgr then
                for _, candId in ipairs(matches) do
                    local okAv, resName = pcall(function()
                        return npcMgr:GetAvatarResource(candId)
                    end)
                    if okAv and resName ~= nil then
                        local resStr = toStr(resName)
                        if resStr ~= "" and string.find(cellPortrait, resStr, 1, true) then
                            return candId
                        end
                    end
                end
            end
            return matches[1]
        end

        return nil
    end

    local ordered = buildFriendlinessSnapshot(false)
    local npcId = tryWithSnapshot(ordered)
    if npcId ~= nil then
        return npcId
    end

    ordered = buildFriendlinessSnapshot(true)
    return tryWithSnapshot(ordered)
end

local function resolveStaticOrWalkLocation(npcId)
    -- Tier 3: Patrol / world-walk NPC level
    local walkLevel = NpcMaps.walkMaps and NpcMaps.walkMaps[npcId]
    if not walkLevel then
        local npcRes = getNPCResManager()
        if npcRes then
            local okSet, setting = pcall(function()
                return npcRes:BP_GetNPCSetting(npcId)
            end)
            if okSet and setting ~= nil then
                local okW, wl = pcall(function()
                    return toStr(setting.WalkLevelName)
                end)
                if okW and wl ~= "" and wl ~= "None" then
                    walkLevel = wl
                end
            end
        end
    end

    if walkLevel and walkLevel ~= "" then
        local viewName = getMapDisplayName(walkLevel)
        if viewName ~= "" then
            return viewName, walkLevel, true
        end
    end

    -- Tier 4: Static scene placement scanned from game levels
    local entry = NpcMaps.staticMaps and NpcMaps.staticMaps[npcId]
    if type(entry) == "string" then
        local vn = getMapDisplayName(entry)
        if vn ~= "" then
            return vn, entry, false
        end
    elseif type(entry) == "table" then
        local seen = {}
        local parts = {}
        local primaryMap = nil
        for _, lvl in ipairs(entry) do
            local vn = getMapDisplayName(lvl)
            if vn ~= "" and not seen[vn] then
                seen[vn] = true
                parts[#parts + 1] = vn
                if not primaryMap then
                    primaryMap = lvl
                end
            end
        end
        if #parts > 0 then
            return table.concat(parts, " / "), primaryMap, false
        end
    end

    return "", "", false
end

local function resolveNPCLocationInfo(npcId)
    local result = {
        label = "",
        colorKey = "map",
        inParty = false,
        targetMap = "",
        targetMapView = "",
        canTeleport = false,
        dynamicLoc = nil,
        isWorldWalk = false,
    }

    if not npcId or npcId <= 0 then
        return result
    end

    local teamMgr = getTeamManager()
    if teamMgr then
        local okTeam, res = pcall(function()
            return teamMgr:IsInTeam(npcId)
        end)
        result.inParty = okTeam and res == true
    end

    local dynamicMapRaw = ""
    local dynamicMapView = ""
    local dynamicLoc = nil
    local isDynamic = false
    local isVisible = true
    local npcMgr = getNPCManager()
    if npcMgr then
        local okInfo, info = pcall(function()
            return npcMgr:GetNPCInfo(npcId, false)
        end)
        if okInfo and isValid(info) then
            pcall(function()
                local loc = info.NPCLocation
                if loc ~= nil then
                    isDynamic = loc.IsDynamic == true
                    isVisible = loc.IsVisible ~= false
                    local mn = trimStr(toStr(loc.MapName))
                    if mn ~= "" and mn ~= "None" then
                        dynamicMapRaw = mn
                        dynamicMapView = getMapDisplayName(mn)
                    end
                    local vec = copyVec(loc.Location)
                    if isNonZeroVec(vec) then
                        dynamicLoc = vec
                    end
                end
            end)
        end
    end

    -- Tier 1: Party member (never show teleport button)
    if result.inParty then
        if config.partyMode == PARTY_MODE_WITH_MAP then
            local baseView = (isDynamic and dynamicMapView ~= "") and dynamicMapView or (resolveStaticOrWalkLocation(npcId))
            if baseView ~= "" then
                result.label = "队中 · " .. baseView
            else
                result.label = "队中"
            end
        else
            result.label = "队中"
        end
        result.colorKey = "party"
        result.canTeleport = false
        return result
    end

    -- Tier 2: Dynamic story / quest location
    if isDynamic then
        if dynamicMapView ~= "" then
            result.targetMap = dynamicMapRaw
            result.targetMapView = dynamicMapView
            result.dynamicLoc = dynamicLoc
            if not isVisible then
                if config.showHiddenTag then
                    result.label = dynamicMapView .. "（暂隐）"
                    result.colorKey = "hidden"
                else
                    result.label = dynamicMapView
                    result.colorKey = "map"
                end
                result.canTeleport = false
            else
                result.label = dynamicMapView
                result.colorKey = "map"
                result.canTeleport = true
            end
            return result
        elseif not isVisible and config.showHiddenTag then
            result.label = "暂离"
            result.colorKey = "hidden"
            result.canTeleport = false
            return result
        end
    end

    -- Tier 3 & 4: Walk level or static scene placement
    local fallbackView, fallbackMap, isWalk = resolveStaticOrWalkLocation(npcId)
    if fallbackView ~= "" then
        result.label = fallbackView
        result.colorKey = "map"
        result.targetMap = fallbackMap or ""
        result.targetMapView = (fallbackMap and fallbackMap ~= "") and getMapDisplayName(fallbackMap) or fallbackView
        result.isWorldWalk = isWalk == true
        result.canTeleport = (result.targetMap ~= "")
    end

    return result
end

-- ============================================================================
-- Teleportation & Post-Load Scene NPC Precision Positioning
-- ============================================================================

local function findSceneNPCActor(npcId)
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

-- Use AActor::K2_TeleportTo (no FHitResult out-struct) so UE4's native FindTeleportSpot
-- safely avoids walls/capsules without triggering UE4SS out-struct Lua table corruption.
local function teleportHeroNearPoint(hero, targetLoc)
    if not isValid(hero) or not isNonZeroVec(targetLoc) then
        return false
    end

    local rot = getHeroRotationSafe(hero)
    local baseZ = targetLoc.Z + 8.0

    for _, dir in ipairs(SAFE_DIR_OFFSETS) do
        local cand = {
            X = targetLoc.X + dir[1] * TELEPORT_SAFE_OFFSET,
            Y = targetLoc.Y + dir[2] * TELEPORT_SAFE_OFFSET,
            Z = baseZ,
        }
        local ok, moved = pcall(function()
            return hero:K2_TeleportTo(cand, rot)
        end)
        if ok and moved == true then
            return true
        end
    end

    -- Fallback: let K2_TeleportTo resolve from the exact target point itself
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

    return teleportHeroNearPoint(hero, npcLoc)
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

    local curMap = ModCore.Game.GetCurrentMap() or ""
    if curMap ~= pending.targetMap then
        return
    end

    if tryPlaceHeroNearSceneNPC(pending.npcId) then
        local npcName = pending.npcName
        local viewName = pending.targetViewName
        clearPendingTeleport()
        ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color>（%s）", npcName, viewName))
        log(string.format("positioned hero next to NPC %d (%s) in %s on attempt %d", pending.npcId, npcName, curMap, attempt))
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

    -- Fallback: if we have a non-zero dynamic/walk coordinate, ensure hero is near it
    local world = getCurrentWorld()
    local hero = getHeroActor(world)
    local npcName = pending.npcName
    local viewName = pending.targetViewName
    local fb = pending.fallbackLoc
    clearPendingTeleport()

    if isNonZeroVec(fb) and isValid(hero) then
        teleportHeroNearPoint(hero, fb)
        ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color> 附近（%s）", npcName, viewName))
    else
        ModCore.UI.Notify(string.format("已到达 <color=gold>%s</color>（当前场景未找到 %s）", viewName, npcName), "info")
    end
end

local function onArrivedAtMap(currentMap)
    local pending = state.pendingTeleport
    if not pending or pending.locating then
        return
    end
    if currentMap ~= pending.targetMap then
        return
    end
    pending.locating = true
    local ticket = pending.ticket
    ExecuteWithDelay(100, function()
        ExecuteInGameThread(function()
            runPendingTeleportLocate(ticket, 1)
        end)
    end)
end

local function triggerTeleportToEntry(entry)
    if not entry or not entry.canTeleport or not entry.npcId or entry.targetMap == "" then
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

    local curMap = ModCore.Game.GetCurrentMap() or ""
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

    local npcId = entry.npcId
    local npcName = (entry.npcName and entry.npcName ~= "") and entry.npcName or getNPCDisplayName(npcId)
    if npcName == "" then
        npcName = tostring(npcId)
    end
    local targetMap = entry.targetMap
    local targetViewName = (entry.targetMapView and entry.targetMapView ~= "") and entry.targetMapView or getMapDisplayName(targetMap)
    if targetViewName == "" then
        targetViewName = targetMap
    end

    -- Case 1: Same level -> instant teleport directly to the live NPC actor without reload
    if curMap == targetMap then
        closeMenusToHUD()
        if tryPlaceHeroNearSceneNPC(npcId) then
            ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color>", npcName))
            log(string.format("same-map teleport to NPC %d (%s) in %s", npcId, npcName, curMap))
            return
        end

        local fallbackVec = entry.dynamicLoc
        if not isNonZeroVec(fallbackVec) and entry.isWorldWalk then
            fallbackVec = getWorldWalkLocation(npcId)
        end
        if isNonZeroVec(fallbackVec) then
            local hero = getHeroActor(world)
            if teleportHeroNearPoint(hero, fallbackVec) then
                ModCore.UI.Notify(string.format("已前往 <color=gold>%s</color> 附近", npcName))
                return
            end
        end

        ModCore.UI.Notify(string.format("当前地图未找到 <color=gold>%s</color>（可能暂未出现）", npcName), "warning")
        return
    end

    -- Case 2: Cross-level -> native AsyncTaskChangeSceneMap + post-load precise placement
    local asyncCls = getAsyncChangeMapClass()
    if not isValid(asyncCls) then
        ModCore.UI.Notify("传送组件未就绪，请稍后重试", "warning")
        return
    end

    local initialLoc = { X = 0.0, Y = 0.0, Z = 0.0 }
    local hintLoc = nil
    if (targetMap == "LV_World" or targetMap == "LV_World_2") or entry.isWorldWalk then
        local walkLoc = getWorldWalkLocation(npcId)
        if isNonZeroVec(walkLoc) then
            initialLoc = walkLoc
            hintLoc = walkLoc
        end
    end
    if not isNonZeroVec(hintLoc) and isNonZeroVec(entry.dynamicLoc) then
        hintLoc = entry.dynamicLoc
        -- Leave initialLoc at PlayerStart (0,0,0) for indoor/town safety; post-load step moves hero to live NPC
        if targetMap == "LV_World" or targetMap == "LV_World_2" then
            initialLoc = entry.dynamicLoc
        end
    end

    state.teleportTicket = state.teleportTicket + 1
    state.pendingTeleport = {
        ticket = state.teleportTicket,
        npcId = npcId,
        npcName = npcName,
        fromMap = curMap,
        targetMap = targetMap,
        targetViewName = targetViewName,
        fallbackLoc = hintLoc,
        startedAt = now,
        locating = false,
    }

    closeMenusToHUD()

    local okCall, errCall = pcall(function()
        asyncCls:ChangeSceneMap(
            world,
            UEHelpers.FindOrAddFName(targetMap),
            initialLoc,
            3,     -- EGridDirect default facing
            true,  -- InbPlayIntoSceneAnim
            true,  -- InbPlayShowSceneAnim
            true,  -- bInShowHUDOnChanged
            true,  -- bShowGlobalLoading
            false  -- bReadSaveData
        )
    end)

    if not okCall then
        clearPendingTeleport()
        log("ChangeSceneMap failed for " .. tostring(targetMap) .. ": " .. tostring(errCall))
        ModCore.UI.Notify("前往 " .. targetViewName .. " 失败", "error")
        return
    end

    log(string.format("cross-map teleport initiated: %s -> %s for NPC %d (%s)", curMap, targetMap, npcId, npcName))
end

-- ============================================================================
-- Cell UI Injection (Subtitle + "前往" Button)
-- ============================================================================

local function setTextBlockColor(tb, color)
    if not isValid(tb) or not color then
        return
    end
    pcall(function()
        tb:SetColorAndOpacity({
            SpecifiedColor = { R = color.r, G = color.g, B = color.b, A = color.a },
            ColorUseRule = 0,
        })
    end)
end

local function styleSmallTextBlock(tb, templateTb, scaleRatio, justification)
    if not isValid(tb) then
        return
    end

    local styledFont = false
    if isValid(templateTb) then
        local okCopy = pcall(function()
            tb:SetFont(templateTb.Font)
            local f = tb.Font
            local baseSize = tonumber(f.Size) or 14
            f.Size = math.max(9, math.floor(baseSize * scaleRatio))
            tb:SetFont(f)
        end)
        if okCopy then
            styledFont = true
        else
            local okFallback = pcall(function()
                tb:SetFont(templateTb.Font)
                tb:SetRenderScale({ X = scaleRatio, Y = scaleRatio })
            end)
            styledFont = okFallback
        end
    end
    if not styledFont then
        pcall(function()
            tb:SetRenderScale({ X = scaleRatio, Y = scaleRatio })
        end)
    end

    pcall(function()
        tb:SetShadowOffset({ X = 1.0, Y = 1.0 })
        tb:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.85 })
    end)
    pcall(function()
        tb:SetJustification(justification or 0)
    end)
end

local function preloadNativeGoToTextButtonClass()
    if state.nativeBtnLoadAttempted then
        return
    end
    state.nativeBtnLoadAttempted = true
    local cls = StaticFindObject(GPC_BTN_TXT_CLASS_PATH)
    if not isValid(cls) then
        pcall(LoadAsset, GPC_BTN_TXT_CLASS_PATH)
    end
end

local function getNativeGoToTextButtonClass()
    local cls = StaticFindObject(GPC_BTN_TXT_CLASS_PATH)
    return isValid(cls) and cls or nil
end

local function applyNativeTextButtonStyle(hitBtn, txtName)
    if not isValid(hitBtn) then
        return
    end

    local targetFontSize = 11
    if isValid(txtName) then
        pcall(function()
            local baseSize = tonumber(txtName.Font.Size) or 14
            targetFontSize = math.max(10, math.floor(baseSize * 0.78))
        end)
    end

    pcall(function()
        hitBtn.bEnableDoubleClick = false
        hitBtn.bIsFocusable = false
    end)

    pcall(function()
        hitBtn.TXT_Title = FText("前往")
    end)

    pcall(function()
        local tb = hitBtn.txt or hitBtn.TXT
        if isValid(tb) then
            tb:SetText(FText("前往"))
            local f = tb.Font
            if f ~= nil then
                f.Size = targetFontSize
                tb:SetFont(f)
            end
            tb:SetJustification(1) -- Center
        end
    end)

    pcall(function()
        local btnMain = hitBtn.BtnMain
        if isValid(btnMain) then
            btnMain.IsFocusable = false
        end
    end)
end

local function createStyledTooltip(owner, templateTb)
    local borderClass = StaticFindObject("/Script/UMG.Border")
    local textClass = StaticFindObject("/Script/UMG.TextBlock")
    if not isValid(borderClass) or not isValid(textClass) then
        return nil
    end

    local okO, tipOuter = pcall(StaticConstructObject, borderClass, owner)
    local okI, tipInner = pcall(StaticConstructObject, borderClass, owner)
    local okT, tipText = pcall(StaticConstructObject, textClass, owner)
    if not (okO and isValid(tipOuter) and okI and isValid(tipInner) and okT and isValid(tipText)) then
        return nil
    end

    pcall(function()
        tipOuter:SetBrushColor(COLOR_TIP_BORDER)
        tipOuter:SetPadding({ Left = 1.0, Top = 1.0, Right = 1.0, Bottom = 1.0 })
        tipOuter:SetHorizontalAlignment(0)
        tipOuter:SetVerticalAlignment(0)
        tipOuter:SetContent(tipInner)
    end)

    pcall(function()
        tipInner:SetBrushColor(COLOR_TIP_BG)
        tipInner:SetPadding({ Left = 10.0, Top = 5.0, Right = 10.0, Bottom = 5.0 })
        tipInner:SetHorizontalAlignment(2)
        tipInner:SetVerticalAlignment(2)
        tipInner:SetContent(tipText)
    end)

    styleSmallTextBlock(tipText, templateTb, 0.86, 0)
    setTextBlockColor(tipText, COLOR_TIP_TEXT)

    return {
        outer = tipOuter,
        inner = tipInner,
        text = tipText,
    }
end

local function createGoToButtonWidgets(cell, ctValid, txtName, origX, origY)
    -- Place the button in CT_Valid's parent CanvasPanel (NeoUICanvasPanelBase_37) with high ZOrder
    -- so it sits ABOVE BTN_LikingListCell (which overlays CT_Valid at ZOrder=0 and would otherwise
    -- swallow all mouse clicks before they reach children inside CT_Valid).
    local btnHostCanvas = ctValid
    pcall(function()
        local parent = ctValid:GetParent()
        if isValid(parent) and parent.AddChildToCanvas ~= nil then
            btnHostCanvas = parent
        end
    end)

    local btnX = origX + GOTO_BTN_OFFSET_X
    local btnY = origY

    -- Preferred: native game stone/ink 3-state text button (JHGPCBtn_TXT_C -> jh_btn_normal/hover/Press)
    local nativeTxtBtnClass = getNativeGoToTextButtonClass()
    if isValid(nativeTxtBtnClass) then
        local hitBtn = createUserWidgetSafe(nativeTxtBtnClass, cell)
        if isValid(hitBtn) then
            applyNativeTextButtonStyle(hitBtn, txtName)
            local okBSlot, btnSlot = pcall(function()
                return btnHostCanvas:AddChildToCanvas(hitBtn)
            end)
            if okBSlot and isValid(btnSlot) then
                pcall(function()
                    btnSlot:SetAnchors({
                        Minimum = { X = 0.0, Y = 0.5 },
                        Maximum = { X = 0.0, Y = 0.5 },
                    })
                    btnSlot:SetAlignment({ X = 0.0, Y = 0.5 })
                    btnSlot:SetAutoSize(false)
                    btnSlot:SetSize({ X = GOTO_BTN_WIDTH, Y = GOTO_BTN_HEIGHT })
                    btnSlot:SetPosition({ X = btnX, Y = btnY })
                    btnSlot:SetZOrder(20)
                    hitBtn:SetVisibility(VIS_COLLAPSED)
                end)

                -- Re-apply compact font/centering after NativeConstruct finishes
                ExecuteInGameThread(function()
                    applyNativeTextButtonStyle(hitBtn, txtName)
                end)
                ExecuteWithDelay(50, function()
                    ExecuteInGameThread(function()
                        applyNativeTextButtonStyle(hitBtn, txtName)
                    end)
                end)

                local tooltip = createStyledTooltip(cell, txtName)
                if tooltip and hitBtn.SetToolTip then
                    pcall(function()
                        hitBtn:SetToolTip(tooltip.outer)
                    end)
                end

                local okBtnAddr, btnAddr = pcall(function()
                    return hitBtn:GetAddress()
                end)

                return {
                    outerBorder = nil,
                    hitBtn = hitBtn,
                    btnAddr = okBtnAddr and btnAddr or nil,
                    tooltip = tooltip,
                }
            end
        end
    end

    -- Fallback: styled ink/gold UBorder + transparent JHGPCBtn_C click target
    local borderClass = StaticFindObject("/Script/UMG.Border")
    local textClass = StaticFindObject("/Script/UMG.TextBlock")
    if not isValid(borderClass) or not isValid(textClass) then
        return nil
    end

    local btnClass = nil
    pcall(function()
        if isValid(cell.BTN_LikingListCell) then
            btnClass = cell.BTN_LikingListCell:GetClass()
        end
    end)
    if not isValid(btnClass) then
        btnClass = StaticFindObject(GPC_BTN_CLASS_PATH)
    end
    if not isValid(btnClass) then
        return nil
    end

    local okO, outerBorder = pcall(StaticConstructObject, borderClass, cell)
    local okI, innerBorder = pcall(StaticConstructObject, borderClass, cell)
    local okT, labelText = pcall(StaticConstructObject, textClass, cell)
    local hitBtn = createUserWidgetSafe(btnClass, cell)
    if not (okO and isValid(outerBorder) and okI and isValid(innerBorder)
        and okT and isValid(labelText) and isValid(hitBtn)) then
        return nil
    end

    local okOSlot, outerSlot = pcall(function()
        return btnHostCanvas:AddChildToCanvas(outerBorder)
    end)
    local okBSlot, btnSlot = pcall(function()
        return btnHostCanvas:AddChildToCanvas(hitBtn)
    end)
    if not (okOSlot and isValid(outerSlot) and okBSlot and isValid(btnSlot)) then
        return nil
    end

    pcall(function()
        outerBorder:SetBrushColor(COLOR_BTN_BORDER)
        outerBorder:SetPadding({ Left = 1.0, Top = 1.0, Right = 1.0, Bottom = 1.0 })
        outerBorder:SetHorizontalAlignment(0) -- Fill
        outerBorder:SetVerticalAlignment(0)   -- Fill
        outerBorder:SetContent(innerBorder)
        outerBorder:SetVisibility(VIS_COLLAPSED)
    end)

    pcall(function()
        innerBorder:SetBrushColor(COLOR_BTN_BG)
        innerBorder:SetPadding({ Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
        innerBorder:SetHorizontalAlignment(2) -- Center
        innerBorder:SetVerticalAlignment(2)   -- Center
        local contentSlot = innerBorder:SetContent(labelText)
        if isValid(contentSlot) then
            pcall(function()
                contentSlot:SetHorizontalAlignment(2)
                contentSlot:SetVerticalAlignment(2)
            end)
        end
        innerBorder:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)

    styleSmallTextBlock(labelText, txtName, 0.80, 1)
    setTextBlockColor(labelText, COLOR_BTN_TEXT)
    pcall(function()
        labelText:SetText(FText("前往"))
        labelText:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)

    pcall(function()
        outerSlot:SetAnchors({
            Minimum = { X = 0.0, Y = 0.5 },
            Maximum = { X = 0.0, Y = 0.5 },
        })
        outerSlot:SetAlignment({ X = 0.0, Y = 0.5 })
        outerSlot:SetAutoSize(false)
        outerSlot:SetSize({ X = GOTO_BTN_WIDTH, Y = GOTO_BTN_HEIGHT })
        outerSlot:SetPosition({ X = btnX, Y = btnY })
        outerSlot:SetZOrder(18)
    end)

    pcall(function()
        hitBtn.bEnableDoubleClick = false
        hitBtn.bIsFocusable = false
    end)
    pcall(function()
        btnSlot:SetAnchors({
            Minimum = { X = 0.0, Y = 0.5 },
            Maximum = { X = 0.0, Y = 0.5 },
        })
        btnSlot:SetAlignment({ X = 0.0, Y = 0.5 })
        btnSlot:SetAutoSize(false)
        btnSlot:SetSize({ X = GOTO_BTN_WIDTH, Y = GOTO_BTN_HEIGHT })
        btnSlot:SetPosition({ X = btnX, Y = btnY })
        btnSlot:SetZOrder(20)
        hitBtn:SetVisibility(VIS_COLLAPSED)
    end)

    local tooltip = createStyledTooltip(cell, txtName)
    if tooltip and hitBtn.SetToolTip then
        pcall(function()
            hitBtn:SetToolTip(tooltip.outer)
        end)
    end

    local okBtnAddr, btnAddr = pcall(function()
        return hitBtn:GetAddress()
    end)

    return {
        outerBorder = outerBorder,
        innerBorder = innerBorder,
        labelText = labelText,
        hitBtn = hitBtn,
        btnAddr = okBtnAddr and btnAddr or nil,
        tooltip = tooltip,
    }
end

local function isEntryStillAttached(entry, cell)
    if not entry or not isValid(entry.cell) or not isValid(entry.mapText) or not isValid(entry.mapSlot) then
        return false
    end
    local ctValid = cell.CT_Valid
    if not isValid(ctValid) then
        return false
    end
    local okParent, sameParent = pcall(function()
        local p = entry.mapText:GetParent()
        return isValid(p) and p:GetAddress() == ctValid:GetAddress()
    end)
    return okParent and sameParent
end

local function pruneInvalidCellWidgets()
    for addr, entry in pairs(state.cellWidgets) do
        local keep = isValid(entry.cell) and isValid(entry.mapText) and isValid(entry.mapSlot)
        if keep and isValid(entry.cell.CT_Valid) then
            local okP, sameP = pcall(function()
                local p = entry.mapText:GetParent()
                return isValid(p) and p:GetAddress() == entry.cell.CT_Valid:GetAddress()
            end)
            if not (okP and sameP) then
                keep = false
            end
        end
        if not keep then
            if entry.gotoBtnAddr then
                state.teleportBtnToEntry[entry.gotoBtnAddr] = nil
            end
            state.cellWidgets[addr] = nil
        elseif entry.gotoBtn ~= nil and not isValid(entry.gotoBtn) then
            if entry.gotoBtnAddr then
                state.teleportBtnToEntry[entry.gotoBtnAddr] = nil
            end
            entry.gotoOuter = nil
            entry.gotoBtn = nil
            entry.gotoBtnAddr = nil
            entry.gotoTooltip = nil
            entry.lastTip = nil
        end
    end
    for btnAddr, entry in pairs(state.teleportBtnToEntry) do
        if not entry or not isValid(entry.cell) or not isValid(entry.gotoBtn) then
            state.teleportBtnToEntry[btnAddr] = nil
        end
    end
end

local function getOrCreateCellEntry(cell)
    if not isValid(cell) then
        return nil
    end

    local okAddr, addr = pcall(function()
        return cell:GetAddress()
    end)
    if not okAddr or not addr then
        return nil
    end

    local entry = state.cellWidgets[addr]
    if isEntryStillAttached(entry, cell) then
        -- If the cell survived a map change but its PlayerController-owned button did not, rebuild only the button
        if entry.gotoBtn == nil or not isValid(entry.gotoBtn) then
            if entry.gotoBtnAddr then
                state.teleportBtnToEntry[entry.gotoBtnAddr] = nil
            end
            local gotoUI = createGoToButtonWidgets(cell, cell.CT_Valid, cell.TXT_name, entry.origX, entry.origY)
            entry.gotoOuter = gotoUI and gotoUI.outerBorder or nil
            entry.gotoBtn = gotoUI and gotoUI.hitBtn or nil
            entry.gotoBtnAddr = gotoUI and gotoUI.btnAddr or nil
            entry.gotoTooltip = gotoUI and gotoUI.tooltip or nil
            entry.lastTip = nil
            if entry.gotoBtnAddr then
                state.teleportBtnToEntry[entry.gotoBtnAddr] = entry
            end
        end
        return entry
    end

    -- Clean up old button lookup if reusing this address slot
    if entry and entry.gotoBtnAddr then
        state.teleportBtnToEntry[entry.gotoBtnAddr] = nil
    end

    local ctValid = cell.CT_Valid
    local txtName = cell.TXT_name
    if not isValid(ctValid) or not isValid(txtName) then
        return nil
    end

    local origX, origY = 92.0, 0.0
    pcall(function()
        local nameSlot = txtName.Slot
        if isValid(nameSlot) then
            local pos = nameSlot:GetPosition()
            if pos then
                origX = pos.X
                origY = (math.abs(pos.Y) > 1.0) and 0.0 or pos.Y
            end
        end
    end)

    local textClass = StaticFindObject("/Script/UMG.TextBlock")
    if not isValid(textClass) then
        return nil
    end

    local okT, mapText = pcall(StaticConstructObject, textClass, cell)
    if not okT or not isValid(mapText) then
        return nil
    end

    local okSlot, mapSlot = pcall(function()
        return ctValid:AddChildToCanvas(mapText)
    end)
    if not okSlot or not isValid(mapSlot) then
        return nil
    end

    pcall(function()
        mapSlot:SetAnchors({
            Minimum = { X = 0.0, Y = 0.5 },
            Maximum = { X = 0.0, Y = 0.5 },
        })
        mapSlot:SetAlignment({ X = 0.0, Y = 0.5 })
        mapSlot:SetAutoSize(true)
        mapSlot:SetPosition({ X = origX, Y = origY + SUBTITLE_OFFSET_Y })
        mapSlot:SetZOrder(5)
    end)

    styleSmallTextBlock(mapText, txtName, 0.78, 0)
    setTextBlockColor(mapText, COLOR_MAP)
    pcall(function()
        mapText:SetVisibility(VIS_COLLAPSED)
    end)

    local gotoUI = createGoToButtonWidgets(cell, ctValid, txtName, origX, origY)

    entry = {
        cell = cell,
        mapText = mapText,
        mapSlot = mapSlot,
        gotoOuter = gotoUI and gotoUI.outerBorder or nil,
        gotoBtn = gotoUI and gotoUI.hitBtn or nil,
        gotoBtnAddr = gotoUI and gotoUI.btnAddr or nil,
        gotoTooltip = gotoUI and gotoUI.tooltip or nil,
        origX = origX,
        origY = origY,
        lastText = nil,
        lastColorKey = nil,
        shifted = false,
        -- Current bound NPC state for teleport clicks
        npcId = nil,
        npcName = "",
        targetMap = "",
        targetMapView = "",
        dynamicLoc = nil,
        isWorldWalk = false,
        canTeleport = false,
    }
    state.cellWidgets[addr] = entry
    if entry.gotoBtnAddr then
        state.teleportBtnToEntry[entry.gotoBtnAddr] = entry
    end
    return entry
end

local function setGoToButtonVisible(entry, show)
    if not entry then
        return
    end
    if isValid(entry.gotoOuter) then
        pcall(function()
            entry.gotoOuter:SetVisibility(show and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
        end)
    end
    if isValid(entry.gotoBtn) then
        pcall(function()
            entry.gotoBtn:SetVisibility(show and VIS_VISIBLE or VIS_COLLAPSED)
        end)
    end
end

local function restoreCellLayout(cell, entry)
    if not entry then
        return
    end
    entry.npcId = nil
    entry.canTeleport = false
    setGoToButtonVisible(entry, false)
    if isValid(entry.mapText) then
        pcall(function()
            entry.mapText:SetVisibility(VIS_COLLAPSED)
        end)
    end
    if entry.shifted and isValid(cell) and isValid(cell.TXT_name) then
        pcall(function()
            local nameSlot = cell.TXT_name.Slot
            if isValid(nameSlot) then
                nameSlot:SetPosition({ X = entry.origX, Y = entry.origY })
            end
        end)
        entry.shifted = false
    end
end

local function updateLikingCell(cell)
    if not isValid(cell) then
        return
    end

    local okAddr, addr = pcall(function()
        return cell:GetAddress()
    end)
    local existingEntry = (okAddr and addr) and state.cellWidgets[addr] or nil

    if not config.enabled then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local okPure, isPureLayout = pcall(function()
        return cell:GetValueSafe_Bool("_pure_layout")
    end)
    if okPure and isPureLayout == true then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local cellIndex = -1
    local cellName = ""
    local cellLiking = 0
    local cellPortrait = ""

    pcall(function()
        cellIndex = cell:GetValueSafe_Int32("index")
        cellName = trimStr(toStr(cell:GetValueSafe_Text("npc_name")))
        cellLiking = cell:GetValueSafe_Int32("liking_count")
        cellPortrait = trimStr(toStr(cell:GetValueSafe_String("portrait")))
    end)

    if cellName == "" and cellIndex < 0 then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local npcId = resolveNPCIdForCell(cellIndex, cellName, cellLiking, cellPortrait)
    if not npcId then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local info = resolveNPCLocationInfo(npcId)
    if info.label == "" then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local entry = getOrCreateCellEntry(cell)
    if not entry then
        return
    end

    entry.npcId = npcId
    entry.npcName = cellName
    entry.targetMap = info.targetMap
    entry.targetMapView = info.targetMapView
    entry.dynamicLoc = info.dynamicLoc
    entry.isWorldWalk = info.isWorldWalk
    entry.canTeleport = info.canTeleport

    if entry.lastText ~= info.label then
        pcall(function()
            entry.mapText:SetText(FText(info.label))
        end)
        entry.lastText = info.label
    end

    if entry.lastColorKey ~= info.colorKey then
        local color = COLOR_MAP
        if info.colorKey == "party" then
            color = COLOR_PARTY
        elseif info.colorKey == "hidden" then
            color = COLOR_HIDDEN
        end
        setTextBlockColor(entry.mapText, color)
        entry.lastColorKey = info.colorKey
    end

    if not entry.shifted and isValid(cell.TXT_name) then
        pcall(function()
            local nameSlot = cell.TXT_name.Slot
            if isValid(nameSlot) then
                nameSlot:SetPosition({ X = entry.origX, Y = entry.origY + NAME_SHIFT_Y })
            end
        end)
        entry.shifted = true
    end

    pcall(function()
        entry.mapText:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end)

    local showGoTo = config.enableTeleport and info.canTeleport and (not info.inParty)
    setGoToButtonVisible(entry, showGoTo)

    if showGoTo and isValid(entry.gotoBtn) then
        local curMap = ModCore.Game.GetCurrentMap() or ""
        local tipStr
        if curMap ~= "" and curMap == info.targetMap then
            tipStr = string.format("定位至 %s（当前地图）", cellName)
        else
            tipStr = string.format("前往 %s · %s", info.targetMapView, cellName)
        end
        if entry.lastTip ~= tipStr then
            if entry.gotoTooltip and isValid(entry.gotoTooltip.text) then
                pcall(function()
                    entry.gotoTooltip.text:SetText(FText(tipStr))
                end)
            end
            entry.lastTip = tipStr
        end
    end
end

local function refreshAllCells()
    pruneInvalidCellWidgets()
    state.friendSnapshot = nil

    for _, target in ipairs(CELL_TARGETS) do
        local okList, cells = pcall(FindAllOf, target.className)
        if okList and cells then
            for _, cell in ipairs(cells) do
                if isValid(cell) then
                    pcall(updateLikingCell, cell)
                end
            end
        end
    end
end

-- ============================================================================
-- Hooks & ModManagerCore Lifecycle
-- ============================================================================

local function tryHookBtnPress()
    if state.btnPressHooked then
        return true
    end

    local fnObj = StaticFindObject(BTN_PRESS_FUNC_PATH)
    if not isValid(fnObj) then
        return false
    end

    local ok, err = pcall(RegisterHook, BTN_PRESS_FUNC_PATH, function(selfParam)
        if not config.enabled or not config.enableTeleport then
            return
        end
        local okSelf, btn = pcall(function()
            return selfParam:get()
        end)
        if not okSelf or not isValid(btn) then
            return
        end
        local okAddr, btnAddr = pcall(function()
            return btn:GetAddress()
        end)
        if not okAddr or not btnAddr then
            return
        end
        local entry = state.teleportBtnToEntry[btnAddr]
        if entry and entry.canTeleport and isValid(entry.cell) and isValid(entry.gotoBtn) then
            log(string.format("goto button clicked: npcId=%s name=%s targetMap=%s", tostring(entry.npcId), tostring(entry.npcName), tostring(entry.targetMap)))
            ExecuteInGameThread(function()
                pcall(triggerTeleportToEntry, entry)
            end)
        end
    end)

    if ok then
        state.btnPressHooked = true
        log("hooked JHNeoUIGamepadConfirmButton:HandleBtnMainPress")
        return true
    end

    log("hook failed for HandleBtnMainPress: " .. tostring(err))
    return false
end

local function tryHookCellTarget(target)
    if state.hookedFuncs[target.funcPath] then
        return true
    end

    local fnObj = StaticFindObject(target.funcPath)
    if not isValid(fnObj) then
        return false
    end

    -- EVT_RenderView is a Blueprint script event, so UE4SS invokes the 2nd parameter only.
    local ok, err = pcall(RegisterHook, target.funcPath, function(selfParam)
        local okSelf, cell = pcall(function()
            return selfParam:get()
        end)
        if okSelf and isValid(cell) then
            pcall(updateLikingCell, cell)
        end
    end)

    if ok then
        state.hookedFuncs[target.funcPath] = true
        state.anyCellHooked = true
        log("hooked " .. target.className .. ":EVT_RenderView")
        return true
    end

    log("hook failed for " .. target.className .. ": " .. tostring(err))
    return false
end

local function ensureAllHooks()
    tryHookBtnPress()
    for _, target in ipairs(CELL_TARGETS) do
        tryHookCellTarget(target)
    end
end

local function findTargetByClassName(className)
    for _, target in ipairs(CELL_TARGETS) do
        if target.className == className then
            return target
        end
    end
    return nil
end

local function installHooks()
    if state.hooksInstalled then
        ensureAllHooks()
        return
    end
    state.hooksInstalled = true

    preloadNativeGoToTextButtonClass()
    ensureAllHooks()
    refreshAllCells()

    -- Hook lazily-loaded Blueprint cell classes as soon as the first Liking cell is constructed
    pcall(NotifyOnNewObject, "/Script/NeoUI.NeoUIReusableVisualEntry", function(newEntry)
        if state.anyCellHooked then
            return
        end
        ExecuteInGameThread(function()
            if state.anyCellHooked or not isValid(newEntry) then
                return
            end
            local okCls, clsName = pcall(function()
                return newEntry:GetClass():GetFName():ToString()
            end)
            if not okCls then
                return
            end
            local target = findTargetByClassName(clsName)
            if not target then
                return
            end
            tryHookBtnPress()
            tryHookCellTarget(target)
            pcall(updateLikingCell, newEntry)
            ExecuteWithDelay(60, function()
                ExecuteInGameThread(function()
                    tryHookBtnPress()
                    tryHookCellTarget(target)
                    refreshAllCells()
                end)
            end)
        end)
    end)

    for _, target in ipairs(CELL_TARGETS) do
        pcall(NotifyOnNewObject, target.viewClass, function()
            ExecuteInGameThread(function()
                tryHookBtnPress()
                tryHookCellTarget(target)
                refreshAllCells()
            end)
            ExecuteWithDelay(120, function()
                ExecuteInGameThread(function()
                    tryHookBtnPress()
                    tryHookCellTarget(target)
                    refreshAllCells()
                end)
            end)
        end)
    end
end

local function onConfigChanged()
    ModCore.Menu.SetEnabled(MOD_ID, "enable_teleport", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "party_mode", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "show_hidden_tag", config.enabled)
    ExecuteInGameThread(function()
        refreshAllCells()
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
                        label = "好感页面显示 NPC 所在地图",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            onConfigChanged()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "enable_teleport",
                        label = "显示「前往」传送按钮",
                        default = config.enableTeleport,
                        onChange = function(val)
                            config.enableTeleport = val == true
                            onConfigChanged()
                        end,
                    },
                    {
                        type = "select",
                        key = "party_mode",
                        label = "队中角色显示方式",
                        options = { PARTY_MODE_ONLY, PARTY_MODE_WITH_MAP },
                        default = config.partyMode,
                        onChange = function(val)
                            config.partyMode = (tostring(val) == PARTY_MODE_WITH_MAP) and PARTY_MODE_WITH_MAP or PARTY_MODE_ONLY
                            onConfigChanged()
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_hidden_tag",
                        label = "标注剧情暂隐/暂离状态",
                        default = config.showHiddenTag,
                        onChange = function(val)
                            config.showHiddenTag = val == true
                            onConfigChanged()
                        end,
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    config.enableTeleport = ModCore.Menu.Get(MOD_ID, "enable_teleport") ~= false
    local savedPartyMode = tostring(ModCore.Menu.Get(MOD_ID, "party_mode") or PARTY_MODE_ONLY)
    config.partyMode = (savedPartyMode == PARTY_MODE_WITH_MAP) and PARTY_MODE_WITH_MAP or PARTY_MODE_ONLY
    config.showHiddenTag = ModCore.Menu.Get(MOD_ID, "show_hidden_tag") ~= false

    ModCore.Menu.SetEnabled(MOD_ID, "enable_teleport", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "party_mode", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "show_hidden_tag", config.enabled)
end

local function registerEvents()
    ModCore.Game.OnReady(function()
        installHooks()
    end)

    ModCore.Game.OnSceneEntered(function(currentMap)
        onArrivedAtMap(currentMap)
    end)

    ModCore.Game.OnMapChanged(function(newMap)
        -- Prune destroyed widget/button caches from the torn-down level while preserving any persistent UI cells
        pruneInvalidCellWidgets()
        state.friendSnapshot = nil
        ExecuteWithDelay(300, function()
            ExecuteInGameThread(function()
                pruneInvalidCellWidgets()
            end)
        end)

        local pending = state.pendingTeleport
        if not pending then
            return
        end
        if newMap == pending.targetMap then
            -- Secondary trigger in case OnSceneEntered is skipped on certain indoor sub-levels
            local ticket = pending.ticket
            ExecuteWithDelay(700, function()
                ExecuteInGameThread(function()
                    local curPending = state.pendingTeleport
                    if curPending and curPending.ticket == ticket and not curPending.locating then
                        onArrivedAtMap(newMap)
                    end
                end)
            end)
        elseif newMap ~= pending.fromMap then
            -- Player loaded a save or transitioned to an unrelated map (e.g., title screen)
            clearPendingTeleport()
        end
    end)

    ModCore.Game.OnBattleStart(function()
        clearPendingTeleport()
    end)
    -- Note: Do NOT clear pendingTeleport in OnSaveLoaded, because ModCore.Game.OnSaveLoaded
    -- fires on PlayerController:ClientRestart during every cross-map transition!
end

local function start()
    registerMenu()
    registerEvents()
    log("loaded")
end

start()
