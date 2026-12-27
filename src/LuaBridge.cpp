#include "LuaBridge.hpp"
#include "Utf8Utils.hpp"

#include <DynamicOutput/DynamicOutput.hpp>

#include <algorithm>
#include <cctype>
#include <cmath>

namespace ModManagerCore
{
    namespace
    {
        auto ToLowerAscii(std::string s) -> std::string
        {
            std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            return s;
        }

        auto GetOptionalStringField(lua_State* L, int tableIndex, const char* field, const std::string& fallback = {}) -> std::string
        {
            lua_getfield(L, tableIndex, field);
            std::string result = fallback;
            if (lua_isstring(L, -1))
            {
                size_t len = 0;
                const char* str = lua_tolstring(L, -1, &len);
                if (str)
                {
                    result.assign(str, len);
                }
            }
            lua_pop(L, 1);
            return result;
        }

        auto GetOptionalBoolField(lua_State* L, int tableIndex, const char* field, bool fallback) -> bool
        {
            lua_getfield(L, tableIndex, field);
            bool result = fallback;
            if (lua_isboolean(L, -1))
            {
                result = lua_toboolean(L, -1) != 0;
            }
            lua_pop(L, 1);
            return result;
        }

        auto GetOptionalNumberField(lua_State* L, int tableIndex, const char* field, double fallback) -> double
        {
            lua_getfield(L, tableIndex, field);
            double result = fallback;
            if (lua_isnumber(L, -1))
            {
                result = static_cast<double>(lua_tonumber(L, -1));
            }
            lua_pop(L, 1);
            return result;
        }

        auto GetOwnerModFromUpvalue(lua_State* L) -> std::string
        {
            if (lua_isstring(L, lua_upvalueindex(1)))
            {
                size_t len = 0;
                const char* str = lua_tolstring(L, lua_upvalueindex(1), &len);
                if (str)
                {
                    return std::string(str, len);
                }
            }
            return {};
        }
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
        lua_State* mainL = mainLua.get_lua_state() ? mainLua.get_lua_state() : lua.get_lua_state();
        lua_State* hookL = (hookLua && hookLua->get_lua_state()) ? hookLua->get_lua_state() : mainL;

        if (!mainL)
        {
            return;
        }

        {
            std::lock_guard lock{m_mutex};
            auto& binding = m_luaMods[ownerMod];
            binding.mainState = mainL;
            binding.hookState = hookL;
        }

        // Inject global `ModMenu` table into the mod's shared global environment (_G)
        InstallGlobalTable(mainL, ownerMod);
    }

    auto LuaBridge::OnLuaStop(RC::StringViewType modName,
                              RC::LuaMadeSimple::Lua& lua,
                              RC::LuaMadeSimple::Lua& mainLua,
                              RC::LuaMadeSimple::Lua& /*asyncLua*/,
                              RC::LuaMadeSimple::Lua* /*hookLua*/) -> void
    {
        const std::string ownerMod = Utf8::FromWide(modName);
        auto storeRefs = ConfigStore::Instance().UnregisterModsByLuaOwner(ownerMod);

        lua_State* stateToUnref = mainLua.get_lua_state() ? mainLua.get_lua_state() : lua.get_lua_state();

        std::lock_guard lock{m_mutex};
        auto it = m_luaMods.find(ownerMod);
        if (it != m_luaMods.end())
        {
            if (!stateToUnref)
            {
                stateToUnref = it->second.mainState;
            }
            ReleaseRefsLocked(stateToUnref, it->second.callbackRefs);
            m_luaMods.erase(it);
        }
        else
        {
            ReleaseRefsLocked(stateToUnref, storeRefs);
        }
    }

    auto LuaBridge::ReleaseRefsLocked(lua_State* L, const std::vector<int>& refs) -> void
    {
        if (!L)
        {
            return;
        }
        for (const int ref : refs)
        {
            if (ref != LUA_NOREF && ref != LUA_REFNIL && ref >= 0)
            {
                luaL_unref(L, LUA_REGISTRYINDEX, ref);
            }
        }
    }

