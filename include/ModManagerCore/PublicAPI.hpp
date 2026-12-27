#pragma once

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <variant>
#include <vector>

#ifdef MODMANAGERCORE_EXPORTS
#define MODMANAGERCORE_API __declspec(dllexport)
#else
#define MODMANAGERCORE_API __declspec(dllimport)
#endif

namespace ModManagerCore
{
    using SettingValue = std::variant<std::monostate, bool, int64_t, double, std::string>;

    enum class ItemType : uint8_t
    {
        Toggle,
        Select,
        Slider,
        Button,
        Info,
        Keybind,
    };

    struct ItemDef
    {
        ItemType type{ItemType::Info};
        std::string key{};
        std::string label{};
        std::string valueText{};

        // Toggle / Select
        std::vector<std::string> options{};
        bool locked{false};

        // Slider
        double minValue{0.0};
        double maxValue{100.0};
        double step{1.0};
        bool integerOnly{true};
        std::string suffix{};

        // Initial default & runtime state
        SettingValue defaultValue{};
        bool enabled{true};

        // Native C++ callbacks (invoked on the GameThread)
        std::function<void(const SettingValue&)> onChange{};
        std::function<void()> onClick{};
        std::function<void()> onPress{};

        // Internal Lua callback metadata (<= 0 means none)
        std::string luaOwnerMod{};
        int luaCallbackRef{-1};
        int luaPressCallbackRef{-1};
    };

    struct SectionDef
    {
        std::string title{};
        bool collapsed{false};
        std::vector<ItemDef> items{};
    };

    struct ConfirmOptions
    {
        std::string title{};
        std::string message{};
        std::string confirmText{"确定"};
        std::string cancelText{"取消"};
        bool showCancel{true};
        std::function<void()> onConfirm{};
        std::function<void()> onCancel{};
        std::string luaOwnerMod{};
        int luaConfirmRef{-1};
        int luaCancelRef{-1};
    };

    struct ModDef
    {
        std::string id{};
        std::string title{};
        int32_t order{100};
        std::vector<SectionDef> sections{};

        // Optional: Lua mod name that registered this schema (for automatic cleanup on hot-reload)
        std::string luaOwnerMod{};
    };

    enum class GameEventType : uint8_t
    {
        Ready,
        MapChanged,
        SceneEntered,
        BattleStart,
        BattleEnd,
        SaveLoaded,
    };

    struct GameStateSnapshot
    {
        bool ready{false};
        std::string currentMap{};
        int32_t worldState{0};
        bool isInScene{false};
        bool isFighting{false};
        bool canSafelyInteract{false};
    };

    // Public C++ API for other UE4SS C++ mods sharing the same process.
    MODMANAGERCORE_API auto RegisterMod(ModDef def) -> bool;
    MODMANAGERCORE_API auto UnregisterMod(const std::string& modId) -> bool;
    MODMANAGERCORE_API auto GetValue(const std::string& modId, const std::string& key) -> std::optional<SettingValue>;
    MODMANAGERCORE_API auto SetValue(const std::string& modId, const std::string& key, const SettingValue& value, bool triggerCallback = false) -> bool;
    MODMANAGERCORE_API auto SetInfo(const std::string& modId, const std::string& key, const std::string& text) -> bool;
    MODMANAGERCORE_API auto SetEnabled(const std::string& modId, const std::string& key, bool enabled) -> bool;
    MODMANAGERCORE_API auto ResetMod(const std::string& modId, bool triggerCallbacks = true) -> bool;
    MODMANAGERCORE_API auto ResetAll(bool triggerCallbacks = true) -> bool;

    // Native UI API (thread-safe, executed on the GameThread)
    // `color` accepts semantic names ("white", "gold", "green", "red", "orange", "cyan", "blue", "purple") or "#RRGGBB"/"#RRGGBBAA".
    // Inline color tags are also supported inside `text`, e.g. "已恢复<color=green>气血</color>与<color=#FFD700>精力</color>".
    MODMANAGERCORE_API auto ShowNotify(const std::string& text, const std::string& color = {}, int32_t colorIndex = 0) -> void;
    MODMANAGERCORE_API auto ShowAnnounce(const std::string& text, const std::string& color = {}) -> void;
    MODMANAGERCORE_API auto ShowItemAcquired(int32_t itemDefId, int32_t count = 1) -> void;
    MODMANAGERCORE_API auto ShowAlert(const std::string& title, const std::string& message, std::function<void()> onClose = {}) -> void;
    MODMANAGERCORE_API auto ShowConfirm(ConfirmOptions options) -> void;

    // Game lifecycle events & cached read-only state
    MODMANAGERCORE_API auto GetGameState() -> GameStateSnapshot;
    MODMANAGERCORE_API auto SubscribeGameEvent(GameEventType type, std::function<void(const std::string&, const std::string&)> callback) -> uint64_t;
    MODMANAGERCORE_API auto UnsubscribeGameEvent(uint64_t subscriptionId) -> bool;
} // namespace ModManagerCore
