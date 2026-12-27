#include "ConfigStore.hpp"
#include "KeybindRegistry.hpp"
#include "Utf8Utils.hpp"

#include <DynamicOutput/DynamicOutput.hpp>
#include <nlohmann/json.hpp>

#include <algorithm>
#include <cmath>
#include <fstream>

namespace ModManagerCore
{
    using nlohmann::json;

    auto ConfigStore::Instance() -> ConfigStore&
    {
        static ConfigStore instance{};
        return instance;
    }

    auto ConfigStore::SetBaseDirectory(const std::filesystem::path& modRootDir) -> void
    {
        std::lock_guard lock{m_mutex};
        m_baseDir = modRootDir;
        std::error_code ec{};
        std::filesystem::create_directories(GetConfigsDirectory(), ec);
    }

    auto ConfigStore::GetBaseDirectory() const -> std::filesystem::path
    {
        std::lock_guard lock{m_mutex};
        return m_baseDir;
    }

    auto ConfigStore::GetConfigsDirectory() const -> std::filesystem::path
    {
        std::lock_guard lock{m_mutex};
        return m_baseDir / L"configs";
    }

    auto ConfigStore::GetAssetsDirectory() const -> std::filesystem::path
    {
        std::lock_guard lock{m_mutex};
        return m_baseDir / L"assets";
    }

    auto ConfigStore::SanitizeFileName(const std::string& raw) -> std::string
    {
        std::string out{};
        out.reserve(raw.size());
        for (const unsigned char ch : raw)
        {
            if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-' || ch == '.')
            {
                out.push_back(static_cast<char>(ch));
            }
            else
            {
                out.push_back('_');
            }
        }
        return out.empty() ? "unknown_mod" : out;
    }

    auto ConfigStore::DefaultValueForItem(const ItemDef& def) -> SettingValue
    {
        switch (def.type)
        {
        case ItemType::Toggle:
            if (const auto* b = std::get_if<bool>(&def.defaultValue))
            {
                return *b;
            }
            return false;

        case ItemType::Select:
            if (const auto* s = std::get_if<std::string>(&def.defaultValue))
            {
                if (!def.options.empty() && std::find(def.options.begin(), def.options.end(), *s) != def.options.end())
                {
                    return *s;
                }
            }
            if (const auto* idx = std::get_if<int64_t>(&def.defaultValue))
            {
                if (*idx >= 0 && static_cast<size_t>(*idx) < def.options.size())
                {
                    return def.options[static_cast<size_t>(*idx)];
                }
            }
            if (!def.options.empty())
            {
                return def.options.front();
            }
            return std::string{};

        case ItemType::Slider:
        {
            double val = def.minValue;
            if (const auto* d = std::get_if<double>(&def.defaultValue))
            {
                val = *d;
            }
            else if (const auto* i = std::get_if<int64_t>(&def.defaultValue))
            {
                val = static_cast<double>(*i);
            }
            return NormalizeValueForItem(def, val);
        }

        case ItemType::Keybind:
            if (const auto* s = std::get_if<std::string>(&def.defaultValue))
            {
                return Keybinds::NormalizeKeyName(*s);
            }
            return std::string{};

        case ItemType::Button:
        case ItemType::Info:
        default:
            return std::monostate{};
        }
    }

