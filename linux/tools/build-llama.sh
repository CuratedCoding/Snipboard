#!/bin/bash
# Builds the bundled llama.cpp engine (llama-server and its libraries) for the built-in model.
# Run from the linux folder:  tools/build-llama.sh
# Source: official ggml-org/llama.cpp release tag, unpacked in vendor/llama.cpp-$TAG (MIT licence).
# Output: vendor/llama-dist/ with llama-server and the .so files it loads (RPATH $ORIGIN), all stripped.
# The CPU part is built in every variant; the best one for the computer is picked when it starts.
set -euo pipefail
TAG=b13085
cd "$(dirname "$0")/.."
SRC=vendor/llama.cpp-$TAG
BUILD=vendor/llama-build
DIST=vendor/llama-dist
cmake -S "$SRC" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=ON -DGGML_BACKEND_DL=ON -DGGML_CPU_ALL_VARIANTS=ON -DGGML_NATIVE=OFF \
  -DLLAMA_BUILD_SERVER=ON -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_COMMON=ON \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_APP=OFF \
  -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF -DLLAMA_CONNECT=OFF \
  -DLLAMA_OPENSSL=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_IS_DEV=OFF \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH='$ORIGIN'
cmake --build "$BUILD" --target llama-server -j"$(nproc)"
rm -rf "$DIST"; mkdir -p "$DIST"
cp -L "$BUILD"/bin/llama-server "$DIST"/
# Only the files the server loads, under the names it asks for (no duplicate symlink copies), plus every CPU
# variant (chosen at run time, so nothing names them).
for f in libllama-server-impl.so libllama-common.so.1 libmtmd.so.1 libllama.so.1 libggml.so.1 libggml-base.so.1; do
  cp -L "$BUILD/bin/$f" "$DIST/"
done
cp -L "$BUILD"/bin/libggml-cpu-*.so "$DIST/"
strip --strip-unneeded "$DIST"/*
cp "$SRC"/LICENSE "$DIST"/LICENSE
echo "built $TAG:"; ls -la "$DIST"; du -sh "$DIST"
