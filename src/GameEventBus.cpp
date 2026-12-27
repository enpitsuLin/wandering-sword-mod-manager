#include "GameEventBus.hpp"
#include "UMGHelpers.hpp"
#include "Utf8Utils.hpp"

#include <DynamicOutput/DynamicOutput.hpp>

#include <algorithm>

namespace ModManagerCore
{
    using namespace RC::Unreal;

    namespace
    {
        auto ExtractMapNameFromWorld(UObject* world) -> std::string
        {
            if (!UMG::IsValid(world))
            {
                return {};
            }
            const std::string name = Utf8::FromWide(world->GetName());
            if (!name.empty() && name != "None")
            {
                return name;
            }
            return {};
        }

        auto FindGameInstance(UObject* world) -> UObject*
        {
            if (UMG::IsValid(world))
            {
                if (UObject* gi = UMG::GetObjectProp(world, L"OwningGameInstance"))
                {
                    return gi;
                }
            }
            UObject* gi = UObjectGlobals::FindFirstOf(STR("JHGameInstance"));
            return UMG::IsValid(gi) ? gi : nullptr;
        }
    } // namespace

    auto GameEventBus::Instance() -> GameEventBus&
    {
        static GameEventBus instance{};
        return instance;
    }

    auto GameEventBus::SubscribeCpp(GameEventType type, std::function<void(const std::string&, const std::string&)> callback) -> uint64_t
    {
        if (!callback)
        {
            return 0;
        }
        std::lock_guard lock{m_mutex};
        const uint64_t id = m_nextSubId++;
        Subscription sub{};
        sub.id = id;
        sub.type = type;
        sub.cppCallback = std::move(callback);
        m_subscriptions.push_back(sub);

        // If game is already ready, immediately enqueue a Ready notification for late subscribers
        if (type == GameEventType::Ready && m_state.ready)
        {
            PendingGameEvent ev{};
            ev.type = GameEventType::Ready;
            ev.arg1 = m_state.currentMap;
            ev.cppCallback = sub.cppCallback;
            m_pendingEvents.push_back(std::move(ev));
        }
        return id;
    }

    auto GameEventBus::SubscribeLua(GameEventType type, const std::string& luaOwnerMod, int luaCallbackRef) -> uint64_t
    {
        if (luaOwnerMod.empty() || luaCallbackRef <= 0)
        {
            return 0;
        }
        std::lock_guard lock{m_mutex};
        const uint64_t id = m_nextSubId++;
        Subscription sub{};
        sub.id = id;
        sub.type = type;
        sub.luaOwnerMod = luaOwnerMod;
        sub.luaCallbackRef = luaCallbackRef;
        m_subscriptions.push_back(sub);

        if (type == GameEventType::Ready && m_state.ready)
        {
            PendingGameEvent ev{};
            ev.type = GameEventType::Ready;
            ev.arg1 = m_state.currentMap;
            ev.luaOwnerMod = luaOwnerMod;
            ev.luaCallbackRef = luaCallbackRef;
            m_pendingEvents.push_back(std::move(ev));
        }
        return id;
    }

    auto GameEventBus::Unsubscribe(uint64_t subId) -> bool
    {
        std::lock_guard lock{m_mutex};
        const auto removed = std::erase_if(m_subscriptions, [&](const Subscription& s) { return s.id == subId; });
        return removed > 0;
    }

    auto GameEventBus::UnsubscribeAllForLuaMod(const std::string& luaOwnerMod) -> void
    {
        std::lock_guard lock{m_mutex};
        std::erase_if(m_subscriptions, [&](const Subscription& s) { return s.luaOwnerMod == luaOwnerMod; });
        std::erase_if(m_pendingEvents, [&](const PendingGameEvent& ev) { return ev.luaOwnerMod == luaOwnerMod; });
    }

    auto GameEventBus::GetStateSnapshot() const -> GameStateSnapshot
    {
        std::lock_guard lock{m_mutex};
        return m_state;
    }

    auto GameEventBus::EmitLocked(GameEventType type, const std::string& arg1, const std::string& arg2) -> void
    {
        for (const auto& sub : m_subscriptions)
        {
            if (sub.type != type)
            {
                continue;
            }
            PendingGameEvent ev{};
            ev.type = type;
            ev.arg1 = arg1;
            ev.arg2 = arg2;
            ev.cppCallback = sub.cppCallback;
            ev.luaOwnerMod = sub.luaOwnerMod;
            ev.luaCallbackRef = sub.luaCallbackRef;
            m_pendingEvents.push_back(std::move(ev));
        }
    }

    auto GameEventBus::Emit(GameEventType type, const std::string& arg1, const std::string& arg2) -> void
    {
        std::lock_guard lock{m_mutex};
        EmitLocked(type, arg1, arg2);
    }