    auto LuaBridge::InstallGlobalTable(lua_State* L, const std::string& ownerMod) -> void
    {
        lua_createtable(L, 0, 7);

        auto registerMethod = [&](const char* name, lua_CFunction fn) {
            lua_pushlstring(L, ownerMod.data(), ownerMod.size());
            lua_pushcclosure(L, fn, 1);
            lua_setfield(L, -2, name);
        };

        registerMethod("Register", &LuaBridge::LuaRegister);
        registerMethod("Unregister", &LuaBridge::LuaUnregister);
        registerMethod("Get", &LuaBridge::LuaGet);
        registerMethod("Set", &LuaBridge::LuaSet);
        registerMethod("SetInfo", &LuaBridge::LuaSetInfo);
        registerMethod("SetEnabled", &LuaBridge::LuaSetEnabled);

        lua_pushstring(L, "1.0.0");
        lua_setfield(L, -2, "Version");

        lua_setglobal(L, "ModMenu");
    }

    auto LuaBridge::PushSettingValue(lua_State* L, const SettingValue& val) -> void
    {
        if (const auto* b = std::get_if<bool>(&val))
        {
            lua_pushboolean(L, *b ? 1 : 0);
        }
        else if (const auto* i = std::get_if<int64_t>(&val))
        {
            lua_pushinteger(L, static_cast<lua_Integer>(*i));
        }
        else if (const auto* d = std::get_if<double>(&val))
        {
            lua_pushnumber(L, static_cast<lua_Number>(*d));
        }
        else if (const auto* s = std::get_if<std::string>(&val))
        {
            lua_pushlstring(L, s->data(), s->size());
        }
        else
        {
            lua_pushnil(L);
        }
    }

    auto LuaBridge::ReadSettingValue(lua_State* L, int index) -> SettingValue
    {
        const int type = lua_type(L, index);
        if (type == LUA_TBOOLEAN)
        {
            return lua_toboolean(L, index) != 0;
        }
        if (type == LUA_TNUMBER)
        {
            if (lua_isinteger(L, index))
            {
                return static_cast<int64_t>(lua_tointeger(L, index));
            }
            return static_cast<double>(lua_tonumber(L, index));
        }
        if (type == LUA_TSTRING)
        {
            size_t len = 0;
            const char* str = lua_tolstring(L, index, &len);
            return str ? std::string(str, len) : std::string{};
        }
        return std::monostate{};
    }

