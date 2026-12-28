#include "UMGHelpers.hpp"

#include <DynamicOutput/DynamicOutput.hpp>

#pragma warning(disable : 4005)
#include <Unreal/CoreUObject/UObject/FStrProperty.hpp>
#include <Unreal/Property/FTextProperty.hpp>
#include <Unreal/UAssetRegistry.hpp>
#include <Unreal/UAssetRegistryHelpers.hpp>
#include <Unreal/UnrealInitializer.hpp>
#include <Unreal/UnrealVersion.hpp>
#include <Unreal/World.hpp>
#pragma warning(default : 4005)

#include <cstring>
#include <vector>

namespace ModManagerCore::UMG
{
    using namespace RC::Unreal;

    namespace
    {
        struct ParamBuffer
        {
            UFunction* func{nullptr};
            std::vector<uint8_t> data{};

            explicit ParamBuffer(UFunction* fn) : func(fn)
            {
                if (func)
                {
                    const auto parmsSize = func->GetParmsSize();
                    if (parmsSize > 0)
                    {
                        data.resize(parmsSize, 0);
                        func->InitializeStruct(data.data());
                    }
                }
            }

            ~ParamBuffer()
            {
                if (func && !data.empty())
                {
                    func->DestroyStruct(data.data());
                }
            }

            ParamBuffer(const ParamBuffer&) = delete;
            auto operator=(const ParamBuffer&) -> ParamBuffer& = delete;

            auto Raw() -> void* { return data.empty() ? nullptr : data.data(); }

            auto GetInputParam(int index) -> FProperty*
            {
                if (!func)
                {
                    return nullptr;
                }
                int current = 0;
                for (FProperty* prop : TFieldRange<FProperty>(func, EFieldIterationFlags::IncludeDeprecated))
                {
                    if (!prop->HasAnyPropertyFlags(CPF_Parm) || prop->HasAnyPropertyFlags(CPF_ReturnParm))
                    {
                        continue;
                    }
                    if (current == index)
                    {
                        return prop;
                    }
                    ++current;
                }
                return nullptr;
            }

            auto GetReturnParam() -> FProperty*
            {
                if (!func)
                {
                    return nullptr;
                }
                for (FProperty* prop : TFieldRange<FProperty>(func, EFieldIterationFlags::IncludeDeprecated))
                {
                    if (prop->HasAnyPropertyFlags(CPF_ReturnParm))
                    {
                        return prop;
                    }
                }
                return nullptr;
            }

            template <typename T>
            auto SetArg(int index, const T& value) -> bool
            {
                FProperty* prop = GetInputParam(index);
                if (!prop)
                {
                    return false;
                }
                if (auto* ptr = prop->ContainerPtrToValuePtr<T>(data.data()))
                {
                    *ptr = value;
                    return true;
                }
                return false;
            }

            auto SetBoolArg(int index, bool value) -> bool
            {
                FProperty* prop = GetInputParam(index);
                if (!prop)
                {
                    return false;
                }
                if (auto* boolProp = CastField<FBoolProperty>(prop))
                {
                    boolProp->SetPropertyValueInContainer(data.data(), value);
                    return true;
                }
                if (auto* ptr = prop->ContainerPtrToValuePtr<bool>(data.data()))
                {
                    *ptr = value;
                    return true;
                }
                return false;
            }

            template <typename T>
            auto GetReturn(T fallback = T{}) -> T
            {
                FProperty* prop = GetReturnParam();
                if (!prop)
                {
                    return fallback;
                }
                if (auto* ptr = prop->ContainerPtrToValuePtr<T>(data.data()))
                {
                    return *ptr;
                }
                return fallback;
            }

            auto GetBoolReturn(bool fallback = false) -> bool
            {
                FProperty* prop = GetReturnParam();
                if (!prop)
                {
                    return fallback;
                }
                if (auto* boolProp = CastField<FBoolProperty>(prop))
                {
                    return boolProp->GetPropertyValueInContainer(data.data());
                }
                if (auto* ptr = prop->ContainerPtrToValuePtr<bool>(data.data()))
                {
                    return *ptr;
                }
                return fallback;
            }
        };

        auto FindFunctionOnObject(UObject* obj, std::wstring_view funcName) -> UFunction*
        {
            if (!IsValid(obj))
            {
                return nullptr;
            }
            const std::wstring ownedName(funcName);
            return obj->GetFunctionByNameInChain(ownedName.c_str());
        }

        auto SetStructFloatField(UStruct* structType, void* structPtr, std::wstring_view fieldName, float val) -> bool
        {
            if (!structType || !structPtr)
            {
                return false;
            }
            FProperty* prop = structType->GetPropertyByNameInChain(fieldName.data());
            if (!prop)
            {
                return false;
            }
            if (auto* ptr = prop->ContainerPtrToValuePtr<float>(structPtr))
            {
                *ptr = val;
                return true;
            }
            return false;
        }
    } // namespace

    auto IsValid(UObject* obj) -> bool
    {
        return obj != nullptr && !obj->IsUnreachable();
    }

    auto MakeWeak(UObject* obj) -> FWeakObjectPtr
    {
        FWeakObjectPtr weak{};
        weak = obj;
        return weak;
    }

    auto ResolveWeak(const FWeakObjectPtr& weak) -> UObject*
    {
        UObject* ptr = weak.Get();
        return IsValid(ptr) ? ptr : nullptr;
    }

