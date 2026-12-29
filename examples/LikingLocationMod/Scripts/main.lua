-- Displays each NPC's current or default map location as a subtle subtitle
-- underneath their name on the Attributes -> Favor (好感) screen.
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
local VIS_COLLAPSED = 1
local VIS_HIT_TEST_INVISIBLE = 3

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

local NAME_SHIFT_Y = -11.0
local SUBTITLE_OFFSET_Y = 12.0
local SNAPSHOT_TTL_SEC = 0.25

local COLOR_MAP = { r = 0.78, g = 0.73, b = 0.62, a = 0.94 }
local COLOR_PARTY = { r = 0.95, g = 0.83, b = 0.48, a = 0.96 }
local COLOR_HIDDEN = { r = 0.60, g = 0.60, b = 0.60, a = 0.88 }

local config = {
    enabled = true,
    partyMode = PARTY_MODE_ONLY,
    showHiddenTag = true,
}

local state = {
    hooksInstalled = false,
    anyCellHooked = false,
    hookedFuncs = {},
    cellWidgets = {},       -- [cellAddr] = { cell, mapText, mapSlot, origX, origY, lastText, lastColorKey, shifted }
    mapViewNameCache = {},  -- [mapLevelName] = localized display name
    npcNameCache = {},      -- [npcId] = localized npc name
    friendSnapshot = nil,   -- { time = clock, ordered = { { npcId, liking }, ... } }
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

local function getManagerFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__ManagerFuncLib")
    return isValid(lib) and lib or nil
end

local function getNPCFuncLib()
    local lib = StaticFindObject("/Script/JH.Default__NPCFuncLib")
    return isValid(lib) and lib or nil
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
                -- Sign-extend int8 if UE4SS surfaces it as unsigned byte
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

local function resolveNPCIdForCell(cell, cellIndex, cellName, cellLiking, cellPortrait)
    local function tryWithSnapshot(ordered)
        if not ordered or #ordered == 0 then
            return nil
        end

        -- Fast path: LikingVM iterates HeroTeamInfo.Friendliness in exact TMap order (0-based index)
        if type(cellIndex) == "number" and cellIndex >= 0 then
            local direct = ordered[cellIndex + 1]
            if direct then
                local directName = getNPCDisplayName(direct.npcId)
                if direct.liking == cellLiking and (directName == "" or cellName == "" or directName == cellName) then
                    return direct.npcId
                end
            end
        end

        -- Fallback: match by (name, liking) across the hero's friendliness map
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

        -- Disambiguate duplicate names with identical liking using portrait resource name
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

    -- Retry once with a fresh snapshot in case friendliness changed within TTL
    ordered = buildFriendlinessSnapshot(true)
    return tryWithSnapshot(ordered)
end

local function formatStaticOrWalkLocation(npcId)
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
            return viewName
        end
    end

    -- Tier 4: Static scene placement scanned from game levels
    local entry = NpcMaps.staticMaps and NpcMaps.staticMaps[npcId]
    if type(entry) == "string" then
        return getMapDisplayName(entry)
    elseif type(entry) == "table" then
        local seen = {}
        local parts = {}
        for _, lvl in ipairs(entry) do
            local vn = getMapDisplayName(lvl)
            if vn ~= "" and not seen[vn] then
                seen[vn] = true
                parts[#parts + 1] = vn
            end
        end
        if #parts > 0 then
            return table.concat(parts, " / ")
        end
    end

    return ""
end

local function resolveNPCLocationLabel(npcId)
    if not npcId or npcId <= 0 then
        return "", "map"
    end

    local teamMgr = getTeamManager()
    local inParty = false
    if teamMgr then
        local okTeam, res = pcall(function()
            return teamMgr:IsInTeam(npcId)
        end)
        inParty = okTeam and res == true
    end

    -- Inspect dynamic NPCLocation from runtime TeamInfo
    local dynamicMapName = ""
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
                    local mn = toStr(loc.MapName)
                    if mn ~= "" and mn ~= "None" then
                        dynamicMapName = getMapDisplayName(mn)
                    end
                end
            end)
        end
    end

    -- Tier 1: Party member
    if inParty then
        if config.partyMode == PARTY_MODE_WITH_MAP then
            local baseMap = (isDynamic and dynamicMapName ~= "") and dynamicMapName or formatStaticOrWalkLocation(npcId)
            if baseMap ~= "" then
                return "队中 · " .. baseMap, "party"
            end
        end
        return "队中", "party"
    end

    -- Tier 2: Dynamic story / quest location
    if isDynamic then
        if dynamicMapName ~= "" then
            if not isVisible and config.showHiddenTag then
                return dynamicMapName .. "（暂隐）", "hidden"
            end
            return dynamicMapName, "map"
        elseif not isVisible and config.showHiddenTag then
            return "暂离", "hidden"
        end
    end

    -- Tier 3 & 4: Walk level or static scene placement
    local fallbackMap = formatStaticOrWalkLocation(npcId)
    if fallbackMap ~= "" then
        return fallbackMap, "map"
    end

    return "", "map"
end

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

local function styleSubtitleTextBlock(tb, templateTb)
    if not isValid(tb) then
        return
    end

    local styledFont = false
    if isValid(templateTb) then
        local okCopy = pcall(function()
            tb:SetFont(templateTb.Font)
            local f = tb.Font
            local baseSize = tonumber(f.Size) or 14
            f.Size = math.max(9, math.floor(baseSize * 0.78))
            tb:SetFont(f)
        end)
        if okCopy then
            styledFont = true
        else
            local okFallback = pcall(function()
                tb:SetFont(templateTb.Font)
                tb:SetRenderScale({ X = 0.78, Y = 0.78 })
            end)
            styledFont = okFallback
        end
    end
    if not styledFont then
        pcall(function()
            tb:SetRenderScale({ X = 0.78, Y = 0.78 })
        end)
    end

    pcall(function()
        tb:SetShadowOffset({ X = 1.0, Y = 1.0 })
        tb:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.85 })
    end)
    pcall(function()
        tb:SetJustification(0) -- Left
    end)
    pcall(function()
        tb:SetVisibility(VIS_COLLAPSED)
    end)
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
    if entry and isValid(entry.cell) and isValid(entry.mapText) and isValid(entry.mapSlot) then
        return entry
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
                -- Guard against double-shifting if an old entry was invalidated while shifted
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

    styleSubtitleTextBlock(mapText, txtName)
    setTextBlockColor(mapText, COLOR_MAP)

    entry = {
        cell = cell,
        mapText = mapText,
        mapSlot = mapSlot,
        origX = origX,
        origY = origY,
        lastText = nil,
        lastColorKey = nil,
        shifted = false,
    }
    state.cellWidgets[addr] = entry
    return entry
