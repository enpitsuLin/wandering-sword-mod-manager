cmake_minimum_required(VERSION 3.22)

project(ModManagerCore LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Path to RE-UE4SS (defaults to the local submodule pinned to v4.0.0)
set(UE4SS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/deps/RE-UE4SS" CACHE PATH "Path to RE-UE4SS source tree")

if(NOT EXISTS "${UE4SS_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
        "RE-UE4SS source tree not found at '${UE4SS_DIR}'.\n"
        "Run:\n"
        "  git submodule update --init --recursive\n"
        "Note: RE-UE4SS's 'deps/first/Unreal' submodule requires a GitHub account linked to Epic Games (@EpicGames org)."
    )
endif()

# Include RE-UE4SS first so build configurations (e.g. Game__Shipping__Win64) and compiler flags are configured.
add_subdirectory("${UE4SS_DIR}" "${CMAKE_BINARY_DIR}/RE-UE4SS")

include(FetchContent)
FetchContent_Declare(
    nlohmann_json
    URL https://github.com/nlohmann/json/releases/download/v3.11.3/json.tar.xz
    URL_HASH SHA256=d6c65aca6b1ed68e7a182f4757257b107ae403032760ed6ef121c9d55e81757d
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
set(JSON_BuildTests OFF CACHE INTERNAL "")
FetchContent_MakeAvailable(nlohmann_json)

add_library(ModManagerCore SHARED
    src/dllmain.cpp
    src/ConfigStore.cpp
    src/GameEventBus.cpp
    src/UMGHelpers.cpp
    src/SettingsMenuInjector.cpp
    src/LuaBridge.cpp
)

set_target_properties(ModManagerCore PROPERTIES
    OUTPUT_NAME "main"
    PREFIX ""
)

target_include_directories(ModManagerCore
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_compile_definitions(ModManagerCore PRIVATE
    MODMANAGERCORE_EXPORTS
    NOMINMAX
    WIN32_LEAN_AND_MEAN
)

target_link_libraries(ModManagerCore
    PUBLIC
        UE4SS
    PRIVATE
        nlohmann_json::nlohmann_json
)

# Stage a ready-to-install UE4SS mod folder in <build>/stage/ModManagerCore
set(MOD_STAGE_DIR "${CMAKE_BINARY_DIR}/stage/ModManagerCore")
add_custom_command(TARGET ModManagerCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "${MOD_STAGE_DIR}/dlls"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${MOD_STAGE_DIR}/assets"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${MOD_STAGE_DIR}/configs"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${MOD_STAGE_DIR}/types"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:ModManagerCore>" "${MOD_STAGE_DIR}/dlls/main.dll"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/assets/mod_tab_icon.png" "${MOD_STAGE_DIR}/assets/mod_tab_icon.png"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/types/ModManagerCore.lua" "${MOD_STAGE_DIR}/types/ModManagerCore.lua"
    COMMENT "Staging ModManagerCore UE4SS mod package to ${MOD_STAGE_DIR}"
)

# Optional: auto-deploy directly into the game's ue4ss/Mods directory when set
set(GAME_UE4SS_MODS_DIR "" CACHE PATH "Optional game ue4ss/Mods directory for post-build auto-deploy")
if(GAME_UE4SS_MODS_DIR)
    add_custom_command(TARGET ModManagerCore POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory "${GAME_UE4SS_MODS_DIR}/ModManagerCore/dlls"
        COMMAND ${CMAKE_COMMAND} -E make_directory "${GAME_UE4SS_MODS_DIR}/ModManagerCore/assets"
        COMMAND ${CMAKE_COMMAND} -E make_directory "${GAME_UE4SS_MODS_DIR}/shared/types"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:ModManagerCore>" "${GAME_UE4SS_MODS_DIR}/ModManagerCore/dlls/main.dll"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/assets/mod_tab_icon.png" "${GAME_UE4SS_MODS_DIR}/ModManagerCore/assets/mod_tab_icon.png"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/types/ModManagerCore.lua" "${GAME_UE4SS_MODS_DIR}/shared/types/ModManagerCore.lua"
        COMMENT "Deploying ModManagerCore to ${GAME_UE4SS_MODS_DIR}/ModManagerCore"
    )
endif()