    auto LoadAssetByPath(std::wstring_view assetPath) -> UObject*
    {
        if (!IsInGameThread())
        {
            return nullptr;
        }

        if (UObject* existing = UObjectGlobals::StaticFindObject(nullptr, nullptr, assetPath.data()))
        {
            if (IsValid(existing))
            {
                return existing;
            }
        }

        auto* assetRegistry = static_cast<UAssetRegistry*>(UAssetRegistryHelpers::GetAssetRegistry().ObjectPointer);
        if (!assetRegistry)
        {
            return nullptr;
        }

        const FName pathName(std::wstring(assetPath), FNAME_Add);
        FAssetData assetData = assetRegistry->GetAssetByObjectPath(pathName);
        if ((Version::IsAtMost(5, 0) && assetData.ObjectPath().GetComparisonIndex()) || assetData.PackageName().GetComparisonIndex())
        {
            if (UObject* loaded = UAssetRegistryHelpers::GetAsset(assetData); IsValid(loaded))
            {
                return loaded;
            }
        }

        return UObjectGlobals::StaticFindObject(nullptr, nullptr, assetPath.data());
    }

    auto LoadClassByPath(std::wstring_view packagePath, std::wstring_view classPath) -> UClass*
    {
        if (auto* cls = UObjectGlobals::StaticFindObject<UClass*>(nullptr, nullptr, classPath.data()); IsValid(cls))
        {
            return cls;
        }
        LoadAssetByPath(packagePath);
        if (auto* cls = UObjectGlobals::StaticFindObject<UClass*>(nullptr, nullptr, classPath.data()); IsValid(cls))
        {
            return cls;
        }
        LoadAssetByPath(classPath);
        auto* cls = UObjectGlobals::StaticFindObject<UClass*>(nullptr, nullptr, classPath.data());
        return IsValid(cls) ? cls : nullptr;
    }

    auto LoadTexture2DAsset(std::wstring_view packagePath) -> UObject*
    {
        const auto slashPos = packagePath.find_last_of(L'/');
        if (slashPos == std::wstring_view::npos || slashPos + 1 >= packagePath.size())
        {
            return nullptr;
        }
        std::wstring fullPath(packagePath);
        fullPath.push_back(L'.');
        fullPath.append(packagePath.substr(slashPos + 1));

        if (UObject* tex = UObjectGlobals::StaticFindObject(nullptr, nullptr, fullPath.c_str()); IsValid(tex))
        {
            return tex;
        }
        LoadAssetByPath(packagePath);
        UObject* tex = UObjectGlobals::StaticFindObject(nullptr, nullptr, fullPath.c_str());
        return IsValid(tex) ? tex : nullptr;
    }

