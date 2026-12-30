#include "LuaBridge.hpp"
#include "Utf8Utils.hpp"

#include <DynamicOutput/DynamicOutput.hpp>
#include <nlohmann/json.hpp>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstring>
#include <exception>

namespace ModManagerCore
{
    using nlohmann::json;

    namespace
    {
        auto ToLowerAscii(std::string s) -> std::string
        {
            std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            return s;
        }

        auto EscapeLuaString(const std::string& raw) -> std::string
        {
            std::string out{};
            out.reserve(raw.size() + 8);
            for (const char ch : raw)
            {
                if (ch == '\\' || ch == '"' || ch == '\'')
                {
                    out.push_back('\\');
                }
                out.push_back(ch);
            }
            return out;
        }

        auto JsonToSettingValue(const json& j) -> SettingValue
        {
            if (j.is_boolean())
            {
                return j.get<bool>();
            }
            if (j.is_number_integer())
            {
                return j.get<int64_t>();
            }
            if (j.is_number_float())
            {
                return j.get<double>();
            }
            if (j.is_string())
            {
                return j.get<std::string>();
            }
            return std::monostate{};
        }

        // Executed inside UE4SS.dll's Lua VM via LuaMadeSimple::Lua::execute_string.
        // Exposes `require("ModManagerCore")` via package.preload with zero global namespace clutter.
        constexpr const char* kLuaBootstrapBody = R"LUA(
    local nativeRegister = __ModCore_NativeRegister
    local nativeUnregister = __ModCore_NativeUnregister
    local nativeGet = __ModCore_NativeGet
    local nativeSet = __ModCore_NativeSet
    local nativeSetInfo = __ModCore_NativeSetInfo
    local nativeSetEnabled = __ModCore_NativeSetEnabled
    local nativeReset = __ModCore_NativeReset
    local nativeResetAll = __ModCore_NativeResetAll
    local nativeUiNotify = __ModCore_NativeUiNotify
    local nativeUiAnnounce = __ModCore_NativeUiAnnounce
    local nativeUiItemAcquired = __ModCore_NativeUiItemAcquired
    local nativeUiDialog = __ModCore_NativeUiDialog
    local nativeGameSubscribe = __ModCore_NativeGameSubscribe
    local nativeGameUnsubscribe = __ModCore_NativeGameUnsubscribe
    local nativeGameGetState = __ModCore_NativeGameGetState

    __ModCore_NativeRegister = nil
    __ModCore_NativeUnregister = nil
    __ModCore_NativeGet = nil
    __ModCore_NativeSet = nil
    __ModCore_NativeSetInfo = nil
    __ModCore_NativeSetEnabled = nil
    __ModCore_NativeReset = nil
    __ModCore_NativeResetAll = nil
    __ModCore_NativeUiNotify = nil
    __ModCore_NativeUiAnnounce = nil
    __ModCore_NativeUiItemAcquired = nil
    __ModCore_NativeUiDialog = nil
    __ModCore_NativeGameSubscribe = nil
    __ModCore_NativeGameUnsubscribe = nil
    __ModCore_NativeGameGetState = nil

    local callbacks = {}
    local nextCallbackId = 1

    local function escapeJson(s)
        return (s:gsub('[%z\1-\31\\"]', function(c)
            if c == '\\' then return '\\\\'
            elseif c == '"' then return '\\"'
            elseif c == '\n' then return '\\n'
            elseif c == '\r' then return '\\r'
            elseif c == '\t' then return '\\t'
            else return string.format('\\u%04x', c:byte()) end
        end))
    end

    local function isArray(t)
        local n = 0
        for k, _ in pairs(t) do
            if type(k) ~= "number" or k <= 0 or math.floor(k) ~= k then
                return false
            end
            if k > n then n = k end
        end
        return n > 0
    end