    auto ConfigStore::NormalizeValueForItem(const ItemDef& def, const SettingValue& raw) -> SettingValue
    {
        switch (def.type)
        {
        case ItemType::Toggle:
            if (const auto* b = std::get_if<bool>(&raw))
            {
                return *b;
            }
            if (const auto* i = std::get_if<int64_t>(&raw))
            {
                return *i != 0;
            }
            if (const auto* d = std::get_if<double>(&raw))
            {
                return std::abs(*d) > 1e-6;
            }
            return DefaultValueForItem(def);

        case ItemType::Select:
            if (const auto* s = std::get_if<std::string>(&raw))
            {
                if (def.options.empty() || std::find(def.options.begin(), def.options.end(), *s) != def.options.end())
                {
                    return *s;
                }
            }
            if (const auto* i = std::get_if<int64_t>(&raw))
            {
                if (*i >= 0 && static_cast<size_t>(*i) < def.options.size())
                {
                    return def.options[static_cast<size_t>(*i)];
                }
            }
            if (const auto* d = std::get_if<double>(&raw))
            {
                const auto idx = static_cast<int64_t>(std::llround(*d));
                if (idx >= 0 && static_cast<size_t>(idx) < def.options.size())
                {
                    return def.options[static_cast<size_t>(idx)];
                }
            }
            return DefaultValueForItem(def);

        case ItemType::Slider:
        {
            double val = def.minValue;
            if (const auto* d = std::get_if<double>(&raw))
            {
                val = *d;
            }
            else if (const auto* i = std::get_if<int64_t>(&raw))
            {
                val = static_cast<double>(*i);
            }
            else
            {
                return DefaultValueForItem(def);
            }

            const double lo = std::min(def.minValue, def.maxValue);
            const double hi = std::max(def.minValue, def.maxValue);
            val = std::clamp(val, lo, hi);

            if (def.step > 1e-9)
            {
                val = lo + std::round((val - lo) / def.step) * def.step;
                val = std::clamp(val, lo, hi);
            }

            if (def.integerOnly)
            {
                return static_cast<int64_t>(std::llround(val));
            }
            return val;
        }

        case ItemType::Keybind:
            if (const auto* s = std::get_if<std::string>(&raw))
            {
                return Keybinds::NormalizeKeyName(*s);
            }
            return std::string{};

        case ItemType::Button:
        case ItemType::Info:
        default:
            return std::monostate{};
        }
    }

    auto ConfigStore::ValuesEqual(const SettingValue& lhs, const SettingValue& rhs) -> bool
    {
        if (lhs.index() != rhs.index())
        {
            return false;
        }
        if (std::holds_alternative<std::monostate>(lhs))
        {
            return true;
        }
        if (const auto* lb = std::get_if<bool>(&lhs))
        {
            return *lb == std::get<bool>(rhs);
        }
        if (const auto* li = std::get_if<int64_t>(&lhs))
        {
            return *li == std::get<int64_t>(rhs);
        }
        if (const auto* ld = std::get_if<double>(&lhs))
        {
            return std::abs(*ld - std::get<double>(rhs)) < 1e-6;
        }
        if (const auto* ls = std::get_if<std::string>(&lhs))
        {
            return *ls == std::get<std::string>(rhs);
        }
        return false;
    }

    auto ConfigStore::RegisterMod(ModDef def) -> bool
    {
        if (def.id.empty())
        {
            return false;
        }

        std::lock_guard lock{m_mutex};

        RuntimeModState state{};
        state.id = std::move(def.id);
        state.title = def.title.empty() ? state.id : std::move(def.title);
        state.order = def.order;
        state.luaOwnerMod = std::move(def.luaOwnerMod);

        for (auto& secDef : def.sections)
        {
            RuntimeSectionState secState{};
            secState.title = secDef.title.empty() ? state.title : std::move(secDef.title);
            secState.collapsed = secDef.collapsed;
            for (auto& itemDef : secDef.items)
            {
                RuntimeItemState itemState{};
                itemState.enabled = itemDef.enabled;
                itemState.infoText = itemDef.valueText;
                itemState.value = DefaultValueForItem(itemDef);
                itemState.def = std::move(itemDef);
                secState.items.push_back(std::move(itemState));
            }
            state.sections.push_back(std::move(secState));
        }

        LoadModConfigLocked(state);
        m_mods[state.id] = std::move(state);
        m_structureVersion.fetch_add(1, std::memory_order_release);
        m_valueVersion.fetch_add(1, std::memory_order_release);
        return true;
    }

    auto ConfigStore::UnregisterMod(const std::string& modId) -> bool
    {
        std::lock_guard lock{m_mutex};
        const auto erased = m_mods.erase(modId);
        if (erased > 0)
        {
            m_structureVersion.fetch_add(1, std::memory_order_release);
            m_valueVersion.fetch_add(1, std::memory_order_release);
            return true;
        }
        return false;
    }

