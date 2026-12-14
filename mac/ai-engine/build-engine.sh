#!/bin/bash
# Builds the engine for the built-in AI model on Intel Macs: llama.cpp's server as one self-contained program.
#   ./build-engine.sh            makes ai-engine/x86_64/llama-server, which make-app.sh puts in the app
#   ./build-engine.sh arm64      the same for an Apple chip (only for trying the AI features out on one)
# The app works without it: Intel Macs then have the AI features except the built-in model.
#
# Source: the official release, https://github.com/ggml-org/llama.cpp/archive/refs/tags/b13085.tar.gz (MIT License),
# saved in this folder as llama.cpp-b13085.tar.gz. It's compiled directly, so only Apple's command line tools are
# needed (no CMake). Processor only, no graphics card. Every Intel Mac that runs macOS 14 has AVX2, FMA, F16C and BMI2.
set -euo pipefail
cd "$(dirname "$0")"
TAG=b13085
SHA=60a11443aaa4a90f9fb4b5c370fd33b55ffd50e6bff9ba3bde7fc131be23803e
ARCH="${1:-x86_64}"
SRC="$PWD/llama.cpp-$TAG"
if [ ! -d "$SRC" ]; then
    [ -f "$SRC.tar.gz" ] || { echo "Save https://github.com/ggml-org/llama.cpp/archive/refs/tags/$TAG.tar.gz as $SRC.tar.gz first." >&2; exit 1; }
    echo "$SHA  $SRC.tar.gz" | shasum -a 256 -c -
    tar xzf "$SRC.tar.gz"
fi
OUT="$PWD/$ARCH"; OBJ="$PWD/obj-$ARCH"; GEN="$OBJ/gen"
rm -rf "$OBJ"; mkdir -p "$GEN" "$OUT"

# The small files CMake would fill in.
fill() { sed -e "s/@GGML_VERSION@/1.2.0/; s/@GGML_BUILD_COMMIT@/$TAG/; s/@GGML_VERSION_MAJOR@/1/; s/@GGML_VERSION_MINOR@/2/; s/@GGML_VERSION_PATCH@/0/" \
    -e "s/@LLAMA_VERSION@/1.1.1/; s/@LLAMA_BUILD_COMMIT@/$TAG/; s/@LLAMA_BUILD_NUMBER@/${TAG#b}/; s/@BUILD_COMPILER@/Apple clang/; s/@BUILD_TARGET@/$ARCH macOS/" \
    -e "s/#cmakedefine LLAMA_UI_HAS_ASSETS 1//; s/@N_ASSETS@/0/; s/@ASSET_ARRAYS@//; s/@ASSET_TABLE@//; s/@USE_GZIP@/false/" "$1" > "$2"; }
fill "$SRC/ggml/src/ggml-version.h.in" "$GEN/ggml-version.h"
fill "$SRC/src/llama-version.h.in" "$GEN/llama-version.h"
fill "$SRC/common/build-info.cpp.in" "$GEN/build-info.cpp"
fill "$SRC/ui/apps/chat/ui.h.in" "$GEN/ui.h"          # no web page
fill "$SRC/ui/apps/chat/ui.cpp.in" "$GEN/ui.cpp"