    local function encodeJson(v)
        local tv = type(v)
        if tv == "nil" then
            return "null"
        elseif tv == "boolean" then
            return v and "true" or "false"
        elseif tv == "number" then
            if v ~= v or v == math.huge or v == -math.huge then
                return "0"
            end
            return tostring(v)
        elseif tv == "string" then
            return '"' .. escapeJson(v) .. '"'
        elseif tv == "table" then
            if isArray(v) then
                local parts = {}
                for i = 1, #v do
                    parts[i] = encodeJson(v[i])
                end
                return "[" .. table.concat(parts, ",") .. "]"
            else
                local parts = {}
                for k, val in pairs(v) do
                    if type(k) == "string" and type(val) ~= "function" and type(val) ~= "userdata" then
                        parts[#parts + 1] = '"' .. escapeJson(k) .. '":' .. encodeJson(val)
                    end
                end
                return "{" .. table.concat(parts, ",") .. "}"
            end
        end
        return "null"
    end

    local function registerCallback(fn)
        if type(fn) ~= "function" then
            return -1
        end
        local id = nextCallbackId
        nextCallbackId = nextCallbackId + 1
        callbacks[id] = fn
        return id
    end

    function __ModCore_InvokeCallback(cbId, isClick, value, key)
        local fn = callbacks[cbId]
        if not fn then
            return
        end
        local ok, err
        if isClick then
            ok, err = pcall(fn, key)
        else
            ok, err = pcall(fn, value, key)
        end
        if not ok then
            print(string.format("[ModManagerCore] Lua callback error (%s / %s): %s\n", ownerMod, tostring(key), tostring(err)))
        end
    end

    function __ModCore_InvokeGameEvent(cbId, arg1, arg2)
        local fn = callbacks[cbId]
        if not fn then
            return
        end
        local ok, err = pcall(fn, arg1, arg2)
        if not ok then
            print(string.format("[ModManagerCore] Lua game event error (%s): %s\n", ownerMod, tostring(err)))
        end
    end

    local tablePatches = {}
    local nextPatchId = 1
    local tableReloadHooked = false

    local function findDataTable(tablePath)
        local dt = StaticFindObject(tablePath)
        if dt and dt:IsValid() then
            return dt
        end
        local ok, loaded = pcall(LoadAsset, tablePath)
        if ok and loaded and loaded:IsValid() then
            return loaded
        end
        return nil
    end

    local function applyTablePatchNow(patch)
        if not patch or not patch.active then
            return true
        end
        local ok, done = pcall(function()
            local dt = findDataTable(patch.tablePath)
            if not dt then
                return false
            end

            dt:ForEachRow(function(rowNameObj, row)
                local rowKey = tostring(rowNameObj)
                if patch.filter and not patch.filter(rowKey, row) then
                    return
                end
                local savedRow = patch.originals[rowKey]
                local function record(fieldName)
                    if not savedRow then
                        savedRow = {}
                        patch.originals[rowKey] = savedRow
                    end
                    if savedRow[fieldName] == nil then
                        savedRow[fieldName] = row[fieldName]
                    end
                end

                if patch.fields then
                    for fieldName, targetVal in pairs(patch.fields) do
                        record(fieldName)
                        if row[fieldName] ~= targetVal then
                            row[fieldName] = targetVal
                        end
                    end
                end
                if patch.apply then
                    patch.apply(rowKey, row, record)
                end
            end)
            return true
        end)
        if not ok then
            print(string.format("[ModManagerCore] Table.Patch error (%s / %s): %s\n", ownerMod, patch.tablePath, tostring(done)))
            return false
        end
        return done == true
    end

    local function scheduleApplyTablePatch(patch)
        patch.attempts = 0
        local function tryApply()
            if not patch.active then
                return
            end
            ExecuteInGameThread(function()
                if not patch.active then
                    return
                end
                if applyTablePatchNow(patch) then
                    return
                end
                patch.attempts = patch.attempts + 1
                if patch.attempts <= 120 then
                    if type(ExecuteInGameThreadWithDelay) == "function" then
                        ExecuteInGameThreadWithDelay(1000, tryApply)
                    else
                        ExecuteWithDelay(1000, tryApply)
                    end
                end
            end)
        end
        tryApply()
    end

    local function restoreTablePatchNow(patch)
        if not patch then
            return false
        end
        patch.active = false
        ExecuteInGameThread(function()
            pcall(function()
                local dt = findDataTable(patch.tablePath)
                if not dt then
                    return
                end
                dt:ForEachRow(function(rowNameObj, row)
                    local savedRow = patch.originals[tostring(rowNameObj)]
                    if savedRow then
                        for fieldName, origVal in pairs(savedRow) do
                            row[fieldName] = origVal
                        end
                    end
                end)
            end)
        end)
        return true
    end

    local function ensureTableReloadHook()
        if tableReloadHooked then
            return
        end
        tableReloadHooked = true
        local cbId = registerCallback(function()
            for _, patch in pairs(tablePatches) do
                if patch.active then
                    scheduleApplyTablePatch(patch)
                end
            end
        end)
        nativeGameSubscribe(ownerMod, "SaveLoaded", cbId)
    end

    local function subscribeGameEvent(eventName, fn)
        if type(fn) ~= "function" then
            return 0
        end
        local cbId = registerCallback(fn)
        return nativeGameSubscribe(ownerMod, eventName, cbId)
    end

    local modCore = {
        Version = "1.2.0",

        Menu = {
            Register = function(schema)
                if type(schema) ~= "table" then
                    return false
                end
                local payload = {
                    id = type(schema.id) == "string" and schema.id or ownerMod,
                    title = type(schema.title) == "string" and schema.title or nil,
                    order = type(schema.order) == "number" and schema.order or 100,
                    sections = {},
                }
                if type(schema.sections) == "table" then
                    for _, sec in ipairs(schema.sections) do
                        if type(sec) == "table" then
                            local outSec = {
                                title = type(sec.title) == "string" and sec.title or payload.title or payload.id,
                                collapsed = sec.collapsed == true,
                                items = {},
                            }
                            if type(sec.items) == "table" then
                                for _, item in ipairs(sec.items) do
                                    if type(item) == "table" then
                                        local itemType = type(item.type) == "string" and item.type or "info"
                                        local lowerType = itemType:lower()
                                        local cbFn = (lowerType == "button") and item.onClick or item.onChange
                                        local pressFn = (lowerType == "keybind") and item.onPress or nil
                                        local outItem = {
                                            type = itemType,
                                            key = item.key,
                                            label = item.label,
                                            value = item.value,
                                            options = item.options,
                                            locked = item.locked,
                                            enabled = item.enabled,
                                            min = item.min,
                                            max = item.max,
                                            step = item.step,
                                            integer = item.integer,
                                            suffix = item.suffix,
                                            default = item.default,
                                            callbackId = registerCallback(cbFn),
                                            pressCallbackId = registerCallback(pressFn),
                                        }
                                        outSec.items[#outSec.items + 1] = outItem
                                    end
                                end
                            end
                            payload.sections[#payload.sections + 1] = outSec
                        end
                    end
                end
                return nativeRegister(ownerMod, encodeJson(payload))
            end,

            Unregister = function(modId)
                return nativeUnregister(tostring(modId or ownerMod))
            end,

            Get = function(modId, key)
                return nativeGet(tostring(modId or ""), tostring(key or ""))
            end,

            Set = function(modId, key, value, triggerCallback)
                return nativeSet(tostring(modId or ""), tostring(key or ""), value, triggerCallback == true)
            end,

            SetInfo = function(modId, key, text)
                return nativeSetInfo(tostring(modId or ""), tostring(key or ""), tostring(text or ""))
            end,

            SetEnabled = function(modId, key, enabled)
                return nativeSetEnabled(tostring(modId or ""), tostring(key or ""), enabled == true)
            end,

            Reset = function(modId, triggerCallbacks)
                local shouldTrigger = (triggerCallbacks == nil) and true or (triggerCallbacks == true)
                return nativeReset(tostring(modId or ownerMod), shouldTrigger)
            end,

            ResetAll = function(triggerCallbacks)
                local shouldTrigger = (triggerCallbacks == nil) and true or (triggerCallbacks == true)
                return nativeResetAll(shouldTrigger)
            end,
        },

        UI = {
            Notify = function(text, colorOrIndex)
                if type(colorOrIndex) == "string" then
                    return nativeUiNotify(tostring(text or ""), colorOrIndex, 0)
                end
                return nativeUiNotify(tostring(text or ""), "", tonumber(colorOrIndex) or 0)
            end,

            Announce = function(text, color)
                return nativeUiAnnounce(tostring(text or ""), type(color) == "string" and color or "")
            end,

            ItemAcquired = function(itemDefId, count)
                return nativeUiItemAcquired(tonumber(itemDefId) or 0, tonumber(count) or 1)
            end,

            Alert = function(title, message, onClose)
                local payload = {
                    title = tostring(title or "提示"),
                    message = tostring(message or ""),
                    confirmText = "确定",
                    cancelText = "",
                    showCancel = false,
                    confirmCallbackId = registerCallback(onClose),
                    cancelCallbackId = -1,
                }
                return nativeUiDialog(ownerMod, encodeJson(payload))
            end,

            Confirm = function(opts)
                if type(opts) ~= "table" then
                    return false
                end
                local payload = {
                    title = tostring(opts.title or "确认"),
                    message = tostring(opts.message or ""),
                    confirmText = tostring(opts.confirmText or "确定"),
                    cancelText = tostring(opts.cancelText or "取消"),
                    showCancel = true,
                    confirmCallbackId = registerCallback(opts.onConfirm),
                    cancelCallbackId = registerCallback(opts.onCancel),
                }
                return nativeUiDialog(ownerMod, encodeJson(payload))
            end,
        },

        Game = {
            OnReady = function(fn) return subscribeGameEvent("Ready", fn) end,
            OnMapChanged = function(fn) return subscribeGameEvent("MapChanged", fn) end,
            OnSceneEntered = function(fn) return subscribeGameEvent("SceneEntered", fn) end,
            OnBattleStart = function(fn) return subscribeGameEvent("BattleStart", fn) end,
            OnBattleEnd = function(fn) return subscribeGameEvent("BattleEnd", fn) end,
            OnSaveLoaded = function(fn) return subscribeGameEvent("SaveLoaded", fn) end,
            Off = function(subId) return nativeGameUnsubscribe(tonumber(subId) or 0) end,

            IsReady = function() return nativeGameGetState("ready") == true end,
            GetCurrentMap = function() return tostring(nativeGameGetState("currentMap") or "") end,
            GetWorldState = function() return tonumber(nativeGameGetState("worldState")) or 0 end,
            IsInScene = function() return nativeGameGetState("isInScene") == true end,
            IsFighting = function() return nativeGameGetState("isFighting") == true end,
            CanSafelyInteract = function() return nativeGameGetState("canSafelyInteract") == true end,
        },

        Table = {
            Patch = function(tablePath, specOrFn)
                if type(tablePath) ~= "string" or tablePath == "" then
                    return nil
                end
                ensureTableReloadHook()
                local patch = {
                    id = nextPatchId,
                    tablePath = tablePath,
                    active = true,
                    attempts = 0,
                    originals = {},
                    filter = nil,
                    fields = nil,
                    apply = nil,
                }
                nextPatchId = nextPatchId + 1

                if type(specOrFn) == "function" then
                    patch.apply = specOrFn
                elseif type(specOrFn) == "table" then
                    if type(specOrFn.fields) == "table" or type(specOrFn.apply) == "function" or type(specOrFn.filter) == "function" then
                        patch.filter = type(specOrFn.filter) == "function" and specOrFn.filter or nil
                        patch.fields = type(specOrFn.fields) == "table" and specOrFn.fields or nil
                        patch.apply = type(specOrFn.apply) == "function" and specOrFn.apply or nil
                    else
                        patch.fields = specOrFn
                    end
                else
                    return nil
                end

                tablePatches[patch.id] = patch
                scheduleApplyTablePatch(patch)
                return patch.id
            end,

            Restore = function(patchId)
                local patch = tablePatches[patchId]
                if not patch then
                    return false
                end
                tablePatches[patchId] = nil
                return restoreTablePatchNow(patch)
            end,

            RestoreAll = function()
                local any = false
                for id, patch in pairs(tablePatches) do
                    restoreTablePatchNow(patch)
                    tablePatches[id] = nil
                    any = true
                end
                return any
            end,
        },
    }

    package.preload["ModManagerCore"] = function()
        return modCore
    end
end
)LUA";
    } // namespace

    auto LuaBridge::Instance() -> LuaBridge&
    {
        static LuaBridge instance{};
        return instance;
    }

    auto LuaBridge::OnLuaStart(RC::StringViewType modName,
                               RC::LuaMadeSimple::Lua& lua,
                               RC::LuaMadeSimple::Lua& mainLua,
                               RC::LuaMadeSimple::Lua& /*asyncLua*/,
                               RC::LuaMadeSimple::Lua* hookLua) -> void
    {
        const std::string ownerMod = Utf8::FromWide(modName);
        auto* targetMain = &mainLua;
        auto* targetHook = hookLua ? hookLua : &lua;

        {
            std::lock_guard lock{m_mutex};
            auto& binding = m_luaMods[ownerMod];
            binding.mainLua = targetMain;
            binding.hookLua = targetHook;
        }

        try
        {
            InstallModuleLoader(*targetMain, ownerMod);
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Failed to install ModManagerCore Lua module for '{}': {}\n"),
                    Utf8::ToWide(ownerMod),
                    Utf8::ToWide(e.what()));
        }
    }

