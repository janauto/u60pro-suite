#!/bin/bash
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/deps-revs.sh"
CACHE="${DEVUI_PREVIEW_CACHE:-$HOME/.cache/devui-preview}"
PORT="${1:-29462}"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"

FT="$CACHE/src/freetype"
LH="$CACHE/src/litehtml"
[ -f "$FT/src/base/ftbase.c" ] || { echo "FreeType src missing at $FT"; exit 1; }
[ -f "$LH/include/litehtml.h" ] || { echo "litehtml src missing at $LH"; exit 1; }

if [ "$(cat "$CACHE/freetype.mac.rev" 2>/dev/null)" != "$FREETYPE_REV" ]; then
    echo ">> Building macOS libfreetype.a..."
    B="$CACHE/ft-build-mac"; rm -rf "$B"; mkdir -p "$B"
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
        clang -O2 -w -DFT2_BUILD_LIBRARY -I"$FT/include" -I"$B" -DFT_CONFIG_MODULES_H='"ftmodule_min.h"' \
            -c "$FT/src/$s.c" -o "$B/$(echo "$s" | tr / _).o" &
    done
    wait
    ar rcs "$CACHE/libfreetype-mac.a" "$B"/*.o
    echo "$FREETYPE_REV" > "$CACHE/freetype.mac.rev"
fi

if [ "$(cat "$CACHE/litehtml.mac.rev" 2>/dev/null)" != "$LITEHTML_BUILD" ]; then
    echo ">> Building macOS liblitehtml.a..."
    git -C "$LH" checkout -q -- .
    git -C "$LH" apply "$LITEHTML_PATCH"
    B="$CACHE/lh-build-mac"; rm -rf "$B"; mkdir -p "$B"
    GI="-I$LH/src/gumbo/include -I$LH/src/gumbo/include/gumbo"
    for f in "$LH"/src/gumbo/*.c; do
        clang -O2 -w $GI -c "$f" -o "$B/gumbo_$(basename "$f" .c).o" &
    done
    wait
    for f in "$LH"/src/*.cpp; do
        clang++ -O2 -std=c++17 -w -I"$LH/include" -I"$LH/include/litehtml" $GI -c "$f" -o "$B/lh_$(basename "$f" .cpp).o" &
    done
    wait
    ar rcs "$CACHE/liblitehtml-mac.a" "$B"/*.o
    echo "$LITEHTML_BUILD" > "$CACHE/litehtml.mac.rev"
fi

echo ">> Compiling preview-host (macOS)..."
O="$(mktemp -d)"
trap 'rm -rf "$O"' EXIT
CFLAGS="-std=c11 -O1 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Wno-deprecated-declarations -D_GNU_SOURCE -DUI_DIR=\"$ROOT/ui\" -DDEVUI_BACKEND_PORT=$PORT -I$ROOT -I$ROOT/include -I$ROOT/third_party/stb -I$FT/include -pthread"
for f in data json backlight devui_ext drm_disp livewp xpage; do
    clang $CFLAGS -w -c "$ROOT/src/$f.c" -o "$O/$f.o" &
done
clang $CFLAGS -w -c "$ROOT/tests/ui/preview_stubs_mac.c" -o "$O/preview_stubs_mac.o" &
clang $CFLAGS -c "$ROOT/tests/ui/preview_host.c" -o "$O/preview_host.o" &
clang++ -std=c++17 -O1 -w -I"$ROOT/include" -I"$FT/include" -I"$LH/include" -I"$LH/include/litehtml" \
    -I"$ROOT/third_party/stb" -c "$ROOT/src/html_view.cpp" -o "$O/html_view.o" &
wait
clang++ "$O"/*.o "$CACHE/liblitehtml-mac.a" "$CACHE/libfreetype-mac.a" -pthread -lm -o "$CACHE/preview-host"
echo "PREVIEW-BUILT $CACHE/preview-host (port $PORT)"