    auto ConfigStore::UnregisterModsByLuaOwner(const std::string& luaOwnerMod) -> std::vector<int>
    {
        std::vector<int> releasedRefs{};
        std::lock_guard lock{m_mutex};

        bool anyRemoved = false;
        for (auto it = m_mods.begin(); it != m_mods.end();)
        {
            if (it->second.luaOwnerMod == luaOwnerMod)
            {
                for (const auto& sec : it->second.sections)
                {
                    for (const auto& item : sec.items)
                    {
                        if (item.def.luaCallbackRef >= 0)
                        {
                            releasedRefs.push_back(item.def.luaCallbackRef);
                        }
                    }
                }
                it = m_mods.erase(it);
                anyRemoved = true;
            }
            else
            {
                ++it;
            }
        }

        // Drop any queued callbacks and dialogs targeting this stopping Lua mod
        std::erase_if(m_pendingCallbacks, [&](const PendingCallback& cb) { return cb.luaOwnerMod == luaOwnerMod; });
        std::erase_if(m_pendingUiCommands, [&](const UiCommand& cmd) {
            return cmd.type == UiCommandType::Dialog && cmd.dialog.luaOwnerMod == luaOwnerMod;
        });

        if (anyRemoved)
        {
            m_structureVersion.fetch_add(1, std::memory_order_release);
            m_valueVersion.fetch_add(1, std::memory_order_release);
        }
        return releasedRefs;
    }

    auto ConfigStore::FindItemMutable(const std::string& modId, const std::string& key) -> RuntimeItemState*
    {
        auto modIt = m_mods.find(modId);
        if (modIt == m_mods.end())
        {
            return nullptr;
        }
        for (auto& sec : modIt->second.sections)
        {
            for (auto& item : sec.items)
            {
                if (item.def.key == key)
                {
                    return &item;
                }
            }
        }
        return nullptr;
    }

    auto ConfigStore::FindItemConst(const std::string& modId, const std::string& key) const -> const RuntimeItemState*
    {
        auto modIt = m_mods.find(modId);
        if (modIt == m_mods.end())
        {
            return nullptr;
        }
        for (const auto& sec : modIt->second.sections)
        {
            for (const auto& item : sec.items)
            {
                if (item.def.key == key)
                {
                    return &item;
                }
            }
        }
        return nullptr;
    }

    auto ConfigStore::GetValue(const std::string& modId, const std::string& key) const -> std::optional<SettingValue>
    {
        std::lock_guard lock{m_mutex};
        const auto* item = FindItemConst(modId, key);
        if (!item)
        {
            return std::nullopt;
        }
        if (item->def.type == ItemType::Info)
        {
            return item->infoText;
        }
        return item->value;
    }

    auto ConfigStore::SetValue(const std::string& modId, const std::string& key, const SettingValue& value, bool triggerCallback, bool saveToDisk) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto modIt = m_mods.find(modId);
        if (modIt == m_mods.end())
        {
            return false;
        }

        RuntimeItemState* target = FindItemMutable(modId, key);
        if (!target)
        {
            return false;
        }
        if (target->def.type == ItemType::Button || target->def.type == ItemType::Info)
        {
            return false;
        }

        SettingValue normalized = NormalizeValueForItem(target->def, value);
        const bool changed = !ValuesEqual(target->value, normalized);
        target->value = normalized;

        if (changed)
        {
            m_valueVersion.fetch_add(1, std::memory_order_release);
            if (saveToDisk)
            {
                SaveModConfigLocked(modIt->second);
            }
        }