    auto LuaBridge::OnLuaStop(RC::StringViewType modName,
                              RC::LuaMadeSimple::Lua& /*lua*/,
                              RC::LuaMadeSimple::Lua& /*mainLua*/,
                              RC::LuaMadeSimple::Lua& /*asyncLua*/,
                              RC::LuaMadeSimple::Lua* /*hookLua*/) -> void
    {
        const std::string ownerMod = Utf8::FromWide(modName);
        ConfigStore::Instance().UnregisterModsByLuaOwner(ownerMod);
        GameEventBus::Instance().UnsubscribeAllForLuaMod(ownerMod);

        std::lock_guard lock{m_mutex};
        m_luaMods.erase(ownerMod);
    }

    auto LuaBridge::InstallModuleLoader(const RC::LuaMadeSimple::Lua& lua, const std::string& ownerMod) -> void
    {
        lua.register_function("__ModCore_NativeRegister", &LuaBridge::BridgeRegisterJson);
        lua.register_function("__ModCore_NativeUnregister", &LuaBridge::BridgeUnregister);
        lua.register_function("__ModCore_NativeGet", &LuaBridge::BridgeGet);
        lua.register_function("__ModCore_NativeSet", &LuaBridge::BridgeSet);
        lua.register_function("__ModCore_NativeSetInfo", &LuaBridge::BridgeSetInfo);
        lua.register_function("__ModCore_NativeSetEnabled", &LuaBridge::BridgeSetEnabled);
        lua.register_function("__ModCore_NativeReset", &LuaBridge::BridgeReset);
        lua.register_function("__ModCore_NativeResetAll", &LuaBridge::BridgeResetAll);
        lua.register_function("__ModCore_NativeUiNotify", &LuaBridge::BridgeUiNotify);
        lua.register_function("__ModCore_NativeUiAnnounce", &LuaBridge::BridgeUiAnnounce);
        lua.register_function("__ModCore_NativeUiItemAcquired", &LuaBridge::BridgeUiItemAcquired);
        lua.register_function("__ModCore_NativeUiDialog", &LuaBridge::BridgeUiDialog);
        lua.register_function("__ModCore_NativeGameSubscribe", &LuaBridge::BridgeGameSubscribe);
        lua.register_function("__ModCore_NativeGameUnsubscribe", &LuaBridge::BridgeGameUnsubscribe);
        lua.register_function("__ModCore_NativeGameGetState", &LuaBridge::BridgeGameGetState);

        const std::string escapedOwner = EscapeLuaString(ownerMod);
        std::string script{};
        script.reserve(std::strlen(kLuaBootstrapBody) + escapedOwner.size() + 48);
        script.append("do\n    local ownerMod = \"");
        script.append(escapedOwner);
        script.append("\"\n");
        script.append(kLuaBootstrapBody);
        lua.execute_string(script);
    }

