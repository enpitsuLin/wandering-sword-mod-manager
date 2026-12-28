#pragma once

#include <cstdint>
#include <string>
#include <string_view>

#pragma warning(disable : 4005)
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/CoreUObject/UObject/UnrealType.hpp>
#include <Unreal/FString.hpp>
#include <Unreal/FText.hpp>
#include <Unreal/FWeakObjectPtr.hpp>
#include <Unreal/UObjectGlobals.hpp>
#pragma warning(default : 4005)

namespace ModManagerCore::UMG
{
    // ESlateVisibility values in UE 4.26
    constexpr uint8_t VIS_VISIBLE = 0;
    constexpr uint8_t VIS_COLLAPSED = 1;
    constexpr uint8_t VIS_HIDDEN = 2;
    constexpr uint8_t VIS_HIT_TEST_INVISIBLE = 3;
    constexpr uint8_t VIS_SELF_HIT_TEST_INVISIBLE = 4;

    // EHorizontalAlignment / EVerticalAlignment in UE 4.26
    constexpr uint8_t ALIGN_FILL = 0;
    constexpr uint8_t ALIGN_LEFT = 1;
    constexpr uint8_t ALIGN_CENTER = 2;

    // EUINavigation / EUINavigationRule in UE 4.26
    constexpr uint8_t NAV_LEFT = 0;
    constexpr uint8_t NAV_RIGHT = 1;
    constexpr uint8_t NAV_UP = 2;
    constexpr uint8_t NAV_DOWN = 3;
    constexpr uint8_t NAV_NEXT = 4;
    constexpr uint8_t NAV_PREVIOUS = 5;

    constexpr uint8_t NAV_RULE_ESCAPE = 0;
    constexpr uint8_t NAV_RULE_EXPLICIT = 1;
    constexpr uint8_t NAV_RULE_WRAP = 2;
    constexpr uint8_t NAV_RULE_STOP = 3;

    auto IsValid(RC::Unreal::UObject* obj) -> bool;
    auto MakeWeak(RC::Unreal::UObject* obj) -> RC::Unreal::FWeakObjectPtr;
    auto ResolveWeak(const RC::Unreal::FWeakObjectPtr& weak) -> RC::Unreal::UObject*;

    auto LoadAssetByPath(std::wstring_view assetPath) -> RC::Unreal::UObject*;
    auto LoadClassByPath(std::wstring_view packagePath, std::wstring_view classPath) -> RC::Unreal::UClass*;
    auto LoadTexture2DAsset(std::wstring_view packagePath) -> RC::Unreal::UObject*;
    auto ImportTexture2DFromFile(RC::Unreal::UObject* worldContext, std::wstring_view absoluteFilePath) -> RC::Unreal::UObject*;

    auto GetPlayerController() -> RC::Unreal::UObject*;
    auto GetWorld(RC::Unreal::UObject* contextObject = nullptr) -> RC::Unreal::UObject*;

    auto ConstructNativeWidget(std::wstring_view classPath, RC::Unreal::UObject* outer) -> RC::Unreal::UObject*;
    auto CreateUserWidget(RC::Unreal::UClass* widgetClass, RC::Unreal::UObject* playerController) -> RC::Unreal::UObject*;

    // Property access helpers (reflection-based, zero hardcoded offsets)
    auto GetObjectProp(RC::Unreal::UObject* obj, std::wstring_view propName) -> RC::Unreal::UObject*;
    auto GetInt32Prop(RC::Unreal::UObject* obj, std::wstring_view propName, int32_t fallback = 0) -> int32_t;
    auto GetUint8Prop(RC::Unreal::UObject* obj, std::wstring_view propName, uint8_t fallback = 0) -> uint8_t;
    auto GetBoolProp(RC::Unreal::UObject* obj, std::wstring_view propName, bool fallback = false) -> bool;
    auto SetBoolProp(RC::Unreal::UObject* obj, std::wstring_view propName, bool value) -> bool;
    auto SetFTextProp(RC::Unreal::UObject* obj, std::wstring_view propName, std::wstring_view text) -> bool;

