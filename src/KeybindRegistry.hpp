#pragma once

#include <algorithm>
#include <array>
#include <cctype>
#include <cstdint>
#include <string>
#include <string_view>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>

namespace ModManagerCore::Keybinds
{
    struct KeyEntry
    {
        uint16_t vk;
        std::string_view canonical;
        std::wstring_view displayZh;
    };

    inline constexpr auto kAllKeys = std::to_array<KeyEntry>({
            // Function keys
            {VK_F1, "F1", L"F1"},
            {VK_F2, "F2", L"F2"},
            {VK_F3, "F3", L"F3"},
            {VK_F4, "F4", L"F4"},
            {VK_F5, "F5", L"F5"},
            {VK_F6, "F6", L"F6"},
            {VK_F7, "F7", L"F7"},
            {VK_F8, "F8", L"F8"},
            {VK_F9, "F9", L"F9"},
            {VK_F10, "F10", L"F10"},
            {VK_F11, "F11", L"F11"},
            {VK_F12, "F12", L"F12"},

            // Letters A-Z
            {'A', "A", L"A"},
            {'B', "B", L"B"},
            {'C', "C", L"C"},
            {'D', "D", L"D"},
            {'E', "E", L"E"},
            {'F', "F", L"F"},
            {'G', "G", L"G"},
            {'H', "H", L"H"},
            {'I', "I", L"I"},
            {'J', "J", L"J"},
            {'K', "K", L"K"},
            {'L', "L", L"L"},
            {'M', "M", L"M"},
            {'N', "N", L"N"},
            {'O', "O", L"O"},
            {'P', "P", L"P"},
            {'Q', "Q", L"Q"},
            {'R', "R", L"R"},
            {'S', "S", L"S"},
            {'T', "T", L"T"},
            {'U', "U", L"U"},
            {'V', "V", L"V"},
            {'W', "W", L"W"},
            {'X', "X", L"X"},
            {'Y', "Y", L"Y"},
            {'Z', "Z", L"Z"},

            // Top-row digits 0-9
            {'0', "0", L"0"},
            {'1', "1", L"1"},
            {'2', "2", L"2"},
            {'3', "3", L"3"},
            {'4', "4", L"4"},
            {'5', "5", L"5"},
            {'6', "6", L"6"},
            {'7', "7", L"7"},
            {'8', "8", L"8"},
            {'9', "9", L"9"},

            // Numpad
            {VK_NUMPAD0, "Num0", L"小键盘0"},
            {VK_NUMPAD1, "Num1", L"小键盘1"},
            {VK_NUMPAD2, "Num2", L"小键盘2"},
            {VK_NUMPAD3, "Num3", L"小键盘3"},
            {VK_NUMPAD4, "Num4", L"小键盘4"},
            {VK_NUMPAD5, "Num5", L"小键盘5"},
            {VK_NUMPAD6, "Num6", L"小键盘6"},
            {VK_NUMPAD7, "Num7", L"小键盘7"},
            {VK_NUMPAD8, "Num8", L"小键盘8"},
            {VK_NUMPAD9, "Num9", L"小键盘9"},
            {VK_MULTIPLY, "NumMultiply", L"小键盘*"},
            {VK_ADD, "NumAdd", L"小键盘+"},
            {VK_SUBTRACT, "NumSubtract", L"小键盘-"},
            {VK_DECIMAL, "NumDecimal", L"小键盘."},
            {VK_DIVIDE, "NumDivide", L"小键盘/"},

            // Navigation & editing
            {VK_SPACE, "Space", L"空格键"},
            {VK_TAB, "Tab", L"Tab"},
            {VK_RETURN, "Enter", L"Enter"},
            {VK_CAPITAL, "CapsLock", L"Caps"},
            {VK_INSERT, "Insert", L"Insert"},
            {VK_HOME, "Home", L"Home"},
            {VK_END, "End", L"End"},
            {VK_PRIOR, "PageUp", L"PageUp"},
            {VK_NEXT, "PageDown", L"PageDown"},
            {VK_UP, "Up", L"上方向"},
            {VK_DOWN, "Down", L"下方向"},
            {VK_LEFT, "Left", L"左方向"},
            {VK_RIGHT, "Right", L"右方向"},

            // Modifiers
            {VK_LSHIFT, "LShift", L"左Shift"},
            {VK_RSHIFT, "RShift", L"右Shift"},
            {VK_LCONTROL, "LCtrl", L"左Ctrl"},
            {VK_RCONTROL, "RCtrl", L"右Ctrl"},
            {VK_LMENU, "LAlt", L"左Alt"},
            {VK_RMENU, "RAlt", L"右Alt"},

            // Punctuation & extra mouse buttons
            {VK_OEM_3, "Tilde", L"`"},
            {VK_OEM_MINUS, "Minus", L"-"},
            {VK_OEM_PLUS, "Equals", L"="},
            {VK_OEM_4, "LBracket", L"["},
            {VK_OEM_6, "RBracket", L"]"},
            {VK_OEM_5, "Backslash", L"\\"},
            {VK_OEM_1, "Semicolon", L";"},
            {VK_OEM_7, "Quote", L"'"},
            {VK_OEM_COMMA, "Comma", L","},
            {VK_OEM_PERIOD, "Period", L"."},
            {VK_OEM_2, "Slash", L"/"},
            {VK_MBUTTON, "MiddleMouse", L"鼠标中键"},
            {VK_XBUTTON1, "Mouse4", L"鼠标侧键1"},
            {VK_XBUTTON2, "Mouse5", L"鼠标侧键2"},
    });