    auto LuaBridge::PushSettingValue(const RC::LuaMadeSimple::Lua& lua, const SettingValue& val) -> void
    {
        if (const auto* b = std::get_if<bool>(&val))
        {
            lua.set_bool(*b);
        }
        else if (const auto* i = std::get_if<int64_t>(&val))
        {
            lua.set_integer(*i);
        }
        else if (const auto* d = std::get_if<double>(&val))
        {
            lua.set_number(*d);
        }
        else if (const auto* s = std::get_if<std::string>(&val))
        {
            lua.set_string(s->data(), s->size());
        }
        else
        {
            lua.set_nil();
        }
    }

    auto LuaBridge::ReadSettingValue(const RC::LuaMadeSimple::Lua& lua) -> SettingValue
    {
        if (lua.get_stack_size() < 1)
        {
            return std::monostate{};
        }
        if (lua.is_bool(1))
        {
            return lua.get_bool(1);
        }
        if (lua.is_integer(1))
        {
            return lua.get_integer(1);
        }
        if (lua.is_number(1))
        {
            return lua.get_number(1);
        }
        if (lua.is_string(1))
        {
            return std::string(lua.get_string(1));
        }
        lua.discard_value(1);
        return std::monostate{};
    }

    auto LuaBridge::BridgeRegisterJson(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 2 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string ownerMod(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string jsonStr(lua.get_string(1));

        try
        {
            const json root = json::parse(jsonStr);
            if (!root.is_object())
            {
                lua.set_bool(false);
                return 1;
            }

            ModDef def{};
            def.id = root.value("id", ownerMod);
            def.title = root.value("title", def.id);
            def.order = root.value("order", 100);
            def.luaOwnerMod = ownerMod;

            if (root.contains("sections") && root["sections"].is_array())
            {
                for (const auto& jSec : root["sections"])
                {
                    if (!jSec.is_object())
                    {
                        continue;
                    }
                    SectionDef sec{};
                    sec.title = jSec.value("title", def.title);
                    sec.collapsed = jSec.value("collapsed", false);

                    if (jSec.contains("items") && jSec["items"].is_array())
                    {
                        for (const auto& jItem : jSec["items"])
                        {
                            if (!jItem.is_object())
                            {
                                continue;
                            }
                            ItemDef item{};
                            item.luaOwnerMod = ownerMod;

                            const std::string typeStr = ToLowerAscii(jItem.value("type", std::string{"info"}));
                            if (typeStr == "toggle")
                            {
                                item.type = ItemType::Toggle;
                            }
                            else if (typeStr == "select")
                            {
                                item.type = ItemType::Select;
                            }
                            else if (typeStr == "slider")
                            {
                                item.type = ItemType::Slider;
                            }
                            else if (typeStr == "button")
                            {
                                item.type = ItemType::Button;
                            }
                            else if (typeStr == "keybind")
                            {
                                item.type = ItemType::Keybind;
                            }
                            else
                            {
                                item.type = ItemType::Info;
                            }

                            item.key = jItem.value("key", std::string{});
                            item.label = jItem.value("label", item.key);
                            item.valueText = jItem.value("value", std::string{});
                            item.locked = jItem.value("locked", false);
                            item.enabled = jItem.value("enabled", true);
                            item.luaCallbackRef = jItem.value("callbackId", -1);
                            item.luaPressCallbackRef = jItem.value("pressCallbackId", -1);

                            if (jItem.contains("options") && jItem["options"].is_array())
                            {
                                for (const auto& opt : jItem["options"])
                                {
                                    if (opt.is_string())
                                    {
                                        item.options.push_back(opt.get<std::string>());
                                    }
                                }
                            }
                            if (item.type == ItemType::Toggle && item.options.size() < 2)
                            {
                                item.options = {"开启", "关闭"};
                            }

                            if (item.type == ItemType::Slider)
                            {
                                item.minValue = jItem.value("min", 0.0);
                                item.maxValue = jItem.value("max", 100.0);
                                item.step = jItem.value("step", 1.0);
                                item.suffix = jItem.value("suffix", std::string{});
                                const bool stepIsInt = std::abs(item.step - std::round(item.step)) < 1e-6;
                                const bool boundsAreInt =
                                        std::abs(item.minValue - std::round(item.minValue)) < 1e-6 &&
                                        std::abs(item.maxValue - std::round(item.maxValue)) < 1e-6;
                                item.integerOnly = jItem.value("integer", stepIsInt && boundsAreInt);
                            }

                            if (jItem.contains("default"))
                            {
                                item.defaultValue = JsonToSettingValue(jItem["default"]);
                            }

                            sec.items.push_back(std::move(item));
                        }
                    }

                    def.sections.push_back(std::move(sec));
                }
            }

            const std::string registeredId = def.id;
            const bool ok = ConfigStore::Instance().RegisterMod(std::move(def));
            if (ok)
            {
                RC::Output::send<RC::LogLevel::Normal>(
                        STR("[ModManagerCore] Lua mod '{}' registered menu '{}'\n"),
                        Utf8::ToWide(ownerMod),
                        Utf8::ToWide(registeredId));
            }
            lua.set_bool(ok);
            return 1;
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Register JSON parse error from '{}': {}\n"),
                    Utf8::ToWide(ownerMod),
                    Utf8::ToWide(e.what()));
            lua.set_bool(false);
            return 1;
        }
    }