end

local function restoreCellLayout(cell, entry)
    if not entry then
        return
    end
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

    local npcId = resolveNPCIdForCell(cell, cellIndex, cellName, cellLiking, cellPortrait)
    if not npcId then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local label, colorKey = resolveNPCLocationLabel(npcId)
    if label == "" then
        restoreCellLayout(cell, existingEntry)
        return
    end

    local entry = getOrCreateCellEntry(cell)
    if not entry then
        return
    end

    if entry.lastText ~= label then
        pcall(function()
            entry.mapText:SetText(FText(label))
        end)
        entry.lastText = label
    end

    if entry.lastColorKey ~= colorKey then
        local color = COLOR_MAP
        if colorKey == "party" then
            color = COLOR_PARTY
        elseif colorKey == "hidden" then
            color = COLOR_HIDDEN
        end
        setTextBlockColor(entry.mapText, color)
        entry.lastColorKey = colorKey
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
end

local function refreshAllCells()
    -- Prune stale widget references
    for addr, entry in pairs(state.cellWidgets) do
        if not isValid(entry.cell) or not isValid(entry.mapText) then
            state.cellWidgets[addr] = nil
        end
    end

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

local function tryHookCellTarget(target)
    if state.hookedFuncs[target.funcPath] then
        return true
    end

    local fnObj = StaticFindObject(target.funcPath)
    if not isValid(fnObj) then
        return false
    end

    -- EVT_RenderView is a Blueprint script event, so UE4SS invokes the 2nd parameter only.
    -- InternalDataObj is already bound before EVT_RenderView runs, and the Blueprint only
    -- updates TXT_name/TXT_Count/TXT_Rank/IMG_Portrait without touching slot positions or
    -- our added subtitle widget.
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
            tryHookCellTarget(target)
            pcall(updateLikingCell, newEntry)
            ExecuteWithDelay(60, function()
                ExecuteInGameThread(function()
                    tryHookCellTarget(target)
                    refreshAllCells()
                end)
            end)
        end)
    end)

    -- Also catch LikingView creation as a secondary trigger
    for _, target in ipairs(CELL_TARGETS) do
        pcall(NotifyOnNewObject, target.viewClass, function()
            ExecuteInGameThread(function()
                tryHookCellTarget(target)
                refreshAllCells()
            end)
            ExecuteWithDelay(120, function()
                ExecuteInGameThread(function()
                    tryHookCellTarget(target)
                    refreshAllCells()
                end)
            end)
        end)
    end
end

local function onConfigChanged()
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
    local savedPartyMode = tostring(ModCore.Menu.Get(MOD_ID, "party_mode") or PARTY_MODE_ONLY)
    config.partyMode = (savedPartyMode == PARTY_MODE_WITH_MAP) and PARTY_MODE_WITH_MAP or PARTY_MODE_ONLY
    config.showHiddenTag = ModCore.Menu.Get(MOD_ID, "show_hidden_tag") ~= false

    ModCore.Menu.SetEnabled(MOD_ID, "party_mode", config.enabled)
    ModCore.Menu.SetEnabled(MOD_ID, "show_hidden_tag", config.enabled)
end

local function start()
    registerMenu()
    ModCore.Game.OnReady(function()
        installHooks()
    end)
    log("loaded")
end

start()