    auto GameEventBus::DrainPendingEvents() -> std::vector<PendingGameEvent>
    {
        std::lock_guard lock{m_mutex};
        std::vector<PendingGameEvent> drained{};
        drained.swap(m_pendingEvents);
        return drained;
    }

    auto GameEventBus::OnEngineTick() -> void
    {
        UObject* pc = UMG::GetPlayerController();
        UObject* world = UMG::GetWorld(pc);
        UObject* gi = FindGameInstance(world);

        const std::string mapName = ExtractMapNameFromWorld(world);
        const int32_t worldState = gi ? static_cast<int32_t>(UMG::GetUint8Prop(gi, L"WorldStateType", 0)) : 0;
        const bool isFighting = gi ? UMG::GetBoolProp(gi, L"bIsFighting", false) : false;
        const bool disableMove = gi ? UMG::GetBoolProp(gi, L"bDisableInputMove", false) : false;
        const bool mapOpening = gi ? UMG::GetBoolProp(gi, L"bWorldMapOpening", false) : false;
        const bool isInScene = (worldState == 1);
        const bool canSafelyInteract = isInScene && !disableMove && !isFighting && !mapOpening;

        bool nowReady = m_wasReady;
        if (!nowReady && pc && world)
        {
            UObject* mgrLib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/JH.Default__ManagerFuncLib"));
            UObject* npcLib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/JH.Default__NPCFuncLib"));
            UObject* envLib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/JH.Default__EnvironmentFuncLib"));
            if (UMG::IsValid(mgrLib) && UMG::IsValid(npcLib) && UMG::IsValid(envLib))
            {
                nowReady = true;
            }
        }

        const bool readyEdge = nowReady && !m_wasReady;
        const bool mapChanged = !mapName.empty() && mapName != m_lastMap;
        const std::string oldMap = m_lastMap;
        const bool battleStartEdge = isFighting && !m_wasFighting;
        const bool battleEndEdge = !isFighting && m_wasFighting;

        m_wasReady = nowReady;
        m_wasFighting = isFighting;
        if (!mapName.empty())
        {
            m_lastMap = mapName;
        }

        {
            std::lock_guard lock{m_mutex};
            m_state.ready = nowReady;
            if (!mapName.empty())
            {
                m_state.currentMap = mapName;
            }
            m_state.worldState = worldState;
            m_state.isInScene = isInScene;
            m_state.isFighting = isFighting;
            m_state.canSafelyInteract = canSafelyInteract;

            if (readyEdge)
            {
                RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] GameEventBus ready (map: {})\n"), Utf8::ToWide(m_state.currentMap));
                EmitLocked(GameEventType::Ready, m_state.currentMap, {});
            }
            if (mapChanged)
            {
                RC::Output::send<RC::LogLevel::Normal>(
                        STR("[ModManagerCore] Map changed: {} -> {}\n"),
                        Utf8::ToWide(oldMap.empty() ? "(none)" : oldMap),
                        Utf8::ToWide(mapName));
                EmitLocked(GameEventType::MapChanged, mapName, oldMap);
            }
            if (battleStartEdge)
            {
                EmitLocked(GameEventType::BattleStart, m_state.currentMap, {});
            }
            if (battleEndEdge)
            {
                EmitLocked(GameEventType::BattleEnd, m_state.currentMap, {});
            }
        }
    }

    auto GameEventBus::OnProcessEventPost(UObject* context, UFunction* function) -> void
    {
        if (!context || !function)
        {
            return;
        }

        static const FName sceneAnimEndName(STR("HandleShowSceneMapAnimalEnd"), FNAME_Add);
        static const FName clientRestartName(STR("ClientRestart"), FNAME_Add);

        const FName fnName = function->GetNamePrivate();
        if (fnName == sceneAnimEndName)
        {
            const std::string mapName = GetStateSnapshot().currentMap;
            Emit(GameEventType::SceneEntered, mapName);
            return;
        }

        if (fnName == clientRestartName)
        {
            if (UClass* cls = context->GetClassPrivate(); UMG::IsValid(cls))
            {
                const auto clsName = cls->GetName();
                if (clsName.contains(STR("PlayerController")))
                {
                    const std::string mapName = GetStateSnapshot().currentMap;
                    Emit(GameEventType::SaveLoaded, mapName);
                }
            }
        }
    }

    // Exported C++ API
    MODMANAGERCORE_API auto GetGameState() -> GameStateSnapshot
    {
        return GameEventBus::Instance().GetStateSnapshot();
    }

    MODMANAGERCORE_API auto SubscribeGameEvent(GameEventType type, std::function<void(const std::string&, const std::string&)> callback) -> uint64_t
    {
        return GameEventBus::Instance().SubscribeCpp(type, std::move(callback));
    }

    MODMANAGERCORE_API auto UnsubscribeGameEvent(uint64_t subscriptionId) -> bool
    {
        return GameEventBus::Instance().Unsubscribe(subscriptionId);
    }
} // namespace ModManagerCore
