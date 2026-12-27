#!/usr/bin/env bash
set -euo pipefail

# Cross-compile ModManagerCore (Game__Shipping__Win64) on Linux using xwin + clang-cl.
# Prerequisites:
#   1. sudo dnf install clang lld llvm wine   (or distro equivalent)
#   2. cargo install xwin && rustup target add x86_64-pc-windows-msvc
#   3. xwin --accept-license splat --output "${XWIN_DIR:-$PWD/xwin}"
#   4. git submodule update --init --recursive (requires GitHub account linked to @EpicGames)

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UE4SS_DIR="${UE4SS_DIR:-$REPO_ROOT/deps/RE-UE4SS}"
BUILD_DIR="${BUILD_DIR:-$REPO_ROOT/build_xwin}"
export XWIN_DIR="${XWIN_DIR:-$REPO_ROOT/xwin}"

for tool in cmake ninja clang-cl lld-link llvm-ml; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Missing required tool: $tool" >&2
        exit 1
    fi
done

if [ ! -d "$XWIN_DIR/crt" ] || [ ! -d "$XWIN_DIR/sdk" ]; then
    echo "xwin SDK/CRT not found at $XWIN_DIR." >&2
    echo "Run: xwin --accept-license splat --output \"$XWIN_DIR\"" >&2
    exit 1
fi

EXTRA_ARGS=()
if [ -n "${GAME_UE4SS_MODS_DIR:-}" ]; then
    EXTRA_ARGS+=("-DGAME_UE4SS_MODS_DIR=${GAME_UE4SS_MODS_DIR}")
fi

cmake -S "$REPO_ROOT" -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_BUILD_TYPE=Game__Shipping__Win64 \
    -DCMAKE_TOOLCHAIN_FILE="${UE4SS_DIR}/cmake/toolchains/xwin-clang-cl-toolchain.cmake" \
    -DCMAKE_ASM_MASM_COMPILER:FILEPATH="$(command -v llvm-ml)" \
    -DCMAKE_ASM_MASM_FLAGS:STRING=-m64 \
    "${EXTRA_ARGS[@]}"

cmake --build "$BUILD_DIR" --target ModManagerCore

echo "Build complete: $BUILD_DIR/stage/ModManagerCore/dlls/main.dll"
