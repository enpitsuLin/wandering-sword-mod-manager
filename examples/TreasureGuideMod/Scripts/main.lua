-- Guides players to unopened treasure chests in the current scene using native ink-wash
-- HUD badges and frame-locked smooth concentric compass pointers with distance labels.

local UEHelpers = require("UEHelpers")
local okCore, ModCore = pcall(require, "ModManagerCore")
if not okCore then
    return
end

local MOD_ID = "TreasureGuideMod"
local MOD_TITLE = "宝箱位置指引"
local MENU_ORDER = 80

local DISPLAY_ALL = "全部未开宝箱"
local DISPLAY_NEAREST = "仅最近宝箱"
local DISPLAY_OFFSCREEN_ONLY = "仅屏幕外指引"

local FILTER_CHEST_ONLY = "仅宝箱"
local FILTER_CHEST_AND_EXPLORE = "宝箱与探索点"

-- EGatherType enum values from JH_structs.hpp
local GATHER_TYPE_MINERAL = 0
local GATHER_TYPE_WOOD = 1
local GATHER_TYPE_GRASS = 2
local GATHER_TYPE_DYNAMIC_CHEST = 3
local GATHER_TYPE_CHEST = 4
local GATHER_TYPE_DYNAMIC = 5
local GATHER_TYPE_STATIC = 6

-- ESlateVisibility values
local VIS_COLLAPSED = 1
local VIS_HIT_TEST_INVISIBLE = 3
local VIS_SELF_HIT_TEST_INVISIBLE = 4

local NON_GAMEPLAY_LEVELS = {
    [""] = true,
    LV_NewGame = true,
    LV_00_P = true,
    LV_01_P = true,
    LV_110_P = true,
    LV_111_P = true,
}

local MAX_POOL_SIZE = 12
local RESCAN_INTERVAL_SEC = 1.25
local ENTER_NOTIFY_DELAY_SEC = 0.75
local CHEST_Z_OFFSET = 86.0
local UNITS_PER_METER = 100.0
local WALL_PROBE_RADIUS = 55.0
local WALL_PROBE_Z_OFFSET = 20.0
local WALL_PROBE_OFFSETS = {
    { 55.0, 0.0 },
    { -55.0, 0.0 },
    { 0.0, 55.0 },
    { 0.0, -55.0 },
    { 38.9, 38.9 },
    { -38.9, 38.9 },
    { 38.9, -38.9 },
    { -38.9, -38.9 },
}

-- Safe screen margins avoiding native HUD portrait (top-left), nav bar (top-right / right)
local PAD_LEFT = 74.0
local PAD_RIGHT = 116.0
local PAD_TOP = 104.0
local PAD_BOTTOM = 78.0
local EDGE_CORNER_RADIUS = 110.0
local OFFSCREEN_HYSTERESIS = 22.0

-- Smoothing constants (frame-rate independent exponential damping)
local INVIEW_POS_SPEED = 32.0
local EDGE_POS_SPEED = 14.0
local EDGE_ANGLE_SPEED = 12.0
local SNAP_TELEPORT_DIST = 260.0
local POINTER_RING_RATIO = 1.66

local atan2 = math.atan2 or math.atan

local config = {
    enabled = true,
    displayMode = DISPLAY_ALL,
    filterMode = FILTER_CHEST_ONLY,
    maxMarkers = 6,
    maxDistanceM = 0,
    showDistance = true,
    notifyOnEnter = true,
    toggleKey = "F7",
}