    inline auto EqualsIgnoreCase(std::string_view a, std::string_view b) -> bool
    {
        if (a.size() != b.size())
        {
            return false;
        }
        for (size_t i = 0; i < a.size(); ++i)
        {
            if (std::tolower(static_cast<unsigned char>(a[i])) != std::tolower(static_cast<unsigned char>(b[i])))
            {
                return false;
            }
        }
        return true;
    }

    inline auto FindByName(std::string_view name) -> const KeyEntry*
    {
        if (name.empty())
        {
            return nullptr;
        }
        for (const auto& entry : kAllKeys)
        {
            if (EqualsIgnoreCase(entry.canonical, name))
            {
                return &entry;
            }
        }
        return nullptr;
    }

    inline auto FindByVk(uint16_t vk) -> const KeyEntry*
    {
        for (const auto& entry : kAllKeys)
        {
            if (entry.vk == vk)
            {
                return &entry;
            }
        }
        return nullptr;
    }

    inline auto NormalizeKeyName(std::string_view raw) -> std::string
    {
        if (const auto* entry = FindByName(raw))
        {
            return std::string(entry->canonical);
        }
        return {};
    }

    inline auto DisplayNameForKey(std::string_view keyName) -> std::wstring
    {
        if (const auto* entry = FindByName(keyName))
        {
            return std::wstring(entry->displayZh);
        }
        return L"未绑定";
    }

    inline auto KeyNameToVk(std::string_view keyName) -> uint16_t
    {
        if (const auto* entry = FindByName(keyName))
        {
            return entry->vk;
        }
        return 0;
    }

    inline auto IsGameWindowForeground() -> bool
    {
        const HWND fg = GetForegroundWindow();
        if (!fg)
        {
            return false;
        }
        DWORD fgPid = 0;
        GetWindowThreadProcessId(fg, &fgPid);
        return fgPid == GetCurrentProcessId();
    }

    inline auto IsVkDown(uint16_t vk) -> bool
    {
        return vk != 0 && (GetAsyncKeyState(static_cast<int>(vk)) & 0x8000) != 0;
    }

    constexpr uint16_t GAMEPAD_A = 0x1000;
    constexpr uint16_t GAMEPAD_B = 0x2000;

    inline auto PollGamepadButtons() -> uint16_t
    {
        struct XInputGamepadRaw
        {
            uint16_t wButtons;
            uint8_t bLeftTrigger;
            uint8_t bRightTrigger;
            int16_t sThumbLX;
            int16_t sThumbLY;
            int16_t sThumbRX;
            int16_t sThumbRY;
        };
        struct XInputStateRaw
        {
            uint32_t dwPacketNumber;
            XInputGamepadRaw Gamepad;
        };
        using XInputGetStateFn = uint32_t(WINAPI*)(uint32_t, XInputStateRaw*);

        static XInputGetStateFn getStateFn = []() -> XInputGetStateFn {
            for (const wchar_t* dll : {L"xinput1_4.dll", L"xinput1_3.dll", L"xinput9_1_0.dll"})
            {
                if (HMODULE mod = LoadLibraryW(dll))
                {
                    if (auto fn = reinterpret_cast<XInputGetStateFn>(GetProcAddress(mod, "XInputGetState")))
                    {
                        return fn;
                    }
                }
            }
            return nullptr;
        }();

        if (!getStateFn)
        {
            return 0;
        }

        uint16_t combined = 0;
        for (uint32_t idx = 0; idx < 4; ++idx)
        {
            XInputStateRaw st{};
            if (getStateFn(idx, &st) == 0) // ERROR_SUCCESS
            {
                combined |= st.Gamepad.wButtons;
            }
        }
        return combined;
    }
} // namespace ModManagerCore::Keybinds
