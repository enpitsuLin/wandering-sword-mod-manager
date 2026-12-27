#pragma once

#include <ModManagerCore/PublicAPI.hpp>

#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <vector>

#pragma warning(disable : 4005)
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/UObject.hpp>
#pragma warning(default : 4005)

namespace ModManagerCore
{
    struct PendingGameEvent
    {
        GameEventType type{GameEventType::Ready};
        std::string arg1{};
        std::string arg2{};
        std::function<void(const std::string&, const std::string&)> cppCallback{};
        std::string luaOwnerMod{};
        int luaCallbackRef{-1};
    };

    class GameEventBus
    {
      public:
        static auto Instance() -> GameEventBus&;

        // Subscription management (thread-safe)
        auto SubscribeCpp(GameEventType type, std::function<void(const std::string&, const std::string&)> callback) -> uint64_t;
        auto SubscribeLua(GameEventType type, const std::string& luaOwnerMod, int luaCallbackRef) -> uint64_t;
        auto Unsubscribe(uint64_t subId) -> bool;
        auto UnsubscribeAllForLuaMod(const std::string& luaOwnerMod) -> void;

        // Cached read-only state snapshot (thread-safe, O(1))
        auto GetStateSnapshot() const -> GameStateSnapshot;

        // Engine hooks driven on GameThread by SettingsMenuInjector
        auto OnEngineTick() -> void;
        auto OnProcessEventPost(RC::Unreal::UObject* context, RC::Unreal::UFunction* function) -> void;

        auto DrainPendingEvents() -> std::vector<PendingGameEvent>;

      private:
        struct Subscription
        {
            uint64_t id{0};
            GameEventType type{GameEventType::Ready};
            std::function<void(const std::string&, const std::string&)> cppCallback{};
            std::string luaOwnerMod{};
            int luaCallbackRef{-1};
        };

        GameEventBus() = default;

        auto EmitLocked(GameEventType type, const std::string& arg1, const std::string& arg2) -> void;
        auto Emit(GameEventType type, const std::string& arg1, const std::string& arg2 = {}) -> void;

      private:
        mutable std::mutex m_mutex{};
        uint64_t m_nextSubId{1};
        std::vector<Subscription> m_subscriptions{};
        std::vector<PendingGameEvent> m_pendingEvents{};
        GameStateSnapshot m_state{};

        // GameThread-only tracking
        bool m_wasReady{false};
        bool m_wasFighting{false};
        std::string m_lastMap{};
    };
} // namespace ModManagerCore
