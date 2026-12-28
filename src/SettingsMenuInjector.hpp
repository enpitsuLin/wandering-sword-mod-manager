#pragma once

#include "ConfigStore.hpp"

#include <array>
#include <cstdint>
#include <deque>
#include <functional>
#include <string>
#include <unordered_map>
#include <vector>

#pragma warning(disable : 4005)
#include <Unreal/FWeakObjectPtr.hpp>
#include <Unreal/Hooks.hpp>
#pragma warning(default : 4005)

namespace ModManagerCore
{
    class SettingsMenuInjector
    {
      public:
        static auto Instance() -> SettingsMenuInjector&;

        auto InstallHooks() -> void;
        auto UninstallHooks() -> void;

      private:
        SettingsMenuInjector() = default;

        struct BoundControl
        {
            std::string modId{};
            std::string key{};
            ItemType type{ItemType::Info};

            RC::Unreal::FWeakObjectPtr rowWidget{};
            RC::Unreal::FWeakObjectPtr interactiveWidget{}; // CB_Main / VolumeSlider / BPCMP_JHBtn_T1
            RC::Unreal::FWeakObjectPtr valueTextWidget{};   // TXT_CurrentValue / status two-text

            // Cached config parameters for fast GameThread polling
            std::vector<std::string> options{};
            double minValue{0.0};
            double maxValue{100.0};
            double step{1.0};
            bool integerOnly{true};
            std::string suffix{};

            int32_t lastComboIndex{-1};
            float lastSliderNorm{-1.0f};
            std::string lastKeybindValue{};
            bool lastKeybindEnabled{true};
            bool lastKeybindHovered{false};
            bool lastFocused{false};
            bool sectionCollapsed{false};
        };

        struct InjectedViewState
        {
            RC::Unreal::FWeakObjectPtr configView{};
            RC::Unreal::FWeakObjectPtr ownerVM{};
            RC::Unreal::FWeakObjectPtr visualTabBtn{};
            RC::Unreal::FWeakObjectPtr modHitBtn{};
            RC::Unreal::FWeakObjectPtr modPageRoot{};
            RC::Unreal::FWeakObjectPtr modRevertBtn{};
            bool isModTabActive{false};
            bool wasViewVisible{false};
            bool wasModBtnHovered{false};
            bool wasModBtnFocused{false};
            bool focusInModContent{false};
            bool anyModComboOpen{false};
            bool prevConfirmDown{false};
            bool confirmEdgeThisTick{false};
            bool prevCancelDown{false};
            bool explicitExitRequested{false};
            bool reopenToModTabPending{false};
            bool pendingFocusModTab{false};
            uint64_t cancelReturnGuardUntilTick{0};
            std::array<bool, 6> wasOrigTabHovered{false, false, false, false, false, false};
            std::array<bool, 6> wasOrigTabFocused{false, false, false, false, false, false};
            uint64_t builtStructureVersion{0};
            uint64_t syncedValueVersion{0};

            // Separate persistent tab proxies from per-rebuild page control proxies
            std::vector<RC::Unreal::FWeakObjectPtr> tabProxyObjects{};
            std::vector<RC::Unreal::FWeakObjectPtr> pageProxyObjects{};
            std::vector<BoundControl> controls{};
        };

        struct CachedHotkey
        {
            std::string modId{};
            std::string key{};
            uint16_t vk{0};
            bool enabled{false};
        };

        struct ActiveDialogState
        {
            RC::Unreal::FWeakObjectPtr dialogWidget{};
            RC::Unreal::FWeakObjectPtr confirmBtn{};
            RC::Unreal::FWeakObjectPtr cancelBtn{};
            std::vector<RC::Unreal::FWeakObjectPtr> proxyObjects{};
            bool restoreCursorOnClose{false};
            ConfirmOptions options{};
        };

        auto OnEngineTick() -> void;
        auto OnProcessEventPre(RC::Unreal::UObject* context, RC::Unreal::UFunction* function, void* params) -> bool;
        auto OnProcessEventPost(RC::Unreal::UObject* context, RC::Unreal::UFunction* function, void* params) -> void;

        auto ProcessUiCommands() -> void;
        auto OpenDialog(ConfirmOptions options) -> void;
        auto CloseActiveDialog(bool confirmed) -> void;
        auto PollActiveDialog() -> void;

