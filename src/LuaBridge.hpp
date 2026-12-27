#pragma once

#include "ConfigStore.hpp"

#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <String/StringType.hpp>

#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace ModManagerCore
{
    class LuaBridge
    {
      public:
        static auto Instance() -> LuaBridge&;

        auto OnLuaStart(RC::StringViewType modName,
                        RC::LuaMadeSimple::Lua& lua,
                        RC::LuaMadeSimple::Lua& mainLua,
                        RC::LuaMadeSimple::Lua& asyncLua,
                        RC::LuaMadeSimple::Lua* hookLua) -> void;

        auto OnLuaStop(RC::StringViewType modName,
                       RC::LuaMadeSimple::Lua& lua,
                       RC::LuaMadeSimple::Lua& mainLua,
                       RC::LuaMadeSimple::Lua& asyncLua,
                       RC::LuaMadeSimple::Lua* hookLua) -> void;

        // Must be called on the GameThread
        auto DispatchLuaCallback(const PendingCallback& cb) -> void;

      private:
        struct LuaModBinding
        {
            lua_State* mainState{nullptr};
            lua_State* hookState{nullptr};
            std::vector<int> callbackRefs{};
        };

        LuaBridge() = default;

        auto InstallGlobalTable(lua_State* L, const std::string& ownerMod) -> void;
        auto ReleaseRefsLocked(lua_State* L, const std::vector<int>& refs) -> void;

        static auto LuaRegister(lua_State* L) -> int;
        static auto LuaUnregister(lua_State* L) -> int;
        static auto LuaGet(lua_State* L) -> int;
        static auto LuaSet(lua_State* L) -> int;
        static auto LuaSetInfo(lua_State* L) -> int;
        static auto LuaSetEnabled(lua_State* L) -> int;

        static auto PushSettingValue(lua_State* L, const SettingValue& val) -> void;
        static auto ReadSettingValue(lua_State* L, int index) -> SettingValue;

      private:
        std::mutex m_mutex{};
        std::unordered_map<std::string, LuaModBinding> m_luaMods{};
    };
} // namespace ModManagerCore
