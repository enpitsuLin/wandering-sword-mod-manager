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
        std::vector<ItemDef> items{};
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

    // Public C++ API for other UE4SS C++ mods sharing the same process.
    MODMANAGERCORE_API auto RegisterMod(ModDef def) -> bool;
    MODMANAGERCORE_API auto UnregisterMod(const std::string& modId) -> bool;
    MODMANAGERCORE_API auto GetValue(const std::string& modId, const std::string& key) -> std::optional<SettingValue>;
    MODMANAGERCORE_API auto SetValue(const std::string& modId, const std::string& key, const SettingValue& value, bool triggerCallback = false) -> bool;
    MODMANAGERCORE_API auto SetInfo(const std::string& modId, const std::string& key, const std::string& text) -> bool;
    MODMANAGERCORE_API auto SetEnabled(const std::string& modId, const std::string& key, bool enabled) -> bool;
} // namespace ModManagerCore