    auto ImportTexture2DFromFile(UObject* worldContext, std::wstring_view absoluteFilePath) -> UObject*
    {
        if (!IsValid(worldContext) || absoluteFilePath.empty())
        {
            return nullptr;
        }
        UObject* lib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/Engine.Default__KismetRenderingLibrary"));
        if (!IsValid(lib))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(lib, L"ImportFileAsTexture2D");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, worldContext);
        params.SetArg<FString>(1, FString(std::wstring(absoluteFilePath)));
        lib->ProcessEvent(fn, params.Raw());
        UObject* tex = params.GetReturn<UObject*>(nullptr);
        return IsValid(tex) ? tex : nullptr;
    }

    auto GetPlayerController() -> UObject*
    {
        UObject* pc = UObjectGlobals::FindFirstOf(STR("PlayerController"));
        return IsValid(pc) ? pc : nullptr;
    }

    auto GetWorld(UObject* contextObject) -> UObject*
    {
        if (IsValid(contextObject))
        {
            if (UWorld* w = contextObject->GetWorld(); IsValid(w))
            {
                return w;
            }
        }
        if (UObject* pc = GetPlayerController())
        {
            if (UWorld* w = pc->GetWorld(); IsValid(w))
            {
                return w;
            }
        }
        UObject* world = UObjectGlobals::FindFirstOf(STR("World"));
        return IsValid(world) ? world : nullptr;
    }

    auto ConstructNativeWidget(std::wstring_view classPath, UObject* outer) -> UObject*
    {
        if (!IsValid(outer))
        {
            return nullptr;
        }
        auto* uClass = UObjectGlobals::StaticFindObject<UClass*>(nullptr, nullptr, classPath.data());
        if (!IsValid(uClass))
        {
            return nullptr;
        }
        FStaticConstructObjectParameters params{uClass, outer};
        UObject* created = UObjectGlobals::StaticConstructObject(params);
        return IsValid(created) ? created : nullptr;
    }

    auto CreateUserWidget(UClass* widgetClass, UObject* playerController) -> UObject*
    {
        if (!IsValid(widgetClass) || !IsValid(playerController))
        {
            return nullptr;
        }
        UObject* lib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/UMG.Default__WidgetBlueprintLibrary"));
        if (!IsValid(lib))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(lib, L"Create");
        if (!fn)
        {
            return nullptr;
        }
        UObject* world = GetWorld(playerController);
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, world);
        params.SetArg<UClass*>(1, widgetClass);
        params.SetArg<UObject*>(2, playerController);
        lib->ProcessEvent(fn, params.Raw());
        UObject* widget = params.GetReturn<UObject*>(nullptr);
        return IsValid(widget) ? widget : nullptr;
    }

    auto GetObjectProp(UObject* obj, std::wstring_view propName) -> UObject*
    {
        if (!IsValid(obj))
        {
            return nullptr;
        }
        auto** ptr = obj->GetValuePtrByPropertyNameInChain<UObject*>(propName.data());
        if (!ptr || !IsValid(*ptr))
        {
            return nullptr;
        }
        return *ptr;
    }

    auto GetInt32Prop(UObject* obj, std::wstring_view propName, int32_t fallback) -> int32_t
    {
        if (!IsValid(obj))
        {
            return fallback;
        }
        if (auto* ptr = obj->GetValuePtrByPropertyNameInChain<int32_t>(propName.data()))
        {
            return *ptr;
        }
        return fallback;
    }

    auto GetUint8Prop(UObject* obj, std::wstring_view propName, uint8_t fallback) -> uint8_t
    {
        if (!IsValid(obj))
        {
            return fallback;
        }
        if (auto* ptr = obj->GetValuePtrByPropertyNameInChain<uint8_t>(propName.data()))
        {
            return *ptr;
        }
        return fallback;
    }

    auto GetBoolProp(UObject* obj, std::wstring_view propName, bool fallback) -> bool
    {
        if (!IsValid(obj))
        {
            return fallback;
        }
        FProperty* prop = obj->GetPropertyByNameInChain(propName.data());
        if (!prop)
        {
            return fallback;
        }
        if (auto* boolProp = CastField<FBoolProperty>(prop))
        {
            return boolProp->GetPropertyValueInContainer(obj);
        }
        if (auto* ptr = prop->ContainerPtrToValuePtr<bool>(obj))
        {
            return *ptr;
        }
        return fallback;
    }

    auto SetBoolProp(UObject* obj, std::wstring_view propName, bool value) -> bool
    {
        if (!IsValid(obj))
        {
            return false;
        }
        FProperty* prop = obj->GetPropertyByNameInChain(propName.data());
        if (!prop)
        {
            return false;
        }
        if (auto* boolProp = CastField<FBoolProperty>(prop))
        {
            boolProp->SetPropertyValueInContainer(obj, value);
            return true;
        }
        if (auto* ptr = prop->ContainerPtrToValuePtr<bool>(obj))
        {
            *ptr = value;
            return true;
        }
        return false;
    }

    auto SetFTextProp(UObject* obj, std::wstring_view propName, std::wstring_view text) -> bool
    {
        if (!IsValid(obj))
        {
            return false;
        }
        if (auto* ptr = obj->GetValuePtrByPropertyNameInChain<FText>(propName.data()))
        {
            const std::wstring ownedText(text);
            *ptr = FText(ownedText.c_str());
            return true;
        }
        return false;
    }

    auto ClearMulticastDelegate(UObject* obj, std::wstring_view propName) -> bool
    {
        if (!IsValid(obj))
        {
            return false;
        }
        FProperty* prop = obj->GetPropertyByNameInChain(propName.data());
        auto* delegateProp = CastField<FMulticastDelegateProperty>(prop);
        if (!delegateProp)
        {
            return false;
        }
        void* valuePtr = delegateProp->ContainerPtrToValuePtr<void>(obj);
        delegateProp->ClearDelegate(obj, valuePtr);
        return true;
    }

    auto AddMulticastDelegate(UObject* obj, std::wstring_view propName, UObject* target, std::wstring_view funcName) -> bool
    {
        if (!IsValid(obj) || !IsValid(target))
        {
            return false;
        }
        FProperty* prop = obj->GetPropertyByNameInChain(propName.data());
        auto* delegateProp = CastField<FMulticastDelegateProperty>(prop);
        if (!delegateProp)
        {
            return false;
        }
        FScriptDelegate scriptDelegate{};
        scriptDelegate.BindUFunction(target, FName(std::wstring(funcName), FNAME_Add));
        void* valuePtr = delegateProp->ContainerPtrToValuePtr<void>(obj);
        delegateProp->AddDelegate(scriptDelegate, obj, valuePtr);
        return true;
    }

    auto SetVisibility(UObject* widget, uint8_t visibility) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"SetVisibility");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<uint8_t>(0, visibility);
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetIsEnabled(UObject* widget, bool enabled) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"SetIsEnabled");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetBoolArg(0, enabled);
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto IsHovered(UObject* widget) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"IsHovered");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        widget->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto IsVisible(UObject* widget) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"IsVisible");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        widget->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto HasAnyUserFocus(UObject* widget) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"HasAnyUserFocus");
        if (!fn)
        {
            fn = FindFunctionOnObject(widget, L"HasKeyboardFocus");
        }
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        widget->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto HasUserFocusedDescendants(UObject* widget, UObject* playerController) -> bool
    {
        if (!IsValid(playerController))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(widget, L"HasUserFocusedDescendants");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, playerController);
        widget->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto HasFocusOrFocusedDescendants(UObject* widget, UObject* playerController) -> bool
    {
        return HasAnyUserFocus(widget) || HasUserFocusedDescendants(widget, playerController);
    }

    auto SetUserFocus(UObject* widget, UObject* playerController) -> bool
    {
        if (!IsValid(widget))
        {
            return false;
        }
        if (IsValid(playerController))
        {
            if (UFunction* fn = FindFunctionOnObject(widget, L"SetUserFocus"))
            {
                ParamBuffer params{fn};
                params.SetArg<UObject*>(0, playerController);
                widget->ProcessEvent(fn, params.Raw());
                return true;
            }
        }
        if (UFunction* fn = FindFunctionOnObject(widget, L"SetKeyboardFocus"))
        {
            ParamBuffer params{fn};
            widget->ProcessEvent(fn, params.Raw());
            return true;
        }
        return false;
    }

    auto SetNavigationRuleBase(UObject* widget, uint8_t direction, uint8_t rule) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"SetNavigationRuleBase");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<uint8_t>(0, direction);
        params.SetArg<uint8_t>(1, rule);
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetNavigationRuleExplicit(UObject* widget, uint8_t direction, UObject* targetWidget) -> bool
    {
        if (!IsValid(targetWidget))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(widget, L"SetNavigationRuleExplicit");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<uint8_t>(0, direction);
        params.SetArg<UObject*>(1, targetWidget);
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto IsGamepadMode(UObject* neoUIWidget) -> bool
    {
        UFunction* fn = FindFunctionOnObject(neoUIWidget, L"BP_IsGamepadMode");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        neoUIWidget->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto IsInputKeyDown(UObject* playerController, std::wstring_view keyName) -> bool
    {
        if (!IsValid(playerController) || keyName.empty())
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(playerController, L"IsInputKeyDown");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* keyProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!keyProp)
        {
            return false;
        }
        UStruct* keyStruct = keyProp->GetStruct();
        void* keyPtr = keyProp->ContainerPtrToValuePtr<void>(params.Raw());
        if (!keyStruct || !keyPtr)
        {
            return false;
        }
        if (FProperty* nameProp = keyStruct->GetPropertyByNameInChain(L"KeyName"))
        {
            if (auto* ptr = nameProp->ContainerPtrToValuePtr<FName>(keyPtr))
            {
                const std::wstring owned(keyName);
                *ptr = FName(owned.c_str(), FNAME_Add);
            }
        }
        playerController->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto GetNeoUIOwnerVM(UObject* neoUIView) -> UObject*
    {
        UFunction* fn = FindFunctionOnObject(neoUIView, L"GetOwnerVM_Unsafe");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        neoUIView->ProcessEvent(fn, params.Raw());
        UObject* vm = params.GetReturn<UObject*>(nullptr);
        return IsValid(vm) ? vm : nullptr;
    }

    auto CallShowVM(UObject* vm) -> bool
    {
        UFunction* fn = FindFunctionOnObject(vm, L"Show");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        vm->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ScrollWidgetIntoView(UObject* scrollBox, UObject* widget) -> bool
    {
        if (!IsValid(widget))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(scrollBox, L"ScrollWidgetIntoView");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, widget);
        params.SetBoolArg(1, true);   // AnimateScroll
        params.SetArg<uint8_t>(2, 0); // EDescendantScrollDestination::IntoView
        params.SetArg<float>(3, 24.0f); // Padding
        scrollBox->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto AddChild(UObject* panel, UObject* child) -> UObject*
    {
        if (!IsValid(child))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(panel, L"AddChild");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, child);
        panel->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto AddChildToCanvas(UObject* canvasPanel, UObject* child) -> UObject*
    {
        if (!IsValid(child))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(canvasPanel, L"AddChildToCanvas");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, child);
        canvasPanel->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto AddChildToVerticalBox(UObject* vbox, UObject* child) -> UObject*
    {
        if (!IsValid(child))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(vbox, L"AddChildToVerticalBox");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, child);
        vbox->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto AddChildToHorizontalBox(UObject* hbox, UObject* child) -> UObject*
    {
        if (!IsValid(child))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(hbox, L"AddChildToHorizontalBox");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, child);
        hbox->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto AddChildToOverlay(UObject* overlay, UObject* child) -> UObject*
    {
        if (!IsValid(child))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(overlay, L"AddChildToOverlay");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, child);
        overlay->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto ClearChildren(UObject* panel) -> bool
    {
        UFunction* fn = FindFunctionOnObject(panel, L"ClearChildren");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        panel->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetNamedSlotContent(UObject* namedSlot, UObject* content) -> bool
    {
        if (!IsValid(content))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(namedSlot, L"SetContent");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, content);
        namedSlot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto AddToViewport(UObject* userWidget, int32_t zOrder) -> bool
    {
        UFunction* fn = FindFunctionOnObject(userWidget, L"AddToViewport");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<int32_t>(0, zOrder);
        userWidget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto RemoveFromParent(UObject* widget) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"RemoveFromParent");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetSlotPadding(UObject* slot, float left, float top, float right, float bottom) -> bool
    {
        UFunction* fn = FindFunctionOnObject(slot, L"SetPadding");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* argProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!argProp)
        {
            return false;
        }
        UStruct* marginStruct = argProp->GetStruct();
        void* marginPtr = argProp->ContainerPtrToValuePtr<void>(params.Raw());
        SetStructFloatField(marginStruct, marginPtr, L"Left", left);
        SetStructFloatField(marginStruct, marginPtr, L"Top", top);
        SetStructFloatField(marginStruct, marginPtr, L"Right", right);
        SetStructFloatField(marginStruct, marginPtr, L"Bottom", bottom);
        slot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetSlotHorizontalAlignment(UObject* slot, uint8_t align) -> bool
    {
        UFunction* fn = FindFunctionOnObject(slot, L"SetHorizontalAlignment");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<uint8_t>(0, align);
        slot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetSlotVerticalAlignment(UObject* slot, uint8_t align) -> bool
    {
        UFunction* fn = FindFunctionOnObject(slot, L"SetVerticalAlignment");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<uint8_t>(0, align);
        slot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetCanvasSlotSize(UObject* canvasSlot, float width, float height) -> bool
    {
        UFunction* fn = FindFunctionOnObject(canvasSlot, L"SetSize");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* argProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!argProp)
        {
            return false;
        }
        UStruct* vecStruct = argProp->GetStruct();
        void* vecPtr = argProp->ContainerPtrToValuePtr<void>(params.Raw());
        SetStructFloatField(vecStruct, vecPtr, L"X", width);
        SetStructFloatField(vecStruct, vecPtr, L"Y", height);
        canvasSlot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetCanvasSlotPosition(UObject* canvasSlot, float x, float y) -> bool
    {
        UFunction* fn = FindFunctionOnObject(canvasSlot, L"SetPosition");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* argProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!argProp)
        {
            return false;
        }
        UStruct* vecStruct = argProp->GetStruct();
        void* vecPtr = argProp->ContainerPtrToValuePtr<void>(params.Raw());
        SetStructFloatField(vecStruct, vecPtr, L"X", x);
        SetStructFloatField(vecStruct, vecPtr, L"Y", y);
        canvasSlot->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetCanvasSlotRightOffset(UObject* canvasSlot, float rightOffset) -> bool
    {
        UFunction* getFn = FindFunctionOnObject(canvasSlot, L"GetOffsets");
        UFunction* setFn = FindFunctionOnObject(canvasSlot, L"SetOffsets");
        if (!getFn || !setFn)
        {
            return false;
        }
        ParamBuffer getParams{getFn};
        canvasSlot->ProcessEvent(getFn, getParams.Raw());
        auto* retProp = CastField<FStructProperty>(getParams.GetReturnParam());
        if (!retProp)
        {
            return false;
        }
        UStruct* marginStruct = retProp->GetStruct();
        void* srcMargin = retProp->ContainerPtrToValuePtr<void>(getParams.Raw());

        auto readField = [&](std::wstring_view name, float fallback) -> float {
            FProperty* p = marginStruct->GetPropertyByNameInChain(name.data());
            if (!p)
            {
                return fallback;
            }
            auto* ptr = p->ContainerPtrToValuePtr<float>(srcMargin);
            return ptr ? *ptr : fallback;
        };

        const float left = readField(L"Left", 0.0f);
        const float top = readField(L"Top", 0.0f);
        const float bottom = readField(L"Bottom", 0.0f);

        ParamBuffer setParams{setFn};
        auto* argProp = CastField<FStructProperty>(setParams.GetInputParam(0));
        if (!argProp)
        {
            return false;
        }
        UStruct* dstStruct = argProp->GetStruct();
        void* dstMargin = argProp->ContainerPtrToValuePtr<void>(setParams.Raw());
        SetStructFloatField(dstStruct, dstMargin, L"Left", left);
        SetStructFloatField(dstStruct, dstMargin, L"Top", top);
        SetStructFloatField(dstStruct, dstMargin, L"Right", rightOffset);
        SetStructFloatField(dstStruct, dstMargin, L"Bottom", bottom);
        canvasSlot->ProcessEvent(setFn, setParams.Raw());
        return true;
    }

    auto CopyCanvasSlotLayout(UObject* srcSlot, UObject* dstSlot) -> bool
    {
        if (!IsValid(srcSlot) || !IsValid(dstSlot))
        {
            return false;
        }

        auto copyStructProp = [&](std::wstring_view getFnName, std::wstring_view setFnName) {
            UFunction* getFn = FindFunctionOnObject(srcSlot, getFnName);
            UFunction* setFn = FindFunctionOnObject(dstSlot, setFnName);
            if (!getFn || !setFn)
            {
                return;
            }
            ParamBuffer getParams{getFn};
            srcSlot->ProcessEvent(getFn, getParams.Raw());
            auto* retProp = CastField<FStructProperty>(getParams.GetReturnParam());
            ParamBuffer setParams{setFn};
            auto* argProp = CastField<FStructProperty>(setParams.GetInputParam(0));
            if (!retProp || !argProp)
            {
                return;
            }
            const int32_t elemSize = argProp->GetElementSize();
            if (elemSize > 0 && elemSize == retProp->GetElementSize())
            {
                std::memcpy(argProp->ContainerPtrToValuePtr<void>(setParams.Raw()),
                            retProp->ContainerPtrToValuePtr<void>(getParams.Raw()),
                            static_cast<size_t>(elemSize));
                dstSlot->ProcessEvent(setFn, setParams.Raw());
            }
        };

        copyStructProp(L"GetAnchors", L"SetAnchors");
        copyStructProp(L"GetAlignment", L"SetAlignment");
        copyStructProp(L"GetOffsets", L"SetOffsets");

        if (UFunction* getAuto = FindFunctionOnObject(srcSlot, L"GetAutoSize"))
        {
            if (UFunction* setAuto = FindFunctionOnObject(dstSlot, L"SetAutoSize"))
            {
                ParamBuffer gp{getAuto};
                srcSlot->ProcessEvent(getAuto, gp.Raw());
                ParamBuffer sp{setAuto};
                sp.SetBoolArg(0, gp.GetBoolReturn(false));
                dstSlot->ProcessEvent(setAuto, sp.Raw());
            }
        }
        if (UFunction* getZ = FindFunctionOnObject(srcSlot, L"GetZOrder"))
        {
            if (UFunction* setZ = FindFunctionOnObject(dstSlot, L"SetZOrder"))
            {
                ParamBuffer gp{getZ};
                srcSlot->ProcessEvent(getZ, gp.Raw());
                ParamBuffer sp{setZ};
                sp.SetArg<int32_t>(0, gp.GetReturn<int32_t>(0) + 1);
                dstSlot->ProcessEvent(setZ, sp.Raw());
            }
        }
        return true;
    }

    auto SetSizeBoxOverrides(UObject* sizeBox, float width, float height) -> bool
    {
        if (!IsValid(sizeBox))
        {
            return false;
        }
        bool okW = false;
        bool okH = false;
        if (UFunction* fnW = FindFunctionOnObject(sizeBox, L"SetWidthOverride"))
        {
            ParamBuffer params{fnW};
            params.SetArg<float>(0, width);
            sizeBox->ProcessEvent(fnW, params.Raw());
            okW = true;
        }
        if (UFunction* fnH = FindFunctionOnObject(sizeBox, L"SetHeightOverride"))
        {
            ParamBuffer params{fnH};
            params.SetArg<float>(0, height);
            sizeBox->ProcessEvent(fnH, params.Raw());
            okH = true;
        }
        return okW || okH;
    }

    auto SetBorderBrushColor(UObject* border, float r, float g, float b, float a) -> bool
    {
        UFunction* fn = FindFunctionOnObject(border, L"SetBrushColor");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* argProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!argProp)
        {
            return false;
        }
        UStruct* colorStruct = argProp->GetStruct();
        void* colorPtr = argProp->ContainerPtrToValuePtr<void>(params.Raw());
        SetStructFloatField(colorStruct, colorPtr, L"R", r);
        SetStructFloatField(colorStruct, colorPtr, L"G", g);
        SetStructFloatField(colorStruct, colorPtr, L"B", b);
        SetStructFloatField(colorStruct, colorPtr, L"A", a);
        border->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetActiveWidget(UObject* switcher, UObject* widget) -> bool
    {
        if (!IsValid(widget))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(switcher, L"SetActiveWidget");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, widget);
        switcher->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto GetActiveWidget(UObject* switcher) -> UObject*
    {
        UFunction* fn = FindFunctionOnObject(switcher, L"GetActiveWidget");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        switcher->ProcessEvent(fn, params.Raw());
        UObject* active = params.GetReturn<UObject*>(nullptr);
        return IsValid(active) ? active : nullptr;
    }

    auto SetScrollOffset(UObject* scrollBox, float offset) -> bool
    {
        UFunction* fn = FindFunctionOnObject(scrollBox, L"SetScrollOffset");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<float>(0, offset);
        scrollBox->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetTextBlockText(UObject* textBlock, std::wstring_view text) -> bool
    {
        UFunction* fn = FindFunctionOnObject(textBlock, L"SetText");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        const std::wstring ownedText(text);
        params.SetArg<FText>(0, FText(ownedText.c_str()));
        textBlock->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetTextBlockColor(UObject* textBlock, float r, float g, float b, float a) -> bool
    {
        UFunction* fn = FindFunctionOnObject(textBlock, L"SetColorAndOpacity");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* slateProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!slateProp)
        {
            return false;
        }
        UStruct* slateStruct = slateProp->GetStruct();
        void* slatePtr = slateProp->ContainerPtrToValuePtr<void>(params.Raw());
        if (!slateStruct || !slatePtr)
        {
            return false;
        }

        if (auto* specProp = CastField<FStructProperty>(slateStruct->GetPropertyByNameInChain(L"SpecifiedColor")))
        {
            UStruct* colorStruct = specProp->GetStruct();
            void* colorPtr = specProp->ContainerPtrToValuePtr<void>(slatePtr);
            SetStructFloatField(colorStruct, colorPtr, L"R", r);
            SetStructFloatField(colorStruct, colorPtr, L"G", g);
            SetStructFloatField(colorStruct, colorPtr, L"B", b);
            SetStructFloatField(colorStruct, colorPtr, L"A", a);
        }
        if (FProperty* ruleProp = slateStruct->GetPropertyByNameInChain(L"ColorUseRule"))
        {
            if (auto* ptr = ruleProp->ContainerPtrToValuePtr<uint8_t>(slatePtr))
            {
                *ptr = 0; // ESlateColorStylingMode::UseColor_Specified
            }
        }

        textBlock->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CopyTextBlockStyle(UObject* srcText, UObject* dstText) -> bool
    {
        if (!IsValid(srcText) || !IsValid(dstText))
        {
            return false;
        }

        auto copyViaSetter = [&](std::wstring_view propName, std::wstring_view setterName) {
            FProperty* srcProp = srcText->GetPropertyByNameInChain(propName.data());
            UFunction* setFn = FindFunctionOnObject(dstText, setterName);
            if (!srcProp || !setFn)
            {
                return;
            }
            ParamBuffer params{setFn};
            FProperty* dstArgProp = params.GetInputParam(0);
            if (!dstArgProp)
            {
                return;
            }
            void* srcVal = srcProp->ContainerPtrToValuePtr<void>(srcText);
            void* dstVal = dstArgProp->ContainerPtrToValuePtr<void>(params.Raw());
            if (srcVal && dstVal)
            {
                dstArgProp->CopyCompleteValue(dstVal, srcVal);
                dstText->ProcessEvent(setFn, params.Raw());
            }
        };

        copyViaSetter(L"Font", L"SetFont");
        copyViaSetter(L"ShadowOffset", L"SetShadowOffset");
        copyViaSetter(L"ShadowColorAndOpacity", L"SetShadowColorAndOpacity");
        return true;
    }

    auto SetBorderContent(UObject* border, UObject* content) -> UObject*
    {
        if (!IsValid(border) || !IsValid(content))
        {
            return nullptr;
        }
        UFunction* fn = FindFunctionOnObject(border, L"SetContent");
        if (!fn)
        {
            return nullptr;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, content);
        border->ProcessEvent(fn, params.Raw());
        UObject* slot = params.GetReturn<UObject*>(nullptr);
        return IsValid(slot) ? slot : nullptr;
    }

    auto SetImageBrushFromTexture(UObject* image, UObject* texture, bool matchSize) -> bool
    {
        if (!IsValid(texture))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(image, L"SetBrushFromTexture");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, texture);
        params.SetBoolArg(1, matchSize);
        image->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto MakeButtonTransparent(UObject* button) -> bool
    {
        auto callLinearColor = [&](std::wstring_view fnName) -> bool {
            UFunction* fn = FindFunctionOnObject(button, fnName);
            if (!fn)
            {
                return false;
            }
            ParamBuffer params{fn};
            auto* argProp = CastField<FStructProperty>(params.GetInputParam(0));
            if (!argProp)
            {
                return false;
            }
            UStruct* colorStruct = argProp->GetStruct();
            void* colorPtr = argProp->ContainerPtrToValuePtr<void>(params.Raw());
            SetStructFloatField(colorStruct, colorPtr, L"R", 1.0f);
            SetStructFloatField(colorStruct, colorPtr, L"G", 1.0f);
            SetStructFloatField(colorStruct, colorPtr, L"B", 1.0f);
            SetStructFloatField(colorStruct, colorPtr, L"A", 0.0f);
            button->ProcessEvent(fn, params.Raw());
            return true;
        };

        const bool okBg = callLinearColor(L"SetBackgroundColor");
        const bool okColor = callLinearColor(L"SetColorAndOpacity");
        return okBg || okColor;
    }

    auto ComboClearOptions(UObject* combo) -> bool
    {
        UFunction* fn = FindFunctionOnObject(combo, L"ClearOptions");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        combo->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ComboAddOption(UObject* combo, std::wstring_view option) -> bool
    {
        UFunction* fn = FindFunctionOnObject(combo, L"AddOption");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<FString>(0, FString(std::wstring(option)));
        combo->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ComboSetSelectedIndex(UObject* combo, int32_t index) -> bool
    {
        UFunction* fn = FindFunctionOnObject(combo, L"SetSelectedIndex");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<int32_t>(0, index);
        combo->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ComboGetSelectedIndex(UObject* combo) -> int32_t
    {
        UFunction* fn = FindFunctionOnObject(combo, L"GetSelectedIndex");
        if (!fn)
        {
            return -1;
        }
        ParamBuffer params{fn};
        combo->ProcessEvent(fn, params.Raw());
        return params.GetReturn<int32_t>(-1);
    }

    auto ComboIsOpen(UObject* combo) -> bool
    {
        UFunction* fn = FindFunctionOnObject(combo, L"IsOpen");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        combo->ProcessEvent(fn, params.Raw());
        return params.GetBoolReturn(false);
    }

    auto SliderSetValue(UObject* slider, float value) -> bool
    {
        UFunction* fn = FindFunctionOnObject(slider, L"SetValue");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<float>(0, value);
        slider->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SliderGetValue(UObject* slider, float fallback) -> float
    {
        UFunction* fn = FindFunctionOnObject(slider, L"GetValue");
        if (!fn)
        {
            return fallback;
        }
        ParamBuffer params{fn};
        slider->ProcessEvent(fn, params.Raw());
        return params.GetReturn<float>(fallback);
    }

    auto CallUpdateTitle(UObject* widget, std::wstring_view title) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"UpdateTitle");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        const std::wstring ownedTitle(title);
        params.SetArg<FText>(0, FText(ownedTitle.c_str()));
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallUpdateTitle1(UObject* widget, std::wstring_view title) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"UpdateTitle1");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        const std::wstring ownedTitle(title);
        params.SetArg<FText>(0, FText(ownedTitle.c_str()));
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallUpdateTitle2(UObject* widget, std::wstring_view title) -> bool
    {
        UFunction* fn = FindFunctionOnObject(widget, L"UpdateTitle2");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        const std::wstring ownedTitle(title);
        params.SetArg<FText>(0, FText(ownedTitle.c_str()));
        widget->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallSetEnableButton(UObject* btnT1, bool enabled) -> bool
    {
        // Note: Game's original UFunction name has a typo ("SetEanbleButton")
        UFunction* fn = FindFunctionOnObject(btnT1, L"SetEanbleButton");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetBoolArg(0, enabled);
        btnT1->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallUpdateLockStatus(UObject* lockRow, bool locked) -> bool
    {
        UFunction* fn = FindFunctionOnObject(lockRow, L"EVT_UpdateLockStatus");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetBoolArg(0, locked);
        lockRow->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallUpdateActiveStatus(UObject* tabBtn, bool isActive) -> bool
    {
        UFunction* fn = FindFunctionOnObject(tabBtn, L"EVT_UpdateActiveStatus");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetBoolArg(0, isActive);
        tabBtn->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallSyncTabIndex(UObject* configView, int32_t tabIndex) -> bool
    {
        UFunction* fn = FindFunctionOnObject(configView, L"EVT_SyncTabIndex");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<int32_t>(0, tabIndex);
        configView->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto CallPlayEditingAnim(UObject* inputItem) -> bool
    {
        UFunction* fn = FindFunctionOnObject(inputItem, L"EVT_PlayEditingAnim");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        inputItem->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ShowNativeNotify(std::wstring_view message, int32_t colorIndex) -> bool
    {
        UObject* popupVM = UObjectGlobals::FindFirstOf(STR("JHNeoUICommonPopupMsgVM"));
        if (!IsValid(popupVM))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(popupVM, L"Show_ItemAcquiredCommon");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        auto* itemProp = CastField<FStructProperty>(params.GetInputParam(0));
        if (!itemProp)
        {
            return false;
        }
        UStruct* itemStruct = itemProp->GetStruct();
        void* itemPtr = itemProp->ContainerPtrToValuePtr<void>(params.Raw());
        if (!itemStruct || !itemPtr)
        {
            return false;
        }

        if (FProperty* contentProp = itemStruct->GetPropertyByNameInChain(L"MsgContent"))
        {
            if (auto* ptr = contentProp->ContainerPtrToValuePtr<FText>(itemPtr))
            {
                const std::wstring owned(message);
                *ptr = FText(owned.c_str());
            }
        }
        if (FProperty* numProp = itemStruct->GetPropertyByNameInChain(L"MsgNum"))
        {
            if (auto* ptr = numProp->ContainerPtrToValuePtr<int32_t>(itemPtr))
            {
                *ptr = 0;
            }
        }
        if (FProperty* colorProp = itemStruct->GetPropertyByNameInChain(L"ColorIndex"))
        {
            if (auto* ptr = colorProp->ContainerPtrToValuePtr<int32_t>(itemPtr))
            {
                *ptr = colorIndex;
            }
        }

        popupVM->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ShowNativeAnnounce(std::wstring_view message) -> bool
    {
        UObject* globalMsgVM = UObjectGlobals::FindFirstOf(STR("GlobalMessageModuleVM"));
        if (!IsValid(globalMsgVM))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(globalMsgVM, L"ShowMessage");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        const std::wstring owned(message);
        params.SetArg<FText>(0, FText(owned.c_str()));
        globalMsgVM->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto ShowNativeItemAcquired(int32_t itemDefId, int32_t count) -> bool
    {
        UObject* popupVM = UObjectGlobals::FindFirstOf(STR("JHNeoUICommonPopupMsgVM"));
        if (!IsValid(popupVM))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(popupVM, L"Show_ItemAcquiredByItem");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<int32_t>(0, itemDefId);
        params.SetArg<int32_t>(1, count);
        popupVM->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetInputModeGameAndUI(UObject* playerController, UObject* focusWidget) -> bool
    {
        if (!IsValid(playerController))
        {
            return false;
        }
        UObject* lib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/UMG.Default__WidgetBlueprintLibrary"));
        if (!IsValid(lib))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(lib, L"SetInputMode_GameAndUIEx");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, playerController);
        params.SetArg<UObject*>(1, focusWidget);
        params.SetArg<uint8_t>(2, 0); // EMouseLockMode::DoNotLock
        params.SetBoolArg(3, false);  // bHideCursorDuringCapture
        lib->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto SetInputModeGameOnly(UObject* playerController) -> bool
    {
        if (!IsValid(playerController))
        {
            return false;
        }
        UObject* lib = UObjectGlobals::StaticFindObject(nullptr, nullptr, STR("/Script/UMG.Default__WidgetBlueprintLibrary"));
        if (!IsValid(lib))
        {
            return false;
        }
        UFunction* fn = FindFunctionOnObject(lib, L"SetInputMode_GameOnly");
        if (!fn)
        {
            return false;
        }
        ParamBuffer params{fn};
        params.SetArg<UObject*>(0, playerController);
        lib->ProcessEvent(fn, params.Raw());
        return true;
    }

    auto GetShowMouseCursor(UObject* playerController) -> bool
    {
        if (!IsValid(playerController))
        {
            return false;
        }
        FProperty* prop = playerController->GetPropertyByNameInChain(L"bShowMouseCursor");
        if (!prop)
        {
            return false;
        }
        if (auto* boolProp = CastField<FBoolProperty>(prop))
        {
            return boolProp->GetPropertyValueInContainer(playerController);
        }
        if (auto* ptr = prop->ContainerPtrToValuePtr<bool>(playerController))
        {
            return *ptr;
        }
        return false;
    }

    auto SetShowMouseCursor(UObject* playerController, bool show) -> bool
    {
        return SetBoolProp(playerController, L"bShowMouseCursor", show);
    }
} // namespace ModManagerCore::UMG