    auto LuaBridge::LuaRegister(lua_State* L) -> int
    {
        if (!lua_istable(L, 1))
        {
            lua_pushboolean(L, 0);
            return 1;
        }

        const std::string ownerMod = GetOwnerModFromUpvalue(L);
        std::vector<int> newRefs{};

        ModDef def{};
        def.id = GetOptionalStringField(L, 1, "id");
        if (def.id.empty())
        {
            def.id = ownerMod;
        }
        def.title = GetOptionalStringField(L, 1, "title", def.id);
        def.order = static_cast<int32_t>(std::llround(GetOptionalNumberField(L, 1, "order", 100.0)));
        def.luaOwnerMod = ownerMod;

        lua_getfield(L, 1, "sections");
        if (lua_istable(L, -1))
        {
            const int sectionsIdx = lua_absindex(L, -1);
            const lua_Integer sectionCount = luaL_len(L, sectionsIdx);
            for (lua_Integer s = 1; s <= sectionCount; ++s)
            {
                lua_rawgeti(L, sectionsIdx, s);
                if (lua_istable(L, -1))
                {
                    const int secIdx = lua_absindex(L, -1);
                    SectionDef sec{};
                    sec.title = GetOptionalStringField(L, secIdx, "title", def.title);

                    lua_getfield(L, secIdx, "items");
                    if (lua_istable(L, -1))
                    {
                        const int itemsIdx = lua_absindex(L, -1);
                        const lua_Integer itemCount = luaL_len(L, itemsIdx);
                        for (lua_Integer k = 1; k <= itemCount; ++k)
                        {
                            lua_rawgeti(L, itemsIdx, k);
                            if (lua_istable(L, -1))
                            {
                                const int itemIdx = lua_absindex(L, -1);
                                ItemDef item{};
                                item.luaOwnerMod = ownerMod;

                                const std::string typeStr = ToLowerAscii(GetOptionalStringField(L, itemIdx, "type", "info"));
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
                                else
                                {
                                    item.type = ItemType::Info;
                                }

                                item.key = GetOptionalStringField(L, itemIdx, "key");
                                item.label = GetOptionalStringField(L, itemIdx, "label", item.key);
                                item.valueText = GetOptionalStringField(L, itemIdx, "value");
                                item.locked = GetOptionalBoolField(L, itemIdx, "locked", false);
                                item.enabled = GetOptionalBoolField(L, itemIdx, "enabled", true);

                                if (item.type == ItemType::Toggle || item.type == ItemType::Select)
                                {
                                    lua_getfield(L, itemIdx, "options");
                                    if (lua_istable(L, -1))
                                    {
                                        const int optsIdx = lua_absindex(L, -1);
                                        const lua_Integer optCount = luaL_len(L, optsIdx);
                                        for (lua_Integer o = 1; o <= optCount; ++o)
                                        {
                                            lua_rawgeti(L, optsIdx, o);
                                            if (lua_isstring(L, -1))
                                            {
                                                size_t len = 0;
                                                const char* str = lua_tolstring(L, -1, &len);
                                                if (str)
                                                {
                                                    item.options.emplace_back(str, len);
                                                }
                                            }
                                            lua_pop(L, 1);
                                        }
                                    }
                                    lua_pop(L, 1);
                                }

                                if (item.type == ItemType::Toggle && item.options.size() < 2)
                                {
                                    item.options = {"开启", "关闭"};
                                }

                                if (item.type == ItemType::Slider)
                                {
                                    item.minValue = GetOptionalNumberField(L, itemIdx, "min", 0.0);
                                    item.maxValue = GetOptionalNumberField(L, itemIdx, "max", 100.0);
                                    item.step = GetOptionalNumberField(L, itemIdx, "step", 1.0);
                                    const bool stepIsInt = std::abs(item.step - std::round(item.step)) < 1e-6;
                                    const bool boundsAreInt =
                                            std::abs(item.minValue - std::round(item.minValue)) < 1e-6 &&
                                            std::abs(item.maxValue - std::round(item.maxValue)) < 1e-6;
                                    item.integerOnly = GetOptionalBoolField(L, itemIdx, "integer", stepIsInt && boundsAreInt);
                                }

                                lua_getfield(L, itemIdx, "default");
                                item.defaultValue = ReadSettingValue(L, -1);
                                lua_pop(L, 1);

                                const char* cbField = (item.type == ItemType::Button) ? "onClick" : "onChange";
                                lua_getfield(L, itemIdx, cbField);
                                if (lua_isfunction(L, -1))
                                {
                                    const int ref = luaL_ref(L, LUA_REGISTRYINDEX);
                                    item.luaCallbackRef = ref;
                                    newRefs.push_back(ref);
                                }
                                else
                                {
                                    lua_pop(L, 1);
                                }

                                sec.items.push_back(std::move(item));
                            }
                            lua_pop(L, 1);
                        }
                    }
                    lua_pop(L, 1);

                    def.sections.push_back(std::move(sec));
                }
                lua_pop(L, 1);
            }
        }
        lua_pop(L, 1);

        const std::string registeredId = def.id;
        const bool ok = ConfigStore::Instance().RegisterMod(std::move(def));
        if (ok)
        {
            std::lock_guard lock{Instance().m_mutex};
            auto& binding = Instance().m_luaMods[ownerMod];
            binding.callbackRefs.insert(binding.callbackRefs.end(), newRefs.begin(), newRefs.end());
            RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Lua mod '{}' registered menu '{}'\n"), Utf8::ToWide(ownerMod), Utf8::ToWide(registeredId));
        }
        else
        {
            std::lock_guard lock{Instance().m_mutex};
            Instance().ReleaseRefsLocked(L, newRefs);
        }

        lua_pushboolean(L, ok ? 1 : 0);
        return 1;
    }

    auto LuaBridge::LuaUnregister(lua_State* L) -> int
    {
        if (!lua_isstring(L, 1))
        {
            lua_pushboolean(L, 0);
            return 1;
        }
        size_t len = 0;
        const char* id = lua_tolstring(L, 1, &len);
        const bool ok = ConfigStore::Instance().UnregisterMod(std::string(id, len));
        lua_pushboolean(L, ok ? 1 : 0);
        return 1;
    }

    auto LuaBridge::LuaGet(lua_State* L) -> int
    {
        if (!lua_isstring(L, 1) || !lua_isstring(L, 2))
        {
            lua_pushnil(L);
            return 1;
        }
        size_t modLen = 0;
        size_t keyLen = 0;
        const char* modId = lua_tolstring(L, 1, &modLen);
        const char* key = lua_tolstring(L, 2, &keyLen);

        auto val = ConfigStore::Instance().GetValue(std::string(modId, modLen), std::string(key, keyLen));
        if (!val.has_value())
        {
            lua_pushnil(L);
            return 1;
        }
        PushSettingValue(L, *val);
        return 1;
    }

