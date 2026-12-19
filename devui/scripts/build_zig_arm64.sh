#!/bin/bash
# Cross-compile ultra-optimized (-O3) static aarch64-linux-musl u60pro-devui binary using Zig 0.14.0.
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ZIG="${ZIG_BIN:-}"
if [ -z "$ZIG" ]; then
    if command -v zig >/dev/null 2>&1; then
        ZIG="$(command -v zig)"
    elif [ -x "$ROOT/tools/zig/zig" ]; then
        ZIG="$ROOT/tools/zig/zig"
    fi
fi
. "$ROOT/scripts/deps-revs.sh"
CACHE="${DEVUI_PREVIEW_CACHE:-$HOME/.cache/devui-preview}"
FT="$CACHE/src/freetype"
LH="$CACHE/src/litehtml"
ARM_CACHE="$CACHE/arm64-musl"
mkdir -p "$CACHE/src" "$ARM_CACHE"

if [ -z "$ZIG" ] || [ ! -x "$ZIG" ]; then
    echo "Zig 0.14+ not found. Install via: brew install zig  (or set ZIG_BIN=/path/to/zig)" >&2
    exit 1
fi
if [ ! -f "$FT/src/base/ftbase.c" ]; then
    echo ">> Cloning FreeType ($FREETYPE_REV) into $FT..."
    git clone --depth 1 --branch "$FREETYPE_REV" https://gitlab.freedesktop.org/freetype/freetype.git "$FT"
fi
if [ ! -f "$LH/include/litehtml.h" ]; then
    echo ">> Cloning litehtml ($LITEHTML_REV) into $LH..."
    git clone --depth 1 https://github.com/litehtml/litehtml.git "$LH"
    git -C "$LH" fetch --depth 1 origin "$LITEHTML_REV" && git -C "$LH" checkout -q "$LITEHTML_REV"
fi

CC=("$ZIG" cc -target aarch64-linux-musl)
CXX=("$ZIG" c++ -target aarch64-linux-musl)
AR=("$ZIG" ar)
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"

# 1. FreeType static (-O3)
if [ "$(cat "$ARM_CACHE/freetype.rev" 2>/dev/null)" != "$FREETYPE_REV" ]; then
    echo ">> Cross-compiling FreeType (aarch64-linux-musl, -O3)..."
    B="$ARM_CACHE/ft-build"; rm -rf "$B"; mkdir -p "$B"
    cat > "$B/ftmodule_min.h" <<'MOD'
FT_USE_MODULE( FT_Module_Class, autofit_module_class )
FT_USE_MODULE( FT_Driver_ClassRec, tt_driver_class )
FT_USE_MODULE( FT_Driver_ClassRec, cff_driver_class )
FT_USE_MODULE( FT_Module_Class, psaux_module_class )
FT_USE_MODULE( FT_Module_Class, psnames_module_class )
FT_USE_MODULE( FT_Module_Class, pshinter_module_class )
FT_USE_MODULE( FT_Module_Class, sfnt_module_class )
FT_USE_MODULE( FT_Renderer_Class, ft_smooth_renderer_class )
MOD
    for s in base/ftbase base/ftsystem base/ftinit base/ftdebug base/ftbbox base/ftbitmap \
             base/ftglyph base/ftmm cache/ftcache autofit/autofit truetype/truetype cff/cff \
             psaux/psaux psnames/psnames pshinter/pshinter sfnt/sfnt smooth/smooth gzip/ftgzip; do
        "${CC[@]}" -O3 -w -ffunction-sections -fdata-sections -DFT2_BUILD_LIBRARY \
            -I"$FT/include" -I"$B" -DFT_CONFIG_MODULES_H='"ftmodule_min.h"' \
            -c "$FT/src/$s.c" -o "$B/$(echo "$s" | tr / _).o" &
    done
    wait
    "${AR[@]}" rcs "$ARM_CACHE/libfreetype.a" "$B"/*.o
    echo "$FREETYPE_REV" > "$ARM_CACHE/freetype.rev"
fi

# 2. litehtml static (-O3, patched)
if [ "$(cat "$ARM_CACHE/litehtml.rev" 2>/dev/null)" != "$LITEHTML_BUILD" ]; then
    echo ">> Cross-compiling litehtml (aarch64-linux-musl, -O3)..."
    git -C "$LH" checkout -q -- .
    git -C "$LH" apply "$LITEHTML_PATCH"
    B="$ARM_CACHE/lh-build"; rm -rf "$B"; mkdir -p "$B"
    GI="-I$LH/src/gumbo/include -I$LH/src/gumbo/include/gumbo"
    for f in "$LH"/src/gumbo/*.c; do
        "${CC[@]}" -O3 -w -ffunction-sections -fdata-sections $GI \
            -c "$f" -o "$B/gumbo_$(basename "$f" .c).o" &
    done
    wait
    for f in "$LH"/src/*.cpp; do
        "${CXX[@]}" -O3 -std=c++17 -w -ffunction-sections -fdata-sections \
            -I"$LH/include" -I"$LH/include/litehtml" $GI \
            -c "$f" -o "$B/lh_$(basename "$f" .cpp).o" &
    done
    wait
    "${AR[@]}" rcs "$ARM_CACHE/liblitehtml.a" "$B"/*.o
    echo "$LITEHTML_BUILD" > "$ARM_CACHE/litehtml.rev"
fi

# 3. Compile custom u60pro-devui (-O3, static, stripped)
echo ">> Cross-compiling u60pro-devui (aarch64-linux-musl, -O3, static)..."
O="$(mktemp -d)"
trap 'rm -rf "$O"' EXIT

CFLAGS="-std=c11 -O3 -ffunction-sections -fdata-sections \
  -Wall -Wextra -Wno-unused-parameter -Wno-unused-function \
  -D_GNU_SOURCE -DLV_CONF_INCLUDE_SIMPLE \
  -I$ROOT -I$ROOT/include -I$ROOT/third_party/stb -I$FT/include"

APP_SRCS=(backlight data devui_ext drm_disp json key_input touch_input livewp selfcheck xpage htmlmain)
for s in "${APP_SRCS[@]}"; do
    # shellcheck disable=SC2086
    "${CC[@]}" $CFLAGS -pthread -c "$ROOT/src/${s}.c" -o "$O/${s}.o" &
done
"${CXX[@]}" -std=c++17 -O3 -w -ffunction-sections -fdata-sections \
    -I"$ROOT/include" -I"$FT/include" -I"$LH/include" -I"$LH/include/litehtml" \
    -I"$ROOT/third_party/stb" -c "$ROOT/src/html_view.cpp" -o "$O/html_view.o" &
wait

"${CXX[@]}" -static -s -Wl,--gc-sections \
    "$O"/*.o "$ARM_CACHE/liblitehtml.a" "$ARM_CACHE/libfreetype.a" \
    -pthread -lm -o "$ROOT/u60pro-devui.arm64"

ls -lh "$ROOT/u60pro-devui.arm64"
file "$ROOT/u60pro-devui.arm64"
echo "ARM64-BUILD-OK"