    // Multicast delegate helpers
    auto ClearMulticastDelegate(RC::Unreal::UObject* obj, std::wstring_view propName) -> bool;
    auto AddMulticastDelegate(RC::Unreal::UObject* obj, std::wstring_view propName, RC::Unreal::UObject* target, std::wstring_view funcName) -> bool;

    // UWidget / UPanelWidget / UComboBoxString / USlider / UButton / JH NeoUI helpers
    auto SetVisibility(RC::Unreal::UObject* widget, uint8_t visibility) -> bool;
    auto SetIsEnabled(RC::Unreal::UObject* widget, bool enabled) -> bool;
    auto IsHovered(RC::Unreal::UObject* widget) -> bool;
    auto IsVisible(RC::Unreal::UObject* widget) -> bool;
    auto HasAnyUserFocus(RC::Unreal::UObject* widget) -> bool;
    auto HasUserFocusedDescendants(RC::Unreal::UObject* widget, RC::Unreal::UObject* playerController) -> bool;
    auto HasFocusOrFocusedDescendants(RC::Unreal::UObject* widget, RC::Unreal::UObject* playerController) -> bool;
    auto SetUserFocus(RC::Unreal::UObject* widget, RC::Unreal::UObject* playerController) -> bool;
    auto SetNavigationRuleBase(RC::Unreal::UObject* widget, uint8_t direction, uint8_t rule) -> bool;
    auto SetNavigationRuleExplicit(RC::Unreal::UObject* widget, uint8_t direction, RC::Unreal::UObject* targetWidget) -> bool;
    auto IsGamepadMode(RC::Unreal::UObject* neoUIWidget) -> bool;
    auto IsInputKeyDown(RC::Unreal::UObject* playerController, std::wstring_view keyName) -> bool;
    auto ScrollWidgetIntoView(RC::Unreal::UObject* scrollBox, RC::Unreal::UObject* widget) -> bool;
    auto GetNeoUIOwnerVM(RC::Unreal::UObject* neoUIView) -> RC::Unreal::UObject*;
    auto CallShowVM(RC::Unreal::UObject* vm) -> bool;

    auto AddChild(RC::Unreal::UObject* panel, RC::Unreal::UObject* child) -> RC::Unreal::UObject*;
    auto AddChildToCanvas(RC::Unreal::UObject* canvasPanel, RC::Unreal::UObject* child) -> RC::Unreal::UObject*;
    auto AddChildToVerticalBox(RC::Unreal::UObject* vbox, RC::Unreal::UObject* child) -> RC::Unreal::UObject*;
    auto AddChildToHorizontalBox(RC::Unreal::UObject* hbox, RC::Unreal::UObject* child) -> RC::Unreal::UObject*;
    auto AddChildToOverlay(RC::Unreal::UObject* overlay, RC::Unreal::UObject* child) -> RC::Unreal::UObject*;
    auto ClearChildren(RC::Unreal::UObject* panel) -> bool;
    auto SetNamedSlotContent(RC::Unreal::UObject* namedSlot, RC::Unreal::UObject* content) -> bool;
    auto AddToViewport(RC::Unreal::UObject* userWidget, int32_t zOrder) -> bool;
    auto RemoveFromParent(RC::Unreal::UObject* widget) -> bool;

    auto SetSlotPadding(RC::Unreal::UObject* slot, float left, float top, float right, float bottom) -> bool;
    auto SetSlotHorizontalAlignment(RC::Unreal::UObject* slot, uint8_t align) -> bool;
    auto SetSlotVerticalAlignment(RC::Unreal::UObject* slot, uint8_t align) -> bool;
    auto SetCanvasSlotSize(RC::Unreal::UObject* canvasSlot, float width, float height) -> bool;
    auto SetCanvasSlotPosition(RC::Unreal::UObject* canvasSlot, float x, float y) -> bool;
    auto SetCanvasSlotRightOffset(RC::Unreal::UObject* canvasSlot, float rightOffset) -> bool;
    auto CopyCanvasSlotLayout(RC::Unreal::UObject* srcSlot, RC::Unreal::UObject* dstSlot) -> bool;
    auto SetSizeBoxOverrides(RC::Unreal::UObject* sizeBox, float width, float height) -> bool;
    auto SetBorderBrushColor(RC::Unreal::UObject* border, float r, float g, float b, float a) -> bool;

