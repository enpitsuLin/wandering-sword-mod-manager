#include "SettingsMenuInjector.hpp"
#include "GameEventBus.hpp"
#include "KeybindRegistry.hpp"
#include "LuaBridge.hpp"
#include "UMGHelpers.hpp"
#include "Utf8Utils.hpp"

#include <DynamicOutput/DynamicOutput.hpp>

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <filesystem>
#include <format>
#include <optional>

namespace ModManagerCore
{
    using namespace RC::Unreal;

    namespace
    {
        struct WidgetAsset
        {
            std::wstring_view pkg;
            std::wstring_view cls;
        };

        constexpr WidgetAsset ASSET_CONFIG_TAB_BTN{
                L"/Game/JH/JHNeoUI/Modules/Config2/Tab/BP_JHConfigTabBtn",
                L"/Game/JH/JHNeoUI/Modules/Config2/Tab/BP_JHConfigTabBtn.BP_JHConfigTabBtn_C",
        };
        constexpr WidgetAsset ASSET_SECTION_PANEL{
                L"/Game/JH/JHNeoUI/Modules/Config2/video/VE_JHVideoPanel2",
                L"/Game/JH/JHNeoUI/Modules/Config2/video/VE_JHVideoPanel2.VE_JHVideoPanel2_C",
        };
        constexpr WidgetAsset ASSET_COMBO_LINE{
                L"/Game/JH/JHNeoUI/Modules/Config2/video/BPVE_JHConfigVideoItem2",
                L"/Game/JH/JHNeoUI/Modules/Config2/video/BPVE_JHConfigVideoItem2.BPVE_JHConfigVideoItem2_C",
        };
        constexpr WidgetAsset ASSET_LOCK_COMBO_LINE{
                L"/Game/JH/JHNeoUI/Modules/Config2/others/BPVE_JHConfig_WithLock",
                L"/Game/JH/JHNeoUI/Modules/Config2/others/BPVE_JHConfig_WithLock.BPVE_JHConfig_WithLock_C",
        };
        constexpr WidgetAsset ASSET_SLIDER_LINE{
                L"/Game/JH/JHNeoUI/Modules/Config2/volume_adjust/BPVE_JHConfigVolumeItem2",
                L"/Game/JH/JHNeoUI/Modules/Config2/volume_adjust/BPVE_JHConfigVolumeItem2.BPVE_JHConfigVolumeItem2_C",
        };
        constexpr WidgetAsset ASSET_BTN_T1{
                L"/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/BPCMP_JHBtn_T1",
                L"/Game/JH/JHNeoUI/Modules/Shared/Common/Btns/BPCMP_JHBtn_T1.BPCMP_JHBtn_T1_C",
        };
        constexpr WidgetAsset ASSET_TWO_TEXT{
                L"/Game/JH/JHNeoUI/Modules/Shared/Common/Text/BPVE_JHCommon2TXT",
                L"/Game/JH/JHNeoUI/Modules/Shared/Common/Text/BPVE_JHCommon2TXT.BPVE_JHCommon2TXT_C",
        };
        constexpr WidgetAsset ASSET_KEYBIND_LINE{
                L"/Game/JH/JHNeoUI/Modules/Config2/input_mapping/BPVE_InputMappingItem2",
                L"/Game/JH/JHNeoUI/Modules/Config2/input_mapping/BPVE_InputMappingItem2.BPVE_InputMappingItem2_C",
        };
        constexpr WidgetAsset ASSET_ALERT_SIMPLE{
                L"/Game/JH/JHNeoUI/Modules/Alert/Simple/BPCMP_JHAlert_Simple",
                L"/Game/JH/JHNeoUI/Modules/Alert/Simple/BPCMP_JHAlert_Simple.BPCMP_JHAlert_Simple_C",
        };

        constexpr std::wstring_view FALLBACK_TAB_ICON_PKG = L"/Game/JH/JHNeoUI/UIAssets/Config/shezhi67_qitashezhiTB";

        constexpr std::array<std::wstring_view, 6> ORIGINAL_TAB_FIELDS = {
                L"BTN_Sound",
                L"BTN_Video",
                L"BTN_Keys",
                L"BTN_Gamepad",
                L"BTN_Lan",
                L"BTN_Others",
        };

        auto CreateAssetWidget(const WidgetAsset& asset, UObject* playerController) -> UObject*
        {
            UClass* cls = UMG::LoadClassByPath(asset.pkg, asset.cls);
            if (!UMG::IsValid(cls))
            {
                return nullptr;
            }
            return UMG::CreateUserWidget(cls, playerController);
        }

        auto GetInnerButton(UObject* comp) -> UObject*
        {
            for (const auto name : {L"Btn", L"BTN", L"btn"})
            {
                if (UObject* btn = UMG::GetObjectProp(comp, name))
                {
                    return btn;
                }
            }
            return nullptr;
        }

        auto GetInnerText(UObject* comp) -> UObject*
        {
            for (const auto name : {L"txt", L"TXT", L"Txt"})
            {
                if (UObject* txt = UMG::GetObjectProp(comp, name))
                {
                    return txt;
                }
            }
            return nullptr;
        }

        struct LinearRgba
        {
            float r{1.0f};
            float g{1.0f};
            float b{1.0f};
            float a{1.0f};
        };

        auto SrgbByteToLinear(uint8_t channel) -> float
        {
            const float s = static_cast<float>(channel) / 255.0f;
            return (s <= 0.04045f) ? (s / 12.92f) : std::pow((s + 0.055f) / 1.055f, 2.2f);
        }

        auto ParseHexByte(std::string_view hex, size_t offset, uint8_t& out) -> bool
        {
            auto nibble = [](char c) -> int {
                if (c >= '0' && c <= '9') return c - '0';
                if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
                if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
                return -1;
            };
            const int hi = nibble(hex[offset]);
            const int lo = nibble(hex[offset + 1]);
            if (hi < 0 || lo < 0)
            {
                return false;
            }
            out = static_cast<uint8_t>((hi << 4) | lo);
            return true;
        }

        auto ParseColorString(std::string_view raw) -> std::optional<LinearRgba>
        {
            if (raw.empty())
            {
                return std::nullopt;
            }

            std::string lower(raw);
            std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });

            auto fromHex = [](uint8_t r, uint8_t g, uint8_t b, uint8_t a = 255) -> LinearRgba {
                return {SrgbByteToLinear(r), SrgbByteToLinear(g), SrgbByteToLinear(b), static_cast<float>(a) / 255.0f};
            };

            if (lower == "white" || lower == "default") return fromHex(0xF2, 0xEE, 0xE2);
            if (lower == "gold" || lower == "yellow")   return fromHex(0xFF, 0xD8, 0x66);
            if (lower == "green" || lower == "success") return fromHex(0x6B, 0xE6, 0x75);
            if (lower == "red" || lower == "error" || lower == "danger") return fromHex(0xFF, 0x5C, 0x5C);
            if (lower == "orange" || lower == "warning") return fromHex(0xFF, 0xA9, 0x4D);
            if (lower == "cyan" || lower == "info")     return fromHex(0x66, 0xE0, 0xFF);
            if (lower == "blue")                        return fromHex(0x6B, 0xA8, 0xFF);
            if (lower == "purple" || lower == "epic")   return fromHex(0xD1, 0x8B, 0xFF);