    auto LuaBridge::LuaSet(lua_State* L) -> int
    {
        if (!lua_isstring(L, 1) || !lua_isstring(L, 2))
        {
            lua_pushboolean(L, 0);
            return 1;
        }
        size_t modLen = 0;
        size_t keyLen = 0;
        const char* modId = lua_tolstring(L, 1, &modLen);
        const char* key = lua_tolstring(L, 2, &keyLen);
        const SettingValue val = ReadSettingValue(L, 3);
        const bool triggerCallback = lua_gettop(L) >= 4 && lua_toboolean(L, 4) != 0;

        const bool ok = ConfigStore::Instance().SetValue(std::string(modId, modLen), std::string(key, keyLen), val, triggerCallback, true);
        lua_pushboolean(L, ok ? 1 : 0);
        return 1;
    }

    auto LuaBridge::LuaSetInfo(lua_State* L) -> int
    {
        if (!lua_isstring(L, 1) || !lua_isstring(L, 2) || !lua_isstring(L, 3))
        {
            lua_pushboolean(L, 0);
            return 1;
        }
        size_t modLen = 0;
        size_t keyLen = 0;
        size_t textLen = 0;
        const char* modId = lua_tolstring(L, 1, &modLen);
        const char* key = lua_tolstring(L, 2, &keyLen);
        const char* text = lua_tolstring(L, 3, &textLen);

        const bool ok = ConfigStore::Instance().SetInfo(std::string(modId, modLen), std::string(key, keyLen), std::string(text, textLen));
        lua_pushboolean(L, ok ? 1 : 0);
        return 1;
    }

    auto LuaBridge::LuaSetEnabled(lua_State* L) -> int
    {
        if (!lua_isstring(L, 1) || !lua_isstring(L, 2))
        {
            lua_pushboolean(L, 0);
            return 1;
        }
        size_t modLen = 0;
        size_t keyLen = 0;
        const char* modId = lua_tolstring(L, 1, &modLen);
        const char* key = lua_tolstring(L, 2, &keyLen);
        const bool enabled = lua_toboolean(L, 3) != 0;

        const bool ok = ConfigStore::Instance().SetEnabled(std::string(modId, modLen), std::string(key, keyLen), enabled);
        lua_pushboolean(L, ok ? 1 : 0);
        return 1;
    }

    auto LuaBridge::DispatchLuaCallback(const PendingCallback& cb) -> void
    {
        if (cb.luaCallbackRef < 0 || cb.luaOwnerMod.empty())
        {
            return;
        }

        lua_State* targetState = nullptr;
        {
            std::lock_guard lock{m_mutex};
            auto it = m_luaMods.find(cb.luaOwnerMod);
            if (it == m_luaMods.end())
            {
                return;
            }
            targetState = it->second.hookState ? it->second.hookState : it->second.mainState;
        }

        if (!targetState)
        {
            return;
        }

        const int stackTop = lua_gettop(targetState);
        lua_rawgeti(targetState, LUA_REGISTRYINDEX, cb.luaCallbackRef);
        if (!lua_isfunction(targetState, -1))
        {
            lua_settop(targetState, stackTop);
            return;
        }

        int argCount = 0;
        if (cb.isClick)
        {
            lua_pushlstring(targetState, cb.key.data(), cb.key.size());
            argCount = 1;
        }
        else
        {
            PushSettingValue(targetState, cb.value);
            lua_pushlstring(targetState, cb.key.data(), cb.key.size());
            argCount = 2;
        }

        const int status = lua_pcall(targetState, argCount, 0, 0);
        if (status != LUA_OK)
        {
            const char* err = lua_tostring(targetState, -1);
            RC::Output::send<RC::LogLevel::Error>(
                    STR("[ModManagerCore] Lua callback error in '{}' ({}.{}): {}\n"),
                    Utf8::ToWide(cb.luaOwnerMod),
                    Utf8::ToWide(cb.modId),
                    Utf8::ToWide(cb.key),
                    Utf8::ToWide(err ? err : "unknown error"));
        }

        lua_settop(targetState, stackTop);
    }
} // namespace ModManagerCore
