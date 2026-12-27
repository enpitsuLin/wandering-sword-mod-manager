#include "ConfigStore.hpp"
#include "LuaBridge.hpp"
#include "SettingsMenuInjector.hpp"

#include <DynamicOutput/DynamicOutput.hpp>
#include <Mod/CppUserModBase.hpp>
#include <UE4SSProgram.hpp>

#include <filesystem>

namespace ModManagerCore
{
    class ModManagerCoreMod final : public RC::CppUserModBase
    {
      public:
        ModManagerCoreMod() : RC::CppUserModBase()
        {
            ModName = STR("ModManagerCore");
            ModVersion = STR("1.2.0");
            ModDescription = STR("Native Settings Menu ('MOD管理'), Modular Lua API (Menu/UI/Game/Table) & Config Store for Wandering Sword");
            ModAuthors = STR("enpitsulin");

            const auto modsDir = std::filesystem::path(RC::UE4SSProgram::get_program().get_mods_directory());
            ConfigStore::Instance().SetBaseDirectory(modsDir / L"ModManagerCore");

            RC::Output::send<RC::LogLevel::Normal>(
                    STR("[ModManagerCore] v1.2.0 initialized (root: {})\n"),
                    ConfigStore::Instance().GetBaseDirectory().wstring());
        }

        ~ModManagerCoreMod() override
        {
            SettingsMenuInjector::Instance().UninstallHooks();
        }

        auto on_unreal_init() -> void override
        {
            SettingsMenuInjector::Instance().InstallHooks();
        }

        auto on_lua_start(RC::StringViewType mod_name,
                          RC::LuaMadeSimple::Lua& lua,
                          RC::LuaMadeSimple::Lua& main_lua,
                          RC::LuaMadeSimple::Lua& async_lua,
                          RC::LuaMadeSimple::Lua* hook_lua) -> void override
        {
            LuaBridge::Instance().OnLuaStart(mod_name, lua, main_lua, async_lua, hook_lua);
        }

        auto on_lua_stop(RC::StringViewType mod_name,
                         RC::LuaMadeSimple::Lua& lua,
                         RC::LuaMadeSimple::Lua& main_lua,
                         RC::LuaMadeSimple::Lua& async_lua,
                         RC::LuaMadeSimple::Lua* hook_lua) -> void override
        {
            LuaBridge::Instance().OnLuaStop(mod_name, lua, main_lua, async_lua, hook_lua);
        }
    };
} // namespace ModManagerCore

#define MODMANAGERCORE_EXPORT __declspec(dllexport)

extern "C"
{
    MODMANAGERCORE_EXPORT auto start_mod() -> RC::CppUserModBase*
    {
        return new ModManagerCore::ModManagerCoreMod();
    }

    MODMANAGERCORE_EXPORT auto uninstall_mod(RC::CppUserModBase* mod) -> void
    {
        delete mod;
    }
}