            std::string_view hex = lower;
            if (!hex.empty() && hex.front() == '#')
            {
                hex.remove_prefix(1);
            }
            if (hex.size() == 6 || hex.size() == 8)
            {
                uint8_t r = 255, g = 255, b = 255, a = 255;
                if (ParseHexByte(hex, 0, r) && ParseHexByte(hex, 2, g) && ParseHexByte(hex, 4, b) &&
                    (hex.size() == 6 || ParseHexByte(hex, 6, a)))
                {
                    return fromHex(r, g, b, a);
                }
            }
            return std::nullopt;
        }

        struct RichTextSpan
        {
            std::wstring text{};
            std::optional<LinearRgba> color{};
        };

        struct ParsedRichText
        {
            bool hasTags{false};
            std::vector<RichTextSpan> spans{};
        };

        auto DecodeXmlEntities(std::wstring_view text) -> std::wstring
        {
            std::wstring out{};
            out.reserve(text.size());
            size_t i = 0;
            while (i < text.size())
            {
                if (text[i] == L'&')
                {
                    if (text.substr(i, 4) == L"&lt;")
                    {
                        out.push_back(L'<');
                        i += 4;
                        continue;
                    }
                    if (text.substr(i, 4) == L"&gt;")
                    {
                        out.push_back(L'>');
                        i += 4;
                        continue;
                    }
                    if (text.substr(i, 5) == L"&amp;")
                    {
                        out.push_back(L'&');
                        i += 5;
                        continue;
                    }
                    if (text.substr(i, 6) == L"&quot;")
                    {
                        out.push_back(L'"');
                        i += 6;
                        continue;
                    }
                }
                out.push_back(text[i]);
                ++i;
            }
            return out;
        }

        // Parse <color=green>, <color=#FFD866>, or <color="green">
        auto TryParseColorTag(std::wstring_view tagInner, std::string& outColor) -> bool
        {
            auto isSpace = [](wchar_t c) { return c == L' ' || c == L'\t' || c == L'\r' || c == L'\n'; };
            auto lowerAscii = [](wchar_t c) -> wchar_t {
                return (c >= L'A' && c <= L'Z') ? static_cast<wchar_t>(c - L'A' + L'a') : c;
            };

            size_t pos = 0;
            while (pos < tagInner.size() && isSpace(tagInner[pos])) ++pos;

            if (pos + 5 > tagInner.size()) return false;
            if (lowerAscii(tagInner[pos]) != L'c' || lowerAscii(tagInner[pos + 1]) != L'o' ||
                lowerAscii(tagInner[pos + 2]) != L'l' || lowerAscii(tagInner[pos + 3]) != L'o' ||
                lowerAscii(tagInner[pos + 4]) != L'r')
            {
                return false;
            }
            pos += 5;

            while (pos < tagInner.size() && isSpace(tagInner[pos])) ++pos;
            if (pos >= tagInner.size() || tagInner[pos] != L'=') return false;
            ++pos;
            while (pos < tagInner.size() && isSpace(tagInner[pos])) ++pos;

            size_t end = tagInner.size();
            while (end > pos && isSpace(tagInner[end - 1])) --end;
            if (end <= pos) return false;

            // Allow optional surrounding quotes: <color=red> or <color="red">
            if (end - pos >= 2 && ((tagInner[pos] == L'"' && tagInner[end - 1] == L'"') ||
                                   (tagInner[pos] == L'\'' && tagInner[end - 1] == L'\'')))
            {
                ++pos;
                --end;
            }
            if (end <= pos) return false;

            const std::wstring_view valW = tagInner.substr(pos, end - pos);
            std::string ascii{};
            ascii.reserve(valW.size());
            for (const wchar_t ch : valW)
            {
                if (ch > 0x7F) return false;
                ascii.push_back(static_cast<char>(ch));
            }
            outColor = std::move(ascii);
            return true;
        }

        auto IsColorClosingTag(std::wstring_view tagInner) -> bool
        {
            auto isSpace = [](wchar_t c) { return c == L' ' || c == L'\t' || c == L'\r' || c == L'\n'; };
            auto lowerAscii = [](wchar_t c) -> wchar_t {
                return (c >= L'A' && c <= L'Z') ? static_cast<wchar_t>(c - L'A' + L'a') : c;
            };
            size_t start = 0;
            while (start < tagInner.size() && isSpace(tagInner[start])) ++start;
            size_t end = tagInner.size();
            while (end > start && isSpace(tagInner[end - 1])) --end;
            const std::wstring_view trimmed = tagInner.substr(start, end - start);
            if (trimmed.size() != 6 || trimmed[0] != L'/') return false;
            return lowerAscii(trimmed[1]) == L'c' && lowerAscii(trimmed[2]) == L'o' &&
                   lowerAscii(trimmed[3]) == L'l' && lowerAscii(trimmed[4]) == L'o' &&
                   lowerAscii(trimmed[5]) == L'r';
        }

        auto ParseRichText(std::wstring_view raw) -> ParsedRichText
        {
            ParsedRichText out{};
            std::vector<LinearRgba> colorStack{};
            std::wstring buffer{};

            auto flush = [&]() {
                if (!buffer.empty())
                {
                    RichTextSpan span{};
                    span.text = DecodeXmlEntities(buffer);
                    if (!colorStack.empty())
                    {
                        span.color = colorStack.back();
                    }
                    out.spans.push_back(std::move(span));
                    buffer.clear();
                }
            };

            size_t i = 0;
            while (i < raw.size())
            {
                if (raw[i] == L'<')
                {
                    const size_t closePos = raw.find(L'>', i + 1);
                    if (closePos != std::wstring_view::npos && closePos > i + 1 && (closePos - i) <= 48)
                    {
                        const std::wstring_view tagInner = raw.substr(i + 1, closePos - i - 1);
                        if (IsColorClosingTag(tagInner))
                        {
                            flush();
                            if (!colorStack.empty())
                            {
                                colorStack.pop_back();
                            }
                            out.hasTags = true;
                            i = closePos + 1;
                            continue;
                        }

                        std::string colorAttr{};
                        if (TryParseColorTag(tagInner, colorAttr))
                        {
                            if (auto parsedColor = ParseColorString(colorAttr); parsedColor.has_value())
                            {
                                flush();
                                colorStack.push_back(*parsedColor);
                                out.hasTags = true;
                                i = closePos + 1;
                                continue;
                            }
                        }
                    }
                }
                buffer.push_back(raw[i]);
                ++i;
            }
            flush();
            return out;
        }

        // Translate <color=...>...</color> tags into native RichTextStyle-16
        // tags (<R>, <G>, <Y>, <B>, <DY>, <P>, </>) for Alert/Confirm TXT_Desc.
        auto TranslateToNativeRichText(const std::string& raw) -> std::string
        {
            const std::wstring wide = Utf8::ToWide(raw);
            std::wstring out{};
            out.reserve(wide.size() + 16);

            size_t i = 0;
            while (i < wide.size())
            {
                if (wide[i] == L'<')
                {
                    const size_t closePos = wide.find(L'>', i + 1);
                    if (closePos != std::wstring::npos && closePos > i + 1 && (closePos - i) <= 48)
                    {
                        const std::wstring_view tagInner = std::wstring_view(wide).substr(i + 1, closePos - i - 1);
                        if (IsColorClosingTag(tagInner))
                        {
                            out.append(L"</>");
                            i = closePos + 1;
                            continue;
                        }
                        std::string colorAttr{};
                        if (TryParseColorTag(tagInner, colorAttr))
                        {
                            std::string lower = colorAttr;
                            std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
                            const wchar_t* mapped = nullptr;
                            if (lower == "red" || lower == "error" || lower == "danger") mapped = L"R";
                            else if (lower == "green" || lower == "success") mapped = L"G";
                            else if (lower == "blue" || lower == "cyan" || lower == "info") mapped = L"B";
                            else if (lower == "gold" || lower == "yellow") mapped = L"Y";
                            else if (lower == "orange" || lower == "warning") mapped = L"DY";
                            else if (lower == "purple" || lower == "epic") mapped = L"P";
                            if (mapped)
                            {
                                out.push_back(L'<');
                                out.append(mapped);
                                out.push_back(L'>');
                                i = closePos + 1;
                                continue;
                            }
                        }
                    }
                }
                out.push_back(wide[i]);
                ++i;
            }
            return Utf8::FromWide(DecodeXmlEntities(out));
        }

        auto PopulateRichBox(UObject* richBox, UObject* owner, UObject* templateTextBlock, const ParsedRichText& parsed, const LinearRgba& fallbackColor) -> void
        {
            UMG::ClearChildren(richBox);
            for (const auto& span : parsed.spans)
            {
                if (span.text.empty())
                {
                    continue;
                }
                UObject* tb = UMG::ConstructNativeWidget(L"/Script/UMG.TextBlock", owner);
                if (!tb)
                {
                    continue;
                }
                UMG::CopyTextBlockStyle(templateTextBlock, tb);
                UMG::SetTextBlockText(tb, span.text);
                const LinearRgba c = span.color.value_or(fallbackColor);
                UMG::SetTextBlockColor(tb, c.r, c.g, c.b, c.a);
                UMG::SetVisibility(tb, UMG::VIS_HIT_TEST_INVISIBLE);
                if (UObject* slot = UMG::AddChildToHorizontalBox(richBox, tb))
                {
                    UMG::SetSlotVerticalAlignment(slot, UMG::ALIGN_CENTER);
                }
            }
        }

        auto EstimateButtonWidth(std::wstring_view label) -> float
        {
            float textWidth = 0.0f;
            for (const wchar_t ch : label)
            {
                textWidth += (ch < 0x0080) ? 13.0f : 23.0f;
            }
            return std::clamp(textWidth + 56.0f, 164.0f, 360.0f);
        }

        auto IsGamepadConfirmDown(UObject* pc) -> bool
        {
            if (!Keybinds::IsGameWindowForeground())
            {
                return false;
            }
            if ((Keybinds::PollGamepadButtons() & Keybinds::GAMEPAD_A) != 0)
            {
                return true;
            }
            return UMG::IsInputKeyDown(pc, L"Gamepad_FaceButton_Bottom") || Keybinds::IsVkDown(VK_RETURN);
        }

        auto IsGamepadCancelDown(UObject* pc) -> bool
        {
            if (!Keybinds::IsGameWindowForeground())
            {
                return false;
            }
            if ((Keybinds::PollGamepadButtons() & Keybinds::GAMEPAD_B) != 0)
            {
                return true;
            }
            return UMG::IsInputKeyDown(pc, L"Gamepad_FaceButton_Right") || Keybinds::IsVkDown(VK_ESCAPE);
        }

        auto IsConfigView2Object(UObject* obj) -> bool
        {
            if (!UMG::IsValid(obj))
            {
                return false;
            }
            if (UClass* cls = obj->GetClassPrivate(); UMG::IsValid(cls))
            {
                const auto name = cls->GetName();
                return name == STR("BPMV_ConfigView2_C") || name == STR("JHNeoUIConfigModuleView2");
            }
            return false;
        }

        auto IsConfigTabBtnObject(UObject* obj) -> bool
        {
            if (!UMG::IsValid(obj))
            {
                return false;
            }
            if (UClass* cls = obj->GetClassPrivate(); UMG::IsValid(cls))
            {
                const auto name = cls->GetName();
                return name == STR("BP_JHConfigTabBtn_C") || name == STR("JHNeoUIConfigV2TabBtn");
            }
            return false;
        }
    } // namespace

    auto SettingsMenuInjector::Instance() -> SettingsMenuInjector&
    {
        static SettingsMenuInjector instance{};
        return instance;
    }

    auto SettingsMenuInjector::InstallHooks() -> void
    {
        if (m_hooksInstalled)
        {
            return;
        }

        m_engineTickId = Hook::RegisterEngineTickPreCallback(
                [this](auto&, UEngine*, float, bool) {
                    OnEngineTick();
                },
                {false, false, STR("ModManagerCore"), STR("SettingsMenuInjector")});

        m_pePreId = Hook::RegisterProcessEventPreCallback(
                [this](auto& iterationData, UObject* context, UFunction* function, void* params) {
                    if (OnProcessEventPre(context, function, params))
                    {
                        iterationData.PreventOriginalFunctionCall();
                    }
                },
                {false, false, STR("ModManagerCore"), STR("SettingsMenuInjector")});

        m_pePostId = Hook::RegisterProcessEventPostCallback(
                [this](auto&, UObject* context, UFunction* function, void* params) {
                    OnProcessEventPost(context, function, params);
                },
                {false, false, STR("ModManagerCore"), STR("SettingsMenuInjector")});

        m_hooksInstalled = true;
        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] GameThread & ProcessEvent hooks installed\n"));
    }

    auto SettingsMenuInjector::UninstallHooks() -> void
    {
        if (!m_hooksInstalled)
        {
            return;
        }
        if (m_engineTickId != Hook::ERROR_ID)
        {
            Hook::UnregisterCallback(m_engineTickId);
            m_engineTickId = Hook::ERROR_ID;
        }
        if (m_pePreId != Hook::ERROR_ID)
        {
            Hook::UnregisterCallback(m_pePreId);
            m_pePreId = Hook::ERROR_ID;
        }
        if (m_pePostId != Hook::ERROR_ID)
        {
            Hook::UnregisterCallback(m_pePostId);
            m_pePostId = Hook::ERROR_ID;
        }
        m_proxyCallbacks.clear();
        m_views.clear();
        m_hooksInstalled = false;
    }

    auto SettingsMenuInjector::OnProcessEventPre(UObject* context, UFunction* function, void* /*params*/) -> bool
    {
        if (!context || !function)
        {
            return false;
        }

        const FName fnName = function->GetNamePrivate();

        // 1. Intercept native Settings close when pressing Gamepad Cancel (B) / ESC inside MOD content,
        //    an open ComboBox, keybind capture, or an active ModCore Alert/Confirm dialog.
        if (!m_views.empty())
        {
            static const FName btnExitName(STR("BndEvt__BPMV_ConfigView2_BTN_EXIT_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"), FNAME_Add);
            static const FName hideName(STR("Hide"), FNAME_Add);
            static const FName notifyVmHideName(STR("NotifyVMHide"), FNAME_Add);
            static const FName visualHideName(STR("EVT_VisualHide"), FNAME_Add);

            if (fnName == btnExitName)
            {
                if (auto it = m_views.find(context); it != m_views.end())
                {
                    it->second.explicitExitRequested = true;
                }
            }
            else if (fnName == hideName || fnName == notifyVmHideName || fnName == visualHideName)
            {
                for (auto& [_, state] : m_views)
                {
                    UObject* configView = UMG::ResolveWeak(state.configView);
                    UObject* ownerVM = UMG::ResolveWeak(state.ownerVM);
                    if (!ownerVM && configView)
                    {
                        ownerVM = UMG::GetNeoUIOwnerVM(configView);
                        if (ownerVM)
                        {
                            state.ownerVM = UMG::MakeWeak(ownerVM);
                        }
                    }

                    const bool isTargetView = (configView && context == configView && (fnName == notifyVmHideName || fnName == visualHideName));
                    const bool isTargetVM = (ownerVM && context == ownerVM && fnName == hideName);
                    if (!isTargetView && !isTargetVM)
                    {
                        continue;
                    }

                    if (state.explicitExitRequested)
                    {
                        break;
                    }

                    UObject* pc = UMG::GetPlayerController();
                    const bool liveInContent = state.isModTabActive && IsFocusInsideModContent(state, pc);
                    const bool guarded = GetTickCount64() < state.cancelReturnGuardUntilTick;
                    const bool shouldIntercept = m_hasActiveDialog || m_isCapturingKeybind || state.anyModComboOpen || state.focusInModContent || liveInContent || guarded;
                    if (!shouldIntercept)
                    {
                        break;
                    }

                    const uint64_t now = GetTickCount64();
                    state.cancelReturnGuardUntilTick = now + 260;

                    if (m_hasActiveDialog)
                    {
                        CloseActiveDialog(false);
                    }
                    else if (m_isCapturingKeybind)
                    {
                        CancelKeybindCapture();
                    }
                    else if (!state.anyModComboOpen && (state.focusInModContent || liveInContent))
                    {
                        ReturnFocusToModTab(state, configView, L"InterceptHide");
                    }

                    if (fnName == hideName || fnName == notifyVmHideName)
                    {
                        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Intercepted {} to keep Settings open\n"), fnName.ToString());
                        return true;
                    }

                    // EVT_VisualHide fires after native C++ VM::Hide() may have already flipped internal visibility.
                    // Mark pending restore so OnEngineTick re-opens the Settings view straight onto the MOD tab if needed.
                    state.reopenToModTabPending = true;
                    RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Intercepted EVT_VisualHide while in MOD content; scheduling tab restore\n"));
                    return true;
                }
            }
        }

        // 2. Detached UImage proxies bind UButton::OnClicked / OnHovered to Widget::RemoveFromParent.
        //    Fast pointer lookup avoids any string allocation on hot ProcessEvent traffic.
        if (m_proxyCallbacks.empty())
        {
            return false;
        }
        auto cbIt = m_proxyCallbacks.find(context);
        if (cbIt == m_proxyCallbacks.end())
        {
            return false;
        }

        static const FName removeFromParentName(STR("RemoveFromParent"), FNAME_Add);
        if (fnName == removeFromParentName)
        {
            // Copy callback before invoking in case callback triggers UI rebuild and mutates m_proxyCallbacks
            auto callback = cbIt->second;
            if (callback)
            {
                callback();
            }
        }
        return false;
    }

    auto SettingsMenuInjector::OnProcessEventPost(UObject* context, UFunction* function, void* params) -> void
    {
        if (!context || !function)
        {
            return;
        }

        GameEventBus::Instance().OnProcessEventPost(context, function);

        static const FName establishTabBtnsName(STR("EstablishTabBtns"), FNAME_Add);
        static const FName syncTabIndexName(STR("EVT_SyncTabIndex"), FNAME_Add);
        static const FName visualShowName(STR("EVT_VisualShow"), FNAME_Add);
        static const FName handleMainBtnName(STR("HandleMainBtn"), FNAME_Add);
        static const FName updateActiveStatusName(STR("EVT_UpdateActiveStatus"), FNAME_Add);
        static const FName startShowName(STR("EVT_StartShow"), FNAME_Add);

        const FName fnName = function->GetNamePrivate();

        // Handle BPVE_MicroPopupMsg (Notify) and VE_GlobalMessage (Announce) EVT_StartShow
        if (fnName == startShowName && params)
        {
            if (UClass* cls = context->GetClassPrivate(); UMG::IsValid(cls))
            {
                const auto clsName = cls->GetName();
                if (clsName == STR("BPVE_MicroPopupMsg_C") || clsName == STR("JHNeoUIMicroPopupMsgVE"))
                {
                    int32_t msgNum = 1;
                    std::wstring msgContent{};
                    for (FProperty* prop : TFieldRange<FProperty>(function, EFieldIterationFlags::IncludeDeprecated))
                    {
                        if (!prop->HasAnyPropertyFlags(CPF_Parm) || prop->HasAnyPropertyFlags(CPF_ReturnParm))
                        {
                            continue;
                        }
                        if (auto* structProp = CastField<FStructProperty>(prop))
                        {
                            UStruct* itemStruct = structProp->GetStruct();
                            void* itemPtr = structProp->ContainerPtrToValuePtr<void>(params);
                            if (itemStruct && itemPtr)
                            {
                                if (FProperty* numProp = itemStruct->GetPropertyByNameInChain(L"MsgNum"))
                                {
                                    if (auto* ptr = numProp->ContainerPtrToValuePtr<int32_t>(itemPtr))
                                    {
                                        msgNum = *ptr;
                                    }
                                }
                                if (FProperty* contentProp = itemStruct->GetPropertyByNameInChain(L"MsgContent"))
                                {
                                    if (auto* ptr = contentProp->ContainerPtrToValuePtr<FText>(itemPtr))
                                    {
                                        msgContent = ptr->ToString();
                                    }
                                }
                            }
                        }
                        break;
                    }
                    if (UObject* txtNum = UMG::GetObjectProp(context, L"TXT_Num"))
                    {
                        if (msgNum == 0)
                        {
                            UMG::SetTextBlockText(txtNum, L"");
                            UMG::SetVisibility(txtNum, UMG::VIS_COLLAPSED);
                        }
                        else
                        {
                            UMG::SetVisibility(txtNum, UMG::VIS_HIT_TEST_INVISIBLE);
                        }
                    }

                    std::optional<LinearRgba> defaultColor{};
                    if (!m_pendingNotifyColors.empty() && !msgContent.empty())
                    {
                        for (auto it = m_pendingNotifyColors.begin(); it != m_pendingNotifyColors.end(); ++it)
                        {
                            if (it->text == msgContent)
                            {
                                defaultColor = LinearRgba{it->r, it->g, it->b, it->a};
                                m_pendingNotifyColors.erase(it);
                                break;
                            }
                        }
                    }

                    UObject* txtMain = UMG::GetObjectProp(context, L"TXT_Main");
                    UObject* ctMain = UMG::GetObjectProp(context, L"CT_Main");
                    UObject* existingRichBox = nullptr;
                    if (auto rbIt = m_richTextBoxes.find(context); rbIt != m_richTextBoxes.end())
                    {
                        existingRichBox = UMG::ResolveWeak(rbIt->second);
                    }

                    const ParsedRichText parsed = ParseRichText(msgContent);
                    if (parsed.hasTags && txtMain && ctMain)
                    {
                        UObject* richBox = existingRichBox;
                        if (!richBox)
                        {
                            richBox = UMG::ConstructNativeWidget(L"/Script/UMG.HorizontalBox", context);
                            if (richBox)
                            {
                                if (UObject* slot = UMG::AddChildToHorizontalBox(ctMain, richBox))
                                {
                                    UMG::SetSlotVerticalAlignment(slot, UMG::ALIGN_CENTER);
                                    UMG::SetSlotPadding(slot, 0.0f, 0.0f, 10.0f, 0.0f);
                                }
                                m_richTextBoxes[context] = UMG::MakeWeak(richBox);
                            }
                        }
                        if (richBox)
                        {
                            const LinearRgba baseColor = defaultColor.value_or(LinearRgba{0.94f, 0.92f, 0.86f, 1.0f});
                            PopulateRichBox(richBox, context, txtMain, parsed, baseColor);
                            UMG::SetVisibility(txtMain, UMG::VIS_COLLAPSED);
                            UMG::SetVisibility(richBox, UMG::VIS_HIT_TEST_INVISIBLE);
                        }
                    }
                    else
                    {
                        if (existingRichBox)
                        {
                            UMG::SetVisibility(existingRichBox, UMG::VIS_COLLAPSED);
                        }
                        if (txtMain)
                        {
                            UMG::SetVisibility(txtMain, UMG::VIS_HIT_TEST_INVISIBLE);
                            if (defaultColor.has_value())
                            {
                                UMG::SetTextBlockColor(txtMain, defaultColor->r, defaultColor->g, defaultColor->b, defaultColor->a);
                            }
                        }
                    }
                    return;
                }

                if (clsName == STR("VE_GlobalMessage_C") || clsName == STR("GlobalMessageModuleVE"))
                {
                    std::wstring msgText{};
                    for (FProperty* prop : TFieldRange<FProperty>(function, EFieldIterationFlags::IncludeDeprecated))
                    {
                        if (!prop->HasAnyPropertyFlags(CPF_Parm) || prop->HasAnyPropertyFlags(CPF_ReturnParm))
                        {
                            continue;
                        }
                        if (auto* ptr = prop->ContainerPtrToValuePtr<FText>(params))
                        {
                            msgText = ptr->ToString();
                        }
                        break;
                    }

                    std::optional<LinearRgba> defaultColor{};
                    if (!m_pendingAnnounceColors.empty() && !msgText.empty())
                    {
                        for (auto it = m_pendingAnnounceColors.begin(); it != m_pendingAnnounceColors.end(); ++it)
                        {
                            if (it->text == msgText)
                            {
                                defaultColor = LinearRgba{it->r, it->g, it->b, it->a};
                                m_pendingAnnounceColors.erase(it);
                                break;
                            }
                        }
                    }

                    UObject* txtBlock = UMG::GetObjectProp(context, L"TextBlock_173");
                    UObject* solidBg = UMG::GetObjectProp(context, L"SolidBG");
                    UObject* existingRichBox = nullptr;
                    if (auto rbIt = m_richTextBoxes.find(context); rbIt != m_richTextBoxes.end())
                    {
                        existingRichBox = UMG::ResolveWeak(rbIt->second);
                    }

                    const ParsedRichText parsed = ParseRichText(msgText);
                    if (parsed.hasTags && txtBlock && solidBg)
                    {
                        UObject* richBox = existingRichBox;
                        if (!richBox)
                        {
                            richBox = UMG::ConstructNativeWidget(L"/Script/UMG.HorizontalBox", context);
                            if (richBox)
                            {
                                m_richTextBoxes[context] = UMG::MakeWeak(richBox);
                            }
                        }
                        if (richBox)
                        {
                            const LinearRgba baseColor = defaultColor.value_or(LinearRgba{1.0f, 1.0f, 1.0f, 1.0f});
                            PopulateRichBox(richBox, context, txtBlock, parsed, baseColor);
                            UMG::SetVisibility(richBox, UMG::VIS_HIT_TEST_INVISIBLE);
                            if (UObject* borderSlot = UMG::SetBorderContent(solidBg, richBox))
                            {
                                UMG::SetSlotHorizontalAlignment(borderSlot, UMG::ALIGN_CENTER);
                                UMG::SetSlotVerticalAlignment(borderSlot, UMG::ALIGN_CENTER);
                                UMG::SetSlotPadding(borderSlot, 40.0f, 0.0f, 40.0f, 0.0f);
                            }
                        }
                    }
                    else if (txtBlock)
                    {
                        if (solidBg && existingRichBox)
                        {
                            if (UObject* borderSlot = UMG::SetBorderContent(solidBg, txtBlock))
                            {
                                UMG::SetSlotHorizontalAlignment(borderSlot, UMG::ALIGN_CENTER);
                                UMG::SetSlotVerticalAlignment(borderSlot, UMG::ALIGN_CENTER);
                                UMG::SetSlotPadding(borderSlot, 40.0f, 0.0f, 40.0f, 0.0f);
                            }
                        }
                        const LinearRgba c = defaultColor.value_or(LinearRgba{1.0f, 1.0f, 1.0f, 1.0f});
                        UMG::SetTextBlockColor(txtBlock, c.r, c.g, c.b, c.a);
                    }
                    return;
                }
            }
        }

        if (fnName == establishTabBtnsName && IsConfigView2Object(context))
        {
            InjectIntoConfigView(context);
            return;
        }

        if (fnName == syncTabIndexName && IsConfigView2Object(context))
        {
            if (auto* state = InjectIntoConfigView(context))
            {
                SetModTabActive(*state, false);
            }
            return;
        }

        if (fnName == visualShowName && IsConfigView2Object(context))
        {
            if (auto* state = InjectIntoConfigView(context))
            {
                // When the settings window re-opens, always resync with the active native tab
                ReconcileTabFocusState(*state, context);
            }
            return;
        }

        if (fnName == handleMainBtnName && IsConfigTabBtnObject(context))
        {
            if (auto* state = FindStateForOriginalTabBtn(context); state && state->isModTabActive)
            {
                if (UObject* view = UMG::ResolveWeak(state->configView))
                {
                    RestoreOriginalTab(*state, view, context, L"HandleMainBtn");
                }
            }
            return;
        }

        if (fnName == updateActiveStatusName && IsConfigTabBtnObject(context))
        {
            if (auto* state = FindStateForOriginalTabBtn(context); state && state->isModTabActive)
            {
                // If any built-in tab button's active image was turned visible, deactivate our tab
                if (UObject* activeImg = UMG::GetObjectProp(context, L"IMG_Active"); UMG::IsVisible(activeImg))
                {
                    SetModTabActive(*state, false);
                }
            }
        }
    }

    auto SettingsMenuInjector::OnEngineTick() -> void
    {
        // 1. Update GameEventBus snapshot and dispatch pending callbacks / game events / UI commands on GameThread
        GameEventBus::Instance().OnEngineTick();
        ProcessUiCommands();
        PollActiveDialog();

        auto gameEvents = GameEventBus::Instance().DrainPendingEvents();
        for (const auto& ev : gameEvents)
        {
            if (ev.cppCallback)
            {
                ev.cppCallback(ev.arg1, ev.arg2);
            }
            if (ev.luaCallbackRef > 0)
            {
                LuaBridge::Instance().DispatchGameEvent(ev);
            }
        }

        auto callbacks = ConfigStore::Instance().DrainPendingCallbacks();
        for (const auto& cb : callbacks)
        {
            if (cb.isClick && cb.cppOnClick)
            {
                cb.cppOnClick();
            }
            else if (!cb.isClick && cb.cppOnChange)
            {
                cb.cppOnChange(cb.value);
            }
            if (cb.luaCallbackRef >= 0)
            {
                LuaBridge::Instance().DispatchLuaCallback(cb);
            }
        }

        // 2. One-time scan in case ConfigView2 was already constructed before hooks ran
        if (!m_initialScanDone)
        {
            m_initialScanDone = true;
            if (UObject* existing = UObjectGlobals::FindFirstOf(STR("JHNeoUIConfigModuleView2")); UMG::IsValid(existing))
            {
                InjectIntoConfigView(existing);
            }
        }

        // 3. Reconcile & sync all active injected ConfigView2 instances
        const uint64_t latestStructVer = ConfigStore::Instance().GetStructureVersion();
        const uint64_t latestValVer = ConfigStore::Instance().GetValueVersion();
        bool anyConfigVisible = false;
        bool anyModTabActive = false;

        for (auto it = m_views.begin(); it != m_views.end();)
        {
            UObject* configView = UMG::ResolveWeak(it->second.configView);
            if (!configView)
            {
                ClearViewProxies(it->second);
                it = m_views.erase(it);
                continue;
            }

            auto& state = it->second;

            if (state.builtStructureVersion != latestStructVer)
            {
                if (UObject* pc = UMG::GetPlayerController())
                {
                    RebuildModPage(state, configView, pc);
                }
            }
            else if (state.syncedValueVersion != latestValVer)
            {
                SyncValuesToWidgets(state);
            }

            ReconcileTabFocusState(state, configView);

            const bool viewVisible = UMG::IsVisible(configView);
            if (viewVisible)
            {
                anyConfigVisible = true;
            }

            if (state.isModTabActive)
            {
                if (viewVisible)
                {
                    anyModTabActive = true;
                }
                PollActiveControls(state, configView);
            }

            ++it;
        }

        // 4. Keybind capture & global hotkey dispatch
        PollKeybindCapture(anyModTabActive && !m_hasActiveDialog);
        PollGlobalHotkeys(anyConfigVisible || m_hasActiveDialog);
    }

    auto SettingsMenuInjector::ReconcileTabFocusState(InjectedViewState& state, UObject* configView) -> void
    {
        if (!UMG::IsVisible(configView))
        {
            if (state.reopenToModTabPending)
            {
                state.reopenToModTabPending = false;
                state.pendingFocusModTab = true;
                UObject* ownerVM = UMG::ResolveWeak(state.ownerVM);
                if (!ownerVM)
                {
                    ownerVM = UMG::GetNeoUIOwnerVM(configView);
                    if (ownerVM)
                    {
                        state.ownerVM = UMG::MakeWeak(ownerVM);
                    }
                }
                if (ownerVM)
                {
                    UMG::CallShowVM(ownerVM);
                }
                return;
            }

            state.wasViewVisible = false;
            state.wasModBtnHovered = false;
            state.wasModBtnFocused = false;
            state.focusInModContent = false;
            state.anyModComboOpen = false;
            state.prevConfirmDown = false;
            state.prevCancelDown = false;
            state.explicitExitRequested = false;
            state.wasOrigTabHovered.fill(false);
            state.wasOrigTabFocused.fill(false);
            return;
        }

        state.reopenToModTabPending = false;
        state.explicitExitRequested = false;

        if (!UMG::ResolveWeak(state.ownerVM))
        {
            if (UObject* vm = UMG::GetNeoUIOwnerVM(configView))
            {
                state.ownerVM = UMG::MakeWeak(vm);
            }
        }

        // Re-bind explicit Slate navigation after the view becomes visible, because Slate rebuilds
        // SWidgets in child order (BTN_Others before modHitBtn) and earlier Explicit targets are null.
        if (!state.wasViewVisible)
        {
            state.wasViewVisible = true;
            UpdateGamepadNavigation(state, configView);
        }

        if (state.pendingFocusModTab)
        {
            state.pendingFocusModTab = false;
            ActivateModTab(state, configView, L"CancelRestore");
            ReturnFocusToModTab(state, configView, L"CancelRestore");
            return;
        }

        // Guard 1: Keep visual active state strictly synced with the WidgetSwitcher's active page.
        if (state.isModTabActive)
        {
            UObject* switcher = UMG::GetObjectProp(configView, L"CT_Contents");
            UObject* modPage = UMG::ResolveWeak(state.modPageRoot);
            if (switcher && modPage)
            {
                UObject* activeWidget = UMG::GetActiveWidget(switcher);
                if (activeWidget && activeWidget != modPage)
                {
                    RC::Output::send<RC::LogLevel::Verbose>(STR("[ModManagerCore] Switcher moved away from MOD page; deactivating MOD tab\n"));
                    SetModTabActive(state, false);
                }
            }
        }

        UObject* pc = UMG::GetPlayerController();
        const bool gamepadMode = UMG::IsGamepadMode(configView);

        // Guard 2: Edge-triggered hover & gamepad/keyboard focus detection across all 7 tabs.
        bool nowModHovered = false;
        bool nowModFocused = false;
        if (UObject* hitBtn = UMG::ResolveWeak(state.modHitBtn))
        {
            nowModHovered = UMG::IsHovered(hitBtn);
            nowModFocused = UMG::HasAnyUserFocus(hitBtn);
        }
        const bool modHoverEntered = nowModHovered && !state.wasModBtnHovered;
        const bool modFocusEntered = nowModFocused && !state.wasModBtnFocused;
        state.wasModBtnHovered = nowModHovered;
        state.wasModBtnFocused = nowModFocused;

        // Keep native gamepad focus border (JHGPCBtn_ActiveBG) in sync with focus state.
        if (UObject* visualTab = UMG::ResolveWeak(state.visualTabBtn))
        {
            if (UObject* gpActive = UMG::GetObjectProp(visualTab, L"JHGPCBtn_ActiveBG"))
            {
                UMG::SetVisibility(gpActive, (gamepadMode && nowModFocused) ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
            }
        }

        UObject* newlyHoveredOrigBtn = nullptr;
        UObject* newlyFocusedOrigBtn = nullptr;
        for (size_t i = 0; i < ORIGINAL_TAB_FIELDS.size(); ++i)
        {
            UObject* origBtn = UMG::GetObjectProp(configView, ORIGINAL_TAB_FIELDS[i]);
            UObject* innerBtn = origBtn ? UMG::GetObjectProp(origBtn, L"BTN_Normal") : nullptr;
            const bool nowHovered = innerBtn ? UMG::IsHovered(innerBtn) : false;
            const bool nowFocused = origBtn ? UMG::HasFocusOrFocusedDescendants(origBtn, pc) : false;
            if (nowHovered && !state.wasOrigTabHovered[i])
            {
                newlyHoveredOrigBtn = origBtn;
            }
            if (nowFocused && !state.wasOrigTabFocused[i])
            {
                newlyFocusedOrigBtn = origBtn;
            }
            state.wasOrigTabHovered[i] = nowHovered;
            state.wasOrigTabFocused[i] = nowFocused;
        }

        if ((modFocusEntered || modHoverEntered || (nowModFocused && !newlyFocusedOrigBtn) || (!gamepadMode && nowModHovered && !newlyHoveredOrigBtn)) && !state.isModTabActive)
        {
            const wchar_t* reason = modFocusEntered ? L"FocusEdge" : (nowModFocused ? L"FocusSteady" : (modHoverEntered ? L"HoverEdge" : L"HoverSteady"));
            ActivateModTab(state, configView, reason);
            return;
        }

        UObject* targetOrigBtn = newlyFocusedOrigBtn ? newlyFocusedOrigBtn : newlyHoveredOrigBtn;
        if (targetOrigBtn && state.isModTabActive)
        {
            RestoreOriginalTab(state, configView, targetOrigBtn, newlyFocusedOrigBtn ? L"FocusEdge" : L"HoverEdge");
            return;
        }

        // Pressing Gamepad Confirm (A) or Enter while focused on the left "MOD管理" tab enters the right-hand controls.
        const bool confirmDown = IsGamepadConfirmDown(pc);
        const bool confirmEdge = confirmDown && !state.prevConfirmDown;
        state.prevConfirmDown = confirmDown;
        state.confirmEdgeThisTick = confirmEdge;

        if (confirmEdge && state.isModTabActive && nowModFocused && !m_hasActiveDialog)
        {
            state.confirmEdgeThisTick = false;
            if (FocusFirstModControl(state, configView))
            {
                state.focusInModContent = true;
                RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Entered MOD content (ConfirmKey)\n"));
            }
        }
    }

    auto SettingsMenuInjector::UpdateGamepadNavigation(InjectedViewState& state, UObject* configView) -> void
    {
        UObject* hitBtn = UMG::ResolveWeak(state.modHitBtn);
        if (!hitBtn || !UMG::IsValid(configView))
        {
            return;
        }

        UMG::SetBoolProp(hitBtn, L"IsFocusable", true);

        // Link BTN_Others (last built-in tab, whose Down rule defaults to Stop) <-> modHitBtn.
        UObject* lastOrigTab = UMG::GetObjectProp(configView, L"BTN_Others");
        if (!lastOrigTab)
        {
            for (auto it = ORIGINAL_TAB_FIELDS.rbegin(); it != ORIGINAL_TAB_FIELDS.rend(); ++it)
            {
                if (UObject* candidate = UMG::GetObjectProp(configView, *it))
                {
                    lastOrigTab = candidate;
                    break;
                }
            }
        }
        const bool viewVisible = UMG::IsVisible(configView);
        auto linkDownToModTab = [&](UObject* src) {
            if (!UMG::IsValid(src))
            {
                return;
            }
            if (viewVisible)
            {
                UMG::SetNavigationRuleExplicit(src, UMG::NAV_DOWN, hitBtn);
            }
            else
            {
                UMG::SetNavigationRuleBase(src, UMG::NAV_DOWN, UMG::NAV_RULE_ESCAPE);
            }
        };

        if (lastOrigTab)
        {
            linkDownToModTab(lastOrigTab);
            if (UObject* gpBtn = UMG::GetObjectProp(lastOrigTab, L"BTN_ConfigTabBtn"))
            {
                linkDownToModTab(gpBtn);
                if (UObject* btnMain = UMG::GetObjectProp(gpBtn, L"BtnMain"))
                {
                    linkDownToModTab(btnMain);
                }
            }
            if (UObject* normalBtn = UMG::GetObjectProp(lastOrigTab, L"BTN_Normal"))
            {
                linkDownToModTab(normalBtn);
            }
            if (viewVisible)
            {
                UMG::SetNavigationRuleExplicit(hitBtn, UMG::NAV_UP, lastOrigTab);
            }
            else
            {
                UMG::SetNavigationRuleBase(hitBtn, UMG::NAV_UP, UMG::NAV_RULE_ESCAPE);
            }
        }
        else
        {
            UMG::SetNavigationRuleBase(hitBtn, UMG::NAV_UP, UMG::NAV_RULE_ESCAPE);
        }

        UMG::SetNavigationRuleBase(hitBtn, UMG::NAV_DOWN, UMG::NAV_RULE_STOP);
        UMG::SetNavigationRuleBase(hitBtn, UMG::NAV_LEFT, UMG::NAV_RULE_STOP);
        // Match the 6 built-in tabs: pressing Right on the tab list does NOT enter the content pane;
        // the user presses Gamepad Confirm (A) to enter and Gamepad Cancel (B) to return to the tab.
        UMG::SetNavigationRuleBase(hitBtn, UMG::NAV_RIGHT, UMG::NAV_RULE_STOP);

        // Configure right-hand MOD page controls to match native Config sub-pages:
        // non-slider controls block Left/Right so only Confirm/Cancel enters and exits the content pane.
        UObject* firstFocusable = nullptr;
        for (const auto& ctrl : state.controls)
        {
            if (ctrl.type == ItemType::Info)
            {
                continue;
            }
            UObject* interactive = UMG::ResolveWeak(ctrl.interactiveWidget);
            if (!interactive)
            {
                continue;
            }

            if (ctrl.type == ItemType::Keybind)
            {
                // Keybind rows are keyboard/mouse-only and intentionally skipped by gamepad focus navigation.
                UMG::SetBoolProp(interactive, L"IsFocusable", false);
                continue;
            }

            if (ctrl.type == ItemType::Button)
            {
                UMG::SetBoolProp(interactive, L"IsFocusable", true);
            }

            if (ctrl.type != ItemType::Slider)
            {
                UMG::SetNavigationRuleBase(interactive, UMG::NAV_LEFT, UMG::NAV_RULE_STOP);
                UMG::SetNavigationRuleBase(interactive, UMG::NAV_RIGHT, UMG::NAV_RULE_STOP);
            }

            if (!firstFocusable && !ctrl.sectionCollapsed && UMG::IsVisible(interactive))
            {
                firstFocusable = interactive;
            }
        }

        if (UObject* modRevert = UMG::ResolveWeak(state.modRevertBtn))
        {
            if (UObject* innerRevert = GetInnerButton(modRevert))
            {
                UMG::SetBoolProp(innerRevert, L"IsFocusable", true);
                UMG::SetNavigationRuleBase(innerRevert, UMG::NAV_LEFT, UMG::NAV_RULE_STOP);
                UMG::SetNavigationRuleBase(innerRevert, UMG::NAV_DOWN, UMG::NAV_RULE_STOP);
                UMG::SetNavigationRuleBase(innerRevert, UMG::NAV_RIGHT, UMG::NAV_RULE_STOP);
            }
        }

        if (viewVisible)
        {
            RC::Output::send<RC::LogLevel::Normal>(
                    STR("[ModManagerCore] Gamepad navigation wired (lastOrigTab={}, firstControl={})\n"),
                    lastOrigTab != nullptr ? L"ok" : L"null",
                    firstFocusable != nullptr ? L"ok" : L"null");
        }
    }

    auto SettingsMenuInjector::IsFocusInsideModContent(const InjectedViewState& state, UObject* playerController) const -> bool
    {
        if (UObject* modPage = UMG::ResolveWeak(state.modPageRoot))
        {
            if (UMG::HasFocusOrFocusedDescendants(modPage, playerController))
            {
                return true;
            }
        }
        if (UObject* modRevert = UMG::ResolveWeak(state.modRevertBtn))
        {
            if (UMG::HasFocusOrFocusedDescendants(modRevert, playerController))
            {
                return true;
            }
        }
        return false;
    }

    auto SettingsMenuInjector::ReturnFocusToModTab(InjectedViewState& state, UObject* configView, const wchar_t* reason) -> bool
    {
        UObject* hitBtn = UMG::ResolveWeak(state.modHitBtn);
        UObject* pc = UMG::GetPlayerController();
        if (!hitBtn || !pc)
        {
            return false;
        }
        const bool ok = UMG::SetUserFocus(hitBtn, pc);
        state.focusInModContent = false;
        state.cancelReturnGuardUntilTick = GetTickCount64() + 260;

        // Clear active row highlight on right-hand controls immediately
        for (auto& ctrl : state.controls)
        {
            if (ctrl.lastFocused)
            {
                ctrl.lastFocused = false;
                if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                {
                    if (UObject* imgActive = UMG::GetObjectProp(row, L"IMG_Active"))
                    {
                        UMG::SetVisibility(imgActive, UMG::VIS_COLLAPSED);
                    }
                }
            }
        }
        if (UMG::IsValid(configView))
        {
            if (UObject* scrollBox = UMG::GetObjectProp(configView, L"SB_Global"))
            {
                UMG::SetScrollOffset(scrollBox, 0.0f);
            }
        }
        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Returned focus to MOD tab ({})\n"), reason ? reason : L"unknown");
        return ok;
    }

    auto SettingsMenuInjector::FocusFirstModControl(InjectedViewState& state, UObject* configView) -> bool
    {
        UObject* pc = UMG::GetPlayerController();
        UObject* scrollBox = UMG::GetObjectProp(configView, L"SB_Global");
        for (const auto& ctrl : state.controls)
        {
            if (ctrl.type == ItemType::Info || ctrl.type == ItemType::Keybind || ctrl.sectionCollapsed)
            {
                continue;
            }
            UObject* interactive = UMG::ResolveWeak(ctrl.interactiveWidget);
            if (!interactive || !UMG::IsVisible(interactive))
            {
                continue;
            }
            if (UMG::SetUserFocus(interactive, pc))
            {
                if (scrollBox)
                {
                    if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                    {
                        UMG::ScrollWidgetIntoView(scrollBox, row);
                    }
                }
                return true;
            }
        }
        return false;
    }

    auto SettingsMenuInjector::LoadModTabIcon(UObject* worldContext) -> UObject*
    {
        if (UObject* cached = UMG::ResolveWeak(m_cachedIconTexture))
        {
            return cached;
        }

        const auto pngPath = ConfigStore::Instance().GetAssetsDirectory() / L"mod_tab_icon.png";
        std::error_code ec{};
        if (std::filesystem::exists(pngPath, ec))
        {
            const auto absPath = std::filesystem::absolute(pngPath, ec);
            if (!ec)
            {
                if (UObject* imported = UMG::ImportTexture2DFromFile(worldContext, absPath.wstring()))
                {
                    m_cachedIconTexture = UMG::MakeWeak(imported);
                    RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Loaded custom tab icon: {}\n"), absPath.wstring());
                    return imported;
                }
            }
        }

        if (UObject* fallback = UMG::LoadTexture2DAsset(FALLBACK_TAB_ICON_PKG))
        {
            m_cachedIconTexture = UMG::MakeWeak(fallback);
            return fallback;
        }
        return nullptr;
    }

    auto SettingsMenuInjector::ApplyModTabVisuals(UObject* visualTab, UObject* worldContext) -> void
    {
        if (!UMG::IsValid(visualTab))
        {
            return;
        }

        UMG::SetVisibility(visualTab, UMG::VIS_HIT_TEST_INVISIBLE);

        if (UObject* gpBtn = UMG::GetObjectProp(visualTab, L"BTN_ConfigTabBtn"))
        {
            UMG::SetVisibility(gpBtn, UMG::VIS_COLLAPSED);
            UMG::ClearMulticastDelegate(gpBtn, L"OnBtnClicked");
        }
        if (UObject* gpActive = UMG::GetObjectProp(visualTab, L"JHGPCBtn_ActiveBG"))
        {
            UMG::SetVisibility(gpActive, UMG::VIS_COLLAPSED);
        }

        UMG::SetFTextProp(visualTab, L"TXT_Title", L"MOD管理");
        if (UObject* txt = GetInnerText(visualTab))
        {
            UMG::SetTextBlockText(txt, L"MOD管理");
        }

        if (UObject* iconImg = UMG::GetObjectProp(visualTab, L"IMG_Icon"))
        {
            if (UObject* iconTex = LoadModTabIcon(worldContext))
            {
                UMG::SetImageBrushFromTexture(iconImg, iconTex, false);
                // Keep exact built-in 34px width (centered at x=29) with 28px height matching our 68x56 icon canvas.
                if (UObject* slot = UMG::GetObjectProp(iconImg, L"Slot"))
                {
                    UMG::SetCanvasSlotSize(slot, 34.0f, 28.0f);
                }
            }
        }
    }

    auto SettingsMenuInjector::SetModTabActive(InjectedViewState& state, bool isActive) -> void
    {
        state.isModTabActive = isActive;
        if (UObject* visualTab = UMG::ResolveWeak(state.visualTabBtn))
        {
            UMG::CallUpdateActiveStatus(visualTab, isActive);
        }
        if (UObject* modRevert = UMG::ResolveWeak(state.modRevertBtn))
        {
            UMG::SetVisibility(modRevert, isActive ? UMG::VIS_VISIBLE : UMG::VIS_COLLAPSED);
        }
    }

    auto SettingsMenuInjector::ActivateModTab(InjectedViewState& state, UObject* configView, const wchar_t* reason) -> void
    {
        if (!UMG::IsValid(configView))
        {
            return;
        }
        UObject* switcher = UMG::GetObjectProp(configView, L"CT_Contents");
        UObject* modPage = UMG::ResolveWeak(state.modPageRoot);
        if (state.isModTabActive && switcher && modPage && UMG::GetActiveWidget(switcher) == modPage)
        {
            return;
        }

        for (const auto fieldName : ORIGINAL_TAB_FIELDS)
        {
            if (UObject* origBtn = UMG::GetObjectProp(configView, fieldName))
            {
                UMG::CallUpdateActiveStatus(origBtn, false);
            }
        }

        SetModTabActive(state, true);

        if (switcher && modPage)
        {
            UMG::SetActiveWidget(switcher, modPage);
        }
        if (UObject* scrollBox = UMG::GetObjectProp(configView, L"SB_Global"))
        {
            UMG::SetScrollOffset(scrollBox, 0.0f);
        }
        if (UObject* enterTip = UMG::GetObjectProp(configView, L"TXT_EnterTip"))
        {
            UMG::SetVisibility(enterTip, UMG::VIS_COLLAPSED);
        }
        if (UObject* revertBtn = UMG::GetObjectProp(configView, L"Btn_Revert2"))
        {
            UMG::SetVisibility(revertBtn, UMG::VIS_COLLAPSED);
        }
        if (UObject* modRevert = UMG::ResolveWeak(state.modRevertBtn))
        {
            UMG::SetVisibility(modRevert, UMG::VIS_VISIBLE);
        }

        // Now that modPage is the active page of CT_Contents, refresh Right navigation to its first control.
        UpdateGamepadNavigation(state, configView);

        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Activated MOD tab ({})\n"), reason ? reason : L"unknown");
    }

    auto SettingsMenuInjector::RestoreOriginalTab(InjectedViewState& state, UObject* configView, UObject* origBtn, const wchar_t* reason) -> void
    {
        if (!UMG::IsValid(configView) || !state.isModTabActive)
        {
            return;
        }

        SetModTabActive(state, false);

        const int32_t tabIndex = UMG::GetInt32Prop(origBtn, L"TabIndex", 0);
        for (const auto fieldName : ORIGINAL_TAB_FIELDS)
        {
            if (UObject* btn = UMG::GetObjectProp(configView, fieldName))
            {
                UMG::CallUpdateActiveStatus(btn, btn == origBtn);
            }
        }
        UMG::CallSyncTabIndex(configView, tabIndex);

        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Restored built-in tab {} ({})\n"), tabIndex, reason ? reason : L"unknown");
    }

    auto SettingsMenuInjector::BindButtonProxy(UObject* uButton,
                                               std::wstring_view delegateName,
                                               UObject* owner,
                                               std::vector<FWeakObjectPtr>& proxyBucket,
                                               std::function<void()> callback,
                                               bool clearExisting,
                                               bool allowFocus) -> bool
    {
        if (!UMG::IsValid(uButton) || !UMG::IsValid(owner))
        {
            return false;
        }

        UObject* proxy = UMG::ConstructNativeWidget(L"/Script/UMG.Image", owner);
        if (!proxy)
        {
            return false;
        }

        if (clearExisting)
        {
            UMG::SetVisibility(uButton, UMG::VIS_VISIBLE);
            UMG::SetIsEnabled(uButton, true);
            UMG::SetBoolProp(uButton, L"IsFocusable", allowFocus);
            UMG::ClearMulticastDelegate(uButton, delegateName);
        }

        if (!UMG::AddMulticastDelegate(uButton, delegateName, proxy, L"RemoveFromParent"))
        {
            return false;
        }

        proxyBucket.push_back(UMG::MakeWeak(proxy));
        m_proxyCallbacks[proxy] = std::move(callback);
        return true;
    }

    auto SettingsMenuInjector::ClearProxyBucket(std::vector<FWeakObjectPtr>& bucket) -> void
    {
        for (const auto& weakProxy : bucket)
        {
            if (UObject* proxy = weakProxy.Get())
            {
                m_proxyCallbacks.erase(proxy);
            }
        }
        bucket.clear();
    }

    auto SettingsMenuInjector::ClearViewProxies(InjectedViewState& state) -> void
    {
        ClearProxyBucket(state.tabProxyObjects);
        ClearProxyBucket(state.pageProxyObjects);
    }

    auto SettingsMenuInjector::FindStateForOriginalTabBtn(UObject* tabBtn) -> InjectedViewState*
    {
        for (auto& [_, state] : m_views)
        {
            UObject* configView = UMG::ResolveWeak(state.configView);
            if (!configView)
            {
                continue;
            }
            for (const auto fieldName : ORIGINAL_TAB_FIELDS)
            {
                if (UMG::GetObjectProp(configView, fieldName) == tabBtn)
                {
                    return &state;
                }
            }
        }
        return nullptr;
    }

    auto SettingsMenuInjector::InjectIntoConfigView(UObject* configView) -> InjectedViewState*
    {
        if (!UMG::IsValid(configView))
        {
            return nullptr;
        }

        if (auto it = m_views.find(configView); it != m_views.end())
        {
            if (UMG::ResolveWeak(it->second.visualTabBtn) && UMG::ResolveWeak(it->second.modPageRoot))
            {
                return &it->second;
            }
            ClearViewProxies(it->second);
            m_views.erase(it);
        }

        UObject* tabBox = UMG::GetObjectProp(configView, L"CT_TabBtns");
        UObject* switcher = UMG::GetObjectProp(configView, L"CT_Contents");
        UObject* playerController = UMG::GetPlayerController();
        if (!tabBox || !switcher || !playerController)
        {
            return nullptr;
        }

        auto [it, _] = m_views.emplace(configView, InjectedViewState{});
        InjectedViewState& state = it->second;
        state.configView = UMG::MakeWeak(configView);

        // 1. Create Overlay wrapping HitTestInvisible native BP_JHConfigTabBtn + transparent UButton
        UObject* tabOverlay = UMG::ConstructNativeWidget(L"/Script/UMG.Overlay", configView);
        UObject* visualTab = CreateAssetWidget(ASSET_CONFIG_TAB_BTN, playerController);
        if (!tabOverlay || !visualTab)
        {
            m_views.erase(it);
            return nullptr;
        }

        ApplyModTabVisuals(visualTab, configView);
        UMG::CallUpdateActiveStatus(visualTab, false);

        if (UObject* visSlot = UMG::AddChildToOverlay(tabOverlay, visualTab))
        {
            UMG::SetSlotHorizontalAlignment(visSlot, UMG::ALIGN_FILL);
            UMG::SetSlotVerticalAlignment(visSlot, UMG::ALIGN_FILL);
        }

        if (UObject* hitBtn = UMG::ConstructNativeWidget(L"/Script/UMG.Button", configView))
        {
            state.modHitBtn = UMG::MakeWeak(hitBtn);
            UMG::MakeButtonTransparent(hitBtn);
            if (UObject* hitSlot = UMG::AddChildToOverlay(tabOverlay, hitBtn))
            {
                UMG::SetSlotHorizontalAlignment(hitSlot, UMG::ALIGN_FILL);
                UMG::SetSlotVerticalAlignment(hitSlot, UMG::ALIGN_FILL);
            }

            const FWeakObjectPtr weakView = UMG::MakeWeak(configView);
            BindButtonProxy(
                    hitBtn,
                    L"OnHovered",
                    configView,
                    state.tabProxyObjects,
                    [this, weakView]() {
                        if (UObject* view = UMG::ResolveWeak(weakView))
                        {
                            if (auto viewIt = m_views.find(view); viewIt != m_views.end())
                            {
                                ActivateModTab(viewIt->second, view, L"OnHovered");
                            }
                        }
                    },
                    true);
            BindButtonProxy(
                    hitBtn,
                    L"OnClicked",
                    configView,
                    state.tabProxyObjects,
                    [this, weakView]() {
                        if (UObject* view = UMG::ResolveWeak(weakView))
                        {
                            if (auto viewIt = m_views.find(view); viewIt != m_views.end())
                            {
                                auto& st = viewIt->second;
                                const bool wasActive = st.isModTabActive;
                                ActivateModTab(st, view, L"OnClicked");
                                UObject* btn = UMG::ResolveWeak(st.modHitBtn);
                                if (wasActive || UMG::IsGamepadMode(view) || (btn && UMG::HasAnyUserFocus(btn)))
                                {
                                    FocusFirstModControl(st, view);
                                }
                            }
                        }
                    },
                    true);
            // Allow gamepad D-Pad/stick navigation to focus this tab button.
            UMG::SetBoolProp(hitBtn, L"IsFocusable", true);
        }

        if (UObject* tabSlot = UMG::AddChildToVerticalBox(tabBox, tabOverlay))
        {
            UMG::SetSlotHorizontalAlignment(tabSlot, UMG::ALIGN_LEFT);
            UMG::SetSlotPadding(tabSlot, 0.0f, 0.0f, 0.0f, 3.0f);
        }

        // NativeConstruct resets txt / IMG_Icon upon attachment to CT_TabBtns; re-apply right after.
        ApplyModTabVisuals(visualTab, configView);
        UMG::CallUpdateActiveStatus(visualTab, false);
        state.visualTabBtn = UMG::MakeWeak(visualTab);

        // 2. Attach non-destructive hover/click listeners on all 6 built-in tabs
        const FWeakObjectPtr weakView = UMG::MakeWeak(configView);
        for (const auto fieldName : ORIGINAL_TAB_FIELDS)
        {
            UObject* origBtn = UMG::GetObjectProp(configView, fieldName);
            UObject* innerBtn = UMG::GetObjectProp(origBtn, L"BTN_Normal");
            if (!origBtn || !innerBtn)
            {
                continue;
            }
            const FWeakObjectPtr weakOrig = UMG::MakeWeak(origBtn);
            auto switchBackHover = [this, weakView, weakOrig]() {
                UObject* view = UMG::ResolveWeak(weakView);
                UObject* orig = UMG::ResolveWeak(weakOrig);
                if (!view || !orig)
                {
                    return;
                }
                if (auto viewIt = m_views.find(view); viewIt != m_views.end())
                {
                    RestoreOriginalTab(viewIt->second, view, orig, L"OrigOnHovered");
                }
            };
            auto switchBackClick = [this, weakView, weakOrig]() {
                UObject* view = UMG::ResolveWeak(weakView);
                UObject* orig = UMG::ResolveWeak(weakOrig);
                if (!view || !orig)
                {
                    return;
                }
                if (auto viewIt = m_views.find(view); viewIt != m_views.end())
                {
                    RestoreOriginalTab(viewIt->second, view, orig, L"OrigOnClicked");
                }
            };
            BindButtonProxy(innerBtn, L"OnHovered", configView, state.tabProxyObjects, switchBackHover, false);
            BindButtonProxy(innerBtn, L"OnClicked", configView, state.tabProxyObjects, switchBackClick, false);
        }

        // 3. Create right-hand page container and add to WidgetSwitcher
        UObject* modPage = UMG::ConstructNativeWidget(L"/Script/UMG.VerticalBox", configView);
        if (!modPage)
        {
            return &state;
        }
        state.modPageRoot = UMG::MakeWeak(modPage);
        UMG::AddChild(switcher, modPage);

        // 3b. Clone a dedicated "重置" button at Btn_Revert2's exact slot (shown only when MOD tab is active)
        if (UObject* origRevert = UMG::GetObjectProp(configView, L"Btn_Revert2"))
        {
            UObject* origSlot = UMG::GetObjectProp(origRevert, L"Slot");
            UObject* parentCanvas = origSlot ? UMG::GetObjectProp(origSlot, L"Parent") : nullptr;
            if (origSlot && parentCanvas)
            {
                if (UObject* modRevert = CreateAssetWidget(ASSET_BTN_T1, playerController))
                {
                    if (UObject* gpLayer = UMG::GetObjectProp(modRevert, L"BTN_1BTN1TXT"))
                    {
                        UMG::SetVisibility(gpLayer, UMG::VIS_COLLAPSED);
                        UMG::ClearMulticastDelegate(gpLayer, L"OnBtnClicked");
                    }
                    if (UObject* gpActive = UMG::GetObjectProp(modRevert, L"JHGPCBtn_ActiveBG"))
                    {
                        UMG::SetVisibility(gpActive, UMG::VIS_COLLAPSED);
                    }
                    UMG::CallSetEnableButton(modRevert, true);
                    UMG::CallUpdateTitle(modRevert, L"重置");

                    if (UObject* innerBtn = GetInnerButton(modRevert))
                    {
                        BindButtonProxy(
                                innerBtn,
                                L"OnClicked",
                                configView,
                                state.tabProxyObjects,
                                []() {
                                    ConfirmOptions opts{};
                                    opts.title = "重置 MOD 设置";
                                    opts.message = "确定要将所有 MOD 的配置恢复为默认值吗？";
                                    opts.confirmText = "确定";
                                    opts.cancelText = "取消";
                                    opts.showCancel = true;
                                    opts.onConfirm = []() {
                                        ConfigStore::Instance().ResetAll(true);
                                        ShowNotify("已恢复全部 MOD <color=green>默认配置</color>");
                                    };
                                    ShowConfirm(std::move(opts));
                                },
                                true);
                    }

                    if (UObject* newSlot = UMG::AddChildToCanvas(parentCanvas, modRevert))
                    {
                        UMG::CopyCanvasSlotLayout(origSlot, newSlot);
                    }
                    UMG::SetVisibility(modRevert, UMG::VIS_COLLAPSED);
                    state.modRevertBtn = UMG::MakeWeak(modRevert);
                }
            }
        }

        // 4. Populate current registered mods
        RebuildModPage(state, configView, playerController);

        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Injected 'MOD管理' tab into BPMV_ConfigView2\n"));
        return &state;
    }

    auto SettingsMenuInjector::FormatSliderValue(const ItemDef& def, double value) -> std::wstring
    {
        std::wstring text = def.integerOnly ? std::to_wstring(static_cast<int64_t>(std::llround(value))) : std::format(L"{:.2f}", value);
        if (!def.suffix.empty())
        {
            text.append(Utf8::ToWide(def.suffix));
        }
        return text;
    }

    auto SettingsMenuInjector::FormatSliderValue(const BoundControl& ctrl, double value) -> std::wstring
    {
        std::wstring text = ctrl.integerOnly ? std::to_wstring(static_cast<int64_t>(std::llround(value))) : std::format(L"{:.2f}", value);
        if (!ctrl.suffix.empty())
        {
            text.append(Utf8::ToWide(ctrl.suffix));
        }
        return text;
    }

    auto SettingsMenuInjector::SettingToDouble(const SettingValue& val, double fallback) -> double
    {
        if (const auto* d = std::get_if<double>(&val))
        {
            return *d;
        }
        if (const auto* i = std::get_if<int64_t>(&val))
        {
            return static_cast<double>(*i);
        }
        return fallback;
    }

    auto SettingsMenuInjector::SettingToComboIndex(const ItemDef& def, const SettingValue& val) -> int32_t
    {
        if (def.type == ItemType::Toggle)
        {
            const bool isOn = std::holds_alternative<bool>(val) ? std::get<bool>(val) : false;
            return isOn ? 0 : 1;
        }
        if (const auto* s = std::get_if<std::string>(&val))
        {
            for (size_t i = 0; i < def.options.size(); ++i)
            {
                if (def.options[i] == *s)
                {
                    return static_cast<int32_t>(i);
                }
            }
        }
        return 0;
    }

    auto SettingsMenuInjector::RebuildModPage(InjectedViewState& state, UObject* configView, UObject* playerController) -> void
    {
        UObject* pageRoot = UMG::ResolveWeak(state.modPageRoot);
        if (!pageRoot || !UMG::IsValid(configView) || !UMG::IsValid(playerController))
        {
            return;
        }

        // Clear previous page children, controls, and page-only button proxies while keeping tab proxies intact
        ClearProxyBucket(state.pageProxyObjects);
        UMG::ClearChildren(pageRoot);
        state.controls.clear();

        auto createSection = [&](const std::wstring& title, float bottomPad, bool collapsed) -> UObject* {
            UObject* panel = CreateAssetWidget(ASSET_SECTION_PANEL, playerController);
            if (!panel)
            {
                return nullptr;
            }
            if (UObject* slot = UMG::AddChildToVerticalBox(pageRoot, panel))
            {
                UMG::SetSlotHorizontalAlignment(slot, UMG::ALIGN_LEFT);
                UMG::SetSlotPadding(slot, 0.0f, 0.0f, 0.0f, bottomPad);
            }
            UMG::CallUpdateTitle(panel, title);

            UObject* innerVBox = UMG::ConstructNativeWidget(L"/Script/UMG.VerticalBox", configView);
            if (UObject* slotContents = UMG::GetObjectProp(panel, L"SlotContents"); slotContents && innerVBox)
            {
                UMG::SetNamedSlotContent(slotContents, innerVBox);
                UMG::SetBoolProp(panel, L"IsCollapsed", collapsed);
                UMG::SetVisibility(slotContents, collapsed ? UMG::VIS_COLLAPSED : UMG::VIS_SELF_HIT_TEST_INVISIBLE);
            }
            return innerVBox;
        };

        auto snapshot = ConfigStore::Instance().GetSnapshot();
        state.builtStructureVersion = ConfigStore::Instance().GetStructureVersion();
        state.syncedValueVersion = ConfigStore::Instance().GetValueVersion();

        if (snapshot.empty())
        {
            if (UObject* emptyVBox = createSection(L"MOD 管理中心", 14.0f, false))
            {
                auto addInfo = [&](std::wstring_view k, std::wstring_view v) {
                    if (UObject* row = CreateAssetWidget(ASSET_TWO_TEXT, playerController))
                    {
                        if (UObject* slot = UMG::AddChildToVerticalBox(emptyVBox, row))
                        {
                            UMG::SetSlotHorizontalAlignment(slot, UMG::ALIGN_LEFT);
                            UMG::SetSlotPadding(slot, 16.0f, 8.0f, 0.0f, 6.0f);
                        }
                        UMG::SetVisibility(row, UMG::VIS_HIT_TEST_INVISIBLE);
                        UMG::CallUpdateTitle1(row, k);
                        UMG::CallUpdateTitle2(row, v);
                    }
                };
                addInfo(L"运行状态：", L"ModManagerCore C++ 核心已加载，暂无已注册的 MOD 配置项");
                addInfo(L"接入方式：", L"在 Lua Mod 中 require(\"ModManagerCore\") 并调用 Menu.Register(...) 即可显示");
            }
            return;
        }

        for (const auto& mod : snapshot)
        {
            for (const auto& sec : mod.sections)
            {
                const std::wstring secTitle = Utf8::ToWide(sec.title.empty() ? mod.title : sec.title);
                UObject* secVBox = createSection(secTitle, 14.0f, sec.collapsed);
                if (!secVBox)
                {
                    continue;
                }

                UObject* activeButtonBar = nullptr;

                for (const auto& itemState : sec.items)
                {
                    const auto& def = itemState.def;

                    // Consecutive buttons share a single horizontal bar; any non-button resets it
                    if (def.type != ItemType::Button)
                    {
                        activeButtonBar = nullptr;
                    }

                    if (def.type == ItemType::Toggle || def.type == ItemType::Select)
                    {
                        const auto& asset = def.locked ? ASSET_LOCK_COMBO_LINE : ASSET_COMBO_LINE;
                        UObject* row = CreateAssetWidget(asset, playerController);
                        if (!row)
                        {
                            continue;
                        }
                        if (UObject* slot = UMG::AddChildToVerticalBox(secVBox, row))
                        {
                            UMG::SetSlotHorizontalAlignment(slot, UMG::ALIGN_LEFT);
                            UMG::SetSlotPadding(slot, 0.0f, 0.0f, 0.0f, 2.0f);
                        }
                        if (UObject* titleTxt = UMG::GetObjectProp(row, L"TXT_Title"))
                        {
                            UMG::SetTextBlockText(titleTxt, Utf8::ToWide(def.label));
                        }
                        if (def.locked)
                        {
                            UMG::CallUpdateLockStatus(row, !itemState.enabled);
                        }

                        UObject* cb = UMG::GetObjectProp(row, L"CB_Main");
                        int32_t selectedIdx = SettingToComboIndex(def, itemState.value);
                        if (cb)
                        {
                            UMG::ClearMulticastDelegate(cb, L"OnSelectionChanged");
                            UMG::ClearMulticastDelegate(cb, L"OnOpening");
                            UMG::ComboClearOptions(cb);
                            for (const auto& opt : def.options)
                            {
                                UMG::ComboAddOption(cb, Utf8::ToWide(opt));
                            }
                            selectedIdx = std::clamp<int32_t>(selectedIdx, 0, std::max<int32_t>(0, static_cast<int32_t>(def.options.size()) - 1));
                            UMG::ComboSetSelectedIndex(cb, selectedIdx);
                            UMG::SetIsEnabled(cb, itemState.enabled);
                        }

                        BoundControl ctrl{};
                        ctrl.modId = mod.id;
                        ctrl.key = def.key;
                        ctrl.type = def.type;
                        ctrl.rowWidget = UMG::MakeWeak(row);
                        ctrl.interactiveWidget = UMG::MakeWeak(cb);
                        ctrl.options = def.options;
                        ctrl.lastComboIndex = selectedIdx;
                        ctrl.sectionCollapsed = sec.collapsed;
                        state.controls.push_back(std::move(ctrl));
                    }
                    else if (def.type == ItemType::Slider)
                    {
                        UObject* row = CreateAssetWidget(ASSET_SLIDER_LINE, playerController);
                        if (!row)
                        {
                            continue;
                        }
                        if (UObject* slot = UMG::AddChildToVerticalBox(secVBox, row))
                        {
                            UMG::SetSlotHorizontalAlignment(slot, UMG::ALIGN_LEFT);
                            UMG::SetSlotPadding(slot, 0.0f, 0.0f, 0.0f, 2.0f);
                        }
                        if (UObject* iconImg = UMG::GetObjectProp(row, L"IMG_Icon"))
                        {
                            // Hide the built-in volume icon arrow and align title with ComboBox rows.
                            UMG::SetVisibility(iconImg, UMG::VIS_COLLAPSED);
                        }
                        if (UObject* titleTxt = UMG::GetObjectProp(row, L"TXT_Title"))
                        {
                            UMG::SetTextBlockText(titleTxt, Utf8::ToWide(def.label));
                            if (UObject* titleSlot = UMG::GetObjectProp(titleTxt, L"Slot"))
                            {
                                UMG::SetCanvasSlotPosition(titleSlot, 20.0f, 0.0f);
                            }
                        }

                        UObject* slider = UMG::GetObjectProp(row, L"VolumeSlider");
                        UObject* valueTxt = UMG::GetObjectProp(row, L"TXT_CurrentValue");
                        UObject* btnMinus = UMG::GetObjectProp(row, L"BTN_Minus");
                        UObject* btnPlus = UMG::GetObjectProp(row, L"BTN_Plus");

                        const double lo = std::min(def.minValue, def.maxValue);
                        const double hi = std::max(def.minValue, def.maxValue);
                        const double span = std::max(1e-6, hi - lo);
                        const double curVal = std::clamp(SettingToDouble(itemState.value, lo), lo, hi);
                        const float norm = static_cast<float>((curVal - lo) / span);

                        // Give extra right-side room when values have 3+ digits or a unit suffix (e.g. 500ms, 20%).
                        const bool extraWide = !def.suffix.empty() && (std::abs(hi) >= 100.0 || !def.integerOnly);
                        const bool wideValue = !def.suffix.empty() || !def.integerOnly || std::abs(hi) >= 100.0 || std::abs(lo) >= 100.0;
                        if (wideValue)
                        {
                            const float plusLeft = extraWide ? -98.0f : -80.0f;
                            const float sliderRight = extraWide ? 124.0f : 105.0f;
                            if (UObject* plusSlot = btnPlus ? UMG::GetObjectProp(btnPlus, L"Slot") : nullptr)
                            {
                                UMG::SetCanvasSlotPosition(plusSlot, plusLeft, 0.0f);
                            }
                            if (UObject* sliderSlot = slider ? UMG::GetObjectProp(slider, L"Slot") : nullptr)
                            {
                                UMG::SetCanvasSlotRightOffset(sliderSlot, sliderRight);
                            }
                        }

                        if (slider)
                        {
                            UMG::ClearMulticastDelegate(slider, L"OnValueChanged");
                            UMG::ClearMulticastDelegate(slider, L"OnMouseCaptureEnd");
                            UMG::SliderSetValue(slider, norm);
                            UMG::SetIsEnabled(slider, itemState.enabled);
                        }
                        if (valueTxt)
                        {
                            UMG::SetTextBlockText(valueTxt, FormatSliderValue(def, curVal));
                        }

                        const double stepVal = (def.step > 1e-9) ? def.step : (span / 20.0);
                        std::string modIdCopy = mod.id;
                        std::string keyCopy = def.key;

                        if (btnMinus)
                        {
                            BindButtonProxy(
                                    btnMinus,
                                    L"OnClicked",
                                    configView,
                                    state.pageProxyObjects,
                                    [modIdCopy, keyCopy, lo, stepVal]() {
                                        auto cur = ConfigStore::Instance().GetValue(modIdCopy, keyCopy);
                                        const double now = cur ? SettingToDouble(*cur, lo) : lo;
                                        ConfigStore::Instance().SetValue(modIdCopy, keyCopy, now - stepVal, true, true);
                                    },
                                    true,
                                    false);
                            UMG::SetIsEnabled(btnMinus, itemState.enabled);
                        }
                        if (btnPlus)
                        {
                            BindButtonProxy(
                                    btnPlus,
                                    L"OnClicked",
                                    configView,
                                    state.pageProxyObjects,
                                    [modIdCopy, keyCopy, lo, stepVal]() {
                                        auto cur = ConfigStore::Instance().GetValue(modIdCopy, keyCopy);
                                        const double now = cur ? SettingToDouble(*cur, lo) : lo;
                                        ConfigStore::Instance().SetValue(modIdCopy, keyCopy, now + stepVal, true, true);
                                    },
                                    true,
                                    false);
                            UMG::SetIsEnabled(btnPlus, itemState.enabled);
                        }

                        BoundControl ctrl{};
                        ctrl.modId = mod.id;
                        ctrl.key = def.key;
                        ctrl.type = ItemType::Slider;
                        ctrl.rowWidget = UMG::MakeWeak(row);
                        ctrl.interactiveWidget = UMG::MakeWeak(slider);
                        ctrl.valueTextWidget = UMG::MakeWeak(valueTxt);
                        ctrl.minValue = lo;
                        ctrl.maxValue = hi;
                        ctrl.step = def.step;
                        ctrl.integerOnly = def.integerOnly;
                        ctrl.suffix = def.suffix;
                        ctrl.lastSliderNorm = norm;
                        ctrl.sectionCollapsed = sec.collapsed;
                        state.controls.push_back(std::move(ctrl));
                    }
                    else if (def.type == ItemType::Button)
                    {
                        if (!activeButtonBar)
                        {
                            activeButtonBar = UMG::ConstructNativeWidget(L"/Script/UMG.HorizontalBox", configView);
                            if (activeButtonBar)
                            {
                                if (UObject* barSlot = UMG::AddChildToVerticalBox(secVBox, activeButtonBar))
                                {
                                    UMG::SetSlotHorizontalAlignment(barSlot, UMG::ALIGN_LEFT);
                                    UMG::SetSlotPadding(barSlot, 16.0f, 6.0f, 0.0f, 6.0f);
                                }
                            }
                        }

                        UObject* btn = CreateAssetWidget(ASSET_BTN_T1, playerController);
                        if (!btn || !activeButtonBar)
                        {
                            continue;
                        }

                        if (UObject* gpLayer = UMG::GetObjectProp(btn, L"BTN_1BTN1TXT"))
                        {
                            UMG::SetVisibility(gpLayer, UMG::VIS_COLLAPSED);
                            UMG::ClearMulticastDelegate(gpLayer, L"OnBtnClicked");
                        }
                        if (UObject* gpActive = UMG::GetObjectProp(btn, L"JHGPCBtn_ActiveBG"))
                        {
                            UMG::SetVisibility(gpActive, UMG::VIS_COLLAPSED);
                        }

                        const std::wstring wideLabel = Utf8::ToWide(def.label);
                        const float btnWidth = EstimateButtonWidth(wideLabel);

                        UMG::CallSetEnableButton(btn, itemState.enabled);
                        UMG::CallUpdateTitle(btn, wideLabel);

                        if (UObject* imgA1 = UMG::GetObjectProp(btn, L"IMG_A_1"))
                        {
                            if (UObject* imgSlot = UMG::GetObjectProp(imgA1, L"Slot"))
                            {
                                UMG::SetCanvasSlotSize(imgSlot, btnWidth, 44.0f);
                            }
                        }

                        std::string modIdCopy = mod.id;
                        std::string keyCopy = def.key;
                        if (UObject* innerBtn = GetInnerButton(btn))
                        {
                            BindButtonProxy(
                                    innerBtn,
                                    L"OnClicked",
                                    configView,
                                    state.pageProxyObjects,
                                    [modIdCopy, keyCopy]() {
                                        ConfigStore::Instance().TriggerButtonClick(modIdCopy, keyCopy);
                                    },
                                    true);
                            UMG::SetIsEnabled(innerBtn, itemState.enabled);
                        }

                        UObject* btnContainer = btn;
                        if (UObject* sizeBox = UMG::ConstructNativeWidget(L"/Script/UMG.SizeBox", configView))
                        {
                            UMG::SetSizeBoxOverrides(sizeBox, btnWidth, 44.0f);
                            UMG::AddChild(sizeBox, btn);
                            btnContainer = sizeBox;
                        }

                        if (UObject* btnSlot = UMG::AddChildToHorizontalBox(activeButtonBar, btnContainer))
                        {
                            UMG::SetSlotPadding(btnSlot, 0.0f, 0.0f, 16.0f, 0.0f);
                        }

                        BoundControl ctrl{};
                        ctrl.modId = mod.id;
                        ctrl.key = def.key;
                        ctrl.type = ItemType::Button;
                        ctrl.rowWidget = UMG::MakeWeak(btn);
                        ctrl.interactiveWidget = UMG::MakeWeak(GetInnerButton(btn));
                        ctrl.sectionCollapsed = sec.collapsed;
                        state.controls.push_back(std::move(ctrl));
                    }
                    else if (def.type == ItemType::Keybind)
                    {
                        UObject* row = CreateAssetWidget(ASSET_KEYBIND_LINE, playerController);
                        if (!row)
                        {
                            continue;
                        }

                        // Disable built-in gamepad/VM layer to avoid null OwnerVM crashes
                        if (UObject* gpBtn = UMG::GetObjectProp(row, L"BTN_Config_InputLine"))
                        {
                            UMG::SetVisibility(gpBtn, UMG::VIS_COLLAPSED);
                            UMG::ClearMulticastDelegate(gpBtn, L"OnBtnClicked");
                        }
                        if (UObject* iconImg = UMG::GetObjectProp(row, L"IMG_Icon"))
                        {
                            UMG::SetVisibility(iconImg, UMG::VIS_COLLAPSED);
                        }
                        if (UObject* keyIcon = UMG::GetObjectProp(row, L"IMG_KeyDisplay"))
                        {
                            UMG::SetVisibility(keyIcon, UMG::VIS_COLLAPSED);
                        }

                        const std::wstring wideLabel = Utf8::ToWide(def.label);
                        if (UObject* titleTxt = UMG::GetObjectProp(row, L"TXT_Title"))
                        {
                            UMG::SetTextBlockText(titleTxt, wideLabel);
                            if (UObject* titleSlot = UMG::GetObjectProp(titleTxt, L"Slot"))
                            {
                                UMG::SetCanvasSlotPosition(titleSlot, 20.0f, 0.0f);
                            }
                        }
                        if (UObject* titleDis = UMG::GetObjectProp(row, L"TXT_Title_Disable"))
                        {
                            UMG::SetTextBlockText(titleDis, wideLabel);
                            if (UObject* titleSlot = UMG::GetObjectProp(titleDis, L"Slot"))
                            {
                                UMG::SetCanvasSlotPosition(titleSlot, 20.0f, 0.0f);
                            }
                        }
                        UMG::SetVisibility(row, UMG::VIS_HIT_TEST_INVISIBLE);

                        UObject* overlay = UMG::ConstructNativeWidget(L"/Script/UMG.Overlay", configView);
                        UObject* hitBtn = UMG::ConstructNativeWidget(L"/Script/UMG.Button", configView);
                        UObject* sizeBox = UMG::ConstructNativeWidget(L"/Script/UMG.SizeBox", configView);
                        if (!overlay || !hitBtn || !sizeBox)
                        {
                            continue;
                        }

                        if (UObject* visSlot = UMG::AddChildToOverlay(overlay, row))
                        {
                            UMG::SetSlotHorizontalAlignment(visSlot, UMG::ALIGN_FILL);
                            UMG::SetSlotVerticalAlignment(visSlot, UMG::ALIGN_FILL);
                        }

                        UMG::MakeButtonTransparent(hitBtn);
                        if (UObject* hitSlot = UMG::AddChildToOverlay(overlay, hitBtn))
                        {
                            UMG::SetSlotHorizontalAlignment(hitSlot, UMG::ALIGN_FILL);
                            UMG::SetSlotVerticalAlignment(hitSlot, UMG::ALIGN_FILL);
                        }

                        std::string modIdCopy = mod.id;
                        std::string keyCopy = def.key;
                        BindButtonProxy(
                                hitBtn,
                                L"OnClicked",
                                configView,
                                state.pageProxyObjects,
                                [this, modIdCopy, keyCopy]() {
                                    if (m_isCapturingKeybind && m_captureModId == modIdCopy && m_captureKey == keyCopy)
                                    {
                                        CancelKeybindCapture();
                                    }
                                    else
                                    {
                                        StartKeybindCapture(modIdCopy, keyCopy);
                                    }
                                },
                                true,
                                false);
                        UMG::SetIsEnabled(hitBtn, itemState.enabled);

                        UMG::SetSizeBoxOverrides(sizeBox, 701.0f, 46.0f);
                        UMG::AddChild(sizeBox, overlay);

                        if (UObject* rowSlot = UMG::AddChildToVerticalBox(secVBox, sizeBox))
                        {
                            UMG::SetSlotHorizontalAlignment(rowSlot, UMG::ALIGN_LEFT);
                            UMG::SetSlotPadding(rowSlot, 0.0f, 0.0f, 0.0f, 2.0f);
                        }

                        const std::string curKey = std::holds_alternative<std::string>(itemState.value) ? std::get<std::string>(itemState.value) : std::string{};
                        const bool isEditing = m_isCapturingKeybind && m_captureModId == mod.id && m_captureKey == def.key;

                        BoundControl ctrl{};
                        ctrl.modId = mod.id;
                        ctrl.key = def.key;
                        ctrl.type = ItemType::Keybind;
                        ctrl.rowWidget = UMG::MakeWeak(row);
                        ctrl.interactiveWidget = UMG::MakeWeak(hitBtn);
                        ctrl.valueTextWidget = UMG::MakeWeak(UMG::GetObjectProp(row, L"TXT_KeyDisplay"));
                        ctrl.lastKeybindValue = curKey;
                        ctrl.lastKeybindEnabled = itemState.enabled;
                        ctrl.lastKeybindHovered = false;
                        ctrl.sectionCollapsed = sec.collapsed;

                        ApplyKeybindVisualState(ctrl, itemState.enabled, curKey, isEditing, false);
                        state.controls.push_back(std::move(ctrl));
                    }
                    else if (def.type == ItemType::Info)
                    {
                        UObject* row = CreateAssetWidget(ASSET_TWO_TEXT, playerController);
                        if (!row)
                        {
                            continue;
                        }
                        if (UObject* slot = UMG::AddChildToVerticalBox(secVBox, row))
                        {
                            UMG::SetSlotHorizontalAlignment(slot, UMG::ALIGN_LEFT);
                            UMG::SetSlotPadding(slot, 16.0f, 6.0f, 0.0f, 6.0f);
                        }
                        UMG::SetVisibility(row, UMG::VIS_HIT_TEST_INVISIBLE);
                        UMG::CallUpdateTitle1(row, Utf8::ToWide(def.label));
                        UMG::CallUpdateTitle2(row, Utf8::ToWide(itemState.infoText));

                        BoundControl ctrl{};
                        ctrl.modId = mod.id;
                        ctrl.key = def.key;
                        ctrl.type = ItemType::Info;
                        ctrl.rowWidget = UMG::MakeWeak(row);
                        ctrl.valueTextWidget = UMG::MakeWeak(row);
                        ctrl.sectionCollapsed = sec.collapsed;
                        state.controls.push_back(std::move(ctrl));
                    }
                }
            }
        }

        UpdateGamepadNavigation(state, configView);
    }

    auto SettingsMenuInjector::SyncValuesToWidgets(InjectedViewState& state) -> void
    {
        auto snapshot = ConfigStore::Instance().GetSnapshot();
        state.syncedValueVersion = ConfigStore::Instance().GetValueVersion();

        // Build lookup map (modId + '\0' + key -> const RuntimeItemState*)
        std::unordered_map<std::string, const RuntimeItemState*> lookup{};
        for (const auto& mod : snapshot)
        {
            for (const auto& sec : mod.sections)
            {
                for (const auto& item : sec.items)
                {
                    lookup[mod.id + '\0' + item.def.key] = &item;
                }
            }
        }

        for (auto& ctrl : state.controls)
        {
            auto it = lookup.find(ctrl.modId + '\0' + ctrl.key);
            if (it == lookup.end())
            {
                continue;
            }
            const auto& itemState = *(it->second);

            if (ctrl.type == ItemType::Toggle || ctrl.type == ItemType::Select)
            {
                if (UObject* cb = UMG::ResolveWeak(ctrl.interactiveWidget))
                {
                    const int32_t targetIdx = SettingToComboIndex(itemState.def, itemState.value);
                    if (ctrl.lastComboIndex != targetIdx)
                    {
                        UMG::ComboSetSelectedIndex(cb, targetIdx);
                        ctrl.lastComboIndex = targetIdx;
                    }
                    UMG::SetIsEnabled(cb, itemState.enabled);
                }
                if (itemState.def.locked)
                {
                    if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                    {
                        UMG::CallUpdateLockStatus(row, !itemState.enabled);
                    }
                }
            }
            else if (ctrl.type == ItemType::Slider)
            {
                const double span = std::max(1e-6, ctrl.maxValue - ctrl.minValue);
                const double val = std::clamp(SettingToDouble(itemState.value, ctrl.minValue), ctrl.minValue, ctrl.maxValue);
                const float norm = static_cast<float>((val - ctrl.minValue) / span);

                if (UObject* slider = UMG::ResolveWeak(ctrl.interactiveWidget))
                {
                    if (std::abs(ctrl.lastSliderNorm - norm) > 1e-4f)
                    {
                        UMG::SliderSetValue(slider, norm);
                        ctrl.lastSliderNorm = norm;
                    }
                    UMG::SetIsEnabled(slider, itemState.enabled);
                }
                if (UObject* valueTxt = UMG::ResolveWeak(ctrl.valueTextWidget))
                {
                    UMG::SetTextBlockText(valueTxt, FormatSliderValue(ctrl, val));
                }
                if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                {
                    if (UObject* btnMinus = UMG::GetObjectProp(row, L"BTN_Minus"))
                    {
                        UMG::SetIsEnabled(btnMinus, itemState.enabled);
                    }
                    if (UObject* btnPlus = UMG::GetObjectProp(row, L"BTN_Plus"))
                    {
                        UMG::SetIsEnabled(btnPlus, itemState.enabled);
                    }
                }
            }
            else if (ctrl.type == ItemType::Button)
            {
                if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                {
                    UMG::CallSetEnableButton(row, itemState.enabled);
                }
                if (UObject* innerBtn = UMG::ResolveWeak(ctrl.interactiveWidget))
                {
                    UMG::SetIsEnabled(innerBtn, itemState.enabled);
                }
            }
            else if (ctrl.type == ItemType::Keybind)
            {
                const std::string curKey = std::holds_alternative<std::string>(itemState.value) ? std::get<std::string>(itemState.value) : std::string{};
                const bool isEditing = m_isCapturingKeybind && m_captureModId == ctrl.modId && m_captureKey == ctrl.key;
                if (!itemState.enabled && isEditing)
                {
                    CancelKeybindCapture();
                }
                if (UObject* hitBtn = UMG::ResolveWeak(ctrl.interactiveWidget))
                {
                    UMG::SetIsEnabled(hitBtn, itemState.enabled);
                }
                ctrl.lastKeybindValue = curKey;
                ctrl.lastKeybindEnabled = itemState.enabled;
                ApplyKeybindVisualState(ctrl, itemState.enabled, curKey, isEditing && itemState.enabled, ctrl.lastKeybindHovered);
            }
            else if (ctrl.type == ItemType::Info)
            {
                if (UObject* row = UMG::ResolveWeak(ctrl.valueTextWidget))
                {
                    UMG::CallUpdateTitle2(row, Utf8::ToWide(itemState.infoText));
                }
            }
        }

        if (UObject* configView = UMG::ResolveWeak(state.configView))
        {
            UpdateGamepadNavigation(state, configView);
        }
    }

    auto SettingsMenuInjector::PollActiveControls(InjectedViewState& state, UObject* configView) -> void
    {
        UObject* pc = UMG::GetPlayerController();
        UObject* scrollBox = UMG::GetObjectProp(configView, L"SB_Global");
        bool anyComboOpen = false;

        for (auto& ctrl : state.controls)
        {
            if (ctrl.type == ItemType::Toggle || ctrl.type == ItemType::Select)
            {
                UObject* cb = UMG::ResolveWeak(ctrl.interactiveWidget);
                if (!cb)
                {
                    continue;
                }
                if (UMG::ComboIsOpen(cb))
                {
                    anyComboOpen = true;
                }
                const bool focused = UMG::HasAnyUserFocus(cb);
                if (focused != ctrl.lastFocused)
                {
                    ctrl.lastFocused = focused;
                    if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                    {
                        if (UObject* imgActive = UMG::GetObjectProp(row, L"IMG_Active"))
                        {
                            UMG::SetVisibility(imgActive, focused ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
                        }
                        if (focused && scrollBox)
                        {
                            UMG::ScrollWidgetIntoView(scrollBox, row);
                        }
                    }
                }
                const int32_t currentIdx = UMG::ComboGetSelectedIndex(cb);
                if (currentIdx >= 0 && currentIdx != ctrl.lastComboIndex)
                {
                    ctrl.lastComboIndex = currentIdx;
                    if (ctrl.type == ItemType::Toggle)
                    {
                        ConfigStore::Instance().SetValue(ctrl.modId, ctrl.key, currentIdx == 0, true, true);
                    }
                    else if (static_cast<size_t>(currentIdx) < ctrl.options.size())
                    {
                        ConfigStore::Instance().SetValue(ctrl.modId, ctrl.key, ctrl.options[static_cast<size_t>(currentIdx)], true, true);
                    }
                }
            }
            else if (ctrl.type == ItemType::Slider)
            {
                UObject* slider = UMG::ResolveWeak(ctrl.interactiveWidget);
                if (!slider)
                {
                    continue;
                }
                const bool focused = UMG::HasAnyUserFocus(slider);
                if (focused != ctrl.lastFocused)
                {
                    ctrl.lastFocused = focused;
                    if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                    {
                        if (UObject* imgActive = UMG::GetObjectProp(row, L"IMG_Active"))
                        {
                            UMG::SetVisibility(imgActive, focused ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
                        }
                        if (focused && scrollBox)
                        {
                            UMG::ScrollWidgetIntoView(scrollBox, row);
                        }
                    }
                }
                const float currentNorm = std::clamp(UMG::SliderGetValue(slider, ctrl.lastSliderNorm), 0.0f, 1.0f);
                if (std::abs(currentNorm - ctrl.lastSliderNorm) > 1e-4f)
                {
                    ctrl.lastSliderNorm = currentNorm;
                    const double rawVal = ctrl.minValue + static_cast<double>(currentNorm) * (ctrl.maxValue - ctrl.minValue);
                    double snapped = rawVal;
                    if (ctrl.step > 1e-9)
                    {
                        snapped = ctrl.minValue + std::round((rawVal - ctrl.minValue) / ctrl.step) * ctrl.step;
                        snapped = std::clamp(snapped, ctrl.minValue, ctrl.maxValue);
                    }
                    if (UObject* valueTxt = UMG::ResolveWeak(ctrl.valueTextWidget))
                    {
                        UMG::SetTextBlockText(valueTxt, FormatSliderValue(ctrl, snapped));
                    }
                    if (ctrl.integerOnly)
                    {
                        ConfigStore::Instance().SetValue(ctrl.modId, ctrl.key, static_cast<int64_t>(std::llround(snapped)), true, true);
                    }
                    else
                    {
                        ConfigStore::Instance().SetValue(ctrl.modId, ctrl.key, snapped, true, true);
                    }
                }
            }
            else if (ctrl.type == ItemType::Button)
            {
                UObject* innerBtn = UMG::ResolveWeak(ctrl.interactiveWidget);
                if (!innerBtn)
                {
                    continue;
                }
                const bool focused = UMG::HasAnyUserFocus(innerBtn);
                if (focused != ctrl.lastFocused)
                {
                    ctrl.lastFocused = focused;
                    if (focused && scrollBox)
                    {
                        if (UObject* row = UMG::ResolveWeak(ctrl.rowWidget))
                        {
                            UMG::ScrollWidgetIntoView(scrollBox, row);
                        }
                    }
                }
                if (focused && state.confirmEdgeThisTick && !m_hasActiveDialog)
                {
                    state.confirmEdgeThisTick = false;
                    ConfigStore::Instance().TriggerButtonClick(ctrl.modId, ctrl.key);
                }
            }
            else if (ctrl.type == ItemType::Keybind)
            {
                UObject* hitBtn = UMG::ResolveWeak(ctrl.interactiveWidget);
                if (!hitBtn)
                {
                    continue;
                }
                const bool hovered = UMG::IsHovered(hitBtn);
                if (hovered != ctrl.lastKeybindHovered)
                {
                    ctrl.lastKeybindHovered = hovered;
                    const bool isEditing = m_isCapturingKeybind && m_captureModId == ctrl.modId && m_captureKey == ctrl.key;
                    ApplyKeybindVisualState(ctrl, ctrl.lastKeybindEnabled, ctrl.lastKeybindValue, isEditing, hovered);
                }
            }
        }

        // Track whether focus is inside right-hand MOD controls and handle Gamepad Cancel (B) / ESC to return to MOD tab.
        const bool wasComboOpen = state.anyModComboOpen;
        state.anyModComboOpen = anyComboOpen;
        const bool inContent = IsFocusInsideModContent(state, pc);
        state.focusInModContent = inContent;

        const bool cancelDown = IsGamepadCancelDown(pc);
        const bool cancelEdge = cancelDown && !state.prevCancelDown;
        state.prevCancelDown = cancelDown;

        if (cancelEdge && !m_hasActiveDialog)
        {
            if (m_isCapturingKeybind)
            {
                state.cancelReturnGuardUntilTick = GetTickCount64() + 260;
                CancelKeybindCapture();
            }
            else if (anyComboOpen || wasComboOpen)
            {
                // Let Slate close the open ComboBox dropdown without leaving the right-hand pane or closing Settings.
                state.cancelReturnGuardUntilTick = GetTickCount64() + 260;
            }
            else if (inContent)
            {
                ReturnFocusToModTab(state, configView, L"CancelKey");
            }
        }
    }

    auto SettingsMenuInjector::ApplyKeybindVisualState(const BoundControl& ctrl, bool enabled, const std::string& keyName, bool isEditing, bool isHovered) -> void
    {
        UObject* row = UMG::ResolveWeak(ctrl.rowWidget);
        if (!row)
        {
            return;
        }

        if (UObject* imgBg = UMG::GetObjectProp(row, L"IMG_BG"))
        {
            UMG::SetVisibility(imgBg, enabled ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
        }
        if (UObject* imgDisable = UMG::GetObjectProp(row, L"IMG_Disable"))
        {
            UMG::SetVisibility(imgDisable, enabled ? UMG::VIS_COLLAPSED : UMG::VIS_HIT_TEST_INVISIBLE);
        }
        if (UObject* imgActive = UMG::GetObjectProp(row, L"IMG_Active"))
        {
            UMG::SetVisibility(imgActive, (enabled && (isEditing || isHovered)) ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
        }
        if (UObject* titleNormal = UMG::GetObjectProp(row, L"TXT_Title"))
        {
            UMG::SetVisibility(titleNormal, enabled ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
        }
        if (UObject* titleDisable = UMG::GetObjectProp(row, L"TXT_Title_Disable"))
        {
            UMG::SetVisibility(titleDisable, enabled ? UMG::VIS_COLLAPSED : UMG::VIS_HIT_TEST_INVISIBLE);
        }
        if (UObject* keyBgNormal = UMG::GetObjectProp(row, L"IMG_KeyDisplayBG_Normal"))
        {
            UMG::SetVisibility(keyBgNormal, enabled ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
        }
        if (UObject* keyBgDisable = UMG::GetObjectProp(row, L"IMG_KeyDisplayBG_Disable"))
        {
            UMG::SetVisibility(keyBgDisable, enabled ? UMG::VIS_COLLAPSED : UMG::VIS_HIT_TEST_INVISIBLE);
        }
        if (UObject* editTip = UMG::GetObjectProp(row, L"IMG_EditingTip"))
        {
            UMG::SetVisibility(editTip, (enabled && isEditing) ? UMG::VIS_HIT_TEST_INVISIBLE : UMG::VIS_COLLAPSED);
        }
        if (UObject* keyText = UMG::ResolveWeak(ctrl.valueTextWidget))
        {
            UMG::SetTextBlockText(keyText, isEditing ? L"请按键..." : Keybinds::DisplayNameForKey(keyName));
        }
        if (enabled && isEditing)
        {
            UMG::CallPlayEditingAnim(row);
        }
    }

    auto SettingsMenuInjector::StartKeybindCapture(const std::string& modId, const std::string& key) -> void
    {
        if (m_isCapturingKeybind)
        {
            CancelKeybindCapture();
        }

        m_isCapturingKeybind = true;
        m_captureModId = modId;
        m_captureKey = key;
        m_captureBaselineDown.fill(false);

        for (uint16_t vk = 1; vk < 256; ++vk)
        {
            m_captureBaselineDown[vk] = Keybinds::IsVkDown(vk);
        }

        for (auto& [_, viewState] : m_views)
        {
            for (const auto& ctrl : viewState.controls)
            {
                if (ctrl.type == ItemType::Keybind && ctrl.modId == modId && ctrl.key == key)
                {
                    ApplyKeybindVisualState(ctrl, ctrl.lastKeybindEnabled, ctrl.lastKeybindValue, true, true);
                }
            }
        }

        RC::Output::send<RC::LogLevel::Normal>(STR("[ModManagerCore] Capturing keybind for {}.{}\n"), Utf8::ToWide(modId), Utf8::ToWide(key));
    }

    auto SettingsMenuInjector::CancelKeybindCapture() -> void
    {
        if (!m_isCapturingKeybind)
        {
            return;
        }

        const std::string prevModId = m_captureModId;
        const std::string prevKey = m_captureKey;
        m_isCapturingKeybind = false;
        m_captureModId.clear();
        m_captureKey.clear();

        for (auto& [_, viewState] : m_views)
        {
            for (const auto& ctrl : viewState.controls)
            {
                if (ctrl.type == ItemType::Keybind && ctrl.modId == prevModId && ctrl.key == prevKey)
                {
                    ApplyKeybindVisualState(ctrl, ctrl.lastKeybindEnabled, ctrl.lastKeybindValue, false, ctrl.lastKeybindHovered);
                }
            }
        }
    }

    auto SettingsMenuInjector::PollKeybindCapture(bool anyModTabActive) -> void
    {
        if (!m_isCapturingKeybind)
        {
            return;
        }

        if (!anyModTabActive || !Keybinds::IsGameWindowForeground())
        {
            CancelKeybindCapture();
            return;
        }

        auto isNewPress = [&](uint16_t vk) -> bool {
            const bool down = Keybinds::IsVkDown(vk);
            const bool edge = down && !m_captureBaselineDown[vk];
            m_captureBaselineDown[vk] = down;
            return edge;
        };

        // ESC or Right-Click cancels capture without changing binding
        if (isNewPress(VK_ESCAPE) || isNewPress(VK_RBUTTON))
        {
            m_hotkeyCooldownUntilTick = GetTickCount64() + 300;
            CancelKeybindCapture();
            return;
        }

        // Backspace or Delete clears binding
        if (isNewPress(VK_BACK) || isNewPress(VK_DELETE))
        {
            const std::string modId = m_captureModId;
            const std::string key = m_captureKey;
            m_hotkeyCooldownUntilTick = GetTickCount64() + 300;
            CancelKeybindCapture();
            ConfigStore::Instance().SetValue(modId, key, std::string{}, true, true);
            return;
        }

        for (const auto& entry : Keybinds::kAllKeys)
        {
            if (isNewPress(entry.vk))
            {
                const std::string modId = m_captureModId;
                const std::string key = m_captureKey;
                const std::string boundName(entry.canonical);
                m_hotkeyCooldownUntilTick = GetTickCount64() + 350;
                CancelKeybindCapture();
                ConfigStore::Instance().SetValue(modId, key, boundName, true, true);
                RC::Output::send<RC::LogLevel::Normal>(
                        STR("[ModManagerCore] Keybind {}.{} set to {}\n"),
                        Utf8::ToWide(modId),
                        Utf8::ToWide(key),
                        Utf8::ToWide(boundName));
                return;
            }
        }
    }

    auto SettingsMenuInjector::PollGlobalHotkeys(bool anyConfigVisible) -> void
    {
        const uint64_t latestValVer = ConfigStore::Instance().GetValueVersion();
        if (m_hotkeyCacheVersion != latestValVer)
        {
            m_hotkeyCacheVersion = latestValVer;
            m_cachedHotkeys.clear();
            auto snapshot = ConfigStore::Instance().GetSnapshot();
            for (const auto& mod : snapshot)
            {
                for (const auto& sec : mod.sections)
                {
                    for (const auto& item : sec.items)
                    {
                        if (item.def.type != ItemType::Keybind)
                        {
                            continue;
                        }
                        const std::string keyName = std::holds_alternative<std::string>(item.value) ? std::get<std::string>(item.value) : std::string{};
                        CachedHotkey hk{};
                        hk.modId = mod.id;
                        hk.key = item.def.key;
                        hk.vk = Keybinds::KeyNameToVk(keyName);
                        hk.enabled = item.enabled && hk.vk != 0;
                        m_cachedHotkeys.push_back(std::move(hk));
                    }
                }
            }
        }

        if (m_cachedHotkeys.empty())
        {
            return;
        }

        const bool canFire = !m_isCapturingKeybind && !anyConfigVisible && GetTickCount64() >= m_hotkeyCooldownUntilTick && Keybinds::IsGameWindowForeground();

        std::array<bool, 256> nextVkDown = m_prevVkDown;
        for (const auto& hk : m_cachedHotkeys)
        {
            if (!hk.enabled || hk.vk == 0 || hk.vk >= 256)
            {
                continue;
            }
            const bool down = Keybinds::IsVkDown(hk.vk);
            const bool edge = down && !m_prevVkDown[hk.vk];
            nextVkDown[hk.vk] = down;

            if (canFire && edge)
            {
                ConfigStore::Instance().TriggerKeybindPress(hk.modId, hk.key);
            }
        }
        m_prevVkDown = nextVkDown;
    }

    auto SettingsMenuInjector::ProcessUiCommands() -> void
    {
        auto commands = ConfigStore::Instance().DrainUiCommands();
        for (auto& cmd : commands)
        {
            if (cmd.type == UiCommandType::Notify)
            {
                const std::wstring wideText = Utf8::ToWide(cmd.text);
                if (auto rgba = ParseColorString(cmd.color); rgba.has_value())
                {
                    if (m_pendingNotifyColors.size() >= 32)
                    {
                        m_pendingNotifyColors.pop_front();
                    }
                    m_pendingNotifyColors.push_back({wideText, rgba->r, rgba->g, rgba->b, rgba->a});
                }
                UMG::ShowNativeNotify(wideText, cmd.intArg1);
            }
            else if (cmd.type == UiCommandType::Announce)
            {
                const std::wstring wideText = Utf8::ToWide(cmd.text);
                if (auto rgba = ParseColorString(cmd.color); rgba.has_value())
                {
                    if (m_pendingAnnounceColors.size() >= 32)
                    {
                        m_pendingAnnounceColors.pop_front();
                    }
                    m_pendingAnnounceColors.push_back({wideText, rgba->r, rgba->g, rgba->b, rgba->a});
                }
                UMG::ShowNativeAnnounce(wideText);
            }
            else if (cmd.type == UiCommandType::ItemAcquired)
            {
                UMG::ShowNativeItemAcquired(cmd.intArg1, cmd.intArg2);
            }
            else if (cmd.type == UiCommandType::Dialog)
            {
                OpenDialog(std::move(cmd.dialog));
            }
        }
    }

    auto SettingsMenuInjector::OpenDialog(ConfirmOptions options) -> void
    {
        if (m_hasActiveDialog)
        {
            CloseActiveDialog(false);
        }

        UObject* pc = UMG::GetPlayerController();
        if (!pc)
        {
            return;
        }

        UObject* dialog = CreateAssetWidget(ASSET_ALERT_SIMPLE, pc);
        if (!dialog)
        {
            RC::Output::send<RC::LogLevel::Warning>(STR("[ModManagerCore] Failed to create BPCMP_JHAlert_Simple dialog\n"));
            return;
        }

        // Disable original gamepad overlay & unbound delegates so clicks never hit null VM
        for (const auto name : {L"CT_GP_Btn1", L"CT_GP_Btn2", L"GamepadBtns", L"AlertBTN_GamepadTip", L"CT_GAA"})
        {
            if (UObject* obj = UMG::GetObjectProp(dialog, name))
            {
                UMG::SetVisibility(obj, UMG::VIS_COLLAPSED);
            }
        }

        if (UObject* titleTxt = UMG::GetObjectProp(dialog, L"TXT_Title"))
        {
            UMG::SetVisibility(titleTxt, UMG::VIS_HIT_TEST_INVISIBLE);
            UMG::SetTextBlockText(titleTxt, Utf8::ToWide(options.title));
        }
        if (UObject* descTxt = UMG::GetObjectProp(dialog, L"TXT_Desc"))
        {
            UMG::SetVisibility(descTxt, UMG::VIS_HIT_TEST_INVISIBLE);
            UMG::SetTextBlockText(descTxt, Utf8::ToWide(TranslateToNativeRichText(options.message)));
        }

        ActiveDialogState dlgState{};
        dlgState.dialogWidget = UMG::MakeWeak(dialog);
        dlgState.options = std::move(options);

        // Configure Confirm button (BTN_1)
        UObject* innerBtn1 = nullptr;
        UObject* innerBtn2 = nullptr;
        if (UObject* btn1 = UMG::GetObjectProp(dialog, L"BTN_1"))
        {
            UMG::SetVisibility(btn1, UMG::VIS_VISIBLE);
            UMG::CallUpdateTitle(btn1, Utf8::ToWide(dlgState.options.confirmText));
            if (UObject* inner = GetInnerButton(btn1))
            {
                innerBtn1 = inner;
                BindButtonProxy(
                        inner,
                        L"OnClicked",
                        dialog,
                        dlgState.proxyObjects,
                        [this]() { CloseActiveDialog(true); },
                        true);
                UMG::SetBoolProp(inner, L"IsFocusable", true);
            }
        }

        // Configure Cancel button (BTN_2)
        if (UObject* btn2 = UMG::GetObjectProp(dialog, L"BTN_2"))
        {
            if (dlgState.options.showCancel)
            {
                UMG::SetVisibility(btn2, UMG::VIS_VISIBLE);
                UMG::CallUpdateTitle(btn2, Utf8::ToWide(dlgState.options.cancelText));
                if (UObject* inner = GetInnerButton(btn2))
                {
                    innerBtn2 = inner;
                    BindButtonProxy(
                            inner,
                            L"OnClicked",
                            dialog,
                            dlgState.proxyObjects,
                            [this]() { CloseActiveDialog(false); },
                            true);
                    UMG::SetBoolProp(inner, L"IsFocusable", true);
                }
            }
            else
            {
                UMG::SetVisibility(btn2, UMG::VIS_COLLAPSED);
            }
        }

        if (innerBtn1 && innerBtn2)
        {
            UMG::SetNavigationRuleExplicit(innerBtn1, UMG::NAV_RIGHT, innerBtn2);
            UMG::SetNavigationRuleExplicit(innerBtn2, UMG::NAV_LEFT, innerBtn1);
        }

        // Preserve mouse cursor state cleanly when invoked from either Settings UI or gameplay
        const bool cursorAlreadyShown = UMG::GetShowMouseCursor(pc);
        dlgState.restoreCursorOnClose = !cursorAlreadyShown;
        if (!cursorAlreadyShown)
        {
            UMG::SetShowMouseCursor(pc, true);
            UMG::SetInputModeGameAndUI(pc, dialog);
        }

        dlgState.confirmBtn = UMG::MakeWeak(innerBtn1);
        dlgState.cancelBtn = UMG::MakeWeak(innerBtn2);

        UMG::AddToViewport(dialog, 200);
        if (innerBtn1)
        {
            UMG::SetUserFocus(innerBtn1, pc);
        }
        m_activeDialog = std::move(dlgState);
        m_hasActiveDialog = true;
        m_prevDialogEscDown = IsGamepadCancelDown(pc);
        m_prevDialogConfirmDown = IsGamepadConfirmDown(pc);
    }

    auto SettingsMenuInjector::CloseActiveDialog(bool confirmed) -> void
    {
        if (!m_hasActiveDialog)
        {
            return;
        }

        ActiveDialogState dlgState = std::move(m_activeDialog);
        m_activeDialog = ActiveDialogState{};
        m_hasActiveDialog = false;

        ClearProxyBucket(dlgState.proxyObjects);

        if (UObject* dialog = UMG::ResolveWeak(dlgState.dialogWidget))
        {
            UMG::RemoveFromParent(dialog);
        }

        if (dlgState.restoreCursorOnClose)
        {
            if (UObject* pc = UMG::GetPlayerController())
            {
                UMG::SetShowMouseCursor(pc, false);
                UMG::SetInputModeGameOnly(pc);
            }
        }

        m_hotkeyCooldownUntilTick = GetTickCount64() + 250;
        for (auto& [_, viewState] : m_views)
        {
            viewState.cancelReturnGuardUntilTick = GetTickCount64() + 260;
        }

        if (confirmed)
        {
            if (dlgState.options.onConfirm)
            {
                dlgState.options.onConfirm();
            }
            if (dlgState.options.luaConfirmRef > 0)
            {
                PendingCallback cb{};
                cb.modId = dlgState.options.luaOwnerMod;
                cb.key = "confirm";
                cb.isClick = true;
                cb.luaOwnerMod = dlgState.options.luaOwnerMod;
                cb.luaCallbackRef = dlgState.options.luaConfirmRef;
                ConfigStore::Instance().EnqueueCallback(std::move(cb));
            }
        }
        else
        {
            if (dlgState.options.onCancel)
            {
                dlgState.options.onCancel();
            }
            if (dlgState.options.luaCancelRef > 0)
            {
                PendingCallback cb{};
                cb.modId = dlgState.options.luaOwnerMod;
                cb.key = "cancel";
                cb.isClick = true;
                cb.luaOwnerMod = dlgState.options.luaOwnerMod;
                cb.luaCallbackRef = dlgState.options.luaCancelRef;
                ConfigStore::Instance().EnqueueCallback(std::move(cb));
            }
        }
    }

    auto SettingsMenuInjector::PollActiveDialog() -> void
    {
        if (!m_hasActiveDialog)
        {
            return;
        }
        if (!UMG::ResolveWeak(m_activeDialog.dialogWidget))
        {
            CloseActiveDialog(false);
            return;
        }

        UObject* pc = UMG::GetPlayerController();
        const bool cancelDown = IsGamepadCancelDown(pc);
        const bool cancelEdge = cancelDown && !m_prevDialogEscDown;
        m_prevDialogEscDown = cancelDown;
        if (cancelEdge)
        {
            CloseActiveDialog(false);
            return;
        }

        const bool confirmDown = IsGamepadConfirmDown(pc);
        const bool confirmEdge = confirmDown && !m_prevDialogConfirmDown;
        m_prevDialogConfirmDown = confirmDown;
        if (confirmEdge)
        {
            UObject* cancelBtn = UMG::ResolveWeak(m_activeDialog.cancelBtn);
            const bool onCancel = cancelBtn && UMG::HasAnyUserFocus(cancelBtn);
            CloseActiveDialog(!onCancel);
        }
    }
} // namespace ModManagerCore
