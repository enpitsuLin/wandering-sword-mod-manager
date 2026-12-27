#pragma once

#include <ModManagerCore/PublicAPI.hpp>

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace ModManagerCore
{
    struct RuntimeItemState
    {
        ItemDef def{};
        SettingValue value{};
        std::string infoText{};
        bool enabled{true};
    };

    struct RuntimeSectionState
    {
        std::string title{};
        bool collapsed{false};
        std::vector<RuntimeItemState> items{};
    };

    struct RuntimeModState
    {
        std::string id{};
        std::string title{};
        int32_t order{100};
        std::string luaOwnerMod{};
        std::vector<RuntimeSectionState> sections{};
    };

    struct PendingCallback
    {
        std::string modId{};
        std::string key{};
        bool isClick{false};
        SettingValue value{};
        std::function<void(const SettingValue&)> cppOnChange{};
        std::function<void()> cppOnClick{};
        std::string luaOwnerMod{};
        int luaCallbackRef{-2};
    };

    enum class UiCommandType : uint8_t
    {
        Notify,
        Announce,
        ItemAcquired,
        Dialog,
    };

    struct UiCommand
    {
        UiCommandType type{UiCommandType::Notify};
        std::string text{};
        std::string color{};
        int32_t intArg1{0};
        int32_t intArg2{1};
        ConfirmOptions dialog{};
    };

    class ConfigStore
    {
      public:
        static auto Instance() -> ConfigStore&;

        auto SetBaseDirectory(const std::filesystem::path& modRootDir) -> void;
        auto GetBaseDirectory() const -> std::filesystem::path;
        auto GetConfigsDirectory() const -> std::filesystem::path;
        auto GetAssetsDirectory() const -> std::filesystem::path;

        auto RegisterMod(ModDef def) -> bool;
        auto UnregisterMod(const std::string& modId) -> bool;
        auto UnregisterModsByLuaOwner(const std::string& luaOwnerMod) -> std::vector<int>;

        auto GetValue(const std::string& modId, const std::string& key) const -> std::optional<SettingValue>;
        auto SetValue(const std::string& modId, const std::string& key, const SettingValue& value, bool triggerCallback, bool saveToDisk = true) -> bool;
        auto SetInfo(const std::string& modId, const std::string& key, const std::string& text) -> bool;
        auto SetEnabled(const std::string& modId, const std::string& key, bool enabled) -> bool;
        auto TriggerButtonClick(const std::string& modId, const std::string& key) -> bool;
        auto TriggerKeybindPress(const std::string& modId, const std::string& key) -> bool;
        auto ResetMod(const std::string& modId, bool triggerCallbacks = true) -> bool;
        auto ResetAll(bool triggerCallbacks = true) -> bool;

        auto EnqueueUiCommand(UiCommand cmd) -> void;
        auto EnqueueCallback(PendingCallback cb) -> void;
        auto DrainUiCommands() -> std::vector<UiCommand>;

        auto GetSnapshot() const -> std::vector<RuntimeModState>;
        auto DrainPendingCallbacks() -> std::vector<PendingCallback>;

        auto GetStructureVersion() const -> uint64_t { return m_structureVersion.load(std::memory_order_acquire); }
        auto GetValueVersion() const -> uint64_t { return m_valueVersion.load(std::memory_order_acquire); }

      private:
        ConfigStore() = default;

        static auto SanitizeFileName(const std::string& raw) -> std::string;
        static auto NormalizeValueForItem(const ItemDef& def, const SettingValue& raw) -> SettingValue;
        static auto DefaultValueForItem(const ItemDef& def) -> SettingValue;
        static auto ValuesEqual(const SettingValue& lhs, const SettingValue& rhs) -> bool;

        auto FindItemMutable(const std::string& modId, const std::string& key) -> RuntimeItemState*;
        auto FindItemConst(const std::string& modId, const std::string& key) const -> const RuntimeItemState*;
        auto LoadModConfigLocked(RuntimeModState& mod) -> void;
        auto SaveModConfigLocked(const RuntimeModState& mod) const -> void;

      private:
        mutable std::recursive_mutex m_mutex{};
        std::filesystem::path m_baseDir{};
        std::unordered_map<std::string, RuntimeModState> m_mods{};
        std::vector<PendingCallback> m_pendingCallbacks{};
        std::vector<UiCommand> m_pendingUiCommands{};
        std::atomic<uint64_t> m_structureVersion{1};
        std::atomic<uint64_t> m_valueVersion{1};
    };
} // namespace ModManagerCore