    auto LuaBridge::BridgeUnregister(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string modId(lua.get_string(1));
        lua.set_bool(ConfigStore::Instance().UnregisterMod(modId));
        return 1;
    }

    auto LuaBridge::BridgeGet(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 2 || !lua.is_string(1))
        {
            lua.set_nil();
            return 1;
        }
        const std::string modId(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_nil();
            return 1;
        }
        const std::string key(lua.get_string(1));

        auto val = ConfigStore::Instance().GetValue(modId, key);
        if (!val.has_value())
        {
            lua.set_nil();
            return 1;
        }
        PushSettingValue(lua, *val);
        return 1;
    }

    auto LuaBridge::BridgeSet(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 3 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string modId(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string key(lua.get_string(1));
        const SettingValue val = ReadSettingValue(lua);
        bool triggerCallback = false;
        if (lua.get_stack_size() >= 1 && lua.is_bool(1))
        {
            triggerCallback = lua.get_bool(1);
        }

        const bool ok = ConfigStore::Instance().SetValue(modId, key, val, triggerCallback, true);
        lua.set_bool(ok);
        return 1;
    }

    auto LuaBridge::BridgeSetInfo(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 3 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string modId(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string key(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string text(lua.get_string(1));

        lua.set_bool(ConfigStore::Instance().SetInfo(modId, key, text));
        return 1;
    }

    auto LuaBridge::BridgeSetEnabled(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 3 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string modId(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string key(lua.get_string(1));
        const bool enabled = (lua.get_stack_size() >= 1 && lua.is_bool(1)) ? lua.get_bool(1) : false;

        lua.set_bool(ConfigStore::Instance().SetEnabled(modId, key, enabled));
        return 1;
    }

    auto LuaBridge::BridgeReset(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string modId(lua.get_string(1));
        const bool trigger = (lua.get_stack_size() >= 1 && lua.is_bool(1)) ? lua.get_bool(1) : true;
        lua.set_bool(ConfigStore::Instance().ResetMod(modId, trigger));
        return 1;
    }

    auto LuaBridge::BridgeResetAll(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        const bool trigger = (lua.get_stack_size() >= 1 && lua.is_bool(1)) ? lua.get_bool(1) : true;
        lua.set_bool(ConfigStore::Instance().ResetAll(trigger));
        return 1;
    }

    auto LuaBridge::BridgeUiNotify(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string text(lua.get_string(1));
        std::string color{};
        if (lua.get_stack_size() >= 1 && lua.is_string(1))
        {
            color = std::string(lua.get_string(1));
        }
        int32_t colorIndex = 0;
        if (lua.get_stack_size() >= 1 && lua.is_number(1))
        {
            colorIndex = static_cast<int32_t>(lua.get_integer(1));
        }
        ShowNotify(text, color, colorIndex);
        lua.set_bool(true);
        return 1;
    }

    auto LuaBridge::BridgeUiAnnounce(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string text(lua.get_string(1));
        std::string color{};
        if (lua.get_stack_size() >= 1 && lua.is_string(1))
        {
            color = std::string(lua.get_string(1));
        }
        ShowAnnounce(text, color);
        lua.set_bool(true);
        return 1;
    }

    auto LuaBridge::BridgeUiItemAcquired(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_number(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const int32_t itemDefId = static_cast<int32_t>(lua.get_integer(1));
        int32_t count = 1;
        if (lua.get_stack_size() >= 1 && lua.is_number(1))
        {
            count = static_cast<int32_t>(lua.get_integer(1));
        }
        ShowItemAcquired(itemDefId, count);
        lua.set_bool(true);
        return 1;
    }

    auto LuaBridge::BridgeUiDialog(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 2 || !lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string ownerMod(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const std::string jsonStr(lua.get_string(1));

        try
        {
            const json root = json::parse(jsonStr);
            if (!root.is_object())
            {
                lua.set_bool(false);
                return 1;
            }
            ConfirmOptions opts{};
            opts.title = root.value("title", std::string{"提示"});
            opts.message = root.value("message", std::string{});
            opts.confirmText = root.value("confirmText", std::string{"确定"});
            opts.cancelText = root.value("cancelText", std::string{"取消"});
            opts.showCancel = root.value("showCancel", true);
            opts.luaOwnerMod = ownerMod;
            opts.luaConfirmRef = root.value("confirmCallbackId", -1);
            opts.luaCancelRef = root.value("cancelCallbackId", -1);
            ShowConfirm(std::move(opts));
            lua.set_bool(true);
            return 1;
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Dialog JSON parse error from '{}': {}\n"),
                    Utf8::ToWide(ownerMod),
                    Utf8::ToWide(e.what()));
            lua.set_bool(false);
            return 1;
        }
    }

    auto LuaBridge::BridgeGameSubscribe(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 3 || !lua.is_string(1))
        {
            lua.set_integer(0);
            return 1;
        }
        const std::string ownerMod(lua.get_string(1));
        if (!lua.is_string(1))
        {
            lua.set_integer(0);
            return 1;
        }
        const std::string eventName = ToLowerAscii(std::string(lua.get_string(1)));
        const int cbId = (lua.get_stack_size() >= 1 && lua.is_number(1)) ? static_cast<int>(lua.get_integer(1)) : -1;

        GameEventType type = GameEventType::Ready;
        if (eventName == "ready")
        {
            type = GameEventType::Ready;
        }
        else if (eventName == "mapchanged")
        {
            type = GameEventType::MapChanged;
        }
        else if (eventName == "sceneentered")
        {
            type = GameEventType::SceneEntered;
        }
        else if (eventName == "battlestart")
        {
            type = GameEventType::BattleStart;
        }
        else if (eventName == "battleend")
        {
            type = GameEventType::BattleEnd;
        }
        else if (eventName == "saveloaded")
        {
            type = GameEventType::SaveLoaded;
        }
        else
        {
            lua.set_integer(0);
            return 1;
        }

        const uint64_t subId = GameEventBus::Instance().SubscribeLua(type, ownerMod, cbId);
        lua.set_integer(static_cast<int64_t>(subId));
        return 1;
    }

    auto LuaBridge::BridgeGameUnsubscribe(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_number(1))
        {
            lua.set_bool(false);
            return 1;
        }
        const auto subId = static_cast<uint64_t>(lua.get_integer(1));
        lua.set_bool(GameEventBus::Instance().Unsubscribe(subId));
        return 1;
    }

    auto LuaBridge::BridgeGameGetState(const RC::LuaMadeSimple::Lua& lua) -> int
    {
        if (lua.get_stack_size() < 1 || !lua.is_string(1))
        {
            lua.set_nil();
            return 1;
        }
        const std::string field(lua.get_string(1));
        const auto snap = GameEventBus::Instance().GetStateSnapshot();

        if (field == "ready")
        {
            lua.set_bool(snap.ready);
        }
        else if (field == "currentMap")
        {
            lua.set_string(snap.currentMap.data(), snap.currentMap.size());
        }
        else if (field == "worldState")
        {
            lua.set_integer(snap.worldState);
        }
        else if (field == "isInScene")
        {
            lua.set_bool(snap.isInScene);
        }
        else if (field == "isFighting")
        {
            lua.set_bool(snap.isFighting);
        }
        else if (field == "canSafelyInteract")
        {
            lua.set_bool(snap.canSafelyInteract);
        }
        else
        {
            lua.set_nil();
        }
        return 1;
    }

    auto LuaBridge::DispatchGameEvent(const PendingGameEvent& ev) -> void
    {
        if (ev.luaCallbackRef <= 0 || ev.luaOwnerMod.empty())
        {
            return;
        }

        RC::LuaMadeSimple::Lua* targetLua = nullptr;
        {
            std::lock_guard lock{m_mutex};
            auto it = m_luaMods.find(ev.luaOwnerMod);
            if (it == m_luaMods.end())
            {
                return;
            }
            targetLua = it->second.hookLua ? it->second.hookLua : it->second.mainLua;
        }

        if (!targetLua)
        {
            return;
        }

        try
        {
            targetLua->prepare_function_call("__ModCore_InvokeGameEvent");
            targetLua->set_integer(ev.luaCallbackRef);
            targetLua->set_string(ev.arg1.data(), ev.arg1.size());
            targetLua->set_string(ev.arg2.data(), ev.arg2.size());
            targetLua->call_function(3, 0);
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Failed invoking game event in '{}': {}\n"),
                    Utf8::ToWide(ev.luaOwnerMod),
                    Utf8::ToWide(e.what()));
        }
    }

    auto LuaBridge::DispatchLuaCallback(const PendingCallback& cb) -> void
    {
        if (cb.luaCallbackRef <= 0 || cb.luaOwnerMod.empty())
        {
            return;
        }

        RC::LuaMadeSimple::Lua* targetLua = nullptr;
        {
            std::lock_guard lock{m_mutex};
            auto it = m_luaMods.find(cb.luaOwnerMod);
            if (it == m_luaMods.end())
            {
                return;
            }
            targetLua = it->second.hookLua ? it->second.hookLua : it->second.mainLua;
        }

        if (!targetLua)
        {
            return;
        }

        try
        {
            targetLua->prepare_function_call("__ModCore_InvokeCallback");
            targetLua->set_integer(cb.luaCallbackRef);
            targetLua->set_bool(cb.isClick);
            PushSettingValue(*targetLua, cb.value);
            targetLua->set_string(cb.key.data(), cb.key.size());
            targetLua->call_function(4, 0);
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Failed invoking Lua callback in '{}' ({}.{}): {}\n"),
                    Utf8::ToWide(cb.luaOwnerMod),
                    Utf8::ToWide(cb.modId),
                    Utf8::ToWide(cb.key),
                    Utf8::ToWide(e.what()));
        }
    }
} // namespace ModManagerCore