    auto SetActiveWidget(RC::Unreal::UObject* switcher, RC::Unreal::UObject* widget) -> bool;
    auto GetActiveWidget(RC::Unreal::UObject* switcher) -> RC::Unreal::UObject*;
    auto SetScrollOffset(RC::Unreal::UObject* scrollBox, float offset) -> bool;

    auto SetTextBlockText(RC::Unreal::UObject* textBlock, std::wstring_view text) -> bool;
    auto SetTextBlockColor(RC::Unreal::UObject* textBlock, float r, float g, float b, float a = 1.0f) -> bool;
    auto CopyTextBlockStyle(RC::Unreal::UObject* srcText, RC::Unreal::UObject* dstText) -> bool;
    auto SetBorderContent(RC::Unreal::UObject* border, RC::Unreal::UObject* content) -> RC::Unreal::UObject*;
    auto SetImageBrushFromTexture(RC::Unreal::UObject* image, RC::Unreal::UObject* texture, bool matchSize = false) -> bool;
    auto MakeButtonTransparent(RC::Unreal::UObject* button) -> bool;

    // ComboBoxString helpers
    auto ComboClearOptions(RC::Unreal::UObject* combo) -> bool;
    auto ComboAddOption(RC::Unreal::UObject* combo, std::wstring_view option) -> bool;
    auto ComboSetSelectedIndex(RC::Unreal::UObject* combo, int32_t index) -> bool;
    auto ComboGetSelectedIndex(RC::Unreal::UObject* combo) -> int32_t;
    auto ComboIsOpen(RC::Unreal::UObject* combo) -> bool;

    // Slider helpers
    auto SliderSetValue(RC::Unreal::UObject* slider, float value) -> bool;
    auto SliderGetValue(RC::Unreal::UObject* slider, float fallback = 0.0f) -> float;

    // Wandering Sword (JH NeoUI) specific UFunction calls
    auto CallUpdateTitle(RC::Unreal::UObject* widget, std::wstring_view title) -> bool;
    auto CallUpdateTitle1(RC::Unreal::UObject* widget, std::wstring_view title) -> bool;
    auto CallUpdateTitle2(RC::Unreal::UObject* widget, std::wstring_view title) -> bool;
    auto CallSetEnableButton(RC::Unreal::UObject* btnT1, bool enabled) -> bool;
    auto CallUpdateLockStatus(RC::Unreal::UObject* lockRow, bool locked) -> bool;
    auto CallUpdateActiveStatus(RC::Unreal::UObject* tabBtn, bool isActive) -> bool;
    auto CallSyncTabIndex(RC::Unreal::UObject* configView, int32_t tabIndex) -> bool;
    auto CallPlayEditingAnim(RC::Unreal::UObject* inputItem) -> bool;
    auto ShowNativeNotify(std::wstring_view message, int32_t colorIndex = 0) -> bool;
    auto ShowNativeAnnounce(std::wstring_view message) -> bool;
    auto ShowNativeItemAcquired(int32_t itemDefId, int32_t count) -> bool;
    auto SetInputModeGameAndUI(RC::Unreal::UObject* playerController, RC::Unreal::UObject* focusWidget) -> bool;
    auto SetInputModeGameOnly(RC::Unreal::UObject* playerController) -> bool;
    auto GetShowMouseCursor(RC::Unreal::UObject* playerController) -> bool;
    auto SetShowMouseCursor(RC::Unreal::UObject* playerController, bool show) -> bool;
} // namespace ModManagerCore::UMG