        if (triggerCallback && (target->def.onChange || target->def.luaCallbackRef >= 0))
        {
            PendingCallback cb{};
            cb.modId = modId;
            cb.key = key;
            cb.isClick = false;
            cb.value = target->value;
            cb.cppOnChange = target->def.onChange;
            cb.luaOwnerMod = target->def.luaOwnerMod;
            cb.luaCallbackRef = target->def.luaCallbackRef;
            m_pendingCallbacks.push_back(std::move(cb));
        }
        return true;
    }

    auto ConfigStore::SetInfo(const std::string& modId, const std::string& key, const std::string& text) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto* target = FindItemMutable(modId, key);
        if (!target)
        {
            return false;
        }
        if (target->infoText != text)
        {
            target->infoText = text;
            m_valueVersion.fetch_add(1, std::memory_order_release);
        }
        return true;
    }

    auto ConfigStore::SetEnabled(const std::string& modId, const std::string& key, bool enabled) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto* target = FindItemMutable(modId, key);
        if (!target)
        {
            return false;
        }
        if (target->enabled != enabled)
        {
            target->enabled = enabled;
            m_valueVersion.fetch_add(1, std::memory_order_release);
        }
        return true;
    }

    auto ConfigStore::TriggerButtonClick(const std::string& modId, const std::string& key) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto* target = FindItemMutable(modId, key);
        if (!target || target->def.type != ItemType::Button || !target->enabled)
        {
            return false;
        }

        if (target->def.onClick || target->def.luaCallbackRef >= 0)
        {
            PendingCallback cb{};
            cb.modId = modId;
            cb.key = key;
            cb.isClick = true;
            cb.cppOnClick = target->def.onClick;
            cb.luaOwnerMod = target->def.luaOwnerMod;
            cb.luaCallbackRef = target->def.luaCallbackRef;
            m_pendingCallbacks.push_back(std::move(cb));
        }
        return true;
    }

    auto ConfigStore::TriggerKeybindPress(const std::string& modId, const std::string& key) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto* target = FindItemMutable(modId, key);
        if (!target || target->def.type != ItemType::Keybind || !target->enabled)
        {
            return false;
        }

        if (target->def.onPress || target->def.luaPressCallbackRef > 0)
        {
            PendingCallback cb{};
            cb.modId = modId;
            cb.key = key;
            cb.isClick = true;
            cb.cppOnClick = target->def.onPress;
            cb.luaOwnerMod = target->def.luaOwnerMod;
            cb.luaCallbackRef = target->def.luaPressCallbackRef;
            m_pendingCallbacks.push_back(std::move(cb));
        }
        return true;
    }

    auto ConfigStore::ResetMod(const std::string& modId, bool triggerCallbacks) -> bool
    {
        std::lock_guard lock{m_mutex};
        auto modIt = m_mods.find(modId);
        if (modIt == m_mods.end())
        {
            return false;
        }

        auto& mod = modIt->second;
        bool anyChanged = false;
        for (auto& sec : mod.sections)
        {
            for (auto& item : sec.items)
            {
                if (item.def.type == ItemType::Button || item.def.type == ItemType::Info)
                {
                    continue;
                }
                const SettingValue defVal = DefaultValueForItem(item.def);
                const bool valChanged = !ValuesEqual(item.value, defVal);
                const bool enChanged = (item.enabled != item.def.enabled);
                item.value = defVal;
                item.enabled = item.def.enabled;

                if (valChanged || enChanged)
                {
                    anyChanged = true;
                }
                if (triggerCallbacks && (item.def.onChange || item.def.luaCallbackRef > 0))
                {
                    PendingCallback cb{};
                    cb.modId = mod.id;
                    cb.key = item.def.key;
                    cb.isClick = false;
                    cb.value = item.value;
                    cb.cppOnChange = item.def.onChange;
                    cb.luaOwnerMod = item.def.luaOwnerMod;
                    cb.luaCallbackRef = item.def.luaCallbackRef;
                    m_pendingCallbacks.push_back(std::move(cb));
                }
            }
        }

        if (anyChanged)
        {
            m_valueVersion.fetch_add(1, std::memory_order_release);
            SaveModConfigLocked(mod);
        }
        return true;
    }

    auto ConfigStore::ResetAll(bool triggerCallbacks) -> bool
    {
        std::lock_guard lock{m_mutex};
        bool ok = false;
        for (const auto& [modId, _] : m_mods)
        {
            if (ResetMod(modId, triggerCallbacks))
            {
                ok = true;
            }
        }
        return ok;
    }

    auto ConfigStore::EnqueueUiCommand(UiCommand cmd) -> void
    {
        std::lock_guard lock{m_mutex};
        m_pendingUiCommands.push_back(std::move(cmd));
    }

    auto ConfigStore::EnqueueCallback(PendingCallback cb) -> void
    {
        std::lock_guard lock{m_mutex};
        m_pendingCallbacks.push_back(std::move(cb));
    }

    auto ConfigStore::DrainUiCommands() -> std::vector<UiCommand>
    {
        std::lock_guard lock{m_mutex};
        std::vector<UiCommand> drained{};
        drained.swap(m_pendingUiCommands);
        return drained;
    }

    auto ConfigStore::GetSnapshot() const -> std::vector<RuntimeModState>
    {
        std::lock_guard lock{m_mutex};
        std::vector<RuntimeModState> result{};
        result.reserve(m_mods.size());
        for (const auto& [_, mod] : m_mods)
        {
            result.push_back(mod);
        }
        std::sort(result.begin(), result.end(), [](const RuntimeModState& a, const RuntimeModState& b) {
            if (a.order != b.order)
            {
                return a.order < b.order;
            }
            return a.id < b.id;
        });
        return result;
    }

    auto ConfigStore::DrainPendingCallbacks() -> std::vector<PendingCallback>
    {
        std::lock_guard lock{m_mutex};
        std::vector<PendingCallback> drained{};
        drained.swap(m_pendingCallbacks);
        return drained;
    }

    auto ConfigStore::LoadModConfigLocked(RuntimeModState& mod) -> void
    {
        if (m_baseDir.empty())
        {
            return;
        }

        const auto filePath = m_baseDir / L"configs" / Utf8::ToWide(SanitizeFileName(mod.id) + ".json");
        std::error_code ec{};
        if (!std::filesystem::exists(filePath, ec))
        {
            return;
        }

        try
        {
            std::ifstream in{filePath};
            if (!in.is_open())
            {
                return;
            }
            json root = json::parse(in);
            if (!root.is_object())
            {
                return;
            }

            for (auto& sec : mod.sections)
            {
                for (auto& item : sec.items)
                {
                    if (item.def.key.empty() || !root.contains(item.def.key))
                    {
                        continue;
                    }
                    const auto& jv = root[item.def.key];
                    if (item.def.type == ItemType::Toggle && jv.is_boolean())
                    {
                        item.value = NormalizeValueForItem(item.def, jv.get<bool>());
                    }
                    else if (item.def.type == ItemType::Select && jv.is_string())
                    {
                        item.value = NormalizeValueForItem(item.def, jv.get<std::string>());
                    }
                    else if (item.def.type == ItemType::Select && jv.is_number_integer())
                    {
                        item.value = NormalizeValueForItem(item.def, jv.get<int64_t>());
                    }
                    else if (item.def.type == ItemType::Slider && jv.is_number())
                    {
                        item.value = NormalizeValueForItem(item.def, jv.get<double>());
                    }
                    else if (item.def.type == ItemType::Keybind && jv.is_string())
                    {
                        item.value = NormalizeValueForItem(item.def, jv.get<std::string>());
                    }
                }
            }
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Warning>(STR("[ModManagerCore] Failed to load config for {}: {}\n"), Utf8::ToWide(mod.id), Utf8::ToWide(e.what()));
        }
    }

    auto ConfigStore::SaveModConfigLocked(const RuntimeModState& mod) const -> void
    {
        if (m_baseDir.empty())
        {
            return;
        }

        try
        {
            const auto configsDir = m_baseDir / L"configs";
            std::error_code ec{};
            std::filesystem::create_directories(configsDir, ec);

            json root = json::object();
            for (const auto& sec : mod.sections)
            {
                for (const auto& item : sec.items)
                {
                    if (item.def.key.empty())
                    {
                        continue;
                    }
                    if (const auto* b = std::get_if<bool>(&item.value))
                    {
                        root[item.def.key] = *b;
                    }
                    else if (const auto* i = std::get_if<int64_t>(&item.value))
                    {
                        root[item.def.key] = *i;
                    }
                    else if (const auto* d = std::get_if<double>(&item.value))
                    {
                        root[item.def.key] = *d;
                    }
                    else if (const auto* s = std::get_if<std::string>(&item.value))
                    {
                        root[item.def.key] = *s;
                    }
                }
            }

            const auto filePath = configsDir / Utf8::ToWide(SanitizeFileName(mod.id) + ".json");
            const auto tempPath = filePath.wstring() + L".tmp";
            {
                std::ofstream out{tempPath, std::ios::binary | std::ios::trunc};
                if (!out.is_open())
                {
                    return;
                }
                const auto dumped = root.dump(2);
                out.write(dumped.data(), static_cast<std::streamsize>(dumped.size()));
            }
            std::filesystem::rename(tempPath, filePath, ec);
            if (ec)
            {
                std::filesystem::copy_file(tempPath, filePath, std::filesystem::copy_options::overwrite_existing, ec);
                std::filesystem::remove(tempPath, ec);
            }
        }
        catch (const std::exception& e)
        {
            RC::Output::send<RC::LogLevel::Warning>(STR("[ModManagerCore] Failed to save config for {}: {}\n"), Utf8::ToWide(mod.id), Utf8::ToWide(e.what()));
        }
    }

    // Exported C++ API forwarding to ConfigStore
    MODMANAGERCORE_API auto RegisterMod(ModDef def) -> bool
    {
        return ConfigStore::Instance().RegisterMod(std::move(def));
    }

    MODMANAGERCORE_API auto UnregisterMod(const std::string& modId) -> bool
    {
        return ConfigStore::Instance().UnregisterMod(modId);
    }

    MODMANAGERCORE_API auto GetValue(const std::string& modId, const std::string& key) -> std::optional<SettingValue>
    {
        return ConfigStore::Instance().GetValue(modId, key);
    }

    MODMANAGERCORE_API auto SetValue(const std::string& modId, const std::string& key, const SettingValue& value, bool triggerCallback) -> bool
    {
        return ConfigStore::Instance().SetValue(modId, key, value, triggerCallback, true);
    }

    MODMANAGERCORE_API auto SetInfo(const std::string& modId, const std::string& key, const std::string& text) -> bool
    {
        return ConfigStore::Instance().SetInfo(modId, key, text);
    }

    MODMANAGERCORE_API auto SetEnabled(const std::string& modId, const std::string& key, bool enabled) -> bool
    {
        return ConfigStore::Instance().SetEnabled(modId, key, enabled);
    }

    MODMANAGERCORE_API auto ResetMod(const std::string& modId, bool triggerCallbacks) -> bool
    {
        return ConfigStore::Instance().ResetMod(modId, triggerCallbacks);
    }

    MODMANAGERCORE_API auto ResetAll(bool triggerCallbacks) -> bool
    {
        return ConfigStore::Instance().ResetAll(triggerCallbacks);
    }

    MODMANAGERCORE_API auto ShowNotify(const std::string& text, const std::string& color, int32_t colorIndex) -> void
    {
        UiCommand cmd{};
        cmd.type = UiCommandType::Notify;
        cmd.text = text;
        cmd.color = color;
        cmd.intArg1 = colorIndex;
        ConfigStore::Instance().EnqueueUiCommand(std::move(cmd));
    }

    MODMANAGERCORE_API auto ShowAnnounce(const std::string& text, const std::string& color) -> void
    {
        UiCommand cmd{};
        cmd.type = UiCommandType::Announce;
        cmd.text = text;
        cmd.color = color;
        ConfigStore::Instance().EnqueueUiCommand(std::move(cmd));
    }

    MODMANAGERCORE_API auto ShowItemAcquired(int32_t itemDefId, int32_t count) -> void
    {
        UiCommand cmd{};
        cmd.type = UiCommandType::ItemAcquired;
        cmd.intArg1 = itemDefId;
        cmd.intArg2 = count;
        ConfigStore::Instance().EnqueueUiCommand(std::move(cmd));
    }

    MODMANAGERCORE_API auto ShowAlert(const std::string& title, const std::string& message, std::function<void()> onClose) -> void
    {
        UiCommand cmd{};
        cmd.type = UiCommandType::Dialog;
        cmd.dialog.title = title;
        cmd.dialog.message = message;
        cmd.dialog.confirmText = "确定";
        cmd.dialog.showCancel = false;
        cmd.dialog.onConfirm = std::move(onClose);
        ConfigStore::Instance().EnqueueUiCommand(std::move(cmd));
    }

    MODMANAGERCORE_API auto ShowConfirm(ConfirmOptions options) -> void
    {
        UiCommand cmd{};
        cmd.type = UiCommandType::Dialog;
        cmd.dialog = std::move(options);
        ConfigStore::Instance().EnqueueUiCommand(std::move(cmd));
    }
} // namespace ModManagerCore