local state = {
    hooksInstalled = false,
    frameLoopRunning = false,
    usingEngineTick = false,
    frameHeartbeat = 0,
    lastWatchdogHeartbeat = -1,
    fallbackLoopStarted = false,
    lastClock = nil,
    rescanAccum = 0.0,
    needsRescan = true,
    pendingEnterNotify = false,
    pendingEnterNotifyTimer = 0.0,
    lastNotifiedMap = nil,
    lastStatusText = nil,

    -- Cached engine singletons
    mgrLib = nil,
    npcLib = nil,
    layoutLib = nil,
    kismetLib = nil,

    -- Asset paths & cached UTexture2D
    chestIconPath = nil,
    nearestIconPath = nil,
    arrowIconPath = nil,
    arrowNearestIconPath = nil,
    texChest = nil,
    texNearest = nil,
    texArrow = nil,
    texArrowNearest = nil,

    -- Cached Gathers DataTable bStatistical DefIds
    statisticalLoaded = false,
    statisticalDefIds = {},

    -- Authoritative Hook-tracked chest visibility / opened state keyed by Actor address
    hookedVisibleByAddr = {},
    openedByAddr = {},

    -- Cached candidate unopened chest entries: { actor=..., addr=..., loc={X,Y,Z}, gatherType=... }
    chests = {},

    -- Cached pawn-blocking BlockingVolumes in the current scene (to filter wall-stashed chests)
    blockingVolumes = nil,
    blockingVolumeGatherCount = -1,

    -- Per-chest smoothed screen state keyed by Actor address
    -- [addr] = { x, y, angle, wasOffscreen, initialized }
    smoothByAddr = {},

    -- HUD overlay pool attached to current UJHNeoUIHUDLowView
    hudView = nil,
    hudViewAddr = nil,
    overlayCanvas = nil,
    markers = {},
    overlayVisible = false,

    -- Diagnostic one-shot flags
    lastScanLogKey = nil,
    loggedFirstProjection = false,
    lastOverlayFailReason = nil,
    loggedBlockReason = nil,
    loggedUnsafeInteractKey = nil,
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

local function getObjAddr(obj)
    if not isValid(obj) then
        return nil
    end
    local ok, addr = pcall(function()
        return obj:GetAddress()
    end)
    if ok then
        return addr
    end
    return nil
end

local function getCachedStatic(field, path)
    local cached = state[field]
    if isValid(cached) then
        return cached
    end
    local obj = StaticFindObject(path)
    if isValid(obj) then
        state[field] = obj
        return obj
    end
    return nil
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
    local pChest = norm .. "\\assets\\chest_icon.png"
    local pNearest = norm .. "\\assets\\chest_nearest_icon.png"
    local pArrow = norm .. "\\assets\\arrow_icon.png"
    local pArrowNearest = norm .. "\\assets\\arrow_nearest_icon.png"
    if fileExists(pChest) and fileExists(pNearest) and fileExists(pArrow) then
        state.chestIconPath = pChest
        state.nearestIconPath = pNearest
        state.arrowIconPath = pArrow
        state.arrowNearestIconPath = fileExists(pArrowNearest) and pArrowNearest or pArrow
        log("resolved icon assets in: " .. norm .. "\\assets")
        return true
    end
    return false
end

local function resolveAssetPaths()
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

    if trySetAssetDir("Mods\\" .. MOD_ID) then
        return
    end

    log("failed to resolve icon asset paths")
end

local function getCurrentWorld()
    local mgrLib = getCachedStatic("mgrLib", "/Script/JH.Default__ManagerFuncLib")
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

local function getPlayerController()
    local mgrLib = getCachedStatic("mgrLib", "/Script/JH.Default__ManagerFuncLib")
    if isValid(mgrLib) then
        local ok, pc = pcall(function()
            return mgrLib:GetPlayerController(0)
        end)
        if ok and isValid(pc) then
            return pc
        end
    end
    local pc = UEHelpers.GetPlayerController()
    if isValid(pc) then
        return pc
    end
    return nil
end

local function getHeroActor(world, pc)
    local npcLib = getCachedStatic("npcLib", "/Script/JH.Default__NPCFuncLib")
    if isValid(npcLib) and isValid(world) then
        local ok, hero = pcall(function()
            return npcLib:GetSceneHero(world)
        end)
        if ok and isValid(hero) then
            return hero
        end
    end
    if isValid(pc) then
        local ok, pawn = pcall(function()
            return pc:K2_GetPawn()
        end)
        if ok and isValid(pawn) then
            return pawn
        end
    end
    return nil
end

local function getActorLocationSafe(actor)
    if not isValid(actor) then
        return nil
    end
    local ok, loc = pcall(function()
        return actor:K2_GetActorLocation()
    end)
    if not ok or loc == nil then
        return nil
    end
    local okXYZ, x, y, z = pcall(function()
        return loc.X, loc.Y, loc.Z
    end)
    if not okXYZ or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil
    end
    return { X = x, Y = y, Z = z }
end

local function ensureStatisticalTableLoaded()
    if state.statisticalLoaded then
        return
    end
    local dt = StaticFindObject("/Game/JH/Tables/Gathers.Gathers")
    if not isValid(dt) then
        local okMgr, resMgr = pcall(function()
            local mgrLib = getCachedStatic("mgrLib", "/Script/JH.Default__ManagerFuncLib")
            if isValid(mgrLib) then
                return mgrLib:GetGatherResManager()
            end
            return nil
        end)
        if okMgr and isValid(resMgr) then
            local okDt, tbl = pcall(function()
                return resMgr.GatherDataTable
            end)
            if okDt and isValid(tbl) then
                dt = tbl
            end
        end
    end
    if not isValid(dt) then
        return
    end

    local okIter = pcall(function()
        dt:ForEachRow(function(rowName, rowData)
            local okStat, isStat = pcall(function()
                return rowData.bStatistical
            end)
            if okStat and isStat == true then
                local idNum = tonumber(tostring(rowName))
                if not idNum then
                    local okId, rowId = pcall(function()
                        return rowData.ID
                    end)
                    if okId and type(rowId) == "number" then
                        idNum = rowId
                    end
                end
                if idNum then
                    state.statisticalDefIds[idNum] = true
                end
            end
        end)
    end)
    if okIter then
        state.statisticalLoaded = true
    end
end

local function isChestCandidate(actor)
    if not isValid(actor) then
        return false, nil
    end

    local okFull, fullName = pcall(function()
        return actor:GetFullName()
    end)
    if not okFull or type(fullName) ~= "string" then
        return false, nil
    end
    if fullName:find("Default__", 1, true) then
        return false, nil
    end

    local okType, gatherType = pcall(function()
        return actor:GetGatherType()
    end)
    if not okType or type(gatherType) ~= "number" then
        gatherType = -1
    end

    -- Never include ordinary resource nodes (Mineral / Wood / Grass)
    if gatherType == GATHER_TYPE_MINERAL or gatherType == GATHER_TYPE_WOOD or gatherType == GATHER_TYPE_GRASS then
        return false, gatherType
    end

    -- Explicit treasure chest gather types
    if gatherType == GATHER_TYPE_DYNAMIC_CHEST or gatherType == GATHER_TYPE_CHEST then
        return true, gatherType
    end

    -- Match chest blueprints (BP_GatherStaticMesh_BaoXiang*, BaoXiang01..15, etc.)
    local lowerFull = fullName:lower()
    if lowerFull:find("baoxiang", 1, true) or lowerFull:find("chest", 1, true) then
        return true, gatherType
    end

    -- Check DataTable bStatistical flag (covers all 282 achievement-tracked treasure chests)
    local okDef, defId = pcall(function()
        return actor.DefId
    end)
    if okDef and type(defId) == "number" and state.statisticalDefIds[defId] then
        return true, gatherType
    end

    -- Optional expanded mode: include other static/dynamic one-time exploration points
    if config.filterMode == FILTER_CHEST_AND_EXPLORE then
        if gatherType == GATHER_TYPE_STATIC or gatherType == GATHER_TYPE_DYNAMIC then
            return true, gatherType
        end
    end

    return false, gatherType
end

local function isChestUnopened(actor, addr)
    if not isValid(actor) then
        return false, "invalid"
    end

    if addr and state.openedByAddr[addr] then
        return false, "opened_hook"
    end

    -- Exclude hidden or non-collidable actors (e.g., locked behind quests or not yet spawned).
    -- Note: AActor::IsHidden() is a C++ inline method (not a UFunction), so read the reflected
    -- UProperty `bHidden` directly.
    local okHidden, hidden = pcall(function()
        return actor.bHidden
    end)
    if okHidden and hidden == true then
        return false, "actor_hidden"
    end

    local okColl, collEnabled = pcall(function()
        return actor:GetActorEnableCollision()
    end)
    if okColl and collEnabled == false then
        return false, "actor_no_collision"
    end
    if not okColl then
        local okCollProp, collProp = pcall(function()
            return actor.bActorEnableCollision
        end)
        if okCollProp and collProp == false then
            return false, "actor_no_collision"
        end
    end

    -- Authoritative hook state when observed
    if addr and state.hookedVisibleByAddr[addr] ~= nil then
        if state.hookedVisibleByAddr[addr] == false then
            return false, "hook_invisible"
        end
    end

    -- Check StaticMesh component state (BP_GatherStaticMesh swaps to `采集后` / SM_Box*Open after opening)
    local confirmedClosedMesh = false
    local okSm, smComp = pcall(function()
        return actor.StaticMesh
    end)
    if okSm and isValid(smComp) then
        local okSmVis, smVis = pcall(function()
            return smComp:IsVisible()
        end)
        if okSmVis and smVis == false then
            return false, "sm_invisible"
        end

        local okSmHidden, smHidden = pcall(function()
            return smComp.bHiddenInGame
        end)
        if okSmHidden and smHidden == true then
            return false, "sm_hidden_in_game"
        end

        local okCurMesh, curMesh = pcall(function()
            return smComp.StaticMesh
        end)
        if okCurMesh and isValid(curMesh) then
            local okPost, postMesh = pcall(function()
                return actor["采集后"]
            end)
            local okPre, preMesh = pcall(function()
                return actor["采集前"]
            end)
            local curAddr = getObjAddr(curMesh)
            local postAddr = (okPost and isValid(postMesh)) and getObjAddr(postMesh) or nil
            local preAddr = (okPre and isValid(preMesh)) and getObjAddr(preMesh) or nil
            if curAddr and postAddr and curAddr == postAddr and postAddr ~= preAddr then
                return false, "mesh_is_post"
            end
            if curAddr and preAddr and curAddr == preAddr and preAddr ~= postAddr then
                confirmedClosedMesh = true
            end

            local okMeshName, meshName = pcall(function()
                return curMesh:GetFName():ToString()
            end)
            if okMeshName and type(meshName) == "string" then
                local low = meshName:lower()
                if low:find("open", 1, true) and low:find("box", 1, true) then
                    return false, "mesh_name_open"
                end
                if low:find("close", 1, true) and low:find("box", 1, true) then
                    confirmedClosedMesh = true
                end
            end
        end
    end

    -- BP_GatherBase toggles ParticleSystem visibility on HandleVisible(bVisible).
    -- Only use as fallback when StaticMesh did not already confirm the closed lid mesh.
    if not confirmedClosedMesh then
        local okPs, psComp = pcall(function()
            return actor.ParticleSystem
        end)
        if okPs and isValid(psComp) then
            local okPsVis, psVis = pcall(function()
                return psComp:IsVisible()
            end)
            if okPsVis and psVis == false then
                return false, "ps_invisible"
            end
        end
    end

    return true, "ok"
end

local function updateMenuStatusInfo(count)
    local text
    if not config.enabled then
        text = "已关闭"
    elseif count > 0 then
        text = string.format("未开宝箱: %d 个", count)
    else
        text = "当前场景无未开宝箱"
    end
    if text ~= state.lastStatusText then
        state.lastStatusText = text
        pcall(function()
            ModCore.Menu.SetInfo(MOD_ID, "status_info", text)
        end)
    end
end

local function collectBlockingVolumes(totalGatherCount)
    if state.blockingVolumes ~= nil and state.blockingVolumeGatherCount == totalGatherCount then
        return state.blockingVolumes
    end

    local volumes = {}
    local okAll, bvs = pcall(FindAllOf, "BlockingVolume")
    if okAll and bvs then
        for _, bv in ipairs(bvs) do
            if isValid(bv) then
                local okFull, fn = pcall(function()
                    return bv:GetFullName()
                end)
                if okFull and type(fn) == "string" and not fn:find("Default__", 1, true) then
                    local okDest, isDest = pcall(function()
                        return bv:IsActorBeingDestroyed()
                    end)
                    local okEn, collEnabled = pcall(function()
                        return bv:GetActorEnableCollision()
                    end)
                    if not (okDest and isDest == true) and not (okEn and collEnabled == false) then
                        local comp = nil
                        local okBc, bc = pcall(function()
                            return bv.BrushComponent
                        end)
                        if okBc and isValid(bc) then
                            comp = bc
                        else
                            local okRc, rc = pcall(function()
                                return bv.RootComponent
                            end)
                            if okRc and isValid(rc) then
                                comp = rc
                            end
                        end

                        if isValid(comp) then
                            local blocksPawn = true
                            local okCe, ce = pcall(function()
                                return comp:GetCollisionEnabled()
                            end)
                            if okCe and ce == 0 then
                                blocksPawn = false
                            end
                            if blocksPawn then
                                -- ECollisionChannel::ECC_Pawn = 2, ECollisionResponse::ECR_Block = 2
                                local okResp, resp = pcall(function()
                                    return comp:GetCollisionResponseToChannel(2)
                                end)
                                if okResp and type(resp) == "number" and resp ~= 2 then
                                    blocksPawn = false
                                end
                            end

                            if blocksPawn then
                                local origin = { X = 0.0, Y = 0.0, Z = 0.0 }
                                local extent = { X = 0.0, Y = 0.0, Z = 0.0 }
                                local okBounds = pcall(function()
                                    bv:GetActorBounds(true, origin, extent, false)
                                end)
                                local hasBounds = okBounds
                                    and type(origin.X) == "number" and type(extent.X) == "number"
                                    and (extent.X > 1.0 or extent.Y > 1.0 or extent.Z > 1.0)

                                local loc = getActorLocationSafe(bv)
                                local yaw, sx, sy, sz = 0.0, 1.0, 1.0, 1.0
                                local okRot, rot = pcall(function()
                                    return comp:K2_GetComponentRotation()
                                end)
                                if okRot and rot and type(rot.Yaw) == "number" then
                                    yaw = rot.Yaw
                                end
                                local okScl, scl = pcall(function()
                                    return comp:K2_GetComponentScale()
                                end)
                                if okScl and scl and type(scl.X) == "number" then
                                    sx, sy, sz = math.abs(scl.X), math.abs(scl.Y), math.abs(scl.Z)
                                end

                                volumes[#volumes + 1] = {
                                    bv = bv,
                                    comp = comp,
                                    hasBounds = hasBounds,
                                    ox = hasBounds and origin.X or (loc and loc.X or 0.0),
                                    oy = hasBounds and origin.Y or (loc and loc.Y or 0.0),
                                    oz = hasBounds and origin.Z or (loc and loc.Z or 0.0),
                                    ex = hasBounds and extent.X or 0.0,
                                    ey = hasBounds and extent.Y or 0.0,
                                    ez = hasBounds and extent.Z or 0.0,
                                    lx = loc and loc.X or 0.0,
                                    ly = loc and loc.Y or 0.0,
                                    lz = loc and loc.Z or 0.0,
                                    yawRad = math.rad(-yaw),
                                    hx = sx * 100.0,
                                    hy = sy * 100.0,
                                    hz = sz * 100.0,
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    state.blockingVolumes = volumes
    state.blockingVolumeGatherCount = totalGatherCount
    return volumes
end

local function isPointInsideAnyBlockingVolume(volumes, x, y, z)
    if not volumes or #volumes == 0 then
        return false
    end

    local pt = { X = x, Y = y, Z = z }
    local outPt = { X = 0.0, Y = 0.0, Z = 0.0 }
    local noneName = FName("None")

    for _, v in ipairs(volumes) do
        local mayHit = true
        if v.hasBounds then
            if math.abs(x - v.ox) > (v.ex + 2.0)
                or math.abs(y - v.oy) > (v.ey + 2.0)
                or math.abs(z - v.oz) > (v.ez + 2.0)
            then
                mayHit = false
            end
        end

        if mayHit and isValid(v.bv) and isValid(v.comp) then
            local okEn, collEn = pcall(function()
                return v.bv:GetActorEnableCollision()
            end)
            if not (okEn and collEn == false) then
                local okDist, dist = pcall(function()
                    return v.comp:GetClosestPointOnCollision(pt, outPt, noneName)
                end)
                if okDist and type(dist) == "number" and dist >= 0.0 then
                    if dist <= 0.5 then
                        return true
                    end
                else
                    -- Fallback OBB check (standard UE4 200x200x200 cube brush) if PhysX query is unavailable
                    local dx = x - v.lx
                    local dy = y - v.ly
                    local dz = z - v.lz
                    local c = math.cos(v.yawRad)
                    local s = math.sin(v.yawRad)
                    local rx = dx * c - dy * s
                    local ry = dx * s + dy * c
                    if math.abs(rx) < v.hx and math.abs(ry) < v.hy and math.abs(dz) < v.hz then
                        return true
                    end
                end
            end
        end
    end

    return false
end

local function isChestBuriedInBlockingVolume(volumes, loc)
    if not volumes or #volumes == 0 or not loc then
        return false
    end

    local pz = loc.Z + WALL_PROBE_Z_OFFSET
    -- Fast path: normal chests outside any BlockingVolume exit on the first check
    if not isPointInsideAnyBlockingVolume(volumes, loc.X, loc.Y, pz) then
        return false
    end

    -- Only filter when ALL horizontal probes around the interaction capsule are also blocked,
    -- so a normal chest merely grazing a wall remains visible while wall-stashed chests are excluded.
    for _, off in ipairs(WALL_PROBE_OFFSETS) do
        if not isPointInsideAnyBlockingVolume(volumes, loc.X + off[1], loc.Y + off[2], pz) then
            return false
        end
    end

    return true
end

local function rescanChests()
    state.needsRescan = false
    ensureStatisticalTableLoaded()

    local found = {}
    local aliveAddrs = {}
    local totalActors = 0
    local candidateCount = 0
    local skippedDestroyed = 0
    local skippedBlocked = 0
    local firstSkipReason = nil
    local blockingVolumes = nil

    local okAll, actors = pcall(FindAllOf, "JHGatherBase")
    if okAll and actors then
        totalActors = #actors
        for _, actor in ipairs(actors) do
            if isValid(actor) then
                -- Chests live inside *_S streaming sublevels whose outer UWorld differs
                -- from the persistent *_P UWorld, so filter by destruction state rather than GetWorld().
                local destroyed = false
                local okDest, isDest = pcall(function()
                    return actor:IsActorBeingDestroyed()
                end)
                if okDest and isDest == true then
                    destroyed = true
                    skippedDestroyed = skippedDestroyed + 1
                end

                if not destroyed then
                    local isCandidate, gatherType = isChestCandidate(actor)
                    if isCandidate then
                        candidateCount = candidateCount + 1
                        local addr = getObjAddr(actor)
                        local unopened, reason = isChestUnopened(actor, addr)
                        if unopened then
                            local loc = getActorLocationSafe(actor)
                            if loc and (math.abs(loc.X) > 1.0 or math.abs(loc.Y) > 1.0 or math.abs(loc.Z) > 1.0) then
                                if blockingVolumes == nil then
                                    blockingVolumes = collectBlockingVolumes(totalActors)
                                end
                                if isChestBuriedInBlockingVolume(blockingVolumes, loc) then
                                    skippedBlocked = skippedBlocked + 1
                                    if not firstSkipReason then
                                        firstSkipReason = "in_blocking_volume"
                                    end
                                else
                                    found[#found + 1] = {
                                        actor = actor,
                                        addr = addr,
                                        loc = loc,
                                        gatherType = gatherType,
                                    }
                                    if addr then
                                        aliveAddrs[addr] = true
                                    end
                                end
                            elseif not firstSkipReason then
                                firstSkipReason = "zero_loc"
                            end
                        elseif not firstSkipReason then
                            firstSkipReason = reason
                        end
                    end
                end
            end
        end
    end

    -- Prune stale smoothing entries for opened/removed chests
    for addr in pairs(state.smoothByAddr) do
        if not aliveAddrs[addr] then
            state.smoothByAddr[addr] = nil
        end
    end

    local curMap = ModCore.Game.GetCurrentMap()
    local scanKey = string.format("%s:%d:%d:%d:%d:%d:%s", curMap, totalActors, candidateCount, #found, skippedDestroyed, skippedBlocked, tostring(firstSkipReason or ""))
    if scanKey ~= state.lastScanLogKey then
        state.lastScanLogKey = scanKey
        log(string.format(
            "scan map=%s total=%d candidates=%d unopened=%d skippedDestroyed=%d skippedBlocked=%d firstSkip=%s",
            curMap, totalActors, candidateCount, #found, skippedDestroyed, skippedBlocked, tostring(firstSkipReason or "none")
        ))
    end

    state.chests = found
    updateMenuStatusInfo(#found)
    return #found
end

local function importTexture(kismet, ctx, path)
    if not path then
        return nil
    end
    local ok, tex = pcall(function()
        return kismet:ImportFileAsTexture2D(ctx, path)
    end)
    if ok and isValid(tex) then
        return tex
    end
    return nil
end

local function ensureTextures(worldContext)
    if isValid(state.texChest) and isValid(state.texNearest) and isValid(state.texArrow) and isValid(state.texArrowNearest) then
        return true
    end

    local kismet = getCachedStatic("kismetLib", "/Script/Engine.Default__KismetRenderingLibrary")
    if not isValid(kismet) then
        return false
    end

    local ctx = isValid(worldContext) and worldContext or getCurrentWorld()
    if not isValid(ctx) then
        return false
    end

    if not isValid(state.texChest) then
        state.texChest = importTexture(kismet, ctx, state.chestIconPath)
    end
    if not isValid(state.texNearest) then
        state.texNearest = importTexture(kismet, ctx, state.nearestIconPath)
    end
    if not isValid(state.texArrow) then
        state.texArrow = importTexture(kismet, ctx, state.arrowIconPath)
    end
    if not isValid(state.texArrowNearest) then
        state.texArrowNearest = importTexture(kismet, ctx, state.arrowNearestIconPath) or state.texArrow
    end

    return isValid(state.texChest) and isValid(state.texArrow)
end

local function findHUDLowView()
    -- NeoUI module views are children of NeoUI layer panels (not directly added via AddToViewport),
    -- so UUserWidget:IsInViewport() returns false for them. Pick by valid children & parent/visibility.
    local bestView = nil
    local bestScore = -1

    for _, clsName in ipairs({ "BPMV_HUDLow_C", "JHNeoUIHUDLowView", "BPMV_JHUIHUD_C", "JHNeoUIHUDView" }) do
        local ok, views = pcall(FindAllOf, clsName)
        if ok and views then
            for i = #views, 1, -1 do
                local v = views[i]
                if isValid(v) then
                    local okFull, fn = pcall(function()
                        return v:GetFullName()
                    end)
                    if okFull and type(fn) == "string" and not fn:find("Default__", 1, true) then
                        local score = 0
                        if clsName == "BPMV_HUDLow_C" or clsName == "JHNeoUIHUDLowView" then
                            score = score + 10
                        end
                        local okPar, parent = pcall(function()
                            return v:GetParent()
                        end)
                        if okPar and isValid(parent) then
                            score = score + 5
                        end
                        local okVis, vis = pcall(function()
                            return v:IsVisible()
                        end)
                        if okVis and vis == true then
                            score = score + 4
                        end
                        local okPort, port = pcall(function()
                            return v.VE_Portrait
                        end)
                        local okMap, mapVE = pcall(function()
                            return v.VE_MapName
                        end)
                        local okNav, navBar = pcall(function()
                            return v.GlobalNaviBar
                        end)
                        if (okPort and isValid(port)) or (okMap and isValid(mapVE)) or (okNav and isValid(navBar)) then
                            score = score + 3
                            if score > bestScore then
                                bestScore = score
                                bestView = v
                            end
                        end
                    end
                end
            end
        end
    end
    return bestView
end

local function supportsAddChildToCanvas(widget)
    if not isValid(widget) then
        return false
    end
    local ok, hasFn = pcall(function()
        return widget.AddChildToCanvas ~= nil
    end)
    return ok and hasFn == true
end

local function findRootCanvasOfHUD(hudView)
    if not isValid(hudView) then
        return nil
    end

    local okRoot, rootWidget = pcall(function()
        return hudView.WidgetTree.RootWidget
    end)
    if okRoot and supportsAddChildToCanvas(rootWidget) then
        return rootWidget
    end

    for _, propName in ipairs({ "VE_Portrait", "VE_MapName", "VE_RoomName", "GlobalNaviBar" }) do
        local okChild, cur = pcall(function()
            return hudView[propName]
        end)
        local bestCanvas = nil
        if okChild and isValid(cur) then
            for _ = 1, 10 do
                local okP, parent = pcall(function()
                    return cur:GetParent()
                end)
                if not okP or not isValid(parent) then
                    break
                end
                if supportsAddChildToCanvas(parent) then
                    bestCanvas = parent
                end
                cur = parent
            end
        end
        if isValid(bestCanvas) then
            return bestCanvas
        end
    end

    return nil
end

local function findTemplateTextBlock()
    local ok, list = pcall(FindAllOf, "TextBlock")
    if not ok or not list then
        return nil
    end
    for i = #list, 1, -1 do
        local tb = list[i]
        if isValid(tb) then
            local okFull, fn = pcall(function()
                return tb:GetFullName()
            end)
            if okFull and type(fn) == "string" and not fn:find("Default__", 1, true) then
                local okFont, fontObj = pcall(function()
                    return tb.Font.FontObject
                end)
                if okFont and isValid(fontObj) then
                    return tb
                end
            end
        end
    end
    return nil
end

local function styleDistanceTextBlock(tb, templateTb)
    if not isValid(tb) then
        return
    end
    local styledFont = false
    if isValid(templateTb) then
        local okCopy = pcall(function()
            tb:SetFont(templateTb.Font)
            local f = tb.Font
            f.Size = 13
            tb:SetFont(f)
        end)
        if okCopy then
            styledFont = true
        else
            local okFallback = pcall(function()
                tb:SetFont(templateTb.Font)
                tb:SetRenderScale({ X = 0.68, Y = 0.68 })
            end)
            styledFont = okFallback
        end
    end
    if not styledFont then
        pcall(function()
            tb:SetRenderScale({ X = 0.75, Y = 0.75 })
        end)
    end

    pcall(function()
        tb:SetShadowOffset({ X = 1.0, Y = 1.0 })
        tb:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.90 })
    end)
    pcall(function()
        tb:SetJustification(1) -- Center
    end)
    pcall(function()
        tb:SetVisibility(VIS_COLLAPSED)
    end)
end

local function setTextBlockColor(tb, r, g, b, a)
    if not isValid(tb) then
        return
    end
    pcall(function()
        tb:SetColorAndOpacity({
            SpecifiedColor = { R = r, G = g, B = b, A = a or 1.0 },
            ColorUseRule = 0,
        })
    end)
end

local function destroyOverlay()
    if isValid(state.overlayCanvas) then
        pcall(function()
            state.overlayCanvas:RemoveFromParent()
        end)
    end
    state.hudView = nil
    state.hudViewAddr = nil
    state.overlayCanvas = nil
    state.markers = {}
    state.overlayVisible = false
end

local function hideAllMarkers()
    if isValid(state.overlayCanvas) and state.overlayVisible then
        pcall(function()
            state.overlayCanvas:SetVisibility(VIS_COLLAPSED)
        end)
        state.overlayVisible = false
    end
    for _, m in ipairs(state.markers) do
        if m.visible then
            if isValid(m.iconImg) then
                pcall(function()
                    m.iconImg:SetVisibility(VIS_COLLAPSED)
                end)
            end
            if isValid(m.arrowImg) then
                pcall(function()
                    m.arrowImg:SetVisibility(VIS_COLLAPSED)
                end)
            end
            if isValid(m.distText) then
                pcall(function()
                    m.distText:SetVisibility(VIS_COLLAPSED)
                end)
            end
            m.visible = false
            m.arrowVisible = false
            m.textVisible = false
        end
    end
end

local function logOverlayFailOnce(reason)
    if state.lastOverlayFailReason ~= reason then
        state.lastOverlayFailReason = reason
        log("ensureOverlay failed: " .. tostring(reason))
    end
end

local function ensureOverlay(world)
    local hudView = findHUDLowView()
    if not isValid(hudView) then
        logOverlayFailOnce("no_hud_view")
        return false
    end

    local hudAddr = getObjAddr(hudView)
    if state.hudViewAddr == hudAddr and isValid(state.overlayCanvas) and #state.markers == MAX_POOL_SIZE then
        local okPar, parent = pcall(function()
            return state.overlayCanvas:GetParent()
        end)
        local first = state.markers[1]
        if okPar and isValid(parent) and first and isValid(first.iconImg) then
            return true
        end
    end

    destroyOverlay()

    if not ensureTextures(world) then
        logOverlayFailOnce("textures_failed")
        return false
    end

    local rootCanvas = findRootCanvasOfHUD(hudView)
    if not isValid(rootCanvas) then
        logOverlayFailOnce("no_root_canvas")
        return false
    end

    local canvasClass = StaticFindObject("/Script/UMG.CanvasPanel")
    local imgClass = StaticFindObject("/Script/UMG.Image")
    local textClass = StaticFindObject("/Script/UMG.TextBlock")
    if not isValid(canvasClass) or not isValid(imgClass) or not isValid(textClass) then
        logOverlayFailOnce("umg_classes_missing")
        return false
    end

    local okCanvas, overlay = pcall(StaticConstructObject, canvasClass, hudView)
    if not okCanvas or not isValid(overlay) then
        logOverlayFailOnce("construct_canvas_failed")
        return false
    end

    local okRootSlot, rootSlot = pcall(function()
        return rootCanvas:AddChildToCanvas(overlay)
    end)
    if not okRootSlot or not isValid(rootSlot) then
        logOverlayFailOnce("add_overlay_failed")
        return false
    end

    pcall(function()
        rootSlot:SetAnchors({
            Minimum = { X = 0.0, Y = 0.0 },
            Maximum = { X = 1.0, Y = 1.0 },
        })
        rootSlot:SetOffsets({ Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
        rootSlot:SetZOrder(25)
    end)
    pcall(function()
        overlay:SetVisibility(VIS_COLLAPSED)
    end)

    local templateTb = findTemplateTextBlock()
    local markers = {}

    for i = 1, MAX_POOL_SIZE do
        local okI, iconImg = pcall(StaticConstructObject, imgClass, hudView)
        local okA, arrowImg = pcall(StaticConstructObject, imgClass, hudView)
        local okT, distText = pcall(StaticConstructObject, textClass, hudView)
        if okI and isValid(iconImg) and okA and isValid(arrowImg) and okT and isValid(distText) then
            local okAS, arrowSlot = pcall(function()
                return overlay:AddChildToCanvas(arrowImg)
            end)
            local okIS, iconSlot = pcall(function()
                return overlay:AddChildToCanvas(iconImg)
            end)
            local okTS, distSlot = pcall(function()
                return overlay:AddChildToCanvas(distText)
            end)

            if okIS and isValid(iconSlot) and okAS and isValid(arrowSlot) and okTS and isValid(distSlot) then
                -- Concentric compass pointer ring behind/around the diamond badge (exact same center)
                pcall(function()
                    arrowSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
                    arrowSlot:SetAlignment({ X = 0.5, Y = 0.5 })
                    arrowSlot:SetAutoSize(false)
                    arrowSlot:SetSize({ X = 60.0, Y = 60.0 })
                    arrowSlot:SetZOrder(2)
                    arrowImg:SetBrushFromTexture(state.texArrow, false)
                    arrowImg:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
                    arrowImg:SetVisibility(VIS_COLLAPSED)
                end)
                pcall(function()
                    iconSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
                    iconSlot:SetAlignment({ X = 0.5, Y = 0.5 })
                    iconSlot:SetAutoSize(false)
                    iconSlot:SetSize({ X = 36.0, Y = 36.0 })
                    iconSlot:SetZOrder(3)
                    iconImg:SetBrushFromTexture(state.texChest, false)
                    iconImg:SetVisibility(VIS_COLLAPSED)
                end)
                pcall(function()
                    distSlot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.0, Y = 0.0 } })
                    distSlot:SetAlignment({ X = 0.5, Y = 0.0 })
                    distSlot:SetAutoSize(true)
                    distSlot:SetZOrder(4)
                end)
                styleDistanceTextBlock(distText, templateTb)
                setTextBlockColor(distText, 0.94, 0.92, 0.86, 0.95)

                markers[i] = {
                    iconImg = iconImg,
                    iconSlot = iconSlot,
                    arrowImg = arrowImg,
                    arrowSlot = arrowSlot,
                    distText = distText,
                    distSlot = distSlot,
                    visible = false,
                    arrowVisible = false,
                    textVisible = false,
                    isNearestStyle = false,
                    lastText = "",
                    lastSize = 36.0,
                    lastRingSize = 60.0,
                    lastX = -9999.0,
                    lastY = -9999.0,
                    lastAngle = -9999.0,
                    lastTextY = -9999.0,
                    lastOpacity = -1.0,
                }
            end
        end
    end

    if #markers == 0 then
        destroyOverlay()
        logOverlayFailOnce("no_markers_created")
        return false
    end

    state.hudView = hudView
    state.hudViewAddr = hudAddr
    state.overlayCanvas = overlay
    state.markers = markers
    state.overlayVisible = false
    state.lastOverlayFailReason = nil
    state.loggedFirstProjection = false
    local okVn, vName = pcall(function() return hudView:GetFName():ToString() end)
    local okCn, cName = pcall(function() return rootCanvas:GetFName():ToString() end)
    log(string.format("created HUD overlay on %s -> %s (%d slots)", tostring(okVn and vName or "?"), tostring(okCn and cName or "?"), #markers))
    return true
end

local function getViewportLogicalSize(world, pc)
    local layoutLib = getCachedStatic("layoutLib", "/Script/UMG.Default__WidgetLayoutLibrary")
    local scale = 1.0
    local rawW, rawH = 0.0, 0.0

    if isValid(layoutLib) and isValid(world) then
        local okScale, s = pcall(function()
            return layoutLib:GetViewportScale(world)
        end)
        if okScale and type(s) == "number" and s > 0.05 then
            scale = s
        end

        local okSize, sz = pcall(function()
            return layoutLib:GetViewportSize(world)
        end)
        if okSize and sz ~= nil then
            local okXY, x, y = pcall(function()
                return sz.X, sz.Y
            end)
            if okXY and type(x) == "number" and type(y) == "number" and x > 10 and y > 10 then
                rawW, rawH = x, y
            end
        end
    end

    if (rawW <= 10 or rawH <= 10) and isValid(pc) then
        local outX, outY = {}, {}
        local okVp = pcall(function()
            pc:GetViewportSize(outX, outY)
        end)
        if okVp then
            local vx = outX.SizeX or outX[1]
            local vy = outY.SizeY or outY[1]
            if type(vx) == "number" and type(vy) == "number" and vx > 10 and vy > 10 then
                rawW, rawH = vx, vy
            end
        end
    end

    if rawW <= 10 or rawH <= 10 then
        return 1920.0, 1080.0, scale
    end
    return rawW / scale, rawH / scale, scale
end

local function projectWorldToWidget(pc, worldLoc, scale)
    local layoutLib = getCachedStatic("layoutLib", "/Script/UMG.Default__WidgetLayoutLibrary")
    if isValid(layoutLib) and isValid(pc) then
        local outPos = { X = 0.0, Y = 0.0 }
        local okCall, projected = pcall(function()
            return layoutLib:ProjectWorldLocationToWidgetPosition(pc, worldLoc, outPos, false)
        end)
        if okCall and projected == true and type(outPos.X) == "number" and type(outPos.Y) == "number" then
            return true, outPos.X, outPos.Y
        end
    end

    local gs = UEHelpers.GetGameplayStatics()
    if isValid(gs) and isValid(pc) then
        local outPos = { X = 0.0, Y = 0.0 }
        local okCall, projected = pcall(function()
            return gs:ProjectWorldToScreen(pc, worldLoc, outPos, false)
        end)
        if okCall and projected == true and type(outPos.X) == "number" and type(outPos.Y) == "number" then
            local inv = (scale and scale > 0.05) and (1.0 / scale) or 1.0
            return true, outPos.X * inv, outPos.Y * inv
        end
    end

    return false, 0.0, 0.0
end

local function computeFallbackScreenDirection(pc, heroLoc, targetLoc)
    if isValid(pc) then
        local okCam, camMgr = pcall(function()
            return pc.PlayerCameraManager
        end)
        if okCam and isValid(camMgr) then
            local okLoc, camLoc = pcall(function()
                return camMgr:GetCameraLocation()
            end)
            local okRot, camRot = pcall(function()
                return camMgr:GetCameraRotation()
            end)
            if okLoc and camLoc and okRot and camRot then
                local okVals, cx, cy, cz, pitch, yaw, roll = pcall(function()
                    return camLoc.X, camLoc.Y, camLoc.Z, camRot.Pitch, camRot.Yaw, camRot.Roll
                end)
                if okVals and type(yaw) == "number" then
                    local radP = math.rad(pitch or 0.0)
                    local radY = math.rad(yaw or 0.0)
                    local radR = math.rad(roll or 0.0)
                    local cp, sp = math.cos(radP), math.sin(radP)
                    local cyaw, syaw = math.cos(radY), math.sin(radY)
                    local cr, sr = math.cos(radR), math.sin(radR)

                    local rx = sr * sp * cyaw - cr * syaw
                    local ry = sr * sp * syaw + cr * cyaw
                    local rz = -sr * cp

                    local ux = -(cr * sp * cyaw + sr * syaw)
                    local uy = cyaw * sr - cr * sp * syaw
                    local uz = cr * cp

                    local vx = targetLoc.X - cx
                    local vy = targetLoc.Y - cy
                    local vz = targetLoc.Z - cz

                    local dx = vx * rx + vy * ry + vz * rz
                    local dy = -(vx * ux + vy * uy + vz * uz)
                    if math.abs(dx) > 1e-3 or math.abs(dy) > 1e-3 then
                        return dx, dy
                    end
                end
            end
        end
    end

    if heroLoc then
        return targetLoc.Y - heroLoc.Y, -(targetLoc.X - heroLoc.X)
    end
    return 0.0, -1.0
end

-- Clamp ray from (boxCx, boxCy) along unit vector (ux, uy) onto a smooth rounded rectangle
-- so edge markers glide cleanly around corners instead of jerking at 90-degree vertices.
local function intersectRoundedRectEdge(boxCx, boxCy, halfW, halfH, cornerR, ux, uy)
    local r = math.min(cornerR, halfW * 0.45, halfH * 0.45)
    local scaleX = (math.abs(ux) > 1e-4) and (halfW / math.abs(ux)) or 1e9
    local scaleY = (math.abs(uy) > 1e-4) and (halfH / math.abs(uy)) or 1e9
    local t = math.min(scaleX, scaleY)
    local lx = ux * t
    local ly = uy * t

    local innerW = halfW - r
    local innerH = halfH - r
    if math.abs(lx) > innerW and math.abs(ly) > innerH and r > 1.0 then
        local ccx = (lx > 0) and innerW or -innerW
        local ccy = (ly > 0) and innerH or -innerH
        -- Solve |(ux*s - ccx, uy*s - ccy)|^2 = r^2 for positive s
        local b = -(ux * ccx + uy * ccy)
        local c = (ccx * ccx + ccy * ccy) - r * r
        local disc = b * b - c
        if disc >= 0.0 then
            local s = -b + math.sqrt(disc)
            if s > 0.0 then
                lx = ux * s
                ly = uy * s
            end
        end
    end

    return boxCx + lx, boxCy + ly
end

local function normalizeAngleDelta(deg)
    local d = (deg + 180.0) % 360.0 - 180.0
    return d
end

local function dampValue(cur, target, speed, dt)
    local alpha = 1.0 - math.exp(-speed * dt)
    return cur + (target - cur) * alpha
end

local function updateMarkerSlot(slot, x, y, offscreen, angleDeg, distM, isNearest)
    local desiredSize = offscreen and (isNearest and 40.0 or 34.0) or (isNearest and 36.0 or 30.0)
    local desiredRingSize = desiredSize * POINTER_RING_RATIO
    local opacity = isNearest and 0.96 or math.max(0.56, 0.88 - math.min(distM, 120.0) * 0.0024)

    if slot.isNearestStyle ~= isNearest then
        slot.isNearestStyle = isNearest
        local chestTex = (isNearest and isValid(state.texNearest)) and state.texNearest or state.texChest
        local arrowTex = (isNearest and isValid(state.texArrowNearest)) and state.texArrowNearest or state.texArrow
        if isValid(chestTex) then
            pcall(function()
                slot.iconImg:SetBrushFromTexture(chestTex, false)
            end)
        end
        if isValid(arrowTex) then
            pcall(function()
                slot.arrowImg:SetBrushFromTexture(arrowTex, false)
            end)
        end
        if isNearest then
            setTextBlockColor(slot.distText, 0.95, 0.84, 0.52, 0.98)
        else
            setTextBlockColor(slot.distText, 0.94, 0.92, 0.86, 0.94)
        end
    end

    if math.abs(slot.lastSize - desiredSize) > 0.5 then
        slot.lastSize = desiredSize
        pcall(function()
            slot.iconSlot:SetSize({ X = desiredSize, Y = desiredSize })
        end)
    end

    local posChanged = (math.abs(slot.lastX - x) > 0.15) or (math.abs(slot.lastY - y) > 0.15)
    local opacityChanged = math.abs(slot.lastOpacity - opacity) > 0.015

    if posChanged then
        slot.lastX = x
        slot.lastY = y
        pcall(function()
            slot.iconSlot:SetPosition({ X = x, Y = y })
        end)
    end
    if opacityChanged then
        slot.lastOpacity = opacity
        pcall(function()
            slot.iconImg:SetRenderOpacity(opacity)
        end)
    end
    if not slot.visible then
        pcall(function()
            slot.iconImg:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        end)
        slot.visible = true
    end

    if offscreen then
        if math.abs(slot.lastRingSize - desiredRingSize) > 0.5 then
            slot.lastRingSize = desiredRingSize
            pcall(function()
                slot.arrowSlot:SetSize({ X = desiredRingSize, Y = desiredRingSize })
            end)
        end
        if posChanged or not slot.arrowVisible then
            pcall(function()
                -- Strictly concentric with the chest badge: zero relative jitter!
                slot.arrowSlot:SetPosition({ X = x, Y = y })
            end)
        end
        if math.abs(normalizeAngleDelta(angleDeg - slot.lastAngle)) > 0.18 or not slot.arrowVisible then
            slot.lastAngle = angleDeg
            pcall(function()
                slot.arrowImg:SetRenderTransformAngle(angleDeg)
            end)
        end
        if opacityChanged or not slot.arrowVisible then
            pcall(function()
                slot.arrowImg:SetRenderOpacity(opacity)
            end)
        end
        if not slot.arrowVisible then
            pcall(function()
                slot.arrowImg:SetVisibility(VIS_HIT_TEST_INVISIBLE)
            end)
            slot.arrowVisible = true
        end
    elseif slot.arrowVisible then
        pcall(function()
            slot.arrowImg:SetVisibility(VIS_COLLAPSED)
        end)
        slot.arrowVisible = false
    end

    if config.showDistance then
        local label = string.format("%dm", math.max(0, math.floor(distM + 0.5)))
        if label ~= slot.lastText then
            slot.lastText = label
            pcall(function()
                slot.distText:SetText(FText(label))
            end)
        end

        -- Avoid overlap with the bottom-pointing compass tip when clamped to the bottom edge
        local sinA = math.sin(math.rad(angleDeg))
        local textY
        if offscreen and sinA > 0.52 then
            textY = y - desiredRingSize * 0.5 - 16.0
        elseif offscreen then
            textY = y + desiredSize * 0.5 + 8.0
        else
            textY = y + desiredSize * 0.5 + 3.0
        end

        if posChanged or math.abs(slot.lastTextY - textY) > 0.25 or not slot.textVisible then
            slot.lastTextY = textY
            pcall(function()
                slot.distSlot:SetPosition({ X = x, Y = textY })
            end)
        end
        if opacityChanged or not slot.textVisible then
            pcall(function()
                slot.distText:SetRenderOpacity(opacity)
            end)
        end
        if not slot.textVisible then
            pcall(function()
                slot.distText:SetVisibility(VIS_HIT_TEST_INVISIBLE)
            end)
            slot.textVisible = true
        end
    elseif slot.textVisible then
        pcall(function()
            slot.distText:SetVisibility(VIS_COLLAPSED)
        end)
        slot.textVisible = false
    end
end

local function hideMarkerSlot(slot)
    if slot.visible then
        pcall(function()
            slot.iconImg:SetVisibility(VIS_COLLAPSED)
        end)
        slot.visible = false
    end
    if slot.arrowVisible then
        pcall(function()
            slot.arrowImg:SetVisibility(VIS_COLLAPSED)
        end)
        slot.arrowVisible = false
    end
    if slot.textVisible then
        pcall(function()
            slot.distText:SetVisibility(VIS_COLLAPSED)
        end)
        slot.textVisible = false
    end
end

local function computeFrameDelta(world)
    local now = os.clock()
    local dt = 0.0167
    if state.lastClock then
        local elapsed = now - state.lastClock
        if elapsed > 0.0005 and elapsed < 0.25 then
            dt = elapsed
        end
    end
    state.lastClock = now

    -- Prefer engine delta seconds when available and sensible
    if isValid(world) then
        local gs = UEHelpers.GetGameplayStatics()
        if isValid(gs) then
            local okDt, wdt = pcall(function()
                return gs:GetWorldDeltaSeconds(world)
            end)
            if okDt and type(wdt) == "number" and wdt > 0.001 and wdt < 0.1 then
                dt = wdt
            end
        end
    end
    return math.max(0.002, math.min(0.08, dt))
end

local function updateOverlayFrame()
    state.frameHeartbeat = state.frameHeartbeat + 1

    if not config.enabled then
        hideAllMarkers()
        updateMenuStatusInfo(0)
        return
    end

    -- Avoid CanSafelyInteract() here: legacy JHGameInstance flags (bDisableInputMove /
    -- bWorldMapOpening) can remain stuck true after certain transitions/cutscenes even while
    -- the player is freely exploring. IsInScene() (WorldStateType == 1) + not IsFighting()
    -- already excludes battles, cutscenes (CG), map transitions, and blocking game systems,
    -- and the overlay lives inside BPMV_HUDLow_C so NeoUI automatically hides it under menus.
    if not ModCore.Game.IsReady() or not ModCore.Game.IsInScene() or ModCore.Game.IsFighting() then
        hideAllMarkers()
        return
    end

    local curMap = ModCore.Game.GetCurrentMap()
    if NON_GAMEPLAY_LEVELS[curMap] then
        hideAllMarkers()
        return
    end

    local world = getCurrentWorld()
    local pc = getPlayerController()
    if not isValid(world) or not isValid(pc) then
        local reason = string.format("world=%s pc=%s", tostring(isValid(world)), tostring(isValid(pc)))
        if state.loggedBlockReason ~= reason then
            state.loggedBlockReason = reason
            log("updateOverlayFrame blocked: " .. reason)
        end
        hideAllMarkers()
        return
    end
    state.loggedBlockReason = nil

    if not ModCore.Game.CanSafelyInteract() then
        local okGi, gi = pcall(function()
            return world.OwningGameInstance
        end)
        local dm, wm = "?", "?"
        if okGi and isValid(gi) then
            local okDm, vDm = pcall(function()
                return gi.bDisableInputMove
            end)
            local okWm, vWm = pcall(function()
                return gi.bWorldMapOpening
            end)
            if okDm then
                dm = tostring(vDm)
            end
            if okWm then
                wm = tostring(vWm)
            end
        end
        local key = string.format("%s:%s:%s", tostring(curMap), dm, wm)
        if state.loggedUnsafeInteractKey ~= key then
            state.loggedUnsafeInteractKey = key
            log(string.format(
                "bypassing stuck CanSafelyInteract=false on %s (worldState=%d fighting=%s disableMove=%s worldMapOpening=%s)",
                tostring(curMap),
                tonumber(ModCore.Game.GetWorldState()) or -1,
                tostring(ModCore.Game.IsFighting()),
                dm,
                wm
            ))
        end
    end

    local dt = computeFrameDelta(world)

    state.rescanAccum = state.rescanAccum + dt
    if state.needsRescan or state.rescanAccum >= RESCAN_INTERVAL_SEC then
        state.rescanAccum = 0.0
        rescanChests()
    end

    if state.pendingEnterNotify then
        state.pendingEnterNotifyTimer = state.pendingEnterNotifyTimer - dt
        if state.pendingEnterNotifyTimer <= 0.0 then
            state.pendingEnterNotify = false
            local count = rescanChests()
            local curMap = ModCore.Game.GetCurrentMap()
            if config.notifyOnEnter and count > 0 and curMap ~= "" and curMap ~= state.lastNotifiedMap then
                state.lastNotifiedMap = curMap
                ModCore.UI.Notify(string.format("本场景发现 <color=gold>%d</color> 个未开启宝箱", count))
            end
        end
    end

    if #state.chests == 0 then
        hideAllMarkers()
        return
    end

    if not ensureOverlay(world) then
        return
    end

    local hero = getHeroActor(world, pc)
    local heroLoc = getActorLocationSafe(hero)
    local vpW, vpH, vpScale = getViewportLogicalSize(world, pc)

    local padL = PAD_LEFT
    local padR = PAD_RIGHT
    local padT = PAD_TOP
    local padB = PAD_BOTTOM
    local boxCx = (padL + (vpW - padR)) * 0.5
    local boxCy = (padT + (vpH - padB)) * 0.5
    local halfW = math.max(40.0, (vpW - padL - padR) * 0.5)
    local halfH = math.max(40.0, (vpH - padT - padB) * 0.5)
    local screenCx = vpW * 0.5
    local screenCy = vpH * 0.5

    local active = {}
    local anyRemoved = false
    for _, entry in ipairs(state.chests) do
        if isChestUnopened(entry.actor, entry.addr) then
            local loc = entry.loc
            local distM = 0.0
            if heroLoc then
                local dx = loc.X - heroLoc.X
                local dy = loc.Y - heroLoc.Y
                local dz = loc.Z - heroLoc.Z
                distM = math.sqrt(dx * dx + dy * dy + dz * dz) / UNITS_PER_METER
            end
            if config.maxDistanceM <= 0 or distM <= config.maxDistanceM then
                active[#active + 1] = {
                    entry = entry,
                    distM = distM,
                }
            end
        else
            anyRemoved = true
        end
    end

    if anyRemoved then
        state.needsRescan = true
    end

    if #active == 0 then
        hideAllMarkers()
        return
    end

    table.sort(active, function(a, b)
        return a.distM < b.distM
    end)

    local maxToShow = math.min(#state.markers, math.max(1, config.maxMarkers))
    if config.displayMode == DISPLAY_NEAREST then
        maxToShow = 1
    end

    local usedSlots = 0
    for idx, item in ipairs(active) do
        if usedSlots >= maxToShow then
            break
        end

        local entry = item.entry
        local loc = entry.loc
        local targetLoc = { X = loc.X, Y = loc.Y, Z = loc.Z + CHEST_Z_OFFSET }
        local okProj, sx, sy = projectWorldToWidget(pc, targetLoc, vpScale)

        local sm = entry.addr and state.smoothByAddr[entry.addr] or nil
        if not sm and entry.addr then
            sm = { x = 0.0, y = 0.0, angle = 0.0, wasOffscreen = false, initialized = false }
            state.smoothByAddr[entry.addr] = sm
        end

        -- Hysteresis band prevents flickering when a chest sits right on the screen margin
        local hyst = (sm and sm.wasOffscreen) and OFFSCREEN_HYSTERESIS or 0.0
        local isInside = okProj
            and sx >= (padL + hyst) and sx <= (vpW - padR - hyst)
            and sy >= (padT + hyst) and sy <= (vpH - padB - hyst)

        if idx == 1 and not state.loggedFirstProjection then
            state.loggedFirstProjection = true
            log(string.format(
                "first projection: vp=%.1fx%.1f scale=%.2f ok=%s pos=(%.1f,%.1f) inside=%s dist=%.1fm tick=%s",
                vpW, vpH, vpScale, tostring(okProj), sx, sy, tostring(isInside), item.distM,
                state.usingEngineTick and "EngineTick" or "LoopAsync"
            ))
        end

        if isInside and config.displayMode == DISPLAY_OFFSCREEN_ONLY then
            if sm then
                sm.wasOffscreen = false
                sm.initialized = false
            end
        else
            usedSlots = usedSlots + 1
            local slot = state.markers[usedSlots]
            local isNearest = (idx == 1)
            local targetX, targetY, targetAngle
            local offscreen = not isInside

            if isInside then
                targetX = sx
                targetY = sy - 6.0
                targetAngle = sm and sm.angle or 0.0
            else
                local dx, dy
                if okProj then
                    dx = sx - screenCx
                    dy = sy - screenCy
                else
                    dx, dy = computeFallbackScreenDirection(pc, heroLoc, targetLoc)
                end

                local len = math.sqrt(dx * dx + dy * dy)
                if len < 1e-4 then
                    dx, dy, len = 0.0, -1.0, 1.0
                end
                local ux = dx / len
                local uy = dy / len

                targetX, targetY = intersectRoundedRectEdge(boxCx, boxCy, halfW, halfH, EDGE_CORNER_RADIUS, ux, uy)
                targetAngle = math.deg(atan2(uy, ux))
            end

            local drawX, drawY, drawAngle = targetX, targetY, targetAngle
            if sm then
                if not sm.initialized then
                    sm.x = targetX
                    sm.y = targetY
                    sm.angle = targetAngle
                    sm.wasOffscreen = offscreen
                    sm.initialized = true
                else
                    local jumpDist = math.sqrt((targetX - sm.x) * (targetX - sm.x) + (targetY - sm.y) * (targetY - sm.y))
                    if jumpDist > SNAP_TELEPORT_DIST then
                        sm.x = targetX
                        sm.y = targetY
                        sm.angle = targetAngle
                    else
                        local posSpeed = offscreen and EDGE_POS_SPEED or INVIEW_POS_SPEED
                        sm.x = dampValue(sm.x, targetX, posSpeed, dt)
                        sm.y = dampValue(sm.y, targetY, posSpeed, dt)
                        if offscreen then
                            if not sm.wasOffscreen then
                                -- Freshly transitioned to off-screen: align compass angle immediately
                                sm.angle = targetAngle
                            else
                                local deltaA = normalizeAngleDelta(targetAngle - sm.angle)
                                local alphaA = 1.0 - math.exp(-EDGE_ANGLE_SPEED * dt)
                                sm.angle = sm.angle + deltaA * alphaA
                            end
                        end
                    end
                    sm.wasOffscreen = offscreen
                end
                drawX, drawY, drawAngle = sm.x, sm.y, sm.angle
            end

            updateMarkerSlot(slot, drawX, drawY, offscreen, drawAngle, item.distM, isNearest)
        end
    end

    for i = usedSlots + 1, #state.markers do
        hideMarkerSlot(state.markers[i])
    end

    if usedSlots > 0 then
        if not state.overlayVisible and isValid(state.overlayCanvas) then
            pcall(function()
                state.overlayCanvas:SetVisibility(VIS_SELF_HIT_TEST_INVISIBLE)
            end)
            state.overlayVisible = true
        end
    else
        hideAllMarkers()
    end
end

local function runFrameStep()
    local ok, err = pcall(updateOverlayFrame)
    if not ok then
        log("updateOverlayFrame error: " .. tostring(err))
    end
end

local function startFallbackAsyncLoop(reason)
    if state.fallbackLoopStarted then
        return
    end
    state.fallbackLoopStarted = true
    state.usingEngineTick = false
    log("starting 16ms LoopAsync fallback (" .. tostring(reason) .. ")")

    LoopAsync(16, function()
        ExecuteInGameThread(runFrameStep)
        return false
    end)
end

local function startUpdateLoop()
    if state.frameLoopRunning then
        return
    end
    state.frameLoopRunning = true

    -- Prefer UE4SS native single-allocation per-frame EngineTick loop (zero coroutine leak)
    if type(LoopInGameThreadAfterFrames) == "function" then
        local okLoop, errLoop = pcall(LoopInGameThreadAfterFrames, 1, runFrameStep)
        if okLoop then
            state.usingEngineTick = true
            log("started native LoopInGameThreadAfterFrames(1) loop")

            -- Low-frequency watchdog: if EngineTick loop ever stalls, auto-switch to 16ms fallback
            LoopAsync(2500, function()
                if state.fallbackLoopStarted then
                    return true
                end
                if state.frameHeartbeat == state.lastWatchdogHeartbeat then
                    startFallbackAsyncLoop("EngineTick watchdog stall")
                    return true
                end
                state.lastWatchdogHeartbeat = state.frameHeartbeat
                return false
            end)
            return
        else
            log("LoopInGameThreadAfterFrames unavailable: " .. tostring(errLoop))
        end
    end

    if type(LoopInGameThreadWithDelay) == "function" then
        local okDelay, errDelay = pcall(LoopInGameThreadWithDelay, 16, runFrameStep)
        if okDelay then
            state.usingEngineTick = true
            log("started native LoopInGameThreadWithDelay(16) loop")
            return
        else
            log("LoopInGameThreadWithDelay unavailable: " .. tostring(errDelay))
        end
    end

    startFallbackAsyncLoop("no native game-thread loop")
end

local function installHooks()
    if state.hooksInstalled then
        return
    end
    state.hooksInstalled = true

    local okVis, errVis = pcall(RegisterHook, "/Script/JH.JHGatherBase:HandleVisible", function(selfParam, visibleParam)
        local actor = unwrap(selfParam)
        local vis = unwrap(visibleParam)
        local addr = getObjAddr(actor)
        if addr and type(vis) == "boolean" then
            state.hookedVisibleByAddr[addr] = vis
            if vis then
                state.openedByAddr[addr] = nil
            end
            state.needsRescan = true
        end
    end)
    if okVis then
        log("hooked JHGatherBase:HandleVisible")
    else
        log("hook skipped JHGatherBase:HandleVisible: " .. tostring(errVis))
    end

    local okSetVis, errSetVis = pcall(RegisterHook, "/Script/JH.JHGatherBase:SetVisibleImp", function(selfParam, visibleParam)
        local actor = unwrap(selfParam)
        local vis = unwrap(visibleParam)
        local addr = getObjAddr(actor)
        if addr and type(vis) == "boolean" then
            state.hookedVisibleByAddr[addr] = vis
            if vis then
                state.openedByAddr[addr] = nil
            end
            state.needsRescan = true
        end
    end)
    if okSetVis then
        log("hooked JHGatherBase:SetVisibleImp")
    else
        log("hook skipped JHGatherBase:SetVisibleImp: " .. tostring(errSetVis))
    end

    local okPost, errPost = pcall(RegisterHook, "/Script/JH.JHGatherBase:HandlePostGather", function(selfParam)
        local actor = unwrap(selfParam)
        local addr = getObjAddr(actor)
        if addr then
            state.openedByAddr[addr] = true
            state.hookedVisibleByAddr[addr] = false
            state.smoothByAddr[addr] = nil
            state.needsRescan = true
        end
    end)
    if okPost then
        log("hooked JHGatherBase:HandlePostGather")
    else
        log("hook skipped JHGatherBase:HandlePostGather: " .. tostring(errPost))
    end
end

local function resetSceneCache(triggerEnterNotify)
    state.hookedVisibleByAddr = {}
    state.openedByAddr = {}
    state.chests = {}
    state.blockingVolumes = nil
    state.blockingVolumeGatherCount = -1
    state.smoothByAddr = {}
    state.needsRescan = true
    state.rescanAccum = 0.0
    state.lastScanLogKey = nil
    state.loggedFirstProjection = false
    state.lastOverlayFailReason = nil
    destroyOverlay()
    if triggerEnterNotify then
        state.pendingEnterNotify = true
        state.pendingEnterNotifyTimer = ENTER_NOTIFY_DELAY_SEC
    end
end

local function syncMenuControlStates()
    local en = config.enabled == true
    ModCore.Menu.SetEnabled(MOD_ID, "display_mode", en)
    ModCore.Menu.SetEnabled(MOD_ID, "filter_mode", en)
    ModCore.Menu.SetEnabled(MOD_ID, "max_markers", en and config.displayMode ~= DISPLAY_NEAREST)
    ModCore.Menu.SetEnabled(MOD_ID, "max_distance", en)
    ModCore.Menu.SetEnabled(MOD_ID, "show_distance", en)
    ModCore.Menu.SetEnabled(MOD_ID, "notify_on_enter", en)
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
                        label = "启用宝箱指引",
                        default = config.enabled,
                        onChange = function(val)
                            config.enabled = val == true
                            syncMenuControlStates()
                            if config.enabled then
                                state.needsRescan = true
                            else
                                hideAllMarkers()
                                updateMenuStatusInfo(0)
                            end
                        end,
                    },
                    {
                        type = "select",
                        key = "display_mode",
                        label = "显示模式",
                        options = { DISPLAY_ALL, DISPLAY_NEAREST, DISPLAY_OFFSCREEN_ONLY },
                        default = config.displayMode,
                        onChange = function(val)
                            if val == DISPLAY_NEAREST or val == DISPLAY_OFFSCREEN_ONLY then
                                config.displayMode = val
                            else
                                config.displayMode = DISPLAY_ALL
                            end
                            syncMenuControlStates()
                        end,
                    },
                    {
                        type = "select",
                        key = "filter_mode",
                        label = "识别范围",
                        options = { FILTER_CHEST_ONLY, FILTER_CHEST_AND_EXPLORE },
                        default = config.filterMode,
                        onChange = function(val)
                            config.filterMode = (val == FILTER_CHEST_AND_EXPLORE) and FILTER_CHEST_AND_EXPLORE or FILTER_CHEST_ONLY
                            state.needsRescan = true
                        end,
                    },
                    {
                        type = "slider",
                        key = "max_markers",
                        label = "同屏标记上限",
                        min = 1,
                        max = MAX_POOL_SIZE,
                        step = 1,
                        integer = true,
                        suffix = "个",
                        default = config.maxMarkers,
                        onChange = function(val)
                            local n = math.floor(tonumber(val) or 6)
                            config.maxMarkers = math.max(1, math.min(MAX_POOL_SIZE, n))
                        end,
                    },
                    {
                        type = "slider",
                        key = "max_distance",
                        label = "最大距离 (0=全图)",
                        min = 0,
                        max = 200,
                        step = 10,
                        integer = true,
                        suffix = "m",
                        default = config.maxDistanceM,
                        onChange = function(val)
                            config.maxDistanceM = math.max(0, math.floor(tonumber(val) or 0))
                        end,
                    },
                    {
                        type = "toggle",
                        key = "show_distance",
                        label = "显示距离文字",
                        default = config.showDistance,
                        onChange = function(val)
                            config.showDistance = val == true
                        end,
                    },
                    {
                        type = "toggle",
                        key = "notify_on_enter",
                        label = "进图播报剩余宝箱",
                        default = config.notifyOnEnter,
                        onChange = function(val)
                            config.notifyOnEnter = val == true
                        end,
                    },
                    {
                        type = "keybind",
                        key = "toggle_key",
                        label = "开关指引快捷键",
                        default = config.toggleKey,
                        onChange = function(newKey)
                            config.toggleKey = tostring(newKey or "")
                        end,
                        onPress = function()
                            config.enabled = not config.enabled
                            ModCore.Menu.Set(MOD_ID, "enabled", config.enabled, false)
                            syncMenuControlStates()
                            if config.enabled then
                                local count = rescanChests()
                                updateOverlayFrame()
                                if count > 0 then
                                    ModCore.UI.Notify(string.format("宝箱指引已<color=green>开启</color>（本场景剩余 <color=gold>%d</color> 个）", count))
                                else
                                    ModCore.UI.Notify("宝箱指引已<color=green>开启</color>（当前场景无未开宝箱）")
                                end
                            else
                                hideAllMarkers()
                                updateMenuStatusInfo(0)
                                ModCore.UI.Notify("宝箱指引已<color=orange>关闭</color>")
                            end
                        end,
                    },
                    {
                        type = "info",
                        key = "status_info",
                        label = "当前场景状态",
                        value = "等待进入场景",
                    },
                },
            },
        },
    })

    config.enabled = ModCore.Menu.Get(MOD_ID, "enabled") ~= false
    local savedDisplay = ModCore.Menu.Get(MOD_ID, "display_mode")
    if savedDisplay == DISPLAY_NEAREST or savedDisplay == DISPLAY_OFFSCREEN_ONLY then
        config.displayMode = savedDisplay
    else
        config.displayMode = DISPLAY_ALL
    end
    local savedFilter = ModCore.Menu.Get(MOD_ID, "filter_mode")
    config.filterMode = (savedFilter == FILTER_CHEST_AND_EXPLORE) and FILTER_CHEST_AND_EXPLORE or FILTER_CHEST_ONLY
    config.maxMarkers = math.max(1, math.min(MAX_POOL_SIZE, math.floor(tonumber(ModCore.Menu.Get(MOD_ID, "max_markers")) or 6)))
    config.maxDistanceM = math.max(0, math.floor(tonumber(ModCore.Menu.Get(MOD_ID, "max_distance")) or 0))
    config.showDistance = ModCore.Menu.Get(MOD_ID, "show_distance") ~= false
    config.notifyOnEnter = ModCore.Menu.Get(MOD_ID, "notify_on_enter") ~= false
    config.toggleKey = tostring(ModCore.Menu.Get(MOD_ID, "toggle_key") or "F7")

    syncMenuControlStates()
end

local function start()
    resolveAssetPaths()
    registerMenu()

    ModCore.Game.OnReady(function()
        installHooks()
        state.needsRescan = true
        startUpdateLoop()
    end)

    ModCore.Game.OnMapChanged(function(newMap)
        state.lastNotifiedMap = nil
        resetSceneCache(true)
        log("map changed -> " .. tostring(newMap))
    end)

    ModCore.Game.OnSceneEntered(function()
        state.needsRescan = true
        state.pendingEnterNotify = true
        state.pendingEnterNotifyTimer = 0.6
    end)

    ModCore.Game.OnSaveLoaded(function()
        state.lastNotifiedMap = nil
        resetSceneCache(true)
    end)

    ModCore.Game.OnBattleStart(function()
        hideAllMarkers()
    end)

    ModCore.Game.OnBattleEnd(function()
        state.needsRescan = true
    end)

    log("loaded")
end

start()