        auto InjectIntoConfigView(RC::Unreal::UObject* configView) -> InjectedViewState*;
        auto RebuildModPage(InjectedViewState& state, RC::Unreal::UObject* configView, RC::Unreal::UObject* playerController) -> void;
        auto SyncValuesToWidgets(InjectedViewState& state) -> void;
        auto PollActiveControls(InjectedViewState& state, RC::Unreal::UObject* configView) -> void;
        auto ReconcileTabFocusState(InjectedViewState& state, RC::Unreal::UObject* configView) -> void;
        auto UpdateGamepadNavigation(InjectedViewState& state, RC::Unreal::UObject* configView) -> void;
        auto FocusFirstModControl(InjectedViewState& state, RC::Unreal::UObject* configView) -> bool;
        auto ReturnFocusToModTab(InjectedViewState& state, RC::Unreal::UObject* configView, const wchar_t* reason) -> bool;
        auto IsFocusInsideModContent(const InjectedViewState& state, RC::Unreal::UObject* playerController) const -> bool;

        auto StartKeybindCapture(const std::string& modId, const std::string& key) -> void;
        auto CancelKeybindCapture() -> void;
        auto PollKeybindCapture(bool anyModTabActive) -> void;
        auto PollGlobalHotkeys(bool anyConfigVisible) -> void;
        auto ApplyKeybindVisualState(const BoundControl& ctrl, bool enabled, const std::string& keyName, bool isEditing, bool isHovered) -> void;

        auto ApplyModTabVisuals(RC::Unreal::UObject* visualTab, RC::Unreal::UObject* worldContext) -> void;
        auto SetModTabActive(InjectedViewState& state, bool isActive) -> void;
        auto ActivateModTab(InjectedViewState& state, RC::Unreal::UObject* configView, const wchar_t* reason) -> void;
        auto RestoreOriginalTab(InjectedViewState& state, RC::Unreal::UObject* configView, RC::Unreal::UObject* origBtn, const wchar_t* reason) -> void;

        auto BindButtonProxy(RC::Unreal::UObject* uButton,
                             std::wstring_view delegateName,
                             RC::Unreal::UObject* owner,
                             std::vector<RC::Unreal::FWeakObjectPtr>& proxyBucket,
                             std::function<void()> callback,
                             bool clearExisting,
                             bool allowFocus = true) -> bool;

        auto ClearProxyBucket(std::vector<RC::Unreal::FWeakObjectPtr>& bucket) -> void;
        auto ClearViewProxies(InjectedViewState& state) -> void;
        auto LoadModTabIcon(RC::Unreal::UObject* worldContext) -> RC::Unreal::UObject*;
        auto FindStateForOriginalTabBtn(RC::Unreal::UObject* tabBtn) -> InjectedViewState*;

        static auto FormatSliderValue(const BoundControl& ctrl, double value) -> std::wstring;
        static auto FormatSliderValue(const ItemDef& def, double value) -> std::wstring;
        static auto SettingToDouble(const SettingValue& val, double fallback) -> double;
        static auto SettingToComboIndex(const ItemDef& def, const SettingValue& val) -> int32_t;

      private:
        bool m_hooksInstalled{false};
        bool m_initialScanDone{false};
        RC::Unreal::Hook::GlobalCallbackId m_engineTickId{RC::Unreal::Hook::ERROR_ID};
        RC::Unreal::Hook::GlobalCallbackId m_pePreId{RC::Unreal::Hook::ERROR_ID};
        RC::Unreal::Hook::GlobalCallbackId m_pePostId{RC::Unreal::Hook::ERROR_ID};

        RC::Unreal::FWeakObjectPtr m_cachedIconTexture{};
        std::unordered_map<RC::Unreal::UObject*, InjectedViewState> m_views{};
        std::unordered_map<RC::Unreal::UObject*, std::function<void()>> m_proxyCallbacks{};

        // Keybind capture & global hotkey engine state (GameThread only)
        bool m_isCapturingKeybind{false};
        std::string m_captureModId{};
        std::string m_captureKey{};
        std::array<bool, 256> m_captureBaselineDown{};
        uint64_t m_hotkeyCooldownUntilTick{0};
        uint64_t m_hotkeyCacheVersion{0};
        std::vector<CachedHotkey> m_cachedHotkeys{};
        std::array<bool, 256> m_prevVkDown{};

        struct PendingTextColor
        {
            std::wstring text{};
            float r{1.0f};
            float g{1.0f};
            float b{1.0f};
            float a{1.0f};
        };

        // Active modal Alert/Confirm dialog state (GameThread only)
        bool m_hasActiveDialog{false};
        ActiveDialogState m_activeDialog{};
        bool m_prevDialogEscDown{false};
        bool m_prevDialogConfirmDown{false};

        // Pending default colors for queued Notify / Announce messages + reusable inline rich-text containers
        std::deque<PendingTextColor> m_pendingNotifyColors{};
        std::deque<PendingTextColor> m_pendingAnnounceColors{};
        std::unordered_map<RC::Unreal::UObject*, RC::Unreal::FWeakObjectPtr> m_richTextBoxes{};
    };
} // namespace ModManagerCore
