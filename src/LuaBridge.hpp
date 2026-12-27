#pragma once

#include "ConfigStore.hpp"
#include "GameEventBus.hpp"

#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <String/StringType.hpp>

#include <mutex>
#include <string>
#include <unordered_map>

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
        auto DispatchGameEvent(const PendingGameEvent& ev) -> void;

      private:
        struct LuaModBinding
        {
            RC::LuaMadeSimple::Lua* mainLua{nullptr};
            RC::LuaMadeSimple::Lua* hookLua{nullptr};
        };

        LuaBridge() = default;

        static auto InstallModuleLoader(const RC::LuaMadeSimple::Lua& lua, const std::string& ownerMod) -> void;

        static auto BridgeRegisterJson(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeUnregister(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeGet(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeSet(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeSetInfo(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeSetEnabled(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeReset(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeResetAll(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeUiNotify(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeUiAnnounce(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeUiItemAcquired(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeUiDialog(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeGameSubscribe(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeGameUnsubscribe(const RC::LuaMadeSimple::Lua& lua) -> int;
        static auto BridgeGameGetState(const RC::LuaMadeSimple::Lua& lua) -> int;

        static auto PushSettingValue(const RC::LuaMadeSimple::Lua& lua, const SettingValue& val) -> void;
        static auto ReadSettingValue(const RC::LuaMadeSimple::Lua& lua) -> SettingValue;

      private:
        std::mutex m_mutex{};
        std::unordered_map<std::string, LuaModBinding> m_luaMods{};
    };
} // namespace ModManagerCore