if [ "$ARCH" = x86_64 ]; then CPUFLAGS="-msse4.2 -mf16c -mfma -mbmi2 -mavx -mavx2"; CPUDIR=x86; else CPUFLAGS="-mcpu=apple-m1"; CPUDIR=arm; fi
BASE="-arch $ARCH -mmacosx-version-min=14.0 -O3 -DNDEBUG -w -ffile-prefix-map=$SRC=llama.cpp -ffile-prefix-map=$OBJ=obj -D_DARWIN_C_SOURCE -D_XOPEN_SOURCE=600 -DGGML_SCHED_MAX_COPIES=4 -ffunction-sections -fdata-sections"
INC="-I$GEN -I$SRC/ggml/include -I$SRC/include -I$SRC/vendor"
JOBS="$OBJ/jobs"; : > "$JOBS"; N=0
add() {  # add "<flags>" file...
    local flags="$1" f cc std; shift
    for f in "$@"; do
        N=$((N + 1))
        case "$f" in *sha1.c|*.cpp) cc="clang++ -x c++"; std=-std=c++17;; *) cc=clang; std=-std=c11;; esac
        printf "%s -c %s %s %s '%s' -o '%s/%04d.o'\0" "$cc" "$std" "$BASE $INC" "$flags" "$f" "$OBJ" "$N" >> "$JOBS"
    done
}
G="$SRC/ggml/src"; C="$G/ggml-cpu"
add "-I$G" "$G"/{ggml.c,ggml.cpp,ggml-alloc.c,ggml-backend.cpp,ggml-backend-meta.cpp,ggml-opt.cpp,ggml-threading.cpp,ggml-quants.c,gguf.cpp}
add "-I$G -DGGML_USE_CPU" "$G"/{ggml-backend-dl.cpp,ggml-backend-reg.cpp}
add "-I$G -I$C $CPUFLAGS -DGGML_USE_LLAMAFILE -DGGML_USE_CPU_REPACK -DGGML_USE_ACCELERATE -DACCELERATE_NEW_LAPACK -DACCELERATE_LAPACK_ILP64" \
    "$C"/{ggml-cpu.c,ggml-cpu.cpp,repack.cpp,hbm.cpp,quants.c,traits.cpp,amx/amx.cpp,amx/mmq.cpp,tiled/tiled.cpp,tiled/tiled-kernel.cpp,binary-ops.cpp,unary-ops.cpp,vec.cpp,ops.cpp,llamafile/sgemm.cpp} \
    "$C/arch/$CPUDIR"/{quants.c,repack.cpp}
add "-I$SRC/src" "$SRC"/src/*.cpp "$SRC"/src/models/*.cpp
M="$SRC/tools/mtmd"
MTMD=(); for f in "$M"/{mtmd,mtmd-audio,mtmd-image,mtmd-helper,mtmd-helper-gen,mtmd-model,mtmd-subcontext,mtmd-graph}.cpp "$M"/models/*.cpp; do MTMD+=("$f"); done
add "-I$M -D_USE_MATH_DEFINES" "${MTMD[@]}"
add "-I$SRC/vendor/hash" "$SRC"/vendor/hash/{hash.cpp,xxhash/xxhash.c,sha1/sha1.c,sha256/sha256.c}
add "-DCPPHTTPLIB_FORM_URL_ENCODED_PAYLOAD_MAX_LENGTH=1048576 -DCPPHTTPLIB_LISTEN_BACKLOG=512 -DCPPHTTPLIB_REQUEST_URI_MAX_LENGTH=32768 -DCPPHTTPLIB_TCP_NODELAY=1" "$SRC/vendor/cpp-httplib/httplib.cpp"
add "-I$SRC/common" "$GEN/build-info.cpp" "$SRC"/common/*.cpp "$SRC"/common/jinja/*.cpp "$SRC"/common/parsers/*.cpp
S="$SRC/tools/server"
add "-I$S -I$M -I$SRC/common -I$SRC" "$GEN/ui.cpp" "$S"/*.cpp
echo "Compiling $N files for $ARCH..."
xargs -0 -P "$(sysctl -n hw.ncpu)" -n 1 bash -c 'eval "$0"' < "$JOBS" 2> "$OBJ/errors.log" || { head -40 "$OBJ/errors.log" >&2; exit 1; }
clang++ -arch "$ARCH" -mmacosx-version-min=14.0 -Wl,-dead_strip "$OBJ"/*.o -framework Accelerate -framework Foundation -o "$OUT/llama-server"
strip -x "$OUT/llama-server"
# Its license, and those of the parts it includes: they go in the app with it.
(cd "$SRC"; for f in LICENSE licenses/LICENSE-jsonhpp vendor/cpp-httplib/LICENSE vendor/hash/xxhash/LICENSE vendor/hash/sha256/LICENSE vendor/hash/rotate-bits/LICENSE.md; do
    printf '==== llama.cpp: %s ====\n\n' "$f"; cat "$f"; printf '\n\n'
done; printf '==== llama.cpp: ggml/src/ggml-cpu/llamafile ====\n\n'; sed -n '1,/^$/p' ggml/src/ggml-cpu/llamafile/sgemm.cpp) > "$OUT/llama.cpp-LICENSE"
rm -rf "$OBJ"
ls -lh "$OUT/llama-server"; otool -L "$OUT/llama-server"
